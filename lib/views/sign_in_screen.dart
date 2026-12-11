import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:wallet_monitor/models/demo_profile.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';

class SignInScreen extends StatelessWidget {
  const SignInScreen({super.key, this.next});

  /// Validated destination retained from a wallet link.
  final String? next;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a demo profile')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (next != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.link),
                  title: const Text('Sign in to continue'),
                  subtitle: Text('You will be taken to $next'),
                  trailing: TextButton(
                    // Cancel discards the pending destination.
                    onPressed: () => context.go('/signin'),
                    child: const Text('Cancel'),
                  ),
                ),
              ),
            for (final p in demoProfiles)
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(p.name),
                subtitle: Text('Local demo profile (${p.id})'),
                onTap: () => context.read<SessionViewModel>().signIn(p.id),
              ),
          ],
        ),
      ),
    );
  }
}
