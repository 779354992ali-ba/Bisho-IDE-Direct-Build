import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';
import 'package:bisho_ide/core/services/feature_usage_quota.dart';

void main() {
  test('free quota blocks usage after limit', () {
    final quota = FeatureUsageQuota(SubscriptionTier.free);
    expect(quota.consume(ProductFeature.assistantGeneration, amount: 5), isTrue);
    expect(quota.consume(ProductFeature.assistantGeneration), isFalse);
    expect(quota.used(ProductFeature.assistantGeneration), 5);
    quota.reset();
    expect(quota.used(ProductFeature.assistantGeneration), 0);
  });

  test('team quota is unlimited for cloud builds', () {
    final quota = FeatureUsageQuota(SubscriptionTier.team);
    expect(quota.limit(ProductFeature.cloudBuild), isNull);
    expect(quota.consume(ProductFeature.cloudBuild, amount: 1000), isTrue);
  });
}
