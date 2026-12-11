/// A single executed trade (fill) from Hyperliquid's `userFills` schema.
class Fill {
  const Fill({
    required this.coin,
    required this.px,
    required this.sz,
    required this.isBuy,
    required this.time,
    required this.tid,
    required this.hash,
    required this.dir,
  });

  final String coin;
  final double px;
  final double sz;

  /// `side == "B"` → buy (bid side), `"A"` → sell (ask side). Execution side
  /// only; opening/closing is in [dir].
  final bool isBuy;

  /// Execution time, ms since epoch.
  final int time;

  /// Hyperliquid trade id — the fill's identity for dedupe.
  final int tid;
  final String hash;

  /// e.g. "Open Long", "Close Short" — informational.
  final String dir;

  double get notional => px * sz;

  /// Parses one API fill object. Returns null for anything malformed.
  static Fill? tryParse(Object? json) {
    if (json is! Map) return null;
    final coin = json['coin'];
    final side = json['side'];
    final px = _num(json['px']);
    final sz = _num(json['sz']);
    final time = _int(json['time']);
    final tid = _int(json['tid']);
    if (coin is! String || coin.isEmpty || coin.length > 40) return null;
    if (side != 'B' && side != 'A') return null;
    if (px == null || px <= 0 || sz == null || sz <= 0) return null;
    if (time == null || time <= 0 || tid == null) return null;
    final hash = json['hash'];
    final dir = json['dir'];
    return Fill(
      coin: coin,
      px: px,
      sz: sz,
      isBuy: side == 'B',
      time: time,
      tid: tid,
      hash: hash is String ? hash : '',
      dir: dir is String && dir.length < 40 ? dir : '',
    );
  }

  static double? _num(Object? v) {
    final d = v is num
        ? v.toDouble()
        : (v is String ? double.tryParse(v) : null);
    return (d != null && d.isFinite) ? d : null;
  }

  static int? _int(Object? v) {
    if (v is int) return v;
    if (v is double && v.isFinite && v == v.roundToDouble()) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}

/// True for USDC-quoted perps on the original perp venue.
/// Spot coins look like `@107` or `PURR/USDC`; builder-deployed (HIP-3) perp
/// dexes look like `xyz:TSLA`.
bool isScopedPerp(String coin) =>
    !coin.startsWith('@') && !coin.contains('/') && !coin.contains(':');

/// Parses a JSON list of fills, dropping malformed and out-of-scope entries.
List<Fill> parseFillList(Object? json) {
  if (json is! List) return const [];
  final out = <Fill>[];
  for (final e in json) {
    final f = Fill.tryParse(e);
    if (f != null && isScopedPerp(f.coin)) out.add(f);
  }
  return out;
}

/// Raw count of entries an API page returned (before scope filtering) — needed
/// to detect the 2000-row page cap.
int rawLength(Object? json) => json is List ? json.length : 0;
