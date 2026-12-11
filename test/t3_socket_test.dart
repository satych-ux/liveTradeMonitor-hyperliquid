import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/services/hyperliquid_socket.dart';

const u1 = '0x1111111111111111111111111111111111111111';
const u2 = '0x2222222222222222222222222222222222222222';

void main() {
  group('T3', () {
    late FakeConnector conn;
    late HyperliquidSocket s;
    late List<SocketEvent> events;

    void setup() {
      conn = FakeConnector();
      s = HyperliquidSocket(users: [u1, u2], connect: conn.call);
      events = [];
      s.events.listen(events.add);
    }

    test('T3.1 subscribes each wallet; ack marks subscribed', () {
      fakeAsync((fa) {
        setup();
        s.start();
        conn.last.open();
        fa.flushMicrotasks();
        final subs = conn.last.sent.map((m) => jsonDecode(m) as Map).toList();
        expect(subs.map((m) => m['subscription']['user']), [u1, u2]);
        expect(
          subs.every((m) => m['subscription']['type'] == 'userFills'),
          isTrue,
        );
        conn.last.ack(u1.toUpperCase().replaceFirst('0X', '0x'));
        fa.flushMicrotasks();
        expect(events.whereType<SubscriptionAcked>().single.user, u1);
        s.dispose();
      });
    });

    test('T3.2 snapshot vs live routed with flag', () {
      fakeAsync((fa) {
        setup();
        s.start();
        conn.last.open();
        fa.flushMicrotasks();
        conn.last.fills(u1, [rawFill(1, 10)], snapshot: true);
        conn.last.fills(u1, [rawFill(2, 20), rawFill(3, 30, coin: '@4')]);
        conn.last.fills('0x9999999999999999999999999999999999999999', [
          rawFill(4, 1),
        ]);
        fa.flushMicrotasks();
        final f = events.whereType<FillsReceived>().toList();
        expect(f.length, 2);
        expect(f[0].isSnapshot, isTrue);
        expect(f[1].isSnapshot, isFalse);
        expect(f[1].fills.map((x) => x.tid), [2], reason: 'spot filtered');
        s.dispose();
      });
    });

    test('T3.3 reconnect with growing backoff, no tight loop', () {
      fakeAsync((fa) {
        setup();
        s.start();
        for (var i = 0; i < 6; i++) {
          conn.last.drop();
          fa.flushMicrotasks();
        }
        // Only the first drop schedules; later drops hit closed conns.
        final delays = <Duration>[];
        // Simulate repeated failures: let each retry connect then fail.
        for (var i = 0; i < 5; i++) {
          final st = events.whereType<SocketStateChanged>().last;
          expect(st.state, SocketState.retrying);
          delays.add(st.retryIn!);
          final before = conn.conns.length;
          fa.elapse(st.retryIn! - const Duration(milliseconds: 1));
          expect(conn.conns.length, before, reason: 'no early reconnect');
          fa.elapse(const Duration(milliseconds: 2));
          expect(conn.conns.length, before + 1);
          conn.last.drop();
          fa.flushMicrotasks();
        }
        expect(delays.last, greaterThan(delays.first));
        expect(delays.every((d) => d <= const Duration(seconds: 30)), isTrue);
        s.dispose();
      });
    });

    test('T3.4 malformed frames ignored', () {
      fakeAsync((fa) {
        setup();
        s.start();
        conn.last.open();
        fa.flushMicrotasks();
        for (final m in [
          'not json',
          '[]',
          '{"channel":"userFills","data":5}',
          '{"channel":"userFills","data":{"user":"x","fills":"no"}}',
          42,
        ]) {
          conn.last.ctrl.add(m);
        }
        conn.last.ctrl.add(
          jsonEncode({
            'channel': 'userFills',
            'data': {
              'user': u1,
              'fills': [
                {'bad': 1},
              ],
            },
          }),
        );
        fa.flushMicrotasks();
        expect(s.state, SocketState.open);
        final f = events.whereType<FillsReceived>().toList();
        expect(f.single.fills, isEmpty);
        s.dispose();
      });
    });

    test('T3.5 pause/dispose clean up timers and socket; stale detection', () {
      fakeAsync((fa) {
        setup();
        s.start();
        conn.last.open();
        fa.flushMicrotasks();
        expect(s.activeTimerCount, 2); // ping + stale
        fa.elapse(const Duration(seconds: 30));
        expect(conn.last.sent.last, contains('ping'));
        s.pause();
        expect(s.activeTimerCount, 0);
        expect(conn.last.closed, isTrue);
        fa.elapse(const Duration(minutes: 5));
        expect(conn.conns.length, 1, reason: 'paused: no reconnects');
        s.reconnectNow();
        conn.last.open();
        fa.flushMicrotasks();
        // No data for staleAfter → treated as dead and retried.
        fa.elapse(const Duration(seconds: 75, milliseconds: 1));
        expect(s.state, SocketState.retrying);
        fa.elapse(const Duration(seconds: 2));
        expect(conn.conns.length, 3, reason: 'reconnected after stale');
        s.dispose();
        expect(s.activeTimerCount, 0);
        expect(fa.pendingTimers.where((t) => !t.isPeriodic), isEmpty);
      });
    });
  });
}
