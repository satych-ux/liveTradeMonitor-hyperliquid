import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/models/alert.dart';
import 'package:wallet_monitor/models/wallet.dart';
import 'package:wallet_monitor/services/local_storage.dart';
import 'package:wallet_monitor/view_models/alerts_view_model.dart';

const w = '0x1111111111111111111111111111111111111111';
const wallets = [WalletConfig('T1', w)];

Future<LocalStorage> freshStore([Map<String, Object> init = const {}]) async {
  SharedPreferences.setMockInitialValues(init);
  return LocalStorage.open();
}

void main() {
  group('T4', () {
    test('T4.1 threshold validation', () {
      expect(parseThreshold('10000'), 10000);
      expect(parseThreshold(r'$10,000.50'), 10000.5);
      for (final bad in [
        '',
        '0',
        '-5',
        'abc',
        'NaN',
        'Infinity',
        '1e400',
        '   ',
      ]) {
        expect(parseThreshold(bad), isNull, reason: bad);
      }
    });

    test('T4.2 live fill ≥ threshold alerts once; below does not', () async {
      final store = await freshStore();
      final a = AlertsViewModel(
        profile: 'p',
        store: store,
        wallets: wallets,
        clock: () => 1000,
      );
      expect(a.setRule(w, threshold: 10000, enabled: true), isNull);
      final made = a.alertOnLiveFills(w, 'T1', [
        fill(1, 2000, px: 100, sz: 100), // exactly 10,000 → alert (meets)
        fill(2, 2001, px: 100, sz: 99.99), // below
      ]);
      expect(made.map((x) => x.id), ['$w:1']);
      expect(a.unreadCount, 1);
      expect(a.setRule(w, threshold: double.nan, enabled: true), isNotNull);
    });

    test('T4.3 snapshot/history never alert', () async {
      final store = await freshStore();
      final a = AlertsViewModel(
        profile: 'p',
        store: store,
        wallets: wallets,
        clock: () => 0,
      );
      a.setRule(w, threshold: 1, enabled: true);
      a.recordWithoutAlerting(w, [fill(1, 5000, px: 1e6)]);
      expect(a.inbox, isEmpty);
      // Same fill later replayed as a live message → still no alert.
      expect(a.alertOnLiveFills(w, 'T1', [fill(1, 5000, px: 1e6)]), isEmpty);
    });

    test('T4.4 fills before rule activation do not alert; disabled rule does not alert', () async {
      final store = await freshStore();
      final a = AlertsViewModel(
        profile: 'p',
        store: store,
        wallets: wallets,
        clock: () => 10000,
      );
      a.setRule(w, threshold: 1, enabled: true);
      expect(a.alertOnLiveFills(w, 'T1', [fill(1, 9999, px: 1e6)]), isEmpty);
      a.setRule(w, threshold: 1, enabled: false);
      expect(a.alertOnLiveFills(w, 'T1', [fill(2, 20000, px: 1e6)]), isEmpty);
    });

    test(
      'T4.5 redelivery after reconnect / relaunch does not alert twice',
      () async {
        final store = await freshStore();
        var a = AlertsViewModel(
          profile: 'p',
          store: store,
          wallets: wallets,
          clock: () => 0,
        );
        a.setRule(w, threshold: 1, enabled: true);
        expect(a.alertOnLiveFills(w, 'T1', [fill(1, 100, px: 50)]).length, 1);
        expect(
          a.alertOnLiveFills(w, 'T1', [fill(1, 100, px: 50)]),
          isEmpty,
          reason: 'reconnect replay',
        );
        a.dispose();
        // Relaunch: new instance reads checkpoint from storage.
        a = AlertsViewModel(
          profile: 'p',
          store: await LocalStorage.open(),
          wallets: wallets,
          clock: () => 0,
        );
        expect(
          a.alertOnLiveFills(w, 'T1', [fill(1, 100, px: 50)]),
          isEmpty,
          reason: 'relaunch replay',
        );
        // Same millisecond, different tid → genuinely new.
        expect(a.alertOnLiveFills(w, 'T1', [fill(2, 100, px: 50)]).length, 1);
        expect(a.inbox.length, 2);
      },
    );

    test('T4.6 bounded inbox, unread count, persisted read status', () async {
      final store = await freshStore();
      final a = AlertsViewModel(
        profile: 'p',
        store: store,
        wallets: wallets,
        clock: () => 0,
        inboxLimit: 3,
      );
      a.setRule(w, threshold: 1, enabled: true);
      for (var i = 1; i <= 5; i++) {
        a.alertOnLiveFills(w, 'T1', [fill(i, i * 10, px: 10)]);
      }
      expect(a.inbox.length, 3);
      expect(a.inbox.first.id, '$w:5');
      a.markRead('$w:5');
      expect(a.unreadCount, 2);
      final b = AlertsViewModel(
        profile: 'p',
        store: await LocalStorage.open(),
        wallets: wallets,
      );
      expect(b.inbox.length, 3);
      expect(b.unreadCount, 2);
      expect(b.rule(w)!.threshold, 1);
      b.markAllRead();
      expect(b.unreadCount, 0);
    });

    test('T4.7 profiles isolated', () async {
      final store = await freshStore();
      final a = AlertsViewModel(
        profile: 'a',
        store: store,
        wallets: wallets,
        clock: () => 0,
      );
      final b = AlertsViewModel(
        profile: 'b',
        store: store,
        wallets: wallets,
        clock: () => 0,
      );
      a.setRule(w, threshold: 1, enabled: true);
      a.alertOnLiveFills(w, 'T1', [fill(1, 10, px: 10)]);
      expect(b.rule(w), isNull);
      expect(b.inbox, isEmpty);
      b.setRule(w, threshold: 1, enabled: true);
      // b's checkpoint is separate: the same fill is new for b.
      expect(b.alertOnLiveFills(w, 'T1', [fill(1, 10, px: 10)]).length, 1);
      final storedKeys = (await SharedPreferences.getInstance()).getKeys();
      expect(storedKeys.where((k) => k.startsWith('v1:a:')), isNotEmpty);
      expect(storedKeys.where((k) => k.startsWith('v1:b:')), isNotEmpty);
    });

    test('T4.x corrupt storage does not crash', () async {
      final store = await freshStore({
        StorageKeys.inbox('p'): '{not json',
        StorageKeys.rule('p', w):
            '{"threshold":-1,"enabled":true,"activatedAt":0}',
        StorageKeys.checkpoint('p', w): '[1,2]',
      });
      final a = AlertsViewModel(profile: 'p', store: store, wallets: wallets);
      expect(a.inbox, isEmpty);
      expect(a.rule(w), isNull);
    });
  });

  test(
    'T4.9 checkpoint saves are batched; alerts, hide and close save at once',
    () async {
      final store = await freshStore();
      final key = StorageKeys.checkpoint('p', w);
      fakeAsync((time) {
        final a = AlertsViewModel(
          profile: 'p',
          store: store,
          wallets: wallets,
          clock: () => 0,
        );
        // 50 live messages without alerts (no rule): nothing on disk yet.
        for (var i = 1; i <= 50; i++) {
          a.alertOnLiveFills(w, 'T1', [fill(i, 1000 + i)]);
        }
        expect(store.readJson(key), isNull, reason: 'not written per message');
        time.elapse(const Duration(seconds: 2));
        expect(AlertCheckpoint.fromJson(store.readJson(key)).watermark, 1050);

        // A new alert saves its checkpoint immediately, with the inbox.
        a.setRule(w, threshold: 1, enabled: true);
        a.alertOnLiveFills(w, 'T1', [fill(51, 2000, px: 50)]);
        expect(AlertCheckpoint.fromJson(store.readJson(key)).watermark, 2000);

        // Pending changes are flushed by an explicit save (app hidden)…
        a.recordWithoutAlerting(w, [fill(52, 3000)]);
        expect(AlertCheckpoint.fromJson(store.readJson(key)).watermark, 2000);
        a.saveCheckpointsNow();
        expect(AlertCheckpoint.fromJson(store.readJson(key)).watermark, 3000);

        // …and by close (sign-out).
        a.recordWithoutAlerting(w, [fill(53, 4000)]);
        a.dispose();
        expect(AlertCheckpoint.fromJson(store.readJson(key)).watermark, 4000);
      });
    },
  );
}
