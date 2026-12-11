import 'dart:developer' as dev;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/app/perf_counters.dart';
import 'package:wallet_monitor/models/alert.dart';
import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';
import 'package:wallet_monitor/view_models/wallet_view_model.dart';
import 'package:wallet_monitor/views/alert_rule_sheet.dart';
import 'package:wallet_monitor/views/fill_row.dart';
import 'package:wallet_monitor/views/format.dart';
import 'package:wallet_monitor/views/unknown_screen.dart';
import 'package:wallet_monitor/views/wallet_status.dart';
import 'package:wallet_monitor/views/watchlist_screen.dart';

const double rowHeight = 64;

class WalletScreen extends StatelessWidget {
  const WalletScreen({super.key, required this.rawAddress});
  final String rawAddress;

  @override
  Widget build(BuildContext context) {
    final monitor = watchMonitor(context); // rebuilds only on session change
    final config = walletByAddress(rawAddress, monitor?.wallets);
    if (monitor == null || config == null) {
      return const UnknownDestinationScreen(
        message: 'That wallet is not in the current configuration.',
      );
    }
    return _WalletView(
      monitor: monitor,
      wallet: monitor.viewModels[config.address]!,
    );
  }
}

/// Screen-local UI state: the row sequence the list is "frozen" at while the
/// user reads older rows (null = following the latest). A Cubit instead of
/// setState so only the list and the pill rebuild when it flips — not the
/// header, alert tile or filter bar.
class ScrollFreezeCubit extends Cubit<int?> {
  ScrollFreezeCubit() : super(null);
  void freeze(int seq) {
    if (state == null) emit(seq);
  }

  void release() {
    if (state != null) emit(null);
  }
}

class _WalletView extends StatefulWidget {
  const _WalletView({required this.monitor, required this.wallet});
  final WalletMonitor monitor;
  final WalletViewModel wallet;

  @override
  State<_WalletView> createState() => _WalletViewState();
}

class _WalletViewState extends State<_WalletView> {
  final _scroll = ScrollController();
  final _freeze = ScrollFreezeCubit();
  final _openWatch = Stopwatch()..start();

