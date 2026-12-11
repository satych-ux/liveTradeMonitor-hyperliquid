import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/app/deep_links.dart';
import 'package:wallet_monitor/app/router.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/hyperliquid_socket.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/session_view_model.dart';
import 'package:wallet_monitor/view_models/wallet_view_model.dart';

const a1 = '0xf5d81a135f756ca16544e53c20fc20643ec3ad53';

void main() {
  group('T5', () {
    test('T5.1 link parsing', () {
      expect(
        externalLinkToPath(Uri.parse('walletdemo://wallets/$a1')),
        '/wallets/$a1',
      );
      expect(
        externalLinkToPath(
          Uri.parse(
            'WALLETDEMO://wallets/${a1.toUpperCase().replaceFirst('0X', '0x')}',
          ),
        ),
        '/wallets/$a1',
      );
      for (final bad in [
        'https://evil.com/wallets/$a1',
        'walletdemo://evil/$a1',
        'walletdemo://wallets/notanaddress',
        'walletdemo://wallets/$a1/extra',
        'walletdemo://wallets/',
        'javascript:alert(1)',
        'walletdemo://wallets/$a1?profile=demo-b',
      ]) {
        final p = externalLinkToPath(Uri.parse(bad));
        if (bad.contains('?profile')) {
          // Query is ignored — a link can never select a user.
          expect(p, '/wallets/$a1');
        } else {
          expect(p, unknownLinkPath, reason: bad);
        }
      }
    });

    test('T5.2 signed out → sign-in retains destination; cancel discards', () {
      final r = authRedirect(false, Uri.parse('/wallets/$a1'));
      expect(r, '/signin?next=%2Fwallets%2F$a1');
      final next = Uri.parse(r!).queryParameters['next'];
      expect(authRedirect(true, Uri.parse(r)), next);
      // Cancel = navigate to bare /signin; after sign-in you land on watchlist.
      expect(authRedirect(false, Uri.parse('/signin')), isNull);
      expect(authRedirect(true, Uri.parse('/signin')), '/');
      expect(authRedirect(false, Uri.parse('/inbox')), '/signin?next=%2Finbox');
      expect(authRedirect(false, Uri.parse('/')), '/signin');
      expect(authRedirect(true, Uri.parse('/wallets/$a1')), isNull);
    });

    test('T5.3 next only accepts internal paths', () {
      for (final bad in [
        'https://evil.com',
        '//evil.com',
        '/wallets/../../x',
        '/wallets/javascript:1',
        'wallets/$a1',
        '/wallets/$a1/x',
        '/settings',
        ' /',
        '/wallets/$a1?x=1',
      ]) {
        expect(sanitizeNext(bad), isNull, reason: bad);
      }
      expect(
        authRedirect(true, Uri.parse('/signin?next=https%3A%2F%2Fevil.com')),
        '/',
      );
      expect(
        sanitizeNext('/wallets/${a1.toUpperCase().replaceFirst('0X', '0x')}'),
        '/wallets/$a1',
      );
    });

    test('T5.4 unknown wallet is not resolved', () {
      expect(
        walletByAddress('0x0000000000000000000000000000000000000001'),
        isNull,
      );
      expect(walletByAddress('garbage'), isNull);
      expect(walletByAddress(a1)?.label, 'Trader 1');
    });

    test(
      'T5.5 sign-out disposes monitor; late responses dropped; events ordered',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = await LocalStorage.open();
        final api = FakeApi([rawFill(1, 100)])..gate = Completer<void>();
        final conns = FakeConnector();
        final s = SessionViewModel(
          store: store,
          api: api,
          createSocket: (u) => HyperliquidSocket(users: u, connect: conns.call),
        );
        Future<void> settle() => Future<void>.delayed(Duration.zero);
        s.signIn('demo-a');
        await settle();
        final m1 = s.monitor!;
        final pending = m1.ensureHistory(a1); // in flight
        s.signIn('demo-b'); // switch profile
        await settle();
        expect(s.profile!.id, 'demo-b');
        expect(m1.disposed, isTrue);
        expect(m1.socket.state, SocketState.disposed);
        expect(conns.conns.first.closed, isTrue);
        api.gate!.complete(); // late response for demo-a arrives
        await pending;
        expect(
          s.monitor!.viewModels[a1]!.book.length,
          0,
          reason: 'new session untouched',
        );
        expect(s.monitor!.viewModels[a1]!.history, LoadState.idle);
        // Rapid burst is applied strictly in order.
        s
          ..signOut()
          ..signIn('demo-a')
          ..signOut();
        await settle();
        expect(s.monitor, isNull);
        expect(store.getString(StorageKeys.session), isNull);
        // Restore after relaunch (synchronous: first route already knows it).
        s.signIn('demo-b');
        await settle();
        final s2 = SessionViewModel(
          store: store,
          api: api,
          autoStart: false,
          restore: true,
        );
        expect(s2.profile?.id, 'demo-b');
        await s.close();
        await s2.close();
      },
    );
  });
}
