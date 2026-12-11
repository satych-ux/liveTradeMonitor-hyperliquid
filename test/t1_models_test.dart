import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

import 'package:wallet_monitor/models/fill.dart';
import 'package:wallet_monitor/models/wallet.dart';

void main() {
  group('T1', () {
    test('T1.1 parses real-shaped fill', () {
      final f = Fill.tryParse({
        'coin': 'HYPE',
        'px': '61.797',
        'sz': '0.17',
        'side': 'B',
        'time': 1796844549112,
        'dir': 'Open Long',
        'tid': 293020386188402,
        'hash': '0x05',
        'oid': 1,
        'twapId': null,
      })!;
      expect(f.coin, 'HYPE');
      expect(f.px, 61.797);
      expect(f.sz, 0.17);
      expect(f.isBuy, true);
      expect(f.time, 1796844549112);
      expect(f.tid, 293020386188402);
      expect(f.dir, 'Open Long');
      expect(Fill.tryParse(rawFill(1, 1, side: 'A'))!.isBuy, false);
    });

    test('T1.2 malformed fills → null, no throw', () {
      final bad = <Object?>[
        null,
        1,
        'x',
        [],
        {},
        {...rawFill(1, 1), 'px': 'NaN'},
        {...rawFill(1, 1), 'px': '-1'},
        {...rawFill(1, 1), 'sz': '0'},
        {...rawFill(1, 1), 'side': 'X'},
        {...rawFill(1, 1), 'time': 'abc'},
        {...rawFill(1, 1), 'tid': null},
        {...rawFill(1, 1), 'coin': 5},
        {...rawFill(1, 1), 'px': 'Infinity'},
      ];
      for (final b in bad) {
        expect(Fill.tryParse(b), isNull, reason: '$b');
      }
    });

    test('T1.3 notional = px × sz', () {
      expect(
        fill(1, 1, px: 61.797, sz: 0.17).notional,
        closeTo(10.50549, 1e-9),
      );
    });

    test('T1.4 scope filter', () {
      expect(isScopedPerp('BTC'), isTrue);
      expect(isScopedPerp('kPEPE'), isTrue);
      expect(isScopedPerp('@107'), isFalse);
      expect(isScopedPerp('PURR/USDC'), isFalse);
      expect(isScopedPerp('xyz:TSLA'), isFalse);
    });

    test('T1.5 address validation and config invariants', () {
      expect(
        normalizeAddress('0xF5D81A135F756CA16544E53C20FC20643EC3AD53'),
        '0xf5d81a135f756ca16544e53c20fc20643ec3ad53',
      );
      expect(normalizeAddress('0x123'), isNull);
      expect(normalizeAddress('javascript:alert(1)'), isNull);
      final list = buildWalletList(const [
        WalletConfig('a', '0x1111111111111111111111111111111111111111'),
        WalletConfig('dup', '0x1111111111111111111111111111111111111111'),
        WalletConfig('bad', 'nope'),
        WalletConfig('b', '0x2222222222222222222222222222222222222222'),
        WalletConfig('c', '0x3333333333333333333333333333333333333333'),
        WalletConfig('d', '0x4444444444444444444444444444444444444444'),
        WalletConfig('e', '0x5555555555555555555555555555555555555555'),
        WalletConfig('f', '0x6666666666666666666666666666666666666666'),
      ]);
      expect(list.length, maxWallets);
      expect(list.map((w) => w.label), ['a', 'b', 'c', 'd', 'e']);
      expect(configuredWallets.length, lessThanOrEqualTo(5));
      expect(
        walletByAddress('0xF5D81A135F756CA16544E53C20FC20643EC3AD53')?.label,
        'Trader 1',
      );
    });

    test('T1.6 parseFillList tolerates garbage', () {
      expect(parseFillList(null), isEmpty);
      expect(parseFillList({'a': 1}), isEmpty);
      final out = parseFillList([
        rawFill(1, 1),
        'junk',
        rawFill(2, 2, coin: '@1'),
        {},
      ]);
      expect(out.map((f) => f.tid), [1]);
    });
  });
}
