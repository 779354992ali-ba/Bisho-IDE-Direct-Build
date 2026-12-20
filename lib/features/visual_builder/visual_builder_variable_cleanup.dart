import 'dart:convert';

/// Removes actions that read or write a deleted visual state variable from
/// every nested event branch. It operates on the designer's persisted JSON
/// representation and deliberately does not depend on compiler/runtime code.
class VisualBuilderVariableCleanup {
  const VisualBuilderVariableCleanup._();

  static final Object _removed = Object();

  static Object? _cleanNestedValue(Object? value, String variableName) {
    if (value is List) {
      return value
          .map((item) => _cleanNestedValue(item, variableName))
          .where((item) => !identical(item, _removed))
          .toList();
    }
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final type = map['type']?.toString();
      final inputs = map['inputs'];
      if ((type == 'setVariable' || type == 'getVariable') &&
          inputs is Map &&
          inputs['name']?.toString() == variableName) {
        return _removed;
      }
      for (final key in map.keys.toList()) {
        final cleaned = _cleanNestedValue(map[key], variableName);
        if (identical(cleaned, _removed)) {
          map.remove(key);
        } else {
          map[key] = cleaned;
        }
      }
      return map;
    }
    return value;
  }

  static List<Map<String, dynamic>> removeActions(
    List<dynamic> source,
    String variableName,
  ) {
    final result = <Map<String, dynamic>>[];
    for (final raw in source) {
      if (raw is! Map) {
        throw const FormatException('Invalid visual event block.');
      }
      final block = Map<String, dynamic>.from(raw);
      final type = block['type']?.toString();
      final inputs = Map<String, dynamic>.from(
        (block['inputs'] as Map?) ?? const <String, dynamic>{},
      );

      if ((type == 'setVariable' || type == 'getVariable') &&
          inputs['name']?.toString() == variableName) {
        continue;
      }

      final cleanedInputs = _cleanNestedValue(inputs, variableName);
      final normalizedInputs = cleanedInputs is Map
          ? Map<String, dynamic>.from(cleanedInputs)
          : <String, dynamic>{};
      // Preserve the persisted shape: don't introduce an empty inputs map
      // on legacy blocks that never had inputs in the first place.
      if (block.containsKey('inputs') || normalizedInputs.isNotEmpty) {
        block['inputs'] = normalizedInputs;
      }
      _cleanBlockChildren(block, variableName);
      result.add(block);
    }
    return result;
  }

  static void _cleanBlockChildren(
    Map<String, dynamic> block,
    String variableName,
  ) {
    const listKeys = <String>[
      'children',
      'elseChildren',
      'elseBlocks',
      'successChildren',
      'successBlocks',
      'errorChildren',
      'errorBlocks',
      'catchChildren',
      'catchBlocks',
    ];

    for (final key in listKeys) {
      final raw = block[key];
      if (raw == null) continue;
      if (raw is! List) {
        throw FormatException('Visual event branch "$key" must be a list.');
      }
      block[key] = removeActions(raw, variableName);
    }

    for (final key in const ['elseIfBranches', 'elseIf']) {
      final raw = block[key];
      if (raw == null) continue;
      if (raw is! List) {
        throw FormatException('Visual event branch "$key" must be a list.');
      }
      block[key] = raw.map((item) {
        if (item is! Map) {
          throw const FormatException('Invalid Else If branch.');
        }
        final branch = Map<String, dynamic>.from(item);
        final children = branch['children'];
        if (children != null) {
          if (children is! List) {
            throw const FormatException('Else If children must be a list.');
          }
          branch['children'] = removeActions(children, variableName);
        }
        final condition = branch['condition'];
        if (condition is Map) {
          final cleanedCondition = removeActions([condition], variableName);
          if (cleanedCondition.isEmpty) {
            branch.remove('condition');
          } else {
            branch['condition'] = cleanedCondition.single;
          }
        }
        return branch;
      }).toList();
    }

    final next = block['next'];
    if (next != null) {
      if (next is! Map) {
        throw const FormatException('A next event block must be an object.');
      }
      final cleaned = removeActions([next], variableName);
      if (cleaned.isEmpty) {
        block.remove('next');
      } else {
        block['next'] = cleaned.single;
      }
    }

    // Some editors persist a variable reference as a nested expression tree.
    // Remove only explicit getVariable/setVariable nodes; arbitrary user
    // expressions are preserved because parsing Dart expressions here would
    // be unsafe and lossy.
    final expression = block['expression'];
    if (expression is Map) {
      final cleaned = removeActions([expression], variableName);
      if (cleaned.isEmpty) {
        block.remove('expression');
      } else {
        block['expression'] = cleaned.single;
      }
    }
  }

  /// Safely decodes, cleans and re-encodes one persisted event list.
  /// Throws on malformed JSON so the caller can discard only the corrupt key.
  static String cleanEventJson(String encoded, String variableName) {
    final decoded = jsonDecode(encoded);
    if (decoded is! List) {
      throw const FormatException('Visual event JSON must be a list.');
    }
    return jsonEncode(removeActions(decoded, variableName));
  }
}
