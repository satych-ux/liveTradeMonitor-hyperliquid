import 'package:flutter/material.dart';

import 'package:wallet_monitor/models/alert.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';

Future<void> showAlertRuleSheet(
  BuildContext context,
  AlertsViewModel alerts,
  WalletConfig wallet,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true, // lets the sheet rise above the keyboard
    useSafeArea: true,
    builder: (_) => _AlertRuleSheet(alerts: alerts, wallet: wallet),
  );
}

class _AlertRuleSheet extends StatefulWidget {
  const _AlertRuleSheet({required this.alerts, required this.wallet});
  final AlertsViewModel alerts;
  final WalletConfig wallet;
  @override
  State<_AlertRuleSheet> createState() => _AlertRuleSheetState();
}

class _AlertRuleSheetState extends State<_AlertRuleSheet> {
  late final AlertRule? _rule = widget.alerts.rule(widget.wallet.address);
  late final _ctrl = TextEditingController(
    text: _rule == null
        ? ''
        : _rule.threshold.toStringAsFixed(_rule.threshold % 1 == 0 ? 0 : 2),
  );
  late bool _enabled = _rule?.enabled ?? true;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final v = parseThreshold(_ctrl.text);
    if (v == null) {
      setState(() => _error = 'Enter a number greater than 0 (e.g. 10000)');
      return;
    }
    final err = widget.alerts.setRule(
      widget.wallet.address,
      threshold: v,
      enabled: _enabled,
    );
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Alert for ${widget.wallet.label}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Alert when a new live trade’s notional (price × size) '
            'is at least this many USD.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            maxLength: 16,
            decoration: InputDecoration(
              labelText: 'Threshold (USD)',
              prefixText: r'$ ',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _save(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enabled'),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
          ),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}
