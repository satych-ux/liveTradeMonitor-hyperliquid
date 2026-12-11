import 'package:wallet_monitor/models/fill.dart';

/// Newest-first fill store for one wallet. Every source (REST history,
/// WS snapshot, WS live, recovery backfill, older pages) merges here; `tid`
/// is the identity, so overlap between sources never produces duplicates.
class FillStore {
  FillStore({this.maxRetained = 6000});

  final int maxRetained;
  final List<Fill> _fills = [];
  final Map<int, int> _seq = {}; // tid -> arrival sequence (0 = older page)
  int _seqCounter = 0;
  int _version = 0;

  /// True when retention dropped rows (they can be re-fetched as older pages).
  bool trimmed = false;

  List<Fill> get fills => _fills;
  int get length => _fills.length;
  int get version => _version;
  int get latestSeq => _seqCounter;
  Fill? get newest => _fills.isEmpty ? null : _fills.first;
  Fill? get oldest => _fills.isEmpty ? null : _fills.last;
  int seqOf(Fill f) => _seq[f.tid] ?? 0;

  static int _cmp(Fill a, Fill b) {
    final t = b.time.compareTo(a.time);
    return t != 0 ? t : b.tid.compareTo(a.tid);
  }

  /// Merges [incoming]; returns only the fills that were not already present.
  /// [older] marks rows appended from history paging: they get seq 0 so a
  /// frozen (scrolled) view keeps showing them.
  List<Fill> merge(Iterable<Fill> incoming, {bool older = false}) {
    final added = <Fill>[];
    for (final f in incoming) {
      if (_seq.containsKey(f.tid)) continue;
      _seq[f.tid] = older ? 0 : ++_seqCounter;
      added.add(f);
    }
    if (added.isEmpty) return added;
    added.sort(_cmp);
    // Linear merge of two sorted lists.
    final merged = List<Fill>.filled(_fills.length + added.length, added.first);
    var i = 0, j = 0, k = 0;
    while (i < _fills.length && j < added.length) {
      merged[k++] = _cmp(_fills[i], added[j]) <= 0 ? _fills[i++] : added[j++];
    }
    while (i < _fills.length) {
      merged[k++] = _fills[i++];
    }
    while (j < added.length) {
      merged[k++] = added[j++];
    }
    _fills
      ..clear()
      ..addAll(merged);
    if (_fills.length > maxRetained) {
      for (final f in _fills.sublist(maxRetained)) {
        _seq.remove(f.tid);
      }
      _fills.removeRange(maxRetained, _fills.length);
      trimmed = true;
    }
    _version++;
    return added;
  }

  void clear() {
    _fills.clear();
    _seq.clear();
    _version++;
  }
}

/// Symbol + side filter.
class FeedFilter {
  const FeedFilter({this.symbol = '', this.side});
  final String symbol;

  /// null = both, true = buys, false = sells.
  final bool? side;

  bool get isEmpty => symbol.isEmpty && side == null;

  bool matches(Fill f) {
    if (side != null && f.isBuy != side) return false;
    if (symbol.isEmpty) return true;
    return f.coin.toUpperCase().startsWith(symbol.toUpperCase());
  }

  FeedFilter copyWith({String? symbol, Object? side = _keep}) => FeedFilter(
    symbol: symbol ?? this.symbol,
    side: identical(side, _keep) ? this.side : side as bool?,
  );

  @override
  bool operator ==(Object other) =>
      other is FeedFilter && other.symbol == symbol && other.side == side;
  @override
  int get hashCode => Object.hash(symbol, side);
}

const Object _keep = Object();

/// Memoised filtered projection of a [FillStore].
///
/// When [frozenSeq] is set (user scrolled into older rows) rows that arrived
/// after the freeze are held back and counted in [pendingCount], so the list
/// above the viewport does not shift.
class FilteredFeed {
  FilteredFeed(this.book);
  final FillStore book;

  int _builtVersion = -1;
  FeedFilter? _builtFilter;
  int? _builtFrozen;
  List<Fill> _rows = const [];
  int _pending = 0;

  List<Fill> rows(FeedFilter filter, int? frozenSeq) {
    _rebuild(filter, frozenSeq);
    return _rows;
  }

  int pendingCount(FeedFilter filter, int? frozenSeq) {
    _rebuild(filter, frozenSeq);
    return _pending;
  }

  static bool _sameRows(List<Fill> a, List<Fill> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  void _rebuild(FeedFilter filter, int? frozenSeq) {
    if (_builtVersion == book.version &&
        _builtFilter == filter &&
        _builtFrozen == frozenSeq) {
      return;
    }
    final out = <Fill>[];
    var pending = 0;
    for (final f in book.fills) {
      if (!filter.matches(f)) continue;
      if (frozenSeq != null && book.seqOf(f) > frozenSeq) {
        pending++;
        continue;
      }
      out.add(f);
    }
    // Keep the same list instance when the visible rows did not change (e.g.
    // new fills held back while frozen): selectors compare by identity, so
    // the list widget is not rebuilt at all.
    if (!_sameRows(_rows, out)) _rows = out;
    _pending = pending;
    _builtVersion = book.version;
    _builtFilter = filter;
    _builtFrozen = frozenSeq;
  }
}
