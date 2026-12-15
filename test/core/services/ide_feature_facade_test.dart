import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';
import 'package:bisho_ide/core/services/ide_feature_facade.dart';

void main() {
  test('integrates project generation, quotas and readiness', () {
    final facade = IdeFeatureFacade(tier: SubscriptionTier.pro);
    final plan = facade.generateProject('مشروع Flutter مع README');
    expect(plan.isValid, isTrue);
    expect(plan.files, isNotEmpty);
    expect(facade.quota.used(ProductFeature.assistantGeneration), 1);

    final readiness = facade.readiness(
      testsPassed: true,
      analyzerPassed: true,
      compatibilityChecked: true,
    );
    expect(readiness.readyForApkBuild, isTrue);
    expect(readiness.readyForDistribution, isFalse);
  });

  test('blocks unavailable generation on free tier after quota', () {
    final facade = IdeFeatureFacade(tier: SubscriptionTier.free);
    expect(() => facade.generateProject('demo'), throwsStateError);
    expect(facade.canUse(ProductFeature.assistantGeneration), isFalse);
  });
}
