import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:wallet_monitor/app/perf_counters.dart';
import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/fill_store.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';

enum LoadState { idle, loading, loaded, error }

/// Immutable view of one wallet, emitted by [WalletViewModel]. Widgets select
/// only the fields they draw, so e.g. a history page landing does not rebuild
/// the status dot, and a status change does not rebuild the trade list.
class WalletState extends Equatable {
  const WalletState({
    this.bookVersion = 0,
    this.lastTrade,
    this.subscribed = false,
    this.snapshotReceived = false,
    this.history = LoadState.idle,
    this.historyError,
    this.loadingOlder = false,
    this.olderExhausted = false,
    this.olderError,
    this.recovering = false,
    this.recoveryQueued = false,
    this.gapMessage,
    this.filter = const FeedFilter(),
  });

  /// Bumps whenever rows were added/removed (the book itself is mutable and
  /// shared — copying up to 6000 rows per live fill would be wasteful).
  final int bookVersion;
  final Fill? lastTrade;
  final bool subscribed;
  final bool snapshotReceived;
  final LoadState history;
  final String? historyError;
  final bool loadingOlder;
  final bool olderExhausted;
  final String? olderError;
  final bool recovering;
  final bool recoveryQueued;
  final String? gapMessage;
  final FeedFilter filter;

  bool get isEmpty => lastTrade == null && history == LoadState.loaded;

  @override
  List<Object?> get props => [
    bookVersion,
    lastTrade,
    subscribed,
    snapshotReceived,
    history,
    historyError,
    loadingOlder,
    olderExhausted,
    olderError,
    recovering,
    recoveryQueued,
    gapMessage,
    filter,
  ];
}

/// One monitored wallet as a Cubit. It owns a mutable [FillStore] plus
/// bookkeeping fields used by [WalletMonitor]; after each logical change
/// [notifyChanged] emits one immutable [WalletState] (Cubit drops it when equal
/// to the previous one, so no-op updates rebuild nothing).
class WalletViewModel extends Cubit<WalletState> {
  WalletViewModel(this.config, {int maxRetained = 6000})
    : book = FillStore(maxRetained: maxRetained),
      super(const WalletState()) {
    view = FilteredFeed(book);
  }

  final WalletConfig config;
  final FillStore book;
  late final FilteredFeed view;

  // Live subscription health (independent of when the last trade happened).
  bool subscribed = false;
  bool snapshotReceived = false;
  int? lastMessageAt; // last WS data for this wallet (ms)

  // REST history.
  LoadState history = LoadState.idle;
  String? historyError;
  int? lastHistoryApiMs; // REST wait for the initial history (perf logging)
  int? olderCursor;
  int olderSpan = 6 * 3600 * 1000;
  bool olderExhausted = false;
  bool loadingOlder = false;
  String? olderError;

  // Recovery after reconnect / resume.
  bool recovering = false;
  bool recoveryQueued = false;
  int? recoverFrom; // newest fill time held before the disconnect
  String? gapMessage; // shown when a gap could not be recovered
  int? gapFrom;
  int? newestAtDisconnect;

  /// UI filter is kept here so it survives navigation and resume.
  FeedFilter filter = const FeedFilter();

  int historyRequestId = 0;

  Fill? get lastTrade => book.newest;

  /// The list holds as many trades as it keeps ([FillStore.maxRetained]).
  /// Older pages would be trimmed straight away, so paging stops here.
  bool get reachedRetentionLimit => book.length >= book.maxRetained;

  /// Only claimed after REST history confirms it: the WS snapshot holds just
  /// the latest fills, which may all be spot / other venues.
  bool get isEmpty => book.length == 0 && history == LoadState.loaded;

  void setFilter(FeedFilter newFilter) {
    if (newFilter == filter) return;
    filter = newFilter;
    notifyChanged();
  }

  void notifyChanged() {
    if (isClosed) return;
    PerfCounters.feedEmits++;
    emit(
      WalletState(
        bookVersion: book.version,
        lastTrade: book.newest,
        subscribed: subscribed,
        snapshotReceived: snapshotReceived,
        history: history,
        historyError: historyError,
        loadingOlder: loadingOlder,
        olderExhausted: olderExhausted,
        olderError: olderError,
        recovering: recovering,
        recoveryQueued: recoveryQueued,
        gapMessage: gapMessage,
        filter: filter,
      ),
    );
  }

  void dispose() => close();
}
