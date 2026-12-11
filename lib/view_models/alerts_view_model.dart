import 'dart:async';
import 'dart:math';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:wallet_monitor/models/alert.dart';
import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/local_storage.dart';

/// Immutable snapshot the UI selects from. [revision] makes equality O(1).
class AlertsState extends Equatable {
  const AlertsState({
    this.revision = 0,
    this.rules = const {},
    this.inbox = const [],
  });
  final int revision;
  final Map<String, AlertRule> rules;
  final List<AlertItem> inbox; // newest first
  int get unreadCount => inbox.where((a) => !a.read).length;
  @override
  List<Object?> get props => [revision];
}

/// Per-profile alert rules, checkpoints and inbox (Cubit: no events, just
/// methods). Checkpoints are internal — they never trigger a rebuild.
/// Everything is keyed by profile id and wallet address in storage.
int currentTimeMillis() => DateTime.now().millisecondsSinceEpoch;

class AlertsViewModel extends Cubit<AlertsState> {
  AlertsViewModel({
    required this.profile,
    required this.store,
    required this.wallets,
    this.clock = currentTimeMillis,
    this.inboxLimit = 100,
  }) : super(const AlertsState()) {
    _loadSavedRulesCheckpointsAndInbox();
    _notify();
  }

  final String profile;
  final LocalStorage store;
  final List<WalletConfig> wallets;
  final int inboxLimit;

  /// Current time in ms; tests pass a fixed clock.
  final int Function() clock;

  final Map<String, AlertRule> _rules = {};
  final Map<String, AlertCheckpoint> _checkpoints = {};
  final List<AlertItem> _inbox = []; // newest first
  int _revision = 0;

  // ── Why checkpoint saves are batched ──────────────────────────────────
  // Problem: a checkpoint changes on almost every live trade message. Saving
  // it each time meant thousands of SharedPreferences writes; on Android
  // every write rewrites the whole preferences XML file and fsyncs it,
  // which showed up in logcat as constant `fsync` lines and Java GC churn
  // (wasted disk I/O and battery, no benefit).
  // Fix: checkpoints are updated in memory immediately (so duplicate
  // detection is always current) and written to disk at most once every
  // [_checkpointSaveDelay], for all wallets that changed.
  // Safety: anything that must survive a relaunch is written right away:
  //  * when an alert is created, its checkpoint is saved together with the
  //    inbox, so a relaunch can never show the same alert twice;
  //  * when the app is hidden ([WalletMonitor.pause]) or the session ends
  //    ([close]), pending checkpoints are flushed.
  // If the app is killed inside the 2 s window, the worst case is that a
  // few non-alerting trades are seen again; on relaunch they come back as
  // a snapshot/history (never alerted), so no duplicate alert can result.
  static const _checkpointSaveDelay = Duration(seconds: 2);
  final Set<String> _unsavedCheckpoints = {};
  Timer? _checkpointSaveTimer;

  bool get _disposed => isClosed;
  List<AlertItem> get inbox => state.inbox;
  int get unreadCount => state.unreadCount;
  AlertRule? rule(String wallet) => _rules[wallet];
  AlertCheckpoint checkpoint(String wallet) =>
      _checkpoints[wallet] ??= AlertCheckpoint();

  void _loadSavedRulesCheckpointsAndInbox() {
    for (final w in wallets) {
      final r = AlertRule.fromJson(
        store.readJson(StorageKeys.rule(profile, w.address)),
      );
      if (r != null) _rules[w.address] = r;
      _checkpoints[w.address] = AlertCheckpoint.fromJson(
        store.readJson(StorageKeys.checkpoint(profile, w.address)),
      );
    }
    final ib = store.readJson(StorageKeys.inbox(profile));
    if (ib is List) {
      for (final e in ib) {
        final a = AlertItem.fromJson(e);
        if (a != null) _inbox.add(a);
      }
    }
  }

