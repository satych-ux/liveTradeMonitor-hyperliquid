import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/app/perf_counters.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy(); // web: /wallets/<addr> instead of /#/wallets/<addr>
  GoRouter.optionURLReflectsImperativeAPIs = true; // push() updates the URL
  final store = await LocalStorage.open();
  final session = SessionViewModel(
    store: store,
    api: HttpHyperliquidApi(),
    restore: true,
  );
  runApp(WalletMonitorApp(session: session));
  if (const bool.fromEnvironment('FRAME_LOG')) _startFrameLog();
}

/// Opt-in (`--dart-define=FRAME_LOG=true`): logs frames and UI/raster times
/// every 5 s, to check idle frame production outside any test harness.
void _startFrameLog() {
  var n = 0, ui = 0, raster = 0;
  SchedulerBinding.instance.addTimingsCallback((ts) {
    for (final t in ts) {
      n++;
      ui += t.buildDuration.inMicroseconds;
      raster += t.rasterDuration.inMicroseconds;
    }
  });
  Stream<void>.periodic(const Duration(seconds: 5)).listen((_) {
    debugPrint(
      'FRAMELOG frames=$n uiAvgMs=${n == 0 ? 0 : (ui / n / 1000).toStringAsFixed(2)} '
      'rasterAvgMs=${n == 0 ? 0 : (raster / n / 1000).toStringAsFixed(2)} '
      '${PerfCounters.snapshot()}',
    );
    PerfCounters.reset();
    n = ui = raster = 0;
  });
}
