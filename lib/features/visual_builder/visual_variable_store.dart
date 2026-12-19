/// Typed, serializable state used by Visual Builder bindings.
enum VisualVariableType { string, integer, boolean }

class VisualVariable {
  const VisualVariable({
    required this.name,
    required this.type,
    required this.value,
  });

  final String name;
  final VisualVariableType type;
  final Object value;

  Map<String, Object> toJson() => {
        'name': name,
        'type': type.name,
        'value': value,
      };

  static VisualVariable? fromJson(Object? source) {
    if (source is! Map) return null;
    final name = source['name']?.toString() ?? '';
    final rawType = source['type']?.toString() ?? '';
    final typeIndex =
        VisualVariableType.values.indexWhere((candidate) => candidate.name == rawType);
    if (typeIndex < 0) return null;
    final type = VisualVariableType.values[typeIndex];
    final value = _coerce(type, source['value']);
    if (!_isValidName(name) || value == null) return null;
    return VisualVariable(name: name, type: type, value: value);
  }
}

/// In-memory state store with strict identifier and value validation.
class VisualVariableStore {
  final Map<String, VisualVariable> _variables = <String, VisualVariable>{};

  List<VisualVariable> get values =>
      List<VisualVariable>.unmodifiable(_variables.values);

  int get length => _variables.length;

  VisualVariable? operator [](String name) => _variables[name];

  bool contains(String name) => _variables.containsKey(name);

  bool add(
    String name,
    VisualVariableType type, {
    Object? initialValue,
  }) {
    final normalized = name.trim();
    if (!_isValidName(normalized) || _variables.containsKey(normalized)) {
      return false;
    }
    final value = initialValue == null
        ? _defaultValue(type)
        : _coerce(type, initialValue);
    if (value == null) return false;
    _variables[normalized] = VisualVariable(
      name: normalized,
      type: type,
      value: value,
    );
    return true;
  }

  bool setValue(String name, Object? nextValue) {
    final current = _variables[name];
    if (current == null) return false;
    final value = _coerce(current.type, nextValue);
    if (value == null) return false;
    _variables[name] = VisualVariable(
      name: current.name,
      type: current.type,
      value: value,
    );
    return true;
  }

  bool rename(String oldName, String newName) {
    final current = _variables[oldName];
    final normalized = newName.trim();
    if (current == null ||
        !_isValidName(normalized) ||
        (normalized != oldName && _variables.containsKey(normalized))) {
      return false;
    }
    if (normalized == oldName) return true;
    _variables.remove(oldName);
    _variables[normalized] = VisualVariable(
      name: normalized,
      type: current.type,
      value: current.value,
    );
    return true;
  }

  bool remove(String name) => _variables.remove(name) != null;

  String? textValue(String name) {
    final variable = _variables[name];
    return variable?.value.toString();
  }

  bool? booleanValue(String name) {
    final variable = _variables[name];
    if (variable?.type != VisualVariableType.boolean) return null;
    return variable!.value as bool;
  }

  List<Map<String, Object>> toJson() =>
      _variables.values.map((variable) => variable.toJson()).toList();

  void replaceFromJson(Object? source) {
    _variables.clear();
    if (source is! List) return;
    for (final entry in source) {
      final variable = VisualVariable.fromJson(entry);
      if (variable != null && !_variables.containsKey(variable.name)) {
        _variables[variable.name] = variable;
      }
    }
  }
}

bool _isValidName(String name) =>
    RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);

Object? _defaultValue(VisualVariableType type) => switch (type) {
      VisualVariableType.string => '',
      VisualVariableType.integer => 0,
      VisualVariableType.boolean => false,
    };

Object? _coerce(VisualVariableType type, Object? value) {
  if (value == null) return null;
  return switch (type) {
    VisualVariableType.string => value is String ? value : value.toString(),
    VisualVariableType.integer => value is int
        ? value
        : value is num
            ? value == value.toInt()
                ? value.toInt()
                : null
            : int.tryParse(value.toString().trim()),
    VisualVariableType.boolean => value is bool
        ? value
        : value.toString().trim().toLowerCase() == 'true'
            ? true
            : value.toString().trim().toLowerCase() == 'false'
                ? false
                : null,
  };
}
