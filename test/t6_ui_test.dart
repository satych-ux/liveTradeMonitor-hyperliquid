import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/views/fill_row.dart';

final a1 = configuredWallets[0].address;
final a2 = configuredWallets[1].address;

class Harness {
  late SessionViewModel session;
  final conns = FakeConnector();
  late FakeApi api;

  Future<void> boot(
    WidgetTester t, {
    List<Map<String, Object?>> history = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStorage.open();
    api = FakeApi(history);
    session = SessionViewModel(
      store: store,
      api: api,
      createSocket: (u) => HyperliquidSocket(users: u, connect: conns.call),
    );
    await t.pumpWidget(
      WalletMonitorApp(session: session, enablePlatformHooks: false),
    );
    await t.pumpAndSettle();
  }

  Future<void> signIn(WidgetTester t) async {
    await t.tap(find.text('Demo User A'));
    await t.pumpAndSettle();
    conns.last.open();
    await t.pump();
  }

  Future<void> shutdown(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    // Don't await inside the fake-async zone: close() completes via
    // microtasks that only run when the tester pumps.
    unawaited(session.close());
    await t.pump();
  }
}

void main() {
  group('T6', () {
    testWidgets('T6.1 sign-in lists two profiles → watchlist', (t) async {
      final h = Harness();
      await h.boot(t);
      expect(find.text('Demo User A'), findsOneWidget);
      expect(find.text('Demo User B'), findsOneWidget);
      await h.signIn(t);
      expect(find.text('Watchlist'), findsOneWidget);
      await h.shutdown(t);
    });

    testWidgets(
      'T6.2 watchlist row: label, short address, last trade, status, empty state',
      (t) async {
        final h = Harness();
        await h.boot(t);
        await h.signIn(t);
        h.conns.last.ack(a1);
        h.conns.last.fills(a1, [
          rawFill(
            1,
            DateTime.now().millisecondsSinceEpoch,
            coin: 'ETH',
            px: '2000',
            sz: '3',
          ),
        ], snapshot: true);
        h.conns.last.fills(a2, [], snapshot: true);
        await t.pump();
        expect(find.text('Trader 1'), findsOneWidget);
        expect(find.textContaining(shortAddress(a1)), findsOneWidget);
        expect(find.textContaining(r'ETH Buy $6,000.00'), findsOneWidget);
        expect(find.text('Live'), findsWidgets);
        await t.pump();
        await t.pump();
        expect(
          find.textContaining('No USDC perp fills in recent history'),
          findsOneWidget,
          reason: 'empty snapshot → REST check (FakeApi empty) → empty state',
        );
        await h.shutdown(t);
      },
    );

    testWidgets('T6.3 wallet screen: address, row fields, filters', (t) async {
      final h = Harness();
      final now = DateTime.now().millisecondsSinceEpoch;
      await h.boot(
        t,
        history: [
          rawFill(
            1,
            now - 3000,
            coin: 'BTC',
            px: '100000',
            sz: '0.5',
            side: 'B',
          ),
          rawFill(2, now - 2000, coin: 'ETH', px: '2000', sz: '2', side: 'A'),
        ],
      );
      await h.signIn(t);
      await t.tap(find.text('Trader 1'));
      await t.pumpAndSettle();
      final sem = t.ensureSemantics();
      expect(find.text(a1), findsOneWidget);
      expect(find.byType(FillRow), findsNWidgets(2));
      // Rows are painted; their content is exposed through semantics.
      expect(
        find.bySemanticsLabel(
          RegExp(r'^BTC buy, 0\.5 @ 100000, \$50,000\.00, '),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'^ETH sell, 2 @ 2000, \$4,000\.00, ')),
        findsOneWidget,
      );
      await t.enterText(find.byType(TextField), 'bt');
      await t.pump();
      expect(find.byType(FillRow), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await t.tap(find.text('Sell')); // same frame as the text edit
      await t.pump();
      expect(find.byType(FillRow), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^ETH sell')), findsOneWidget);
      sem.dispose();
      await h.shutdown(t);
    });

    testWidgets(
      'T6.4 new trades while scrolled → indicator; tap returns to top; filters kept',
      (t) async {
        final h = Harness();
        final now = DateTime.now().millisecondsSinceEpoch;
        await h.boot(
          t,
          history: [
            for (var i = 0; i < 60; i++)
              rawFill(
                i,
                now - 100000 + i,
                coin: 'BTC',
                side: i.isEven ? 'B' : 'A',
              ),
          ],
        );
        await h.signIn(t);
        await t.tap(find.text('Trader 1'));
        await t.pumpAndSettle();
        await t.tap(find.text('Buy'));
        await t.pump();
        await t.drag(find.byType(FillRow).first, const Offset(0, -600));
        await t.pumpAndSettle();
        final listState = t.state<ScrollableState>(
          find.ancestor(
            of: find.byType(FillRow).first,
            matching: find.byType(Scrollable),
          ),
        );
        final offset = listState.position.pixels;
        expect(offset, greaterThan(100));
        h.conns.last.fills(a1, [
          rawFill(1000, now, side: 'B'),
          rawFill(1001, now + 1, side: 'A'),
        ]);
        await t.pump(); // deliver stream event
        await t.pump(); // rebuild
        expect(
          find.text('1 new trade'),
          findsOneWidget,
          reason: 'only the buy matches filter',
        );
        expect(
          listState.position.pixels,
          offset,
          reason: 'scroll position preserved',
        );
        await t.tap(find.text('1 new trade'));
        await t.pumpAndSettle();
        expect(listState.position.pixels, 0);
        expect(find.text('1 new trade'), findsNothing);
        // Filter still Buy: every visible row is a buy.
        expect(
          t
              .widgetList<FillRow>(find.byType(FillRow))
              .every((r) => r.fill.isBuy),
          isTrue,
        );
        await h.shutdown(t);
      },
    );

    testWidgets(
      'T6.5 selective rebuilds: frozen list and header changes do not rebuild rows',
      (t) async {
        final h = Harness();
        final now = DateTime.now().millisecondsSinceEpoch;
        await h.boot(
          t,
          history: [
            for (var i = 0; i < 60; i++)
              rawFill(i, now - 100000 + i, coin: 'BTC'),
          ],
        );
        await h.signIn(t);
        await t.tap(find.text('Trader 1'));
        await t.pumpAndSettle();
        await t.drag(find.byType(FillRow).first, const Offset(0, -600));
        await t.pumpAndSettle();

        FillRow.debugBuilds = 0;
        // Live fills while frozen → only the pill updates.
        h.conns.last.fills(a1, [rawFill(1000, now), rawFill(1001, now + 1)]);
        await t.pump();
        await t.pump();
        expect(find.text('2 new trades'), findsOneWidget);
        expect(FillRow.debugBuilds, 0, reason: 'rows untouched while frozen');

        // Status-only change (subscription ack / reconnect label) → no rows.
        h.conns.last.ack(a1);
        await t.pump();
        await t.pump();
        expect(
          FillRow.debugBuilds,
          0,
          reason: 'status change does not rebuild list',
        );

        // Alert rule change → no rows.
        h.session.monitor!.alerts.setRule(a1, threshold: 5, enabled: true);
        await t.pump();
        expect(
          FillRow.debugBuilds,
          0,
          reason: 'alert tile is selected separately',
        );

        // Unfreeze → rows rebuild once with the new trades on top.
        await t.tap(find.text('2 new trades'));
        await t.pumpAndSettle();
        expect(FillRow.debugBuilds, greaterThan(0));
        await h.shutdown(t);
      },
    );

    testWidgets(
      'T6.6 live fill at top builds only the new row (cached row widgets)',
      (t) async {
        final h = Harness();
        final now = DateTime.now().millisecondsSinceEpoch;
        await h.boot(
          t,
          history: [
            for (var i = 0; i < 60; i++)
              rawFill(i, now - 100000 + i, coin: 'BTC'),
          ],
        );
        await h.signIn(t);
        await t.tap(find.text('Trader 1'));
        await t.pumpAndSettle();
        final visible = find.byType(FillRow).evaluate().length;
        expect(visible, greaterThan(5));
        FillRow.debugBuilds = 0;
        h.conns.last.fills(a1, [rawFill(2000, now)]);
        await t.pump();
        await t.pump();
        expect(
          FillRow.debugBuilds,
          1,
          reason: 'existing $visible rows reused, only the new one built',
        );
        await h.shutdown(t);
      },
    );
  });
}
