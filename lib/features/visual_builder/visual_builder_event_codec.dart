import 'package:bisho_ide/core/services/visual_builder_ast.dart';

/// Converts the editor's backward-compatible JSON tree to and from the
/// versioned AST representation without dropping control-flow branches.
class VisualBuilderEventCodec {
  const VisualBuilderEventCodec._();

  static String _conditionExpression(Object? raw) {
    if (raw is! Map) return raw?.toString() ?? 'false';
    final value = Map<String, dynamic>.from(raw);
    final inputs = Map<String, dynamic>.from(
      (value['inputs'] as Map?) ?? const <String, dynamic>{},
    );
    switch (value['type']) {
      case 'literal':
        return inputs['value'] == true ? 'true' : 'false';
      case 'compare':
        final operator = inputs['operator']?.toString() ?? '==';
        final left = _conditionExpression(inputs['left']);
        final right = _conditionExpression(inputs['right']);
        return '($left $operator $right)';
      case 'logical':
        final operator = inputs['operator']?.toString() ?? '&&';
        final left = _conditionExpression(inputs['left']);
        final right = _conditionExpression(inputs['right']);
        return '($left $operator $right)';
      case 'condition':
        return inputs['expression']?.toString() ?? 'false';
      case 'expression':
        return inputs['value']?.toString() ?? 'false';
      default:
        throw FormatException('Unknown legacy condition type: ${value['type']}');
    }
  }

  static List<Map<String, Object?>> _blocks(Object? raw) {
    if (raw == null) return <Map<String, Object?>>[];
    if (raw is! List) {
      throw const FormatException('A visual event branch must contain a list.');
    }
    return raw.map((item) {
      if (item is! Map) {
        throw const FormatException('A visual event branch contains an invalid block.');
      }
      return legacyBlockToAstJson(Map<String, dynamic>.from(item));
    }).toList();
  }

  /// Normalizes one legacy editor block into the canonical AST JSON shape.
  static Map<String, Object?> legacyBlockToAstJson(Map<String, dynamic> raw) {
    final result = Map<String, Object?>.from(raw);
    final inputs = Map<String, Object?>.from(
      (raw['inputs'] as Map?) ?? const <String, Object?>{},
    );
    result['inputs'] = inputs;
    result['children'] = _blocks(raw['children']);

    final legacyElse = inputs.remove('elseBlocks');
    final canonicalElse = raw['elseChildren'];
    final elseChildren = canonicalElse is List
        ? _blocks(canonicalElse)
        : _blocks(legacyElse);
    if (elseChildren.isNotEmpty) result['elseChildren'] = elseChildren;
    else result.remove('elseChildren');

    final rawElseIf = raw['elseIfBranches'] ?? raw['elseIf'];
    if (rawElseIf != null) {
      if (rawElseIf is! List) {
        throw const FormatException('Else If branches must be a list.');
      }
      result['elseIfBranches'] = rawElseIf.map((item) {
        if (item is! Map) {
          throw const FormatException('An Else If branch is invalid.');
        }
        final branch = Map<String, dynamic>.from(item);
        return <String, Object?>{
          'id': branch['id']?.toString() ?? '',
          'condition': _conditionExpression(branch['condition']),
          'children': _blocks(branch['children']),
        };
      }).toList();
    }
    result.remove('elseIf');

    for (final entry in const {
      'successChildren': 'successBlocks',
      'errorChildren': 'errorBlocks',
      'catchChildren': 'catchBlocks',
    }.entries) {
      final rawChildren = raw[entry.key] ?? raw[entry.value];
      final converted = _blocks(rawChildren);
      if (converted.isNotEmpty) {
        result[entry.key] = converted;
      } else {
        result.remove(entry.key);
      }
      result.remove(entry.value);
    }

    final next = raw['next'];
    if (next is Map) {
      result['next'] = legacyBlockToAstJson(Map<String, dynamic>.from(next));
    } else {
      result.remove('next');
    }
    return result;
  }

  static VisualAstBlock legacyBlockToAst(Map<String, dynamic> raw) =>
      VisualAstBlock.fromJson(legacyBlockToAstJson(raw));

  /// Converts canonical AST JSON back into the legacy event editor format.
  static Map<String, dynamic> astBlockToLegacyJson(VisualAstBlock block) {
    final result = Map<String, dynamic>.from(block.toJson());
    // Keep the editor/compiler's established legacy action names stable.
    result['type'] = switch (block.type) {
      VisualAstBlockType.forLoop => 'for',
      VisualAstBlockType.whileLoop => 'while',
      VisualAstBlockType.forEachLoop => 'forEach',
      VisualAstBlockType.breakLoop => 'break',
      VisualAstBlockType.continueLoop => 'continue',
      VisualAstBlockType.awaitResult => 'await',
      _ => block.type.name,
    };
    result['children'] = block.children
        .map(astBlockToLegacyJson)
        .toList();

    final inputs = Map<String, dynamic>.from(block.inputs);
    if (block.elseChildren.isNotEmpty) {
      inputs['elseBlocks'] = block.elseChildren
          .map(astBlockToLegacyJson)
          .toList();
    }
    result['inputs'] = inputs;

    if (block.elseIfBranches.isNotEmpty) {
      result['elseIf'] = block.elseIfBranches.map((branch) => {
        'id': branch.id,
        'condition': {
          'id': 'condition-${branch.id}',
          'type': 'condition',
          'inputs': {'expression': branch.condition},
        },
        'children': branch.children.map(astBlockToLegacyJson).toList(),
      }).toList();
    }
    if (block.successChildren.isNotEmpty) {
      result['successBlocks'] = block.successChildren
          .map(astBlockToLegacyJson)
          .toList();
    }
    if (block.errorChildren.isNotEmpty) {
      result['errorBlocks'] = block.errorChildren
          .map(astBlockToLegacyJson)
          .toList();
    }
    if (block.catchChildren.isNotEmpty) {
      result['catchBlocks'] = block.catchChildren
          .map(astBlockToLegacyJson)
          .toList();
    }

    result.remove('elseIfBranches');
    result.remove('elseChildren');
    result.remove('successChildren');
    result.remove('errorChildren');
    result.remove('catchChildren');
    if (block.next != null) {
      result['next'] = astBlockToLegacyJson(block.next!);
    } else {
      result.remove('next');
    }
    return result;
  }
}
