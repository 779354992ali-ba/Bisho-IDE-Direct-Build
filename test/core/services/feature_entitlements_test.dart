import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';

void main() {
  test('free tier keeps learning and completion available', () {
    const entitlements = FeatureEntitlements(SubscriptionTier.free);
    expect(entitlements.allows(ProductFeature.learningCatalog), isTrue);
    expect(entitlements.allows(ProductFeature.smartCompletion), isTrue);
    expect(entitlements.allows(ProductFeature.cloudBuild), isFalse);
    expect(entitlements.unavailable([
      ProductFeature.visualBuilder,
      ProductFeature.cloudBuild,
    ]), hasLength(2));
  });

  test('team tier unlocks collaboration', () {
    const entitlements = FeatureEntitlements(SubscriptionTier.team);
    expect(entitlements.allows(ProductFeature.teamSharing), isTrue);
    expect(entitlements.allows(ProductFeature.assistantGeneration), isTrue);
  });
}
