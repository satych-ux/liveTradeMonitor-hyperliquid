import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/deep_links.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/views/inbox_screen.dart';
import 'package:wallet_monitor/views/sign_in_screen.dart';
import 'package:wallet_monitor/views/unknown_screen.dart';
import 'package:wallet_monitor/views/wallet_screen.dart';
import 'package:wallet_monitor/views/watchlist_screen.dart';

/// Pure auth gate so it can be unit-tested.
/// * Signed out: every route except /signin redirects to sign-in, carrying a
///   validated `next` destination (wallet links survive sign-in).
/// * Signed in: /signin forwards to the validated `next` or the watchlist.
String? authRedirect(bool signedIn, Uri uri) {
  final path = uri.path;
  if (!signedIn) {
    if (path == '/signin') return null;
    final next = sanitizeNext(path);
    if (next == null || next == '/') return '/signin';
    return Uri(path: '/signin', queryParameters: {'next': next}).toString();
  }
  if (path == '/signin') {
    return sanitizeNext(uri.queryParameters['next']) ?? '/';
  }
  return null;
}

GoRouter buildRouter(
  SessionViewModel session,
  Listenable refresh, {
  String initialLocation = '/',
}) {
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: refresh,
    redirect: (context, state) => authRedirect(session.signedIn, state.uri),
    errorBuilder: (context, state) => const UnknownDestinationScreen(),
    routes: [
      GoRoute(
        path: '/signin',
        builder: (context, state) =>
            SignInScreen(next: sanitizeNext(state.uri.queryParameters['next'])),
      ),
      GoRoute(
        path: unknownLinkPath,
        builder: (context, state) => const UnknownDestinationScreen(),
      ),
      GoRoute(
        path: '/',
        builder: (context, state) => const WatchlistScreen(),
        routes: [
          GoRoute(
            path: 'wallets/:address',
            builder: (context, state) => WalletScreen(
              // Key by address: switching wallets builds a fresh screen, so
              // nothing from the previous wallet can leak into it.
              key: ValueKey(state.pathParameters['address']),
              rawAddress: state.pathParameters['address'] ?? '',
            ),
          ),
          GoRoute(
            path: 'inbox',
            builder: (context, state) => const InboxScreen(),
          ),
        ],
      ),
    ],
  );
}

/// go_router needs a [Listenable] for `refreshListenable`; this bridges the
/// bloc's stream (the only notifier left, and it lives in the router layer).
class StreamListenable extends ChangeNotifier {
  StreamListenable(Stream<Object?> stream) {
    _sub = stream.listen((_) => notifyListeners());
  }
  late final StreamSubscription<Object?> _sub;
  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
