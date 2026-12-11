import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/view_models/connection_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_monitor.dart';
import 'package:wallet_monitor/view_models/wallet_view_model.dart';

/// Pure: connection health only — never derived from how recently a trade
/// happened, so a quiet wallet stays "Live".
(String, Color) connectionLabel(ConnectionStatus c, WalletState f) {
  switch (c.state) {
    case SocketState.open:
      if (f.recovering || f.recoveryQueued) {
        final until = c.throttledUntil;
        if (until != null && until.isAfter(DateTime.now())) {
          final s = until.difference(DateTime.now()).inSeconds + 1;
          return ('Live · waiting (rate limit ~${s}s)', Colors.orange);
        }
        return (
          f.recovering ? 'Live · recovering' : 'Live · queued',
          Colors.orange,
        );
      }
      return f.subscribed
          ? ('Live', Colors.green)
          : ('Subscribing…', Colors.orange);
    case SocketState.connecting:
    case SocketState.idle:
      return ('Connecting…', Colors.orange);
    case SocketState.retrying:
      final s = c.retryIn?.inSeconds;
      return (
        s == null ? 'Reconnecting…' : 'Reconnecting in ${s}s',
        Colors.red,
      );
    case SocketState.paused:
      return ('Paused', Colors.grey);
    case SocketState.disposed:
      return ('Stopped', Colors.grey);
  }
}

/// Status for one wallet. Rebuilds only when the *label* changes: the
/// connection view model and the wallet's status fields are compared, so trades arriving on a healthy wallet rebuild nothing here.
class WalletStatus extends StatelessWidget {
  const WalletStatus({super.key, required this.monitor, required this.wallet});
  final WalletMonitor monitor;
  final WalletViewModel wallet;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConnectionViewModel, ConnectionStatus>(
      bloc: monitor.connection,
      builder: (context, conn) => BlocBuilder<WalletViewModel, WalletState>(
        bloc: wallet,
        buildWhen: (before, now) =>
            before.subscribed != now.subscribed ||
            before.recovering != now.recovering ||
            before.recoveryQueued != now.recoveryQueued,
        builder: (context, state) {
          final (label, color) = connectionLabel(conn, state);
          return RepaintBoundary(child: StatusDot(label, color));
        },
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.label, this.color, {super.key});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(size: const Size.square(10), painter: _DotPainter(color)),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

/// A filled circle — cheaper than an icon glyph (no font/text layout) and it
/// repaints only when the colour actually changes.
class _DotPainter extends CustomPainter {
  _DotPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide / 2,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_DotPainter old) => old.color != color;
}
