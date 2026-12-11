import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

/// Writes each run's frame/memory report to build/perf/<label>.json.
Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        if (data == null) return;
        final label = Platform.environment['PERF_LABEL'] ?? 'run';
        final f = File('build/perf/$label.json');
        await f.create(recursive: true);
        await f.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
      },
    );
