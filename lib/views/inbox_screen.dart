import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/app/app.dart';
import 'package:wallet_monitor/models/alert.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';
import 'package:wallet_monitor/views/format.dart';

class InboxScreen extends StatelessWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final monitor = watchMonitor(context);
    if (monitor == null) return const Scaffold(body: SizedBox.shrink());
    final alerts = monitor.alerts;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Alerts'),
        actions: [
          TextButton(
            onPressed: alerts.markAllRead,
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: SafeArea(
        child: BlocBuilder<AlertsViewModel, AlertsState>(
          bloc: alerts,
          // Rule edits change state too, but not the inbox list.
          buildWhen: (a, b) =>
              !identical(a.inbox, b.inbox) && !_sameItems(a.inbox, b.inbox),
          builder: (context, s) {
            final items = s.inbox;
            if (items.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No alerts yet. Set a threshold on a wallet to get '
                    'alerts for new live trades.',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            return ListView.builder(
              itemCount: items.length,
              itemExtent: 72,
              itemBuilder: (context, i) => _AlertTile(
                key: ValueKey(items[i].id),
                item: items[i],
                alerts: alerts,
              ),
            );
          },
        ),
      ),
    );
  }

  static bool _sameItems(List<AlertItem> a, List<AlertItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({super.key, required this.item, required this.alerts});
  final AlertItem item;
  final AlertsViewModel alerts;
  @override
  Widget build(BuildContext context) {
    final a = item;
    return ListTile(
      leading: Icon(
        a.read ? Icons.notifications_none : Icons.notifications_active,
        color: a.read ? Colors.grey : Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        '${a.label}: ${a.isBuy ? 'Buy' : 'Sell'} ${a.coin} ${formatUsd(a.notional)}',
        style: TextStyle(
          fontWeight: a.read ? FontWeight.normal : FontWeight.bold,
        ),
      ),
      subtitle: Text('≥ ${formatUsd(a.threshold)} · ${formatTime(a.fillTime)}'),
      onTap: () {
        alerts.markRead(a.id);
        context.push('/wallets/${a.wallet}');
      },
    );
  }
}
