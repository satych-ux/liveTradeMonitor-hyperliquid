///
/// Replace any of these addresses with other real Hyperliquid addresses; the
/// whole app (feed, alerts, links, storage scoping) keys off this list.
/// At most [maxWallets] entries are monitored.
library;

class WalletConfig {
  const WalletConfig(this.label, this.address);
  final String label;
  final String address;
}

const int maxWallets = 5;

const List<WalletConfig> _rawWallets = [
  WalletConfig('Trader 1', '0xf5d81a135f756ca16544e53c20fc20643ec3ad53'),
  WalletConfig('Trader 2', '0xc926ddba8b7617dbc65712f20cf8e1b58b8598d3'),
  WalletConfig('Trader 3', '0xecb63caa47c7c4e77f60f1ce858cf28dc2b82b00'),
  WalletConfig('Trader 4', '0x7b7f72a28fe109fa703eeed7984f2a8a68fedee2'),
  WalletConfig('Trader 5', '0xfc667adba8d4837586078f4fdcdc29804337ca06'),
];

final RegExp _addressRe = RegExp(r'^0x[0-9a-f]{40}$');

/// Lower-cases and validates an address string. Returns null if invalid.
String? normalizeAddress(String? input) {
  if (input == null) return null;
  final a = input.trim().toLowerCase();
  return _addressRe.hasMatch(a) ? a : null;
}

/// Validated, de-duplicated, lower-cased wallets (max [maxWallets]).
List<WalletConfig> buildWalletList(List<WalletConfig> raw) {
  final seen = <String>{};
  final out = <WalletConfig>[];
  for (final w in raw) {
    final a = normalizeAddress(w.address);
    if (a == null || !seen.add(a)) continue;
    out.add(WalletConfig(w.label, a));
    if (out.length == maxWallets) break;
  }
  return List.unmodifiable(out);
}

final List<WalletConfig> configuredWallets = buildWalletList(_rawWallets);

WalletConfig? walletByAddress(String? address, [List<WalletConfig>? list]) {
  final a = normalizeAddress(address);
  if (a == null) return null;
  for (final w in list ?? configuredWallets) {
    if (w.address == a) return w;
  }
  return null;
}

String shortAddress(String a) =>
    a.length <= 12 ? a : '${a.substring(0, 6)}…${a.substring(a.length - 4)}';
