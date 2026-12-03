import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:workspot/config/feature_flags.dart';

void main() {
  group('paid listings feature flag', () {
    test('is enabled on web', () {
      expect(paidListingsEnabledForPlatform(true), isTrue);
    });

    test('is disabled on native platforms', () {
      expect(paidListingsEnabledForPlatform(false), isFalse);
    });
  });

  group('iap rollout flag', () {
    test('only enables on native iOS when the rollout constant is on', () {
      expect(
        iapListingsEnabledForPlatform(false, TargetPlatform.iOS),
        kIapListingsRollout,
      );
      expect(iapListingsEnabledForPlatform(true, TargetPlatform.iOS), isFalse);
      expect(
        iapListingsEnabledForPlatform(false, TargetPlatform.android),
        isFalse,
      );
    });
  });
}
