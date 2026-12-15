import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/feature_entitlements.dart';
import 'package:bisho_ide/core/services/ide_feature_facade.dart';

void main() {
  test('integrates project generation, usage accounting and readiness', () {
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

  test('free tier exposes every feature without usage caps', () {
    final facade = IdeFeatureFacade(tier: SubscriptionTier.free);
    for (final feature in ProductFeature.values) {
      expect(facade.canUse(feature), isTrue, reason: feature.name);
      expect(facade.consume(feature, amount: 100000), isTrue,
          reason: feature.name);
      expect(facade.canUse(feature), isTrue, reason: feature.name);
    }
    for (var i = 0; i < 12; i++) {
      expect(facade.generateProject('demo').isValid, isTrue);
    }
    expect(facade.quota.used(ProductFeature.assistantGeneration), 100012);
  });

  test('invalid generation requests do not affect usage', () {
    final facade = IdeFeatureFacade(tier: SubscriptionTier.free);
    expect(() => facade.generateProject('   '), throwsArgumentError);
    expect(facade.quota.used(ProductFeature.assistantGeneration), 0);
  });
}
