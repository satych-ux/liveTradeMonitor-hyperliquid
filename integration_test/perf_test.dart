import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/app/perf_counters.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/views/fill_row.dart';

/// Profiling scenario against the live Hyperliquid API (real network, real
/// live fills). Run with:
///   PERF_LABEL=after flutter drive --profile \
///     --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart
/// Records engine FrameTimings (UI build + raster per frame) for [action].
Future<Map<String, Object>> measure(Future<void> Function() action) async {
  PerfCounters.reset();
  final frames = <FrameTiming>[];
  void cb(List<FrameTiming> t) => frames.addAll(t);
  SchedulerBinding.instance.addTimingsCallback(cb);
  await action();
  await Future<void>.delayed(const Duration(milliseconds: 500)); // flush batch
  SchedulerBinding.instance.removeTimingsCallback(cb);
  double ms(Duration d) => d.inMicroseconds / 1000;
  Map<String, Object> stats(List<double> v) {
    v.sort();
    double p(double q) => v.isEmpty ? 0 : v[((v.length - 1) * q).round()];
    final avg = v.isEmpty ? 0.0 : v.reduce((a, b) => a + b) / v.length;
    double r(double x) => (x * 100).round() / 100;
    return {
      'avg': r(avg),
      'p50': r(p(.5)),
      'p90': r(p(.9)),
      'p99': r(p(.99)),
      'worst': r(v.isEmpty ? 0 : v.last),
      'over_1_8ms': v.where((x) => x > 1.8).length,
      'over_8_3ms': v.where((x) => x > 8.33).length,
      'over_16_7ms': v.where((x) => x > 16.67).length,
    };
  }

  return {
    'counters': PerfCounters.snapshot(),
    'frames': frames.length,
    'build_ms': stats([for (final f in frames) ms(f.buildDuration)]),
    'raster_ms': stats([for (final f in frames) ms(f.rasterDuration)]),
    'total_ms': stats([for (final f in frames) ms(f.totalSpan)]),
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(Duration d) => Future<void>.delayed(d);

  Future<void> waitFor(WidgetTester t, Finder f, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (f.evaluate().isNotEmpty) return;
    }
    throw StateError('timed out waiting for $f');
  }

  testWidgets('perf: scroll, live updates, filters, open/close churn', (
    t,
  ) async {
    final store = await LocalStorage.open();
    final session = SessionViewModel(
      store: store,
      api: HttpHyperliquidApi(),
      restore: true,
    );
    await t.pumpWidget(
      WalletMonitorApp(session: session, enablePlatformHooks: false),
    );
    await wait(const Duration(seconds: 1));
    if (find.text('Demo User A').evaluate().isNotEmpty) {
      await t.tap(find.text('Demo User A'));
    }
    await waitFor(t, find.text('Trader 1'));
    await wait(const Duration(seconds: 3)); // let snapshots arrive

    binding.reportData ??= <String, dynamic>{};
    final mem = <String, int>{'rss_start_kb': ProcessInfo.currentRss ~/ 1024};

    // Open the busiest wallet and wait for its 2000-row history.
    await t.tap(find.text('Trader 1'));
    await waitFor(t, find.byType(FillRow));
    await wait(const Duration(seconds: 3));
    mem['rss_wallet_open_kb'] = ProcessInfo.currentRss ~/ 1024;

    final list = find.byType(ListView).last;

    // 1) Scrolling a populated list while live fills keep arriving.
    binding.reportData!['scroll_live'] = await measure(() async {
      for (var i = 0; i < 6; i++) {
        await t.fling(list, const Offset(0, -900), 4000);
        await wait(const Duration(milliseconds: 900));
      }
      for (var i = 0; i < 6; i++) {
        await t.fling(list, const Offset(0, 900), 4000);
        await wait(const Duration(milliseconds: 900));
      }
    });

    // 2) Typing in the filter + toggling side while updates arrive.
    binding.reportData!['filter_live'] = await measure(() async {
      for (final q in ['B', 'BT', 'BTC', 'BT', 'B', '', 'E', 'ET', 'ETH', '']) {
        await t.enterText(find.byType(TextField), q);
        await wait(const Duration(milliseconds: 250));
      }
      for (final side in ['Buy', 'Sell', 'All', 'Buy', 'All']) {
        await t.tap(find.text(side));
        await wait(const Duration(milliseconds: 300));
      }
    });

    // 3) Idle on the live feed (updates only, no input).
    binding.reportData!['idle_live'] = await measure(() async {
      await wait(const Duration(seconds: 8));
    });

    // 3b) Idle on a screen with no changing data (inbox): should be ~0 frames.
    await t.tap(find.byIcon(Icons.notifications).first);
    await waitFor(t, find.text('Alerts'));
    await wait(const Duration(seconds: 1));
    binding.reportData!['idle_static'] = await measure(() async {
      await wait(const Duration(seconds: 5));
    });
    await t.tap(find.byType(BackButton));
    await wait(const Duration(seconds: 1));

    // 4) Open/close churn: resource usage must not grow.
    Future<void> back() async {
      await t.tap(find.byType(BackButton));
      await waitFor(t, find.text('Watchlist'));
    }

    await back();
    await wait(const Duration(seconds: 2));
    mem['rss_after_first_close_kb'] = ProcessInfo.currentRss ~/ 1024;
    for (var i = 0; i < 20; i++) {
      await t.tap(find.text('Trader ${(i % 5) + 1}'));
      await waitFor(t, find.byType(BackButton));
      await wait(const Duration(milliseconds: 400));
      await back();
      // First 5 cycles load each wallet's history once (retained by design);
      // cycles 6–20 must show no growth.
      if (i == 4) {
        await wait(const Duration(seconds: 2));
        mem['rss_after_5_cycles_kb'] = ProcessInfo.currentRss ~/ 1024;
      }
    }
    await wait(const Duration(seconds: 3));
    mem['rss_after_20_cycles_kb'] = ProcessInfo.currentRss ~/ 1024;
    mem['rss_max_kb'] = ProcessInfo.maxRss ~/ 1024;
    binding.reportData!['memory'] = mem;
  });
}
