import 'feature_entitlements.dart';
import 'feature_usage_quota.dart';
import 'project_generation_plan.dart';
import 'release_readiness_model.dart';

class IdeFeatureFacade {
  IdeFeatureFacade({
    required SubscriptionTier tier,
    ProjectGenerator? generator,
  })  : entitlements = FeatureEntitlements(tier),
        quota = FeatureUsageQuota(tier),
        generator = generator ?? const ProjectGenerator();

  final FeatureEntitlements entitlements;
  final FeatureUsageQuota quota;
  final ProjectGenerator generator;

  ProjectGenerationPlan generateProject(String description) {
    // Validate before charging quota so invalid requests consume no allowance.
    final plan = generator.fromDescription(description);
    final validationErrors = plan.validate();
    if (validationErrors.isNotEmpty) {
      throw ArgumentError('Project generation request is invalid: ${validationErrors.join('; ')}');
    }
    _consume(ProductFeature.assistantGeneration);
    return plan;
  }

  bool canUse(ProductFeature feature) =>
      entitlements.allows(feature) && quota.canConsume(feature);

  bool consume(ProductFeature feature, {int amount = 1}) {
    if (!entitlements.allows(feature)) return false;
    return quota.consume(feature, amount: amount);
  }

  void _consume(ProductFeature feature) {
    if (!consume(feature)) {
      throw StateError('Feature quota exceeded or unavailable: ${feature.name}');
    }
  }

  ReleaseReadiness readiness({
    required bool testsPassed,
    required bool analyzerPassed,
    required bool compatibilityChecked,
    bool signatureVerified = false,
    String? apkSha256,
  }) => ReleaseReadiness(
        testsPassed: testsPassed,
        analyzerPassed: analyzerPassed,
        compatibilityChecked: compatibilityChecked,
        signatureVerified: signatureVerified,
        apkSha256: apkSha256,
      );
}
