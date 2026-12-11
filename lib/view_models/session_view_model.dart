import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:wallet_monitor/models/demo_profile.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/hyperliquid_api.dart';
import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';

/// The signed-in demo profile and its [WalletMonitor] (null when signed out).
class SessionState extends Equatable {
  const SessionState({this.profile, this.monitor, this.epoch = 0});
  final DemoProfile? profile;
  final WalletMonitor? monitor;

  /// Changes on every sign-in/out, so an equal profile still counts as new.
  final int epoch;
  bool get signedIn => profile != null;

  @override
  List<Object?> get props => [profile?.id, epoch];
}

/// Signs profiles in and out. The old profile's monitor (socket, timers,
/// view models) is disposed before the next one is created.
class SessionViewModel extends Cubit<SessionState> {
  SessionViewModel({
    required this.store,
    required this.api,
    this.wallets,
    this.createSocket,
    this.autoStart = true,
    bool restore = false,
  }) : super(const SessionState()) {
    if (restore) _restoreSavedSession();
  }

  final LocalStorage store;
  final HyperliquidApi api;

  /// Test hooks: a smaller wallet list and a fake socket.
  final List<WalletConfig>? wallets;
  final HyperliquidSocket Function(List<String> users)? createSocket;
  final bool autoStart;

  DemoProfile? get profile => state.profile;
  WalletMonitor? get monitor => state.monitor;
  bool get signedIn => state.signedIn;

  /// Sign in, or switch to another profile.
  void signIn(String profileId) {
    final p = profileById(profileId);
    if (p == null) return;
    state.monitor?.dispose();
    store.setString(StorageKeys.session, p.id);
    emit(_startSession(p, state.epoch + 1));
  }

  /// Sign out or reset the session; clears state and subscriptions.
  void signOut() {
    if (!state.signedIn) return;
    state.monitor?.dispose();
    store.remove(StorageKeys.session);
    emit(SessionState(epoch: state.epoch + 1));
  }

  /// Runs synchronously from the constructor, so the first route already
  /// knows the profile (no sign-in screen flash on relaunch or web refresh).
  void _restoreSavedSession() {
    final saved = profileById(store.getString(StorageKeys.session));
    if (saved != null) emit(_startSession(saved, 1));
  }

  SessionState _startSession(DemoProfile profile, int epoch) {
    final walletList = wallets ?? configuredWallets;
    final addresses = [for (final w in walletList) w.address];

    final monitor = WalletMonitor(
      profile: profile.id,
      wallets: walletList,
      api: api,
      alerts: AlertsViewModel(
        profile: profile.id,
        store: store,
        wallets: walletList,
      ),
      socket:
          createSocket?.call(addresses) ?? HyperliquidSocket(users: addresses),
    );
    if (autoStart) monitor.start();

    return SessionState(profile: profile, monitor: monitor, epoch: epoch);
  }

  @override
  Future<void> close() {
    state.monitor?.dispose();
    return super.close();
  }
}
