import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';
import 'package:bisho_ide/core/services/feature_usage_quota.dart';

void main() {
  test('all free-tier features have unlimited usage', () {
    final quota = FeatureUsageQuota(SubscriptionTier.free);
    for (final feature in ProductFeature.values) {
      expect(quota.limit(feature), isNull, reason: feature.name);
      expect(quota.consume(feature, amount: 100000), isTrue,
          reason: feature.name);
      expect(quota.used(feature), 100000, reason: feature.name);
    }
  });

  test('invalid usage amounts are rejected and reset clears counters', () {
    final quota = FeatureUsageQuota(SubscriptionTier.free);
    expect(quota.consume(ProductFeature.assistantGeneration, amount: 0),
        isFalse);
    expect(quota.consume(ProductFeature.assistantGeneration, amount: -1),
        isFalse);
    quota.consume(ProductFeature.assistantGeneration, amount: 3);
    quota.reset();
    expect(quota.used(ProductFeature.assistantGeneration), 0);
  });

  test('all current tiers remain unlimited until subscription policy exists',
      () {
    for (final tier in SubscriptionTier.values) {
      final quota = FeatureUsageQuota(tier);
      for (final feature in ProductFeature.values) {
        expect(quota.limit(feature), isNull);
      }
    }
  });
}
