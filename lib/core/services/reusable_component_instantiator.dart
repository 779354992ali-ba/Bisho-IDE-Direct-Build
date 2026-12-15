import 'reusable_component_library.dart';

class ReusableComponentInstantiator {
  const ReusableComponentInstantiator();

  /// Clones a component tree with fresh node IDs and clears screen-specific
  /// navigation targets so inserted components cannot link to stale pages.
  Map<String, dynamic> instantiate(
    ReusableComponent component, {
    required int Function() nextId,
  }) {
    const library = ReusableComponentLibrary();
    library.validate(component);
    dynamic clone(dynamic value) {
      if (value is List) return value.map(clone).toList();
      if (value is Map) {
        final result = <String, dynamic>{};
        for (final entry in value.entries) {
          final key = entry.key.toString();
          if (key == 'id') {
            result[key] = nextId();
          } else if (key == 'actionTargetPageId') {
            result[key] = null;
          } else {
            result[key] = clone(entry.value);
          }
        }
        return result;
      }
      return value;
    }

    final result = clone(component.tree);
    if (result is! Map<String, dynamic>) {
      throw const FormatException('جذر شجرة المكون يجب أن يكون كائناً.');
    }
    return result;
  }
}
