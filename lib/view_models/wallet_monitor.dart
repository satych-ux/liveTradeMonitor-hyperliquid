import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/history_loader.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';
import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/view_models/connection_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_view_model.dart';

/// Everything that runs for one signed-in profile. Created on sign-in,
/// disposed on sign-out / profile switch; every async continuation checks
/// [_disposed] (the session epoch) so late responses cannot touch a newer
/// session's state or raise its alerts.
class WalletMonitor {
  WalletMonitor({
    required this.profile,
    required this.wallets,
    required this.api,
    required this.alerts,
    required this.socket,
    this.hideGrace = defaultHideGrace,
  }) {
    _createWalletViewModels();
    _listenToSocketEvents();
    _listenToRateLimitChanges();
  }

  /// How long the app may stay hidden before the socket is paused.
  /// * Web: tab switches are frequent and the page keeps running → 30 s.
  /// * Mobile: the OS may suspend the app anyway → 10 s (and if it did, we
  ///   open a fresh socket on return).
  static const Duration defaultHideGrace = kIsWeb
      ? Duration(seconds: 30)
      : Duration(seconds: 10);

  // ── Inputs ────────────────────────────────────────────────────────────
  final String profile;
  final List<WalletConfig> wallets;
  final HyperliquidApi api;
  final AlertsViewModel alerts;
  final HyperliquidSocket socket;

  /// Returning within this time after hiding costs nothing: no reconnect,
  /// no recovery requests.
  final Duration hideGrace;

  // ── View models the screens read ──────────────────────────────────────
  final ConnectionViewModel connection = ConnectionViewModel();
  final Map<String, WalletViewModel> viewModels = {};

  // ── Subscriptions (cancelled in [dispose]) ────────────────────────────
  StreamSubscription<SocketEvent>? _socketEvents;
  StreamSubscription<DateTime?>? _rateLimitChanges;

  // ── Background / foreground ───────────────────────────────────────────
  bool _foreground = true;
  DateTime? _hiddenAt;
  Timer? _pauseTimer;

  // ── Recovery ──────────────────────────────────────────────────────────
  /// Wallet currently on screen — recovered first.
  String? _focused;
  final List<String> _recoveryQueue = [];
  bool _recoveryRunning = false;
  final Set<String> _awaitingResubscribeSnapshot = {};

  // ── Lifecycle flags ───────────────────────────────────────────────────
  bool _disposed = false;
  bool _everConnected = false;

  void _createWalletViewModels() {
    for (final wallet in wallets) {
      viewModels[wallet.address] = WalletViewModel(wallet);
    }
  }

  void _listenToSocketEvents() {
    _socketEvents = socket.events.listen(_onSocket);
  }

  /// Shows "waiting (rate limit)" in the connection status.
  void _listenToRateLimitChanges() {
    _rateLimitChanges = api.throttleChanges.listen(connection.throttle);
  }

  SocketState get connState => connection.state.state;

  bool get disposed => _disposed;

  void start() => socket.start();

  /// App hidden/backgrounded. Alerts stop immediately (foreground-only);
  /// the socket and its timers stop after [hideGrace].
  void pause() {
    if (_disposed || !_foreground) return;
    _foreground = false;
    _hiddenAt = DateTime.now();
    // The OS may kill a hidden app without warning: save checkpoints now.
    alerts.saveCheckpointsNow();
    _pauseTimer?.cancel();
    _pauseTimer = Timer(hideGrace, _pauseNow);
  }

  /// Called when a wallet screen closes; a no-op if another screen took focus.
  void releaseFocus(String address) {
    if (_focused == address) _focused = null;
  }

  void _pauseNow() {
    _pauseTimer = null;
    if (_disposed || _foreground) return;
    _markDisconnected();
    socket.pause();
  }

  /// App visible again.
  void resume() {
    if (_disposed || _foreground) return;
    _foreground = true;
    final hiddenFor = _hiddenAt == null
        ? Duration.zero
        : DateTime.now().difference(_hiddenAt!);
    _hiddenAt = null;
    final graceTimerPending = _pauseTimer?.isActive ?? false;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    if (graceTimerPending && hiddenFor < hideGrace) {
      // Back within the grace period: socket never stopped, nothing to do.
      if (socket.state != SocketState.open) socket.reconnectNow();
      return;
    }
    if (graceTimerPending) {
      // Timer should have fired but the OS froze us: the socket may look
      // open while being dead. Replace it, then recover via snapshot + REST.
      _markDisconnected();
      socket.restart();
      return;
    }
    socket.reconnectNow();
  }

