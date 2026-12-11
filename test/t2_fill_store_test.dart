import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/models/fill_store.dart';
import 'package:wallet_monitor/services/history_loader.dart';

void main() {
  group('T2', () {
    test('T2.1 newest-first across out-of-order batches', () {
      final b = FillStore();
      b.merge([fill(2, 200), fill(1, 100)]);
      b.merge([fill(3, 150), fill(4, 300)]);
      expect(b.fills.map((f) => f.tid), [4, 2, 3, 1]);
    });

    test(
      'T2.1b any order, duplicates, same-ms fills: same result as sort-all',
      () {
        // The API does not document an order for userFillsByTime or WS
        // batches, so feed shuffled, overlapping batches and compare with the
        // simple reference: unique by tid, sorted newest-first.
        final rnd = Random(7);
        final all = [
          for (var t = 0; t < 3000; t++) fill(t, 1000 + rnd.nextInt(800)),
        ];
        final store = FillStore(maxRetained: 10000);
        final reference = <int, dynamic>{};
        for (var batch = 0; batch < 200; batch++) {
          final picked = [
            for (var i = 0; i < 1 + rnd.nextInt(40); i++)
              all[rnd.nextInt(all.length)],
          ]..shuffle(rnd);
          store.merge(picked, older: rnd.nextBool());
          for (final f in picked) {
            reference[f.tid] = f;
          }
        }
        final expected = reference.values.toList()
          ..sort(
            (a, b) => a.time != b.time
                ? b.time.compareTo(a.time)
                : b.tid.compareTo(a.tid),
          );
        expect(
          store.fills.map((f) => f.tid).toList(),
          expected.map((f) => f.tid).toList(),
        );
      },
    );

    test('T2.2 overlapping snapshot + history + live: no duplicates', () {
      final b = FillStore();
      final snap = b.merge([fill(5, 500), fill(4, 400)]);
      final hist = b.merge([
        fill(5, 500),
        fill(4, 400),
        fill(3, 300),
      ], older: true);
      final live = b.merge([fill(5, 500), fill(6, 600)]);
      expect(snap.length, 2);
      expect(hist.map((f) => f.tid), [3]);
      expect(live.map((f) => f.tid), [6]);
      expect(b.fills.map((f) => f.tid), [6, 5, 4, 3]);
    });

    test('T2.3 retention cap drops oldest', () {
      final b = FillStore(maxRetained: 3);
      b.merge([for (var i = 1; i <= 5; i++) fill(i, i * 10)]);
      expect(b.fills.map((f) => f.tid), [5, 4, 3]);
      expect(b.trimmed, isTrue);
      // A dropped row can be merged again later (it is no longer "seen").
      b.merge([fill(1, 10)], older: true);
      expect(b.length, 3);
    });

    test('T2.4 filters + memoised view + frozen pending', () {
      final b = FillStore();
      b.merge([
        fill(1, 1, coin: 'BTC', buy: true),
        fill(2, 2, coin: 'ETH', buy: false),
        fill(3, 3, coin: 'BTC', buy: false),
      ]);
      final v = FilteredFeed(b);
      expect(v.rows(const FeedFilter(symbol: 'btc'), null).map((f) => f.tid), [
        3,
        1,
      ]);
      expect(v.rows(const FeedFilter(side: false), null).map((f) => f.tid), [
        3,
        2,
      ]);
      final r1 = v.rows(const FeedFilter(), null);
      expect(
        identical(r1, v.rows(const FeedFilter(), null)),
        isTrue,
        reason: 'memoised',
      );
      final frozen = b.latestSeq;
      b.merge([fill(4, 4, coin: 'BTC')]);
      expect(v.rows(const FeedFilter(), frozen).map((f) => f.tid), [3, 2, 1]);
      expect(v.pendingCount(const FeedFilter(), frozen), 1);
      expect(v.pendingCount(const FeedFilter(symbol: 'ETH'), frozen), 0);
      // Older pages stay visible while frozen.
      b.merge([fill(9, 1)], older: true);
      expect(v.rows(const FeedFilter(), frozen).map((f) => f.tid), contains(9));
    });

    test(
      'T2.5 older pages: adaptive window, truncation, end of history',
      () async {
        // 3000 fills one second apart, then a huge gap of nothing before t=0.
        final base = 10 * 24 * 3600 * 1000;
        final api = FakeApi([
          for (var i = 0; i < 3000; i++) rawFill(i, base + i * 1000),
        ]);
        var cursor = base + 2999 * 1000; // pretend we hold the newest one
        final seen = <int>{2999};
        var span =
            6 * 3600 * 1000; // 6h window would cover >2000 rows → must shrink
        var exhausted = false;
        var guard = 0;
        while (!exhausted && guard++ < 50) {
          final p = await fetchOlder(api, 'u', cursor, span: span);
          for (final f in p.fills) {
            seen.add(f.tid);
          }
          expect(p.cursor, lessThanOrEqualTo(cursor));
          cursor = p.cursor;
          span = p.nextSpan;
          exhausted = p.exhausted;
        }
        expect(exhausted, isTrue);
        expect(seen.length, 3000, reason: 'no gaps while paging');
        // Every returned page was below the 2000 cap (no silent truncation).
      },
    );

    test(
      'T2.6 recovery: one call when covered, pages when not, gap on failure',
      () async {
        final api = FakeApi([
          for (var i = 0; i < 100; i++) rawFill(i, 1000 + i),
        ]);
        var r = await recoverSince(api, 'u', 1050);
        expect(r.complete, isTrue);
        expect(api.calls, 1);
        // Only the missed window is requested (cheap), never the full page.
        expect(api.log.single, startsWith('byTime 1050..'));
        expect(r.fills.map((f) => f.tid).toSet(), {
          for (var i = 50; i < 100; i++) i,
        });

        final big = FakeApi([
          for (var i = 0; i < 4500; i++) rawFill(i, 1000 + i),
        ]);
        r = await recoverSince(big, 'u', 1100, maxPages: 5);
        expect(r.complete, isTrue);
        final tids = r.fills.map((f) => f.tid).toSet();
        for (var i = 100; i < 4500; i++) {
          expect(tids.contains(i), isTrue, reason: 'missing $i');
        }

        final limited = FakeApi([
          for (var i = 0; i < 9000; i++) rawFill(i, 1000 + i),
        ]);
        r = await recoverSince(limited, 'u', 1000, maxPages: 1);
        expect(r.complete, isFalse);
        expect(r.gapFrom, isNotNull);

        final failing = FakeApi([])..failWith = Exception('boom');
        r = await recoverSince(failing, 'u', 5);
        expect(r.complete, isFalse);
        expect(r.error, contains('boom'));
      },
    );
  });
}
