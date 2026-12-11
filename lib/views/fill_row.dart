import 'package:flutter/material.dart';

import 'package:wallet_monitor/app/perf_counters.dart';
import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/views/format.dart';

/// One trade row, painted directly: four columns of text drawn from cached
/// paragraph layouts instead of ~15 widgets + 5 RenderParagraph layouts.
/// The widget instance itself is cached per fill ([FillRow.of]) so a list
/// rebuild returns the identical widget and Flutter skips existing rows.
class FillRow extends StatelessWidget {
  const FillRow({super.key, required this.fill});
  final Fill fill;

  static final Expando<FillRow> _cache = Expando('fillRow');

  /// Cached, keyed instance for [f] (identity-stable across list rebuilds).
  static FillRow of(Fill f) =>
      _cache[f] ??= FillRow(key: ValueKey<int>(f.tid), fill: f);

  /// Debug-only build counter used by rebuild tests (no cost in release).
  static int debugBuilds = 0;

  @override
  Widget build(BuildContext context) {
    assert(() {
      debugBuilds++;
      return true;
    }());
    PerfCounters.rowBuilds++;
    final styles = RowStyles.of(context);
    final t = _textFor(fill);
    // API strings are drawn as plain text (no markup interpretation).
    return Semantics(
      container: true,
      label:
          '${fill.coin} ${fill.isBuy ? 'buy' : 'sell'}, ${t.qtyPx}, '
          '${t.notional}, ${t.time}',
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.infinite,
          painter: _FillRowPainter(fill, styles),
        ),
      ),
    );
  }
}

/// Text styles for rows, resolved once per theme (identity-stable so the
/// paragraph cache can reuse layouts).
class RowStyles {
  RowStyles._(TextTheme t)
    : coin = t.titleSmall!,
      buy = t.labelSmall!.copyWith(
        color: const Color(0xFF388E3C),
        fontWeight: FontWeight.bold,
      ),
      sell = t.labelSmall!.copyWith(
        color: const Color(0xFFD32F2F),
        fontWeight: FontWeight.bold,
      ),
      qty = t.bodySmall!,
      time = t.labelSmall!,
      notional = t.titleSmall!;
  final TextStyle coin, buy, sell, qty, time, notional;

  static final Expando<RowStyles> _byTheme = Expando();
  static RowStyles of(BuildContext context) {
    final theme = Theme.of(context);
    return _byTheme[theme] ??= RowStyles._(theme.textTheme);
  }
}

/// Pre-formatted strings per fill (formatting runs once per trade).
class _RowText {
  _RowText(Fill f)
    : qtyPx = '${formatNumber(f.sz)} @ ${formatNumber(f.px)}',
      time = formatTime(f.time),
      notional = formatUsd(f.notional);
  final String qtyPx;
  final String time;
  final String notional;
}

final Expando<_RowText> _rowText = Expando('rowText');
_RowText _textFor(Fill f) => _rowText[f] ??= _RowText(f);

/// Laid-out paragraphs for one row at one width.
class _RowLayout {
  _RowLayout(this.width, this.styles, this.painters);
  final double width;
  final RowStyles styles;
  final List<TextPainter> painters; // coin, side, qty, time, notional
  void dispose() {
    for (final p in painters) {
      p.dispose();
    }
  }
}

/// Bounded LRU of row layouts (only rows near the viewport need one). Keeps
/// memory flat regardless of how many trades the book holds.
class _LayoutCache {
  static const int capacity = 160;
  static final _map = <int, _RowLayout>{}; // insertion order = LRU order

  static _RowLayout get(Fill f, double width, RowStyles st) {
    final hit = _map.remove(f.tid);
    if (hit != null && hit.width == width && identical(hit.styles, st)) {
      _map[f.tid] = hit; // mark most recent
      return hit;
    }
    hit?.dispose();
    final l = _build(f, width, st);
    _map[f.tid] = l;
    if (_map.length > capacity) {
      final oldest = _map.keys.first;
      _map.remove(oldest)!.dispose();
    }
    return l;
  }

  static _RowLayout _build(Fill f, double width, RowStyles st) {
    final t = _textFor(f);
    final inner = width - 32;
    final c1 = inner * 0.3, c2 = inner * 0.4, c3 = inner * 0.3;
    TextPainter tp(
      String s,
      TextStyle style,
      double w, {
      TextAlign align = TextAlign.left,
    }) => TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      textAlign: align,
      maxLines: 1,
      ellipsis: '…',
    )..layout(minWidth: align == TextAlign.right ? w : 0, maxWidth: w);
    return _RowLayout(width, st, [
      tp(f.coin, st.coin, c1),
      tp(f.isBuy ? 'BUY' : 'SELL', f.isBuy ? st.buy : st.sell, c1),
      tp(t.qtyPx, st.qty, c2),
      tp(t.time, st.time, c2),
      tp(t.notional, st.notional, c3, align: TextAlign.right),
    ]);
  }
}

class _FillRowPainter extends CustomPainter {
  _FillRowPainter(this.fill, this.styles);
  final Fill fill;
  final RowStyles styles;

  @override
  void paint(Canvas canvas, Size size) {
    final l = _LayoutCache.get(fill, size.width, styles);
    final p = l.painters;
    final inner = size.width - 32;
    final x1 = 16.0, x2 = 16 + inner * 0.3, x3 = 16 + inner * 0.7;
    final h = size.height;
    double stackTop(TextPainter a, TextPainter b) =>
        (h - a.height - b.height) / 2;
    final y1 = stackTop(p[0], p[1]);
    p[0].paint(canvas, Offset(x1, y1));
    p[1].paint(canvas, Offset(x1, y1 + p[0].height));
    final y2 = stackTop(p[2], p[3]);
    p[2].paint(canvas, Offset(x2, y2));
    p[3].paint(canvas, Offset(x2, y2 + p[2].height));
    p[4].paint(canvas, Offset(x3, (h - p[4].height) / 2));
  }

  @override
  bool shouldRepaint(_FillRowPainter old) =>
      !identical(old.fill, fill) || !identical(old.styles, styles);
}