  /// The wallet screen reports which wallet is visible so its recovery runs
  /// first.
  void setFocused(String? address) {
    if (_disposed) return;
    _focused = address;
    if (address != null && _recoveryQueue.remove(address)) {
      _recoveryQueue.insert(0, address);
    }
  }

  void connectivityRestored() {
    if (!_disposed && _foreground) socket.reconnectNow();
  }

  void _markDisconnected() {
    for (final wallet in viewModels.values) {
      wallet.subscribed = false;
      wallet.newestAtDisconnect ??= wallet.book.newest?.time;
      wallet.notifyChanged();
    }
  }

  void _onSocket(SocketEvent event) {
    if (_disposed) return;
    switch (event) {
      case SocketStateChanged(:final state, :final retryIn):
        if (state == SocketState.open) {
          if (_everConnected) {
            _awaitingResubscribeSnapshot.addAll(viewModels.keys);
          }
          _everConnected = true;
        } else {
          _markDisconnected();
        }
        connection.socket(state, retryIn);
      case SubscriptionAcked(:final user):
        final wallet = viewModels[user];
        if (wallet != null) {
          wallet.subscribed = true;
          wallet.notifyChanged();
        }
      case FillsReceived(:final user, :final fills, :final isSnapshot):
        final wallet = viewModels[user];
        if (wallet == null) return;
        wallet.lastMessageAt = DateTime.now().millisecondsSinceEpoch;
        wallet.subscribed = true;
        if (isSnapshot) {
          wallet.snapshotReceived = true;
          wallet.book.merge(fills);
          // Snapshot = history: never alert, but checkpoint it so a replay
          // as a live message cannot alert either.
          alerts.recordWithoutAlerting(user, fills);
          if (_awaitingResubscribeSnapshot.remove(user)) {
            _afterResubscribe(wallet, fills);
          } else if (wallet.book.length == 0 &&
              wallet.history == LoadState.idle) {
            // No in-scope fill in the snapshot: look further back via REST
            // so the watchlist can show the real latest perp trade.
            ensureHistory(user);
          }
        } else {
          wallet.book.merge(fills);
          if (_foreground) {
            alerts.alertOnLiveFills(user, wallet.config.label, fills);
          } else {
            // Arrived while hidden (grace period): history only, but
            // checkpointed so a later replay can't alert either.
            alerts.recordWithoutAlerting(user, fills);
          }
        }
        wallet.notifyChanged();
    }
  }

  /// After a reconnect: if the snapshot does not reach back to the newest fill
  /// we had (or the wallet's history is on screen), backfill via REST.
  void _afterResubscribe(WalletViewModel wallet, List<Fill> snapshot) {
    final known = wallet.newestAtDisconnect;
    wallet.newestAtDisconnect = null;
    if (known == null && wallet.history == LoadState.idle) return;
    final snapOldest = snapshot.isEmpty
        ? null
        : snapshot.map((x) => x.time).reduce((x, y) => x < y ? x : y);
    final overlaps = snapOldest != null && known != null && snapOldest <= known;
    if (overlaps && wallet.history == LoadState.idle) return;
    // Recover from what we held before the gap — not from the newest row,
    // which the snapshot just moved past the gap.
    if (known != null) {
      final prev = wallet.recoverFrom;
      wallet.recoverFrom = prev == null || known < prev ? known : prev;
    }
    _enqueueRecovery(wallet.config.address);
  }

  /// Recoveries run one at a time (focused wallet first) so a reconnect
  /// doesn't fire a burst of requests that the rate limiter would stall.
  void _enqueueRecovery(String address) {
    final wallet = viewModels[address];
    if (wallet == null ||
        wallet.recovering ||
        _recoveryQueue.contains(address)) {
      return;
    }
    if (address == _focused) {
      _recoveryQueue.insert(0, address);
    } else {
      _recoveryQueue.add(address);
    }
    wallet.recoveryQueued = true;
    wallet.notifyChanged();
    _drainRecoveries();
  }

