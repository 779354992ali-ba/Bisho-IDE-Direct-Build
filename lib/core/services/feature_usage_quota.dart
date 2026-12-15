import 'feature_entitlements.dart';

class FeatureUsageQuota {
  FeatureUsageQuota(SubscriptionTier tier)
      : limits = _limitsFor(tier);

  final Map<ProductFeature, int?> limits;
  final Map<ProductFeature, int> _used = <ProductFeature, int>{};

  int used(ProductFeature feature) => _used[feature] ?? 0;
  int? limit(ProductFeature feature) => limits[feature];

  bool canConsume(ProductFeature feature, {int amount = 1}) {
    if (amount <= 0) return false;
    final max = limit(feature);
    return max == null || used(feature) + amount <= max;
  }

  bool consume(ProductFeature feature, {int amount = 1}) {
    if (!canConsume(feature, amount: amount)) return false;
    _used[feature] = used(feature) + amount;
    return true;
  }

  void reset() => _used.clear();

  static Map<ProductFeature, int?> _limitsFor(SubscriptionTier tier) {
    final limits = <ProductFeature, int?>{
      ProductFeature.smartCompletion: 100,
      ProductFeature.assistantGeneration: 5,
      ProductFeature.cloudBuild: 1,
    };
    if (tier == SubscriptionTier.pro) {
      limits[ProductFeature.smartCompletion] = null;
      limits[ProductFeature.assistantGeneration] = 100;
      limits[ProductFeature.cloudBuild] = 20;
    } else if (tier == SubscriptionTier.team) {
      limits[ProductFeature.smartCompletion] = null;
      limits[ProductFeature.assistantGeneration] = null;
      limits[ProductFeature.cloudBuild] = null;
    }
    return limits;
  }
}
