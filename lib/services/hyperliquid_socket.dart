import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';

enum SocketState { idle, connecting, open, retrying, paused, disposed }

/// Something the socket reports to its listener ([HyperliquidSocket.events]).
sealed class SocketEvent {}

/// The connection state changed. [retryIn] is set while waiting to reconnect.
class SocketStateChanged extends SocketEvent {
  SocketStateChanged(this.state, {this.retryIn});
  final SocketState state;
  final Duration? retryIn;
}

/// The server confirmed the `userFills` subscription for [user].
class SubscriptionAcked extends SocketEvent {
  SubscriptionAcked(this.user);
  final String user;
}

/// Fills for [user]. A snapshot replays recent history on (re)subscribe and
/// must never raise alerts.
class FillsReceived extends SocketEvent {
  FillsReceived(this.user, this.fills, {required this.isSnapshot});
  final String user;
  final List<Fill> fills;
  final bool isSnapshot;
}

/// One WebSocket carrying a `userFills` subscription for every wallet.
///
/// * Sends a ping every 30 s; if nothing arrives for 75 s the connection is
///   treated as dead.
/// * Reconnects with exponential backoff (1 s, 2 s, 4 s … up to 30 s, with
///   random jitter so many clients don't reconnect at the same moment).
class HyperliquidSocket {
  HyperliquidSocket({
    required this.users,
    this.connect = WebSocketChannel.connect,
  });

  static final _url = Uri.parse('wss://api.hyperliquid.xyz/ws');
  static const _pingEvery = Duration(seconds: 30);
  static const _deadAfter = Duration(seconds: 75);
  static const _maxRetryDelay = Duration(seconds: 30);

  final List<String> users;

  /// Opens the WebSocket; tests pass a fake.
  final WebSocketChannel Function(Uri uri) connect;

  final _events = StreamController<SocketEvent>.broadcast();

  /// Listen to this *before* calling [start], so no event is missed.
  Stream<SocketEvent> get events => _events.stream;

  SocketState _state = SocketState.idle;
  SocketState get state => _state;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _messages;
  Timer? _pingTimer;
  Timer? _deadTimer;
  Timer? _retryTimer;
  int _failedAttempts = 0;

  /// Running timers; tests use this to check that nothing is left behind.
  int get activeTimerCount => [
    _pingTimer,
    _deadTimer,
    _retryTimer,
  ].where((t) => t != null && t.isActive).length;

  bool get _isConnectingOrOpen =>
      _state == SocketState.connecting || _state == SocketState.open;

  void start() {
    if (_state == SocketState.disposed || _isConnectingOrOpen) return;
    _connect();
  }

  /// App hidden for a while: close the socket and stop all timers.
  void pause() {
    if (_state == SocketState.disposed) return;
    _closeChannel();
    _setState(SocketState.paused);
  }

  /// App visible or network back: reconnect now instead of waiting.
  void reconnectNow() {
    if (_state == SocketState.disposed || _isConnectingOrOpen) return;
    restart();
  }

  /// Replace the connection even if it looks open (after the OS froze the
  /// app, an "open" socket may be dead).
  void restart() {
    if (_state == SocketState.disposed) return;
    _failedAttempts = 0;
    _closeChannel();
    _connect();
  }

  void dispose() {
    _closeChannel();
    _state = SocketState.disposed;
    _events.close();
  }

  void _connect() {
    _setState(SocketState.connecting);
    final WebSocketChannel channel;
    try {
      channel = connect(_url);
    } catch (_) {
      _retryLater();
      return;
    }
    _channel = channel;

    // Callbacks from an old connection must not touch the current one.
    bool isCurrent() => identical(channel, _channel);

    // Listen first, then subscribe once connected, so no reply is missed.
    _messages = channel.stream.listen(
      (message) {
        if (isCurrent()) _onMessage(message);
      },
      onError: (Object _) {
        if (isCurrent()) _onConnectionLost();
      },
      onDone: () {
        if (isCurrent()) _onConnectionLost();
      },
      cancelOnError: true,
    );

    channel.ready.then(
      (_) {
        if (!isCurrent()) return;
        _setState(SocketState.open);
        for (final user in users) {
          channel.sink.add(
            jsonEncode({
              'method': 'subscribe',
              'subscription': {'type': 'userFills', 'user': user},
            }),
          );
        }
        _pingTimer = Timer.periodic(
          _pingEvery,
          (_) => channel.sink.add('{"method":"ping"}'),
        );
        _restartDeadTimer();
      },
      onError: (Object _) {
        if (isCurrent()) _onConnectionLost();
      },
    );
  }

  /// Any message proves the connection is alive.
  void _restartDeadTimer() {
    _deadTimer?.cancel();
    _deadTimer = Timer(_deadAfter, _onConnectionLost);
  }

  void _onMessage(dynamic raw) {
    _restartDeadTimer();
    if (raw is! String || raw.length > 20 * 1024 * 1024) return;

    final Object? message;
    try {
      message = jsonDecode(raw);
    } catch (_) {
      return; // malformed frame: ignore it
    }
    if (message is! Map || message['data'] is! Map) return;
    final data = message['data'] as Map;

    switch (message['channel']) {
      case 'subscriptionResponse':
        final subscription = data['subscription'];
        if (subscription is! Map || subscription['type'] != 'userFills') return;
        final user = normalizeAddress(subscription['user'] as String?);
        if (user == null) return;
        _failedAttempts = 0; // healthy connection: reset the backoff
        _events.add(SubscriptionAcked(user));

      case 'userFills':
        final user = normalizeAddress(
          data['user'] is String ? data['user'] as String : null,
        );
        if (user == null || !users.contains(user)) return;
        _events.add(
          FillsReceived(
            user,
            parseFillList(data['fills']),
            isSnapshot: data['isSnapshot'] == true,
          ),
        );
    }
  }

  void _onConnectionLost() {
    if (_state == SocketState.paused || _state == SocketState.disposed) return;
    _closeChannel();
    _retryLater();
  }

  /// Waits 1 s, 2 s, 4 s … (max 30 s), each delay randomly cut by up to half.
  void _retryLater() {
    final maxDelayMs = min(
      _maxRetryDelay.inMilliseconds,
      1000 * pow(2, _failedAttempts).toInt(),
    );
    final delay = Duration(
      milliseconds: (maxDelayMs * (0.5 + Random().nextDouble() * 0.5)).round(),
    );
    _failedAttempts = min(_failedAttempts + 1, 10);
    _setState(SocketState.retrying, retryIn: delay);
    _retryTimer = Timer(delay, _connect);
  }

  void _closeChannel() {
    _pingTimer?.cancel();
    _deadTimer?.cancel();
    _retryTimer?.cancel();
    _pingTimer = _deadTimer = _retryTimer = null;
    _messages?.cancel();
    _messages = null;
    _channel?.sink.close();
    _channel = null;
  }

  void _setState(SocketState newState, {Duration? retryIn}) {
    _state = newState;
    if (!_events.isClosed) {
      _events.add(SocketStateChanged(newState, retryIn: retryIn));
    }
  }
}
