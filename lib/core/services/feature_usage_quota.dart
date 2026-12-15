import 'feature_entitlements.dart';

/// Usage accounting kept separate from feature access.
///
/// Every feature is unlimited in the current free release. The nullable limit
/// map is intentionally retained as the extension point for future plans.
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

  /// Null means unlimited. Add plan-specific values here when subscriptions
  /// are introduced; no feature implementation needs to change.
  static Map<ProductFeature, int?> _limitsFor(SubscriptionTier tier) =>
      <ProductFeature, int?>{
        for (final feature in ProductFeature.values) feature: null,
      };
}
