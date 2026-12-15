enum SubscriptionTier { free, pro, team }

enum ProductFeature {
  smartCompletion,
  assistantGeneration,
  visualBuilder,
  multiDevicePreview,
  cloudBuild,
  teamSharing,
  learningCatalog,
}

/// Central feature-access policy.
///
/// All capabilities are currently available to every user. The tier remains
/// part of the public model so a future subscription system can introduce
/// plan-specific policy here without scattering checks through the UI.
class FeatureEntitlements {
  const FeatureEntitlements(this.tier);
  final SubscriptionTier tier;

  bool allows(ProductFeature feature) => true;

  List<ProductFeature> unavailable(Iterable<ProductFeature> features) =>
      features.where((feature) => !allows(feature)).toList(growable: false);
}
