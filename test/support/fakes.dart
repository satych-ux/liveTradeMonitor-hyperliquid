import 'dart:async';
import 'dart:convert';

import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';

Map<String, Object?> rawFill(
  int tid,
  int time, {
  String coin = 'BTC',
  String px = '100',
  String sz = '1',
  String side = 'B',
}) => {
  'coin': coin,
  'px': px,
  'sz': sz,
  'side': side,
  'time': time,
  'startPosition': '0',
  'dir': 'Open Long',
  'closedPnl': '0',
  'hash': '0xabc',
  'oid': 1,
  'crossed': true,
  'fee': '0',
  'tid': tid,
  'feeToken': 'USDC',
};

Fill fill(
  int tid,
  int time, {
  String coin = 'BTC',
  double px = 100,
  double sz = 1,
  bool buy = true,
}) => Fill.tryParse(
  rawFill(tid, time, coin: coin, px: '$px', sz: '$sz', side: buy ? 'B' : 'A'),
)!;

/// In-memory API over a fixed list of raw fills ordered by time.
class FakeApi implements HyperliquidApi {
  FakeApi(this.all);
  List<Map<String, Object?>> all;
  int calls = 0;
  Object? failWith;
  final List<String> log = [];
  Completer<void>? gate;
  final throttle = StreamController<DateTime?>.broadcast();
  @override
  Stream<DateTime?> get throttleChanges => throttle.stream;

  @override
  Future<FillPage> userFills(String user) async {
    calls++;
    log.add('userFills');
    if (gate != null) await gate!.future;
    if (failWith != null) throw failWith!;
    final sorted = [...all]
      ..sort((a, b) => (b['time'] as int).compareTo(a['time'] as int));
    return pageFromJson(sorted.take(maxFillsPerRequest).toList());
  }

  @override
  Future<FillPage> userFillsByTime(
    String user,
    int startTime,
    int endTime,
  ) async {
    calls++;
    log.add('byTime $startTime..$endTime');
    if (gate != null) await gate!.future;
    if (failWith != null) throw failWith!;
    final inRange =
        all
            .where(
              (f) =>
                  (f['time'] as int) >= startTime &&
                  (f['time'] as int) <= endTime,
            )
            .toList()
          ..sort((a, b) => (a['time'] as int).compareTo(b['time'] as int));
    return pageFromJson(inRange.take(maxFillsPerRequest).toList());
  }
}

/// A fake WebSocket: tests push server messages into [ctrl] and read what
/// the app sent from [sent].
class FakeConn with StreamChannelMixin<dynamic> implements WebSocketChannel {
  final ctrl = StreamController<dynamic>();
  final readyC = Completer<void>();
  final sent = <String>[];
  bool closed = false;
  late final _FakeSink _sink = _FakeSink(this);

  @override
  Future<void> get ready => readyC.future;
  @override
  Stream<dynamic> get stream => ctrl.stream;
  @override
  WebSocketSink get sink => _sink;
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;

  void open() => readyC.complete();
  void ack(String user) => ctrl.add(
    jsonEncode({
      'channel': 'subscriptionResponse',
      'data': {
        'method': 'subscribe',
        'subscription': {'type': 'userFills', 'user': user},
      },
    }),
  );
  void fills(
    String user,
    List<Map<String, Object?>> f, {
    bool snapshot = false,
  }) => ctrl.add(
    jsonEncode({
      'channel': 'userFills',
      'data': {'user': user, if (snapshot) 'isSnapshot': true, 'fills': f},
    }),
  );
  void drop() {
    if (!ctrl.isClosed) ctrl.addError(StateError('dropped'));
  }
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this.conn);
  final FakeConn conn;
  @override
  void add(dynamic data) => conn.sent.add(data as String);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    conn.closed = true;
    await conn.ctrl.close();
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> get done => Future.value();
}

class FakeConnector {
  final conns = <FakeConn>[];
  WebSocketChannel call(Uri uri) {
    final c = FakeConn();
    conns.add(c);
    return c;
  }

  FakeConn get last => conns.last;
}
