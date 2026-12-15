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

class FeatureEntitlements {
  const FeatureEntitlements(this.tier);
  final SubscriptionTier tier;

  bool allows(ProductFeature feature) {
    switch (feature) {
      case ProductFeature.smartCompletion:
      case ProductFeature.assistantGeneration:
      case ProductFeature.learningCatalog:
        // Free-tier assistant generation is limited by FeatureUsageQuota.
        return true;
      case ProductFeature.visualBuilder:
      case ProductFeature.multiDevicePreview:
        return tier != SubscriptionTier.free;
      case ProductFeature.cloudBuild:
        return tier == SubscriptionTier.pro || tier == SubscriptionTier.team;
      case ProductFeature.teamSharing:
        return tier == SubscriptionTier.team;
    }
  }

  List<ProductFeature> unavailable(Iterable<ProductFeature> features) =>
      features.where((feature) => !allows(feature)).toList(growable: false);
}
