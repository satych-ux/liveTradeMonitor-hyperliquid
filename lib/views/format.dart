import 'package:intl/intl.dart';

final _usd = NumberFormat.currency(symbol: r'$', decimalDigits: 2);
final _usdCompact = NumberFormat.compactCurrency(
  symbol: r'$',
  decimalDigits: 1,
);
final _time = DateFormat('HH:mm:ss');
final _dateTime = DateFormat('MMM d, HH:mm:ss');

String formatUsd(double v) =>
    v.abs() >= 1e6 ? _usdCompact.format(v) : _usd.format(v);

/// Prices/sizes come from the API as decimals; show up to 6 significant
/// fractional digits without trailing zeros.
String formatNumber(double v) {
  final s = v.abs() >= 1000 ? v.toStringAsFixed(2) : v.toStringAsPrecision(6);
  final d = double.parse(s);
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  return s.contains('e') ? d.toString() : s.replaceFirst(RegExp(r'0+$'), '');
}

String formatTime(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final today = t.year == now.year && t.month == now.month && t.day == now.day;
  return today ? _time.format(t) : _dateTime.format(t);
}
