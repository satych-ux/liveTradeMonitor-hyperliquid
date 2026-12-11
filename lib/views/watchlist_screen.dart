import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';
import 'package:wallet_monitor/view_models/wallet_view_model.dart';
import 'package:wallet_monitor/views/format.dart';
import 'package:wallet_monitor/views/wallet_status.dart';

class WatchlistScreen extends StatelessWidget {
  const WatchlistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuilds only on sign-in/out — rows subscribe to their own wallet.
    final monitor = watchMonitor(context);
    if (monitor == null) return const Scaffold(body: SizedBox.shrink());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Watchlist'),
        actions: [
          InboxButton(alerts: monitor.alerts),
          const _ProfileMenu(),
        ],
      ),
      body: SafeArea(
        child: ListView(
          children: [
            for (final w in monitor.wallets)
              _WalletRow(
                key: ValueKey(w.address),
                monitor: monitor,
                wallet: monitor.viewModels[w.address]!,
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileMenu extends StatelessWidget {
  const _ProfileMenu();
  @override
  Widget build(BuildContext context) {
    final name = context.select(
      (SessionViewModel b) => b.state.profile?.name ?? '',
    );
    return PopupMenuButton<String>(
      tooltip: 'Profile',
      icon: const Icon(Icons.account_circle),
      // Both clear the visible state and stop subscriptions.
      onSelected: (_) => context.read<SessionViewModel>().signOut(),
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Text(name)),
        const PopupMenuItem(
          value: 'switch',
          child: Text('Switch profile / sign out'),
        ),
        const PopupMenuItem(
          value: 'reset',
          child: Text('Reset session (expire)'),
        ),
      ],
    );
  }
}

/// Unread badge: rebuilds only when the unread *count* changes.
class InboxButton extends StatelessWidget {
  const InboxButton({super.key, required this.alerts});
  final AlertsViewModel alerts;
  @override
  Widget build(BuildContext context) {
    return BlocSelector<AlertsViewModel, AlertsState, int>(
      bloc: alerts,
      selector: (s) => s.unreadCount,
      builder: (context, n) => IconButton(
        tooltip: 'Alerts inbox ($n unread)',
        onPressed: () => context.push('/inbox'),
        icon: Badge(
          isLabelVisible: n > 0,
          label: Text(n > 99 ? '99+' : '$n'),
          child: const Icon(Icons.notifications),
        ),
      ),
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow({super.key, required this.monitor, required this.wallet});
  final WalletMonitor monitor;
  final WalletViewModel wallet;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(wallet.config.label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(shortAddress(wallet.config.address)),
          _LastTradeText(wallet: wallet),
        ],
      ),
      isThreeLine: true,
      trailing: WalletStatus(monitor: monitor, wallet: wallet),
      onTap: () => context.go('/wallets/${wallet.config.address}'),
    );
  }
}

/// Rebuilds only when the newest trade or the load state changes — not on
/// older pages, backfills below the top, or status flips.
class _LastTradeText extends StatelessWidget {
  const _LastTradeText({required this.wallet});
  final WalletViewModel wallet;
  @override
  Widget build(BuildContext context) {
    return BlocBuilder<WalletViewModel, WalletState>(
      bloc: wallet,
      buildWhen: (before, now) =>
          before.lastTrade != now.lastTrade ||
          before.history != now.history ||
          before.historyError != now.historyError,
      builder: (context, state) {
        final last = state.lastTrade;
        final history = state.history;
        final String text;
        if (last != null) {
          text =
              '${last.coin} ${last.isBuy ? 'Buy' : 'Sell'} '
              '${formatUsd(last.notional)} · ${formatTime(last.time)}';
        } else if (history == LoadState.loaded) {
          text = 'No USDC perp fills in recent history';
        } else if (history == LoadState.error) {
          text = 'Could not load trades: ${state.historyError}';
        } else {
          text = 'Loading latest trade…';
        }
        return Text(text);
      },
    );
  }
}