  /// Saves a rule. Returns an error message when the threshold is invalid.
  String? setRule(
    String wallet, {
    required double threshold,
    required bool enabled,
  }) {
    if (!threshold.isFinite || threshold <= 0) {
      return 'Threshold must be a number greater than 0';
    }
    final prev = _rules[wallet];
    final changed =
        prev == null ||
        prev.threshold != threshold ||
        (!prev.enabled && enabled);
    final r = AlertRule(
      threshold: threshold,
      enabled: enabled,
      activatedAt: changed ? clock() : prev.activatedAt,
    );
    _rules[wallet] = r;
    store.writeJson(StorageKeys.rule(profile, wallet), r.toJson());
    _notify();
    return null;
  }

  /// History / snapshot / backfill fills: never alert, but advance the
  /// checkpoint so a later redelivery as "live" is recognised.
  void recordWithoutAlerting(String wallet, List<Fill> fills) {
    if (_disposed || fills.isEmpty) return;
    final c = checkpoint(wallet);
    final before = c.watermark;
    for (final f in fills) {
      c.record(f);
    }
    c.prune();
    if (c.watermark != before) _saveCheckpointLater(wallet);
  }

  /// New live fills (WS, non-snapshot, app in foreground). Returns alerts made.
  List<AlertItem> alertOnLiveFills(
    String wallet,
    String label,
    List<Fill> fills,
  ) {
    if (_disposed || fills.isEmpty) return const [];
    final c = checkpoint(wallet);
    final rule = _rules[wallet];
    final made = <AlertItem>[];
    for (final f in fills) {
      if (c.isProcessed(f)) continue;
      c.record(f);
      if (rule == null || !rule.enabled) continue;
      if (f.time < rule.activatedAt) continue;
      if (f.notional < rule.threshold) continue;
      made.add(
        AlertItem(
          id: '$wallet:${f.tid}',
          wallet: wallet,
          label: label,
          coin: f.coin,
          isBuy: f.isBuy,
          px: f.px,
          sz: f.sz,
          threshold: rule.threshold,
          fillTime: f.time,
          read: false,
        ),
      );
    }
    c.prune();
    _saveCheckpointLater(wallet);
    if (made.isNotEmpty) {
      // New alerts: persist checkpoint and inbox together, right away.
      saveCheckpointsNow();
      made.sort((a, b) => b.fillTime.compareTo(a.fillTime));
      _inbox.insertAll(0, made);
      if (_inbox.length > inboxLimit) {
        _inbox.removeRange(inboxLimit, _inbox.length);
      }
      _saveInbox();
      _notify();
    }
    return made;
  }

  void markRead(String id) {
    final i = _inbox.indexWhere((a) => a.id == id && !a.read);
    if (i < 0) return;
    _inbox[i] = _inbox[i].markedRead();
    _saveInbox();
    _notify();
  }

  void markAllRead() {
    if (!_inbox.any((a) => !a.read)) return;
    for (var i = 0; i < _inbox.length; i++) {
      if (!_inbox[i].read) _inbox[i] = _inbox[i].markedRead();
    }
    _saveInbox();
    _notify();
  }

  void _saveCheckpointLater(String wallet) {
    _unsavedCheckpoints.add(wallet);
    _checkpointSaveTimer ??= Timer(_checkpointSaveDelay, saveCheckpointsNow);
  }

  /// Writes every changed checkpoint to disk now (one write per wallet).
  void saveCheckpointsNow() {
    _checkpointSaveTimer?.cancel();
    _checkpointSaveTimer = null;
    for (final wallet in _unsavedCheckpoints) {
      store.writeJson(
        StorageKeys.checkpoint(profile, wallet),
        checkpoint(wallet).toJson(),
      );
    }
    _unsavedCheckpoints.clear();
  }

  void _saveInbox() => store.writeJson(StorageKeys.inbox(profile), [
    for (final a in _inbox.take(max(0, inboxLimit))) a.toJson(),
  ]);

  /// One atomic emit per logical change (e.g. a batch of live fills that
  /// produces 3 alerts emits once, not 3 times).
  void _notify() {
    if (_disposed) return;
    emit(
      AlertsState(
        revision: ++_revision,
        rules: Map.unmodifiable(_rules),
        inbox: List.unmodifiable(_inbox),
      ),
    );
  }

  /// Session ends (sign-out, profile switch): flush pending checkpoints.
  @override
  Future<void> close() {
    saveCheckpointsNow();
    return super.close();
  }

  /// Kept for call sites/tests that dispose synchronously.
  void dispose() => close();
}
