import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/settings/mandate_settings.dart';

void main() {
  group('MandateUniverse.allowsSymbol', () {
    test('both allows equities and crypto', () {
      expect(MandateUniverse.both.allowsSymbol('AAPL'), isTrue);
      expect(MandateUniverse.both.allowsSymbol('BTC_USD'), isTrue);
    });

    test('equities rejects crypto-looking pairs', () {
      expect(MandateUniverse.equities.allowsSymbol('AAPL'), isTrue);
      expect(MandateUniverse.equities.allowsSymbol('BTC_USD'), isFalse);
      expect(MandateUniverse.equities.allowsSymbol('ETH-USD'), isFalse);
    });

    test('crypto rejects plain equity tickers', () {
      expect(MandateUniverse.crypto.allowsSymbol('BTC_USD'), isTrue);
      expect(MandateUniverse.crypto.allowsSymbol('AAPL'), isFalse);
    });
  });
}
