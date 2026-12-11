import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';

const int _minSpan = 1000; // 1 s
const int _maxSpan = 120 * 24 * 3600 * 1000; // 120 days of empty → end

class OlderPage {
  OlderPage(this.fills, this.cursor, this.exhausted, this.nextSpan);
  final List<Fill> fills;

  /// History is fully covered from [cursor] (ms) up to the previous cursor.
  final int cursor;

  /// No more history is available from the API.
  final bool exhausted;
  final int nextSpan;
}

/// Pages backwards with `userFillsByTime`, which returns the *oldest* 2000
/// rows of a window. A truncated (2000-row) page would leave a gap, so the
/// window is shrunk until it fits; empty windows are widened.
Future<OlderPage> fetchOlder(
  HyperliquidApi api,
  String user,
  int cursor, {
  int span = 6 * 3600 * 1000,
}) async {
  var s = span.clamp(_minSpan, _maxSpan);
  for (var attempt = 0; attempt < 8; attempt++) {
    final start = (cursor - s).clamp(0, cursor);
    final page = await api.userFillsByTime(user, start, cursor);
    if (page.truncated && s > _minSpan) {
      s = (s ~/ 4).clamp(_minSpan, _maxSpan);
      continue;
    }
    final older = page.fills.where((f) => f.time <= cursor).toList();
    final progressed = (page.minRawTime ?? cursor) < cursor;
    if (!progressed) {
      if (start == 0 || s >= _maxSpan) {
        return OlderPage(const [], start, true, s);
      }
      s = (s * 4).clamp(_minSpan, _maxSpan);
      continue;
    }
    // Next page should aim for a similar row count.
    final next = page.rawCount < maxFillsPerRequest ~/ 4 ? s * 2 : s;
    // (A still-truncated page at the 1 s minimum span is accepted as-is;
    // >2000 fills inside one second is not realistic for one wallet.)
    return OlderPage(older, start, start == 0, next);
  }
  // Kept widening without finding rows — treat as end of available history.
  return OlderPage(const [], (cursor - s).clamp(0, cursor), true, s);
}

class RecoveryResult {
  RecoveryResult(this.fills, {this.gapFrom, this.gapTo, this.error});
  final List<Fill> fills;

  /// Set when activity between gapFrom..gapTo could not be recovered.
  final int? gapFrom;
  final int? gapTo;
  final String? error;
  bool get complete => gapFrom == null;
}

/// Recovers activity after [sinceTime] (newest fill we already have).
///
/// Asks only for the missed window with `userFillsByTime(since, now)`: its
/// weight grows with rows returned, so a short tab switch costs ~20 weight
/// instead of the 120 a full `userFills` page costs. Pages forward (oldest
/// first) up to [maxPages]; anything beyond is reported as a gap.
/// With no [sinceTime] (nothing held yet) it loads the latest page instead.
Future<RecoveryResult> recoverSince(
  HyperliquidApi api,
  String user,
  int? sinceTime, {
  int maxPages = 3,
  int Function()? now,
}) async {
  if (sinceTime == null) {
    try {
      return RecoveryResult((await api.userFills(user)).fills);
    } on Object catch (e) {
      return RecoveryResult(const [], gapFrom: 0, error: e.toString());
    }
  }
  // Generous end bound: tolerates device clock behind server time.
  final end =
      (now ?? () => DateTime.now().millisecondsSinceEpoch)() + 3600 * 1000;
  final out = <Fill>[];
  var start = sinceTime;
  for (var p = 0; p < maxPages; p++) {
    try {
      final page = await api.userFillsByTime(user, start, end);
      out.addAll(page.fills);
      if (!page.truncated) return RecoveryResult(out);
      final hi = page.maxRawTime ?? start;
      if (hi <= start) break; // >2000 rows in one ms — cannot page further
      start = hi; // inclusive; duplicates are removed by tid on merge
    } on Object catch (e) {
      return RecoveryResult(
        out,
        gapFrom: start,
        gapTo: null,
        error: e.toString(),
      );
    }
  }
  return RecoveryResult(
    out,
    gapFrom: start,
    gapTo: null,
    error: 'Too many missed trades to backfill',
  );
}