  WalletViewModel get wallet => widget.wallet;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.monitor.setFocused(wallet.config.address);
    // After the first frame: loading emits state, which must not happen
    // while the route is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.monitor.ensureHistory(wallet.config.address);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-claim recovery priority when this route becomes visible again.
    if (ModalRoute.of(context)?.isCurrent ?? false) {
      widget.monitor.setFocused(wallet.config.address);
    }
  }

  void _onScroll() {
    final off = _scroll.offset;
    if (off > 24) {
      _freeze.freeze(wallet.book.latestSeq);
    } else if (off <= 4) {
      _freeze.release();
    }
  }

  void _jumpToLatest() {
    _scroll.jumpTo(0);
    _freeze.release();
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  @override
  void dispose() {
    widget.monitor.releaseFocus(wallet.config.address);
    _scroll.dispose();
    _freeze.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Built once per screen: every child below subscribes to exactly the
    // state slice it draws.
    final monitor = widget.monitor;
    return MultiBlocProvider(
      providers: [
        BlocProvider<WalletViewModel>.value(value: wallet),
        BlocProvider<ScrollFreezeCubit>.value(value: _freeze),
      ],
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(wallet.config.label),
          actions: [InboxButton(alerts: monitor.alerts)],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RepaintBoundary(
                child: _Header(monitor: monitor, wallet: wallet),
              ),
              _AlertRuleTile(alerts: monitor.alerts, wallet: wallet.config),
              _Filters(wallet: wallet),
              const Divider(height: 1),
              Expanded(
                child: Stack(
                  children: [
                    // Own layer: header/status repaints never touch the list.
                    RepaintBoundary(
                      child: _FeedList(
                        monitor: monitor,
                        wallet: wallet,
                        scroll: _scroll,
                        openWatch: _openWatch,
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 0,
                      right: 0,
                      child: _NewTradesPill(
                        wallet: wallet,
                        onTap: _jumpToLatest,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Address + status + gap warning. Status rebuilds via [WalletStatus];
/// this widget only rebuilds for last-trade time or gap message.
class _Header extends StatelessWidget {
  const _Header({required this.monitor, required this.wallet});
  final WalletMonitor monitor;
  final WalletViewModel wallet;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            wallet.config.address,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            children: [
              WalletStatus(monitor: monitor, wallet: wallet),
              BlocSelector<WalletViewModel, WalletState, int?>(
                bloc: wallet,
                selector: (s) => s.lastTrade?.time,
                builder: (context, time) => Text(
                  // Absolute time: a relative "2m ago" would need a ticking timer
                  // to stay true, since this text only rebuilds on a new trade.
                  time == null
                      ? 'No trades yet'
                      : 'Last trade ${formatTime(time)}',
                  style: t.labelSmall,
                ),
              ),
            ],
          ),
          BlocSelector<WalletViewModel, WalletState, String?>(
            bloc: wallet,
            selector: (s) => s.gapMessage,
            builder: (context, gap) {
              if (gap == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber,
                      size: 16,
                      color: Colors.orange,
                    ),
                    const SizedBox(width: 4),
                    Expanded(child: Text(gap, style: t.labelSmall)),
                    TextButton(
                      onPressed: () => monitor.recover(
                        wallet.config.address,
                        since: wallet.gapFrom ?? wallet.book.newest?.time,
                      ),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AlertRuleTile extends StatelessWidget {
  const _AlertRuleTile({required this.alerts, required this.wallet});
  final AlertsViewModel alerts;
  final WalletConfig wallet;
  @override
  Widget build(BuildContext context) {
    // Only this wallet's rule: new alerts / read flags elsewhere don't
    // rebuild it.
    return BlocSelector<AlertsViewModel, AlertsState, AlertRule?>(
      bloc: alerts,
      selector: (s) => s.rules[wallet.address],
      builder: (context, r) => ListTile(
        dense: true,
        leading: Icon(
          r?.enabled == true
              ? Icons.notifications_active
              : Icons.notifications_off,
        ),
        title: Text(
          r == null
              ? 'No alert set'
              : 'Alert when a trade is ≥ ${formatUsd(r.threshold)} · ${r.enabled ? 'On' : 'Off'}',
        ),
        trailing: const Icon(Icons.edit),
        onTap: () => showAlertRuleSheet(context, alerts, wallet),
      ),
    );
  }
}

class _Filters extends StatefulWidget {
  const _Filters({required this.wallet});
  final WalletViewModel wallet;
  @override
  State<_Filters> createState() => _FiltersState();
}

class _FiltersState extends State<_Filters> {
  late final _symbol = TextEditingController(text: widget.wallet.filter.symbol);

  @override
  void dispose() {
    _symbol.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wallet = widget.wallet;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Expanded(
            // Text field never rebuilds from state: it owns its controller.
            child: TextField(
              controller: _symbol,
              maxLength: 20,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                isDense: true,
                counterText: '',
                labelText: 'Symbol',
                prefixIcon: Icon(Icons.search),
              ),
              // Applied to the *current* filter so two edits in one frame
              // (typing + tapping a side) can't overwrite each other.
              onChanged: (v) =>
                  wallet.setFilter(wallet.filter.copyWith(symbol: v.trim())),
            ),
          ),
          const SizedBox(width: 8),
          BlocSelector<WalletViewModel, WalletState, bool?>(
            bloc: wallet,
            selector: (s) => s.filter.side,
            builder: (context, side) => SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, label: Text('All')),
                ButtonSegment(value: 1, label: Text('Buy')),
                ButtonSegment(value: 2, label: Text('Sell')),
              ],
              selected: {side == null ? 0 : (side ? 1 : 2)},
              onSelectionChanged: (s) => wallet.setFilter(
                wallet.filter.copyWith(
                  side: s.first == 0 ? null : s.first == 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "N new trades" pill — the only widget that rebuilds for fills held back
/// while the list is frozen.
class _NewTradesPill extends StatelessWidget {
  const _NewTradesPill({required this.wallet, required this.onTap});
  final WalletViewModel wallet;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ScrollFreezeCubit, int?>(
      builder: (context, frozen) => BlocBuilder<WalletViewModel, WalletState>(
        bloc: wallet,
        buildWhen: (a, b) =>
            frozen != null &&
            (a.bookVersion != b.bookVersion || a.filter != b.filter),
        builder: (context, s) {
          final pending = frozen == null
              ? 0
              : wallet.view.pendingCount(s.filter, frozen);
          if (pending == 0) return const SizedBox.shrink();
          return Center(
            child: RepaintBoundary(
              child: FilledButton.icon(
                onPressed: onTap,
                icon: const Icon(Icons.arrow_upward),
                label: Text('$pending new trade${pending == 1 ? '' : 's'}'),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The trade list. Rebuilds only when the *visible rows* change (FilteredFeed
/// returns the same list instance otherwise) or a footer/loading flag flips.
class _FeedList extends StatefulWidget {
  const _FeedList({
    required this.monitor,
    required this.wallet,
    required this.scroll,
    required this.openWatch,
  });
  final WalletMonitor monitor;
  final WalletViewModel wallet;
  final ScrollController scroll;
  final Stopwatch openWatch;

  @override
  State<_FeedList> createState() => _FeedListState();
}

class _FeedListState extends State<_FeedList> {
  WalletMonitor get monitor => widget.monitor;
  WalletViewModel get wallet => widget.wallet;

  @override
  void initState() {
    super.initState();
    // Usually the WS snapshot already gave this wallet rows before it was
    // opened: log when they are first on screen.
    if (wallet.lastTrade != null) _logFirstRow();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ScrollFreezeCubit, int?>(
      builder: (context, frozen) => MultiBlocListener(
        listeners: [
          // Perf log: first trade rows on screen (snapshot or REST).
          BlocListener<WalletViewModel, WalletState>(
            bloc: wallet,
            listenWhen: (a, b) => a.lastTrade == null && b.lastTrade != null,
            listener: (context, _) => _logFirstRow(),
          ),
          // Perf log: REST history page on screen (API wait vs render).
          BlocListener<WalletViewModel, WalletState>(
            bloc: wallet,
            listenWhen: (a, b) =>
                a.history != LoadState.loaded && b.history == LoadState.loaded,
            listener: (context, _) => _logHistoryRendered(),
          ),
        ],
        child: BlocBuilder<WalletViewModel, WalletState>(
          bloc: wallet,
          buildWhen: (a, b) =>
              a.bookVersion != b.bookVersion ||
              a.filter != b.filter ||
              a.history != b.history ||
              a.historyError != b.historyError ||
              a.snapshotReceived != b.snapshotReceived ||
              a.loadingOlder != b.loadingOlder ||
              a.olderExhausted != b.olderExhausted ||
              a.olderError != b.olderError,
          builder: (context, s) {
            PerfCounters.listBuilds++;
            final rows = wallet.view.rows(s.filter, frozen);
            if (rows.isEmpty) return _empty(s);
            // Rebuilding this is cheap: rows are cached widgets, so only
            // new trades are actually built.
            return _RowsList(
              rows: rows,
              scroll: widget.scroll,
              footer: _Footer(monitor: monitor, wallet: wallet, s: s),
              onNearEnd: () => monitor.loadOlder(wallet.config.address),
            );
          },
        ),
      ),
    );
  }

  void _logFirstRow() {
    final fromRest = wallet.history == LoadState.loaded;
    _logAfterFrame(
      (ms) =>
          'PERF open→first trade row: ${ms}ms'
          '${fromRest ? ' (from REST history)' : ' (from live snapshot)'}',
    );
  }

  void _logHistoryRendered() {
    final api = wallet.lastHistoryApiMs;
    _logAfterFrame(
      (ms) =>
          'PERF open→history rows rendered: ${ms}ms '
          '(REST wait + parse ${api}ms, render/other ${api == null ? '?' : ms - api}ms, '
          '${wallet.book.length} rows held)',
    );
  }

  /// Logs once the frame showing the change has been drawn.
  void _logAfterFrame(String Function(int elapsedMs) message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final msg = message(widget.openWatch.elapsedMilliseconds);
      dev.Timeline.instantSync(msg);
      debugPrint(msg);
    });
  }

  Widget _empty(WalletState s) {
    if (s.history == LoadState.loading ||
        (!s.snapshotReceived && s.history == LoadState.idle)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (s.history == LoadState.error && wallet.book.length == 0) {
      return _Message(
        'Could not load trade history: ${s.historyError}',
        action: TextButton(
          onPressed: () =>
              monitor.ensureHistory(wallet.config.address, force: true),
          child: const Text('Retry'),
        ),
      );
    }
    final text = wallet.book.length == 0
        ? 'Hyperliquid returned no USDC perp fills in this wallet\'s recent history.'
        : 'No trades match the filters.';
    return _Message(
      text,
      footer: _Footer(monitor: monitor, wallet: wallet, s: s),
    );
  }
}

class _RowsList extends StatelessWidget {
  const _RowsList({
    required this.rows,
    required this.scroll,
    required this.footer,
    required this.onNearEnd,
  });
  final List<Fill> rows;
  final ScrollController scroll;
  final Widget footer;
  final VoidCallback onNearEnd;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 1500) onNearEnd();
        return false;
      },
      child: ListView.builder(
        controller: scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemExtent: rowHeight, // no per-row layout measurement
        itemCount: rows.length + 1,
        // Rows are keyed by trade id; when trades are inserted above, existing
        // row elements are found and reused instead of rebuilt.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<int>) return null;
          final i = _indexOf(key.value);
          return i < 0 ? null : i;
        },
        itemBuilder: (context, i) =>
            i == rows.length ? footer : FillRow.of(rows[i]),
      ),
    );
  }

  int _indexOf(int tid) {
    // Rows are newest-first; recently shown rows sit near the top.
    for (var i = 0; i < rows.length && i < 400; i++) {
      if (rows[i].tid == tid) return i;
    }
    return -1;
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.monitor, required this.wallet, required this.s});
  final WalletMonitor monitor;
  final WalletViewModel wallet;
  final WalletState s;
  @override
  Widget build(BuildContext context) {
    final a = wallet.config.address;
    if (s.loadingOlder) return const Center(child: CircularProgressIndicator());
    if (s.olderError != null) {
      return Center(
        child: TextButton(
          onPressed: () => monitor.loadOlder(a),
          child: Text('Older history failed (${s.olderError}). Tap to retry'),
        ),
      );
    }
    if (s.history != LoadState.loaded) return const SizedBox.shrink();
    if (s.olderExhausted) {
      return const Center(
        child: Text(
          'End of history available from the API',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    if (wallet.reachedRetentionLimit) {
      return Center(
        child: Text(
          'Showing the latest ${wallet.book.maxRetained} trades',
          style: const TextStyle(color: Colors.grey),
        ),
      );
    }
    return Center(
      child: TextButton(
        onPressed: () => monitor.loadOlder(a),
        child: const Text('Load older'),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action, this.footer});
  final String text;
  final Widget? action;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          ?action,
          if (footer != null) SizedBox(height: rowHeight, child: footer),
        ],
      ),
    ),
  );
}
