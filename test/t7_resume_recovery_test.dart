import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';
import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';

const wA = '0x1111111111111111111111111111111111111111';
const wB = '0x2222222222222222222222222222222222222222';
const wallets = [WalletConfig('A', wA), WalletConfig('B', wB)];

void main() {
  late LocalStorage store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await LocalStorage.open();
  });

  ({WalletMonitor m, FakeConnector c, FakeApi api}) make(FakeAsync fa) {
    final c = FakeConnector();
    final api = FakeApi([]);
    final m = WalletMonitor(
      profile: 'p',
      wallets: wallets,
      api: api,
      alerts: AlertsViewModel(
        profile: 'p',
        store: store,
        wallets: wallets,
        clock: () => 0,
      ),
      socket: HyperliquidSocket(users: [wA, wB], connect: c.call),
      hideGrace: const Duration(seconds: 30),
    );
    m.start();
    c.last.open();
    fa.flushMicrotasks();
    c.last.ack(wA);
    c.last.ack(wB);
    c.last.fills(wA, [rawFill(1, 1000)], snapshot: true);
    c.last.fills(wB, [rawFill(2, 1000)], snapshot: true);
    fa.flushMicrotasks();
    return (m: m, c: c, api: api);
  }

  group('T7 resume & recovery cost', () {
    test('T7.1 hidden < grace: socket kept, no reconnect, no REST', () {
      fakeAsync((fa) {
        final t = make(fa);
        t.m.pause();
        fa.elapse(const Duration(seconds: 20));
        expect(t.m.socket.state, SocketState.open);
        t.m.resume();
        fa.flushMicrotasks();
        expect(t.c.conns.length, 1);
        expect(t.api.calls, 0);
        t.m.dispose();
      });
    });

    test('T7.2 live fill while hidden does not alert (foreground-only)', () {
      fakeAsync((fa) {
        final t = make(fa);
        t.m.alerts.setRule(wA, threshold: 1, enabled: true);
        t.m.pause();
        t.c.last.fills(wA, [rawFill(5, 2000, px: '1000')]);
        fa.flushMicrotasks();
        expect(t.m.viewModels[wA]!.book.length, 2, reason: 'still in history');
        expect(t.m.alerts.inbox, isEmpty);
        t.m.resume();
        // Same fill replayed live after returning → still no alert.
        t.c.last.fills(wA, [rawFill(5, 2000, px: '1000')]);
        fa.flushMicrotasks();
        expect(t.m.alerts.inbox, isEmpty);
        t.m.dispose();
      });
    });

    test('T7.3 hidden > grace: paused; resume recovers sequentially, focused first, from pre-gap time', () {
      fakeAsync((fa) {
        final t = make(fa);
        t.api.all = [
          rawFill(1, 1000),
          rawFill(2, 1000),
          rawFill(10, 1500),
          rawFill(11, 1600),
        ];
        t.m.setFocused(wB);
        t.m.pause();
        fa.elapse(const Duration(seconds: 31));
        expect(t.m.socket.state, SocketState.paused);
        expect(t.c.last.closed, isTrue);
        t.m.resume();
        t.c.last.open();
        fa.flushMicrotasks();
        // Snapshots (30 newest) no longer reach back to t=1000.
        t.c.last.fills(wA, [rawFill(11, 1600)], snapshot: true);
        t.c.last.fills(wB, [rawFill(20, 1700)], snapshot: true);
        fa.flushMicrotasks();
        expect(t.api.log.length, 2);
        expect(
          t.api.log.every((l) => l.startsWith('byTime 1000..')),
          isTrue,
          reason: 'windowed from pre-gap newest, not snapshot newest',
        );
        // A's missed fill 10 was recovered.
        expect(
          t.m.viewModels[wA]!.book.fills.map((f) => f.tid),
          containsAll([1, 10, 11]),
        );
        t.m.dispose();
      });
    });

    test(
      'T7.4 recoveries run one at a time; the other wallet shows queued',
      () {
        fakeAsync((fa) {
          final t = make(fa);
          t.m.pause();
          fa.elapse(const Duration(seconds: 31));
          t.m.resume();
          t.c.last.open();
          fa.flushMicrotasks();
          t.api.gate = Completer<void>(); // hold the first recovery in flight
          t.c.last.fills(wA, [rawFill(30, 5000)], snapshot: true);
          t.c.last.fills(wB, [rawFill(31, 5000)], snapshot: true);
          fa.flushMicrotasks();
          final a = t.m.viewModels[wA]!, b = t.m.viewModels[wB]!;
          expect(a.recovering, isTrue);
          expect(b.recovering, isFalse);
          expect(b.recoveryQueued, isTrue);
          expect(t.api.calls, 1, reason: 'no burst of parallel requests');
          t.api.gate!.complete();
          t.api.gate = null;
          fa.flushMicrotasks();
          expect(a.recovering, isFalse);
          expect(b.recoveryQueued, isFalse);
          expect(t.api.calls, 2);
          t.m.dispose();
        });
      },
    );

    test('T7.6 focused wallet jumps the recovery queue', () {
      fakeAsync((fa) {
        const wC = '0x3333333333333333333333333333333333333333';
        const three = [...wallets, WalletConfig('C', wC)];
        final c = FakeConnector();
        final api = FakeApi([]);
        final m = WalletMonitor(
          profile: 'p',
          wallets: three,
          api: api,
          alerts: AlertsViewModel(profile: 'p', store: store, wallets: three),
          socket: HyperliquidSocket(users: [wA, wB, wC], connect: c.call),
          hideGrace: const Duration(seconds: 30),
        );
        m.start();
        c.last.open();
        fa.flushMicrotasks();
        for (final w in [wA, wB, wC]) {
          c.last.fills(w, [rawFill(w.hashCode, 1000)], snapshot: true);
        }
        fa.flushMicrotasks();
        m.setFocused(wC);
        m.pause();
        fa.elapse(const Duration(seconds: 31));
        m.resume();
        c.last.open();
        fa.flushMicrotasks();
        api.gate = Completer<void>();
        final order = <String>[];
        for (final w in [wA, wB, wC]) {
          m.viewModels[w]!.stream.listen((s) {
            if (s.recovering && !order.contains(w)) order.add(w);
          });
        }
        for (final w in [wA, wB, wC]) {
          c.last.fills(w, [rawFill(w.hashCode + 1, 9000)], snapshot: true);
        }
        fa.flushMicrotasks();
        api.gate!.complete();
        api.gate = null;
        fa.flushMicrotasks();
        // A was already in flight; C (focused) goes before B.
        expect(order, [wA, wC, wB]);
        m.dispose();
      });
    });

    test('T7.5 limiter charges real row cost (cheap small windows)', () {
      var now = DateTime(2026);
      final l = RateLimiter(perMinute: 100, now: () => now);
      for (var i = 0; i < 5; i++) {
        expect(l.reserve(baseRequestWeight), Duration.zero);
        l.charge(0); // tiny recovery window: no row cost
      }
      // Budget used up (5×20) → next request must wait, not hit a 429.
      expect(l.reserve(baseRequestWeight), greaterThan(Duration.zero));
      now = now.add(const Duration(minutes: 2));
      expect(l.reserve(baseRequestWeight), Duration.zero);
    });

    test(
      'T7.7 list full (6000 rows): scrolling stops paging, no repeat calls',
      () async {
        // 9000 trades, one per second. More than the list can hold.
        final api = FakeApi([
          for (var i = 1; i <= 9000; i++) rawFill(i, i * 1000),
        ]);
        final m = WalletMonitor(
          profile: 'p',
          wallets: wallets,
          api: api,
          alerts: AlertsViewModel(
            profile: 'p',
            store: store,
            wallets: wallets,
            clock: () => 0,
          ),
          socket: HyperliquidSocket(
            users: [wA, wB],
            connect: FakeConnector().call,
          ),
        );
        final wallet = m.viewModels[wA]!;
        await m.ensureHistory(wA);

        // Scroll down until the list is full.
        for (var i = 0; i < 50 && !wallet.reachedRetentionLimit; i++) {
          await m.loadOlder(wA);
        }
        expect(wallet.book.length, wallet.book.maxRetained);
        expect(wallet.reachedRetentionLimit, isTrue);

        // User keeps scrolling at the bottom: no more API calls.
        final callsAtLimit = api.calls;
        for (var i = 0; i < 5; i++) {
          await m.loadOlder(wA);
        }
        expect(api.calls, callsAtLimit);
        expect(wallet.book.length, wallet.book.maxRetained);
        m.dispose();
      },
    );
  });
}
