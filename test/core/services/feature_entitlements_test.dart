import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';

void main() {
  test('every feature is available on the free tier', () {
    const entitlements = FeatureEntitlements(SubscriptionTier.free);
    for (final feature in ProductFeature.values) {
      expect(entitlements.allows(feature), isTrue, reason: feature.name);
    }
    expect(entitlements.unavailable(ProductFeature.values), isEmpty);
  });

  test('tier remains represented for future subscription policies', () {
    const free = FeatureEntitlements(SubscriptionTier.free);
    const pro = FeatureEntitlements(SubscriptionTier.pro);
    const team = FeatureEntitlements(SubscriptionTier.team);
    for (final feature in ProductFeature.values) {
      expect(free.allows(feature), pro.allows(feature));
      expect(pro.allows(feature), team.allows(feature));
    }
  });
}
