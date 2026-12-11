import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class UnknownDestinationScreen extends StatelessWidget {
  const UnknownDestinationScreen({super.key, this.message});
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not found')),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.link_off, size: 48),
                const SizedBox(height: 12),
                Text(
                  message ?? 'This link does not point to a wallet in the current configuration.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to watchlist'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
