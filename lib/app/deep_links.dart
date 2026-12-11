import 'package:wallet_monitor/models/wallet.dart';

const String linkScheme = 'walletdemo';

/// Route shown for links/paths that are not a valid wallet destination.
const String unknownLinkPath = '/unknown-link';

/// Maps an external link to an internal route path, or [unknownLinkPath].
/// Only `walletdemo://wallets/<address>` is accepted — links can never pick a
/// profile, carry other parameters, or point outside the app.
String externalLinkToPath(Uri uri) {
  if (uri.scheme.toLowerCase() != linkScheme) return unknownLinkPath;
  if (uri.host.toLowerCase() != 'wallets') return unknownLinkPath;
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.length != 1) return unknownLinkPath;
  final a = normalizeAddress(segs.single);
  return a == null ? unknownLinkPath : '/wallets/$a';
}

/// Validates a post-sign-in destination (`next`). Only internal app paths are
/// allowed; anything else (absolute URLs, `//host`, unknown paths) → null.
String? sanitizeNext(String? next) {
  if (next == null || next.isEmpty || next.length > 80) return null;
  if (next == '/' || next == '/inbox' || next == unknownLinkPath) return next;
  final m = RegExp(r'^/wallets/([^/?#]+)$').firstMatch(next);
  if (m == null) return null;
  final a = normalizeAddress(m.group(1));
  return a == null ? null : '/wallets/$a';
}
