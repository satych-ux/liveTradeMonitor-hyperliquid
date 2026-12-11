import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/deep_links.dart';
import 'package:wallet_monitor/app/router.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';

/// Current profile's monitor. Rebuilds the caller only when the session
/// (profile) changes — never on trades or connection changes.
WalletMonitor? watchMonitor(BuildContext context) =>
    context.select((SessionViewModel b) => b.state.monitor);

class WalletMonitorApp extends StatefulWidget {
  const WalletMonitorApp({
    super.key,
    required this.session,
    this.enablePlatformHooks = true,
    this.initialLocation = '/',
  });
  final SessionViewModel session;
  final bool enablePlatformHooks;
  final String initialLocation;

  @override
  State<WalletMonitorApp> createState() => _WalletMonitorAppState();
}

class _WalletMonitorAppState extends State<WalletMonitorApp> {
  late final StreamListenable _refresh = StreamListenable(
    widget.session.stream,
  );
  late final GoRouter _router = buildRouter(
    widget.session,
    _refresh,
    initialLocation: widget.initialLocation,
  );
  AppLifecycleListener? _lifecycle;
  StreamSubscription<Uri>? _links;
  StreamSubscription<List<ConnectivityResult>>? _net;
  Uri? _lastLink;
  DateTime? _lastLinkAt;

  @override
  void initState() {
    super.initState();
    if (!widget.enablePlatformHooks) return; // widget tests skip these
    _pauseWhenHiddenResumeWhenShown();
    _reconnectWhenNetworkReturns();
    _openDeepLinks();
  }

  /// Hidden → alerts stop, socket stops after a grace period.
  /// Shown again → reconnect + recover.
  void _pauseWhenHiddenResumeWhenShown() {
    _lifecycle = AppLifecycleListener(
      onHide: () => widget.session.monitor?.pause(),
      onShow: () => widget.session.monitor?.resume(),
    );
  }

  void _reconnectWhenNetworkReturns() {
    _net = Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online) widget.session.monitor?.connectivityRestored();
    }, onError: (Object _) {});
  }

  /// Mobile only (web uses the URL). Emits the launch link on cold start,
  /// then any later link while running.
  void _openDeepLinks() {
    if (kIsWeb) return;
    _links = AppLinks().uriLinkStream.listen(_onLink, onError: (Object _) {});
  }

  void _onLink(Uri uri) {
    final now = DateTime.now();
    if (uri == _lastLink &&
        _lastLinkAt != null &&
        now.difference(_lastLinkAt!) < const Duration(seconds: 2)) {
      return; // same link delivered twice by the platform
    }
    _lastLink = uri;
    _lastLinkAt = now;
    final path = externalLinkToPath(uri);
    if (!widget.session.signedIn) {
      // Redirect keeps the destination as `next` until sign-in (or cancel).
      _router.go(path);
      return;
    }
    final current = _router.routerDelegate.currentConfiguration.uri.path;
    if (current == path) return;
    // Push so Back returns to whatever screen the user was on.
    _router.push(path);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _links?.cancel();
    _net?.cancel();
    _router.dispose();
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SessionViewModel>.value(
      value: widget.session,
      child: MaterialApp.router(
        title: 'Wallet Monitor',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
        routerConfig: _router,
      ),
    );
  }
}