  Future<void> _drainRecoveries() async {
    if (_recoveryRunning) return;
    _recoveryRunning = true;
    while (!_disposed && _recoveryQueue.isNotEmpty) {
      final address = _recoveryQueue.removeAt(0);
      final wallet = viewModels[address];
      if (wallet == null) continue;
      wallet.recoveryQueued = false;
      final since = wallet.recoverFrom;
      wallet.recoverFrom = null;
      await recover(address, since: since);
    }
    _recoveryRunning = false;
  }

  /// Backfills activity since [since] (or refreshes latest when null).
  Future<void> recover(String address, {int? since}) async {
    final wallet = viewModels[address];
    if (wallet == null || wallet.recovering) return;
    wallet.recovering = true;
    wallet.notifyChanged();
    final res = await recoverSince(
      api,
      address,
      since ?? wallet.book.newest?.time,
    );
    if (_disposed) return; // stale session
    wallet.recovering = false;
    wallet.book.merge(res.fills);
    if (res.complete) {
      wallet.gapMessage = null;
      wallet.gapFrom = null;
    } else {
      wallet.gapFrom = res.gapFrom;
      wallet.gapMessage =
          'Some trades may be missing'
          '${res.gapFrom != null && res.gapFrom! > 0 ? ' after ${DateTime.fromMillisecondsSinceEpoch(res.gapFrom!).toLocal()}' : ''}'
          ' — ${res.error ?? 'could not recover'}.';
    }
    wallet.notifyChanged();
  }

  /// Loads the initial REST history window for a wallet (once per session).
  Future<void> ensureHistory(String address, {bool force = false}) async {
    final wallet = viewModels[address];
    if (wallet == null) return;
    if (!force &&
        (wallet.history == LoadState.loading ||
            wallet.history == LoadState.loaded)) {
      return;
    }
    final req = ++wallet.historyRequestId;
    wallet.history = LoadState.loading;
    wallet.historyError = null;
    wallet.notifyChanged();
    final sw = Stopwatch()..start();
    try {
      final page = await api.userFills(address);
      if (_disposed || req != wallet.historyRequestId) {
        return; // late / superseded
      }
      wallet.lastHistoryApiMs = sw.elapsedMilliseconds;
      wallet.book.merge(page.fills, older: true);
      wallet.olderExhausted = !page.truncated;
      wallet.olderCursor = page.minRawTime;
      wallet.history = LoadState.loaded;
    } on Object catch (error) {
      if (_disposed || req != wallet.historyRequestId) return;
      wallet.history = LoadState.error;
      wallet.historyError = error.toString();
    }
    wallet.notifyChanged();
  }

  /// Loads the next older page (scroll to bottom).
  Future<void> loadOlder(String address) async {
    final wallet = viewModels[address];
    if (wallet == null ||
        wallet.loadingOlder ||
        wallet.history != LoadState.loaded) {
      return;
    }
    // The list is full: an older page would be dropped again right away
    // (retention keeps the newest rows), so fetching it only wastes the
    // rate-limit budget. The footer says the list is at its limit instead.
    if (wallet.reachedRetentionLimit) return;
    final cursor = wallet.olderCursor;
    if (wallet.olderExhausted || cursor == null) return;
    wallet.loadingOlder = true;
    wallet.olderError = null;
    wallet.notifyChanged();
    try {
      final page = await fetchOlder(
        api,
        address,
        cursor,
        span: wallet.olderSpan,
      );
      if (_disposed) return;
      wallet.book.merge(page.fills, older: true);
      wallet.olderCursor = page.cursor;
      wallet.olderSpan = page.nextSpan;
      wallet.olderExhausted = page.exhausted;
    } on Object catch (error) {
      if (_disposed) return;
      wallet.olderError = error.toString();
    }
    wallet.loadingOlder = false;
    wallet.notifyChanged();
  }

  void dispose() {
    _disposed = true;
    _pauseTimer?.cancel();
    _recoveryQueue.clear();
    _socketEvents?.cancel();
    _rateLimitChanges?.cancel();
    socket.dispose();
    for (final wallet in viewModels.values) {
      wallet.close();
    }
    connection.close();
    alerts.close();
  }
}
