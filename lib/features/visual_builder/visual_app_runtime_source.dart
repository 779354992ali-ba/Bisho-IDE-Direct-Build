/// Source template copied into every generated Flutter project.
class VisualAppRuntimeSource {
  const VisualAppRuntimeSource();

  static const String generatedSource = r'''import 'package:flutter/foundation.dart';

/// Shared application state used by every generated screen.
class VisualAppState extends ChangeNotifier {
  final Map<String, Object?> _values = <String, Object?>{};
  final Map<String, ValueNotifier<Object?>> _keyNotifiers = <String, ValueNotifier<Object?>>{};

  ValueListenable<Object?> listenable(String key, {Object? fallback}) {
    if (key.trim().isEmpty) throw ArgumentError.value(key, 'key', 'State keys cannot be empty.');
    return _keyNotifiers.putIfAbsent(key, () => ValueNotifier<Object?>(_values.containsKey(key) ? _values[key] : fallback));
  }

  T read<T>(String key, T fallback) {
    final value = _values[key];
    if (value is T) return value;
    if (T == int && value is num) return value.toInt() as T;
    if (T == double && value is num) return value.toDouble() as T;
    if (T == String && value != null) return value.toString() as T;
    if (T == bool && value is String) {
      return (value.toLowerCase() == 'true') as T;
    }
    return fallback;
  }

  Object? operator [](String key) => _values[key];

  void write(String key, Object? value) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'State keys cannot be empty.');
    }
    if (_values.containsKey(key) && _values[key] == value) return;
    _values[key] = value;
    _keyNotifiers[key]?.value = value;
    notifyListeners();
  }

  bool contains(String key) => _values.containsKey(key);

  bool remove(String key) {
    if (!_values.containsKey(key)) return false;
    _values.remove(key);
    _keyNotifiers[key]?.value = null;
    notifyListeners();
    return true;
  }

  Map<String, Object?> snapshot() =>
      Map<String, Object?>.unmodifiable(_values);

  void replaceAll(Map<String, Object?> values) {
    _values
      ..clear()
      ..addAll(values);
    for (final entry in _keyNotifiers.entries) { entry.value.value = _values[entry.key]; }
    notifyListeners();
  }

  @override
  void dispose() {
    _values.clear();
    for (final notifier in _keyNotifiers.values) { notifier.dispose(); }
    _keyNotifiers.clear();
    super.dispose();
  }
}
''';
}
