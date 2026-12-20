import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';

void main() {
  VisualBuilderAst buildNestedDocument() {
    final request = VisualAstBlock(
      id: 'async-request',
      type: VisualAstBlockType.awaitResult,
      inputs: const {
        'expression': 'loadProfile()',
        'resultVariable': 'profile',
      },
      successChildren: [
        VisualAstBlock(
          id: 'async-success',
          type: VisualAstBlockType.setVariable,
          inputs: const {
            'name': 'profileLoaded',
            'expression': 'true',
          },
        ),
      ],
      errorChildren: [
        VisualAstBlock(
          id: 'async-error',
          type: VisualAstBlockType.setVariable,
          inputs: const {
            'name': 'profileLoaded',
            'expression': 'false',
          },
        ),
      ],
    );

    final condition = VisualAstBlock(
      id: 'if-profile-ready',
      type: VisualAstBlockType.ifElse,
      value: 'profileLoaded == true',
      inputs: const {'condition': 'profileLoaded == true'},
      children: [request],
      elseChildren: [
        VisualAstBlock(
          id: 'else-message',
          type: VisualAstBlockType.showMessage,
          inputs: const {'message': 'Profile is not ready'},
        ),
      ],
    );

    final loop = VisualAstBlock(
      id: 'for-retry',
      type: VisualAstBlockType.forLoop,
      inputs: const {
        'initializer': 'var attempt = 0',
        'condition': 'attempt < 5',
        'update': 'attempt++',
      },
      children: [condition],
    );

    return VisualBuilderAst(
      id: 'phase-one-integrity',
      name: 'Phase 1 integrity',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'home-screen',
          name: 'Home',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'profile-button',
              type: VisualAstNodeType.button,
              properties: const {
                'text': 'Load profile',
                'textVariable': 'buttonLabel',
              },
              events: [
                VisualAstEvent(
                  id: 'tap-profile',
                  name: 'onPressed',
                  trigger: 'tap',
                  blocks: [loop],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Set<String> collectAllIds(Map<String, dynamic> json) {
    final ids = <String>{};

    void visit(Object? value) {
      if (value is Map) {
        final id = value['id'];
        if (id is String) ids.add(id);
        for (final child in value.values) {
          visit(child);
        }
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(json);
    return ids;
  }

  test('builds a loop > if/else > async success/error event tree', () {
    final document = buildNestedDocument();

    expect(document.validate(), isEmpty);

    final button = document.screens.single.nodes.single;
    final loop = button.events.single.blocks.single;
    expect(loop.type, VisualAstBlockType.forLoop);

    final conditional = loop.children.single;
    expect(conditional.type, VisualAstBlockType.ifElse);

    final asyncBlock = conditional.children.single;
    expect(asyncBlock.type, VisualAstBlockType.awaitResult);
    expect(asyncBlock.successChildren.single.id, 'async-success');
    expect(asyncBlock.errorChildren.single.id, 'async-error');
  });

  test('JSON serialization restores every ID and every field exactly', () {
    final original = buildNestedDocument();
    final originalJson = original.toJson();
    final encoded = jsonEncode(originalJson);
    final decodedJson = jsonDecode(encoded) as Map<String, dynamic>;
    final restored = VisualBuilderAst.fromJson(
      Map<String, Object?>.from(decodedJson),
    );

    expect(restored.toJson(), equals(originalJson));
    expect(
      collectAllIds(Map<String, dynamic>.from(restored.toJson())),
      equals(collectAllIds(Map<String, dynamic>.from(originalJson))),
    );
    expect(restored.validate(), isEmpty);
  });

  test('removing a widget that references a variable leaves a valid AST', () {
    final original = buildNestedDocument();
    final originalNode = original.screens.single.nodes.single;

    // The visual node has a variable binding, and its event tree references
    // variables too. Removing the owning node must remove the whole subtree
    // from the serialized document rather than leaving dangling AST children.
    expect(originalNode.properties['textVariable'], 'buttonLabel');

    final reduced = VisualBuilderAst(
      id: original.id,
      name: original.name,
      target: original.target,
      schemaVersion: original.schemaVersion,
      components: original.components,
      screens: [
        VisualAstScreen(
          id: original.screens.single.id,
          name: original.screens.single.name,
          initial: true,
          nodes: original.screens.single.nodes
              .where((node) => node.id != 'profile-button')
              .toList(),
        ),
      ],
    );

    expect(() => reduced.toJson(), returnsNormally);
    expect(reduced.screens.single.nodes, isEmpty);
    expect(reduced.validate(), isEmpty);

    final restored = VisualBuilderAst.fromJson(
      Map<String, Object?>.from(
        jsonDecode(jsonEncode(reduced.toJson())) as Map,
      ),
    );
    expect(restored.screens.single.nodes, isEmpty);
    expect(
      collectAllIds(Map<String, dynamic>.from(restored.toJson()))
          .contains('tap-profile'),
      isFalse,
    );
  });

  test('missing variable binding is treated as data, not a null dereference', () {
    final block = VisualAstBlock(
      id: 'read-removed-variable',
      type: VisualAstBlockType.getVariable,
      inputs: const {'name': 'deletedVariable'},
    );

    expect(
      () => VisualAstBlock.fromJson(
        Map<String, Object?>.from(
          jsonDecode(jsonEncode(block.toJson())) as Map,
        ),
      ),
      returnsNormally,
    );
    expect(block.inputs['name'], 'deletedVariable');
  });
}
