import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';

/// Returns the parsed threshold or null if not a finite number > 0.
double? parseThreshold(String input) {
  final cleaned = input.trim().replaceAll(',', '').replaceAll(r'$', '');
  if (cleaned.isEmpty || cleaned.length > 20) return null;
  final v = double.tryParse(cleaned);
  if (v == null || !v.isFinite || v <= 0) return null;
  return v;
}

class AlertRule {
  const AlertRule({
    required this.threshold,
    required this.enabled,
    required this.activatedAt,
  });
  final double threshold;
  final bool enabled;

  /// Wall-clock ms when the rule was (re)enabled or its threshold changed.
  /// Fills executed before this never alert.
  final int activatedAt;

  Map<String, Object> toJson() => {
    'threshold': threshold,
    'enabled': enabled,
    'activatedAt': activatedAt,
  };

  static AlertRule? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = j['threshold'], e = j['enabled'], a = j['activatedAt'];
    if (t is! num || !t.isFinite || t <= 0 || e is! bool || a is! int) {
      return null;
    }
    return AlertRule(threshold: t.toDouble(), enabled: e, activatedAt: a);
  }
}

/// Alert-processing checkpoint for one (profile, wallet).
///
/// Tracks a time watermark (newest fill time seen from any source) plus the
/// `tid`s of fills near the watermark. A fill is "already processed" when its
/// tid is in the set, or it is older than the watermark minus [window] —
/// so a redelivered fill (WS reconnect replay, relaunch) never alerts twice,
/// while fills sharing the boundary millisecond are told apart by tid.
class AlertCheckpoint {
  AlertCheckpoint({this.watermark = 0, Map<int, int>? tids})
    : tids = tids ?? {};
  static const int window = 60 * 1000;
  static const int maxTids = 500;

  int watermark;
  final Map<int, int> tids; // tid -> fill time

  bool isProcessed(Fill f) =>
      tids.containsKey(f.tid) || f.time < watermark - window;

  void record(Fill f) {
    if (f.time > watermark) watermark = f.time;
    if (f.time >= watermark - window) tids[f.tid] = f.time;
  }

  void prune() {
    tids.removeWhere((_, t) => t < watermark - window);
    if (tids.length > maxTids) {
      final sorted = tids.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final e in sorted.take(tids.length - maxTids)) {
        tids.remove(e.key);
      }
    }
  }

  Map<String, Object> toJson() => {
    'w': watermark,
    't': [
      for (final e in tids.entries) [e.key, e.value],
    ],
  };

  static AlertCheckpoint fromJson(Object? j) {
    if (j is! Map || j['w'] is! int) return AlertCheckpoint();
    final out = AlertCheckpoint(watermark: j['w'] as int);
    final t = j['t'];
    if (t is List) {
      for (final e in t) {
        if (e is List && e.length == 2 && e[0] is int && e[1] is int) {
          out.tids[e[0] as int] = e[1] as int;
        }
      }
    }
    return out;
  }
}

class AlertItem {
  AlertItem({
    required this.id,
    required this.wallet,
    required this.label,
    required this.coin,
    required this.isBuy,
    required this.px,
    required this.sz,
    required this.threshold,
    required this.fillTime,
    required this.read,
  });

  final String id; // "<wallet>:<tid>"
  final String wallet;
  final String label;
  final String coin;
  final bool isBuy;
  final double px;
  final double sz;
  final double threshold;
  final int fillTime;
  final bool read;

  double get notional => px * sz;

  AlertItem markedRead() => AlertItem(
    id: id,
    wallet: wallet,
    label: label,
    coin: coin,
    isBuy: isBuy,
    px: px,
    sz: sz,
    threshold: threshold,
    fillTime: fillTime,
    read: true,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'wallet': wallet,
    'label': label,
    'coin': coin,
    'isBuy': isBuy,
    'px': px,
    'sz': sz,
    'threshold': threshold,
    'fillTime': fillTime,
    'read': read,
  };

  static AlertItem? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final wallet = normalizeAddress(j['wallet'] as String?);
      if (wallet == null) return null;
      return AlertItem(
        id: j['id'] as String,
        wallet: wallet,
        label: j['label'] as String,
        coin: j['coin'] as String,
        isBuy: j['isBuy'] as bool,
        px: (j['px'] as num).toDouble(),
        sz: (j['sz'] as num).toDouble(),
        threshold: (j['threshold'] as num).toDouble(),
        fillTime: j['fillTime'] as int,
        read: j['read'] as bool,
      );
    } catch (_) {
      return null;
    }
  }
}
