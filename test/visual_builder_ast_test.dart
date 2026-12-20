import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';

void main() {
  VisualBuilderAst sample() => VisualBuilderAst(
        id: 'shop-app',
        name: 'متجري',
        target: 'flutter',
        screens: [
          VisualAstScreen(
            id: 'home',
            name: 'الرئيسية',
            initial: true,
            nodes: [
              VisualAstNode(
                id: 'root-column',
                type: VisualAstNodeType.column,
                properties: const {'padding': 16, 'mainAxis': 'start'},
                children: [
                  VisualAstNode(
                    id: 'buy-button',
                    type: VisualAstNodeType.button,
                    properties: const {'text': 'اشتر الآن', 'background': '#2563EB'},
                    events: [
                      VisualAstEvent(
                        id: 'tap-event',
                        name: 'onPressed',
                        trigger: 'tap',
                        blocks: [
                          VisualAstBlock(
                            id: 'navigate-block',
                            type: VisualAstBlockType.navigate,
                            inputs: const {'screenId': 'details'},
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          VisualAstScreen(id: 'details', name: 'التفاصيل'),
        ],
        components: [
          VisualAstComponent(
            id: 'primary-button',
            name: 'زر أساسي',
            root: VisualAstNode(
              id: 'component-button-root',
              type: VisualAstNodeType.button,
              properties: const {'text': 'متابعة'},
            ),
          ),
        ],
      );

  test('round-trips nested screens, widget properties, events and blocks', () {
    final document = sample();
    final decoded = VisualBuilderAst.fromJson(
      jsonDecode(jsonEncode(document.toJson())) as Map<String, Object?>,
    );

    expect(decoded.id, 'shop-app');
    expect(decoded.screens, hasLength(2));
    final root = decoded.screens.first.nodes.single;
    expect(root.children.single.type, VisualAstNodeType.button);
    expect(root.children.single.events.single.trigger, 'tap');
    expect(root.children.single.events.single.blocks.single.type,
        VisualAstBlockType.navigate);
    expect(decoded.components.single.root.properties['text'], 'متابعة');
    expect(decoded.validate(), isEmpty);
  });

  test('rejects unknown formats and future schema versions', () {
    expect(
      () => VisualBuilderAst.fromJson({'format': 'other', 'schemaVersion': 1}),
      throwsFormatException,
    );
    expect(
      () => VisualBuilderAst.fromJson({
        ...sample().toJson(),
        'schemaVersion': VisualBuilderAst.currentSchemaVersion + 1,
      }),
      throwsFormatException,
    );
  });

  test('reports duplicate identifiers and missing initial screen', () {
    final document = VisualBuilderAst(
      id: 'invalid',
      name: 'Invalid',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'same',
          name: 'One',
          nodes: [
            VisualAstNode(
              id: 'duplicate-node',
              type: VisualAstNodeType.column,
              children: [
                VisualAstNode(
                  id: 'duplicate-node',
                  type: VisualAstNodeType.text,
                ),
              ],
            ),
          ],
        ),
        VisualAstScreen(id: 'same', name: 'Two'),
      ],
    );

    final errors = document.validate();
    expect(errors, contains('Exactly one initial screen is required.'));
    expect(errors.any((error) => error.contains('duplicate screen id')), isTrue);
    expect(errors.any((error) => error.contains('duplicate-node')), isTrue);
  });

  test('validates block identifiers throughout nested control structures', () {
    final document = VisualBuilderAst(
      id: 'blocks',
      name: 'Blocks',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'main',
          name: 'Main',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'button',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'event',
                  name: 'onPressed',
                  trigger: 'tap',
                  blocks: [
                    VisualAstBlock(
                      id: 'if',
                      type: VisualAstBlockType.ifElse,
                      children: [
                        VisualAstBlock(
                          id: 'if',
                          type: VisualAstBlockType.showMessage,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );

    expect(
      document.validate().any((error) => error.contains('duplicate block id')),
      isTrue,
    );
  });

  test('round-trips Else If branches and validates their nested block identifiers', () {
    final document = VisualBuilderAst(
      id: 'else-if-project',
      name: 'Else If',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'main',
          name: 'Main',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'button',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'tap',
                  name: 'onPressed',
                  trigger: 'tap',
                  blocks: [
                    VisualAstBlock(
                      id: 'if-root',
                      type: VisualAstBlockType.ifElse,
                      elseIfBranches: [
                        VisualAstBranch(
                          id: 'branch-1',
                          condition: 'score >= 70',
                          children: [
                            VisualAstBlock(
                              id: 'branch-message',
                              type: VisualAstBlockType.showMessage,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    final restored = VisualBuilderAst.fromJson(document.toJson());
    final branch = restored.screens.single.nodes.single.events.single.blocks.single.elseIfBranches.single;
    expect(branch.condition, 'score >= 70');
    expect(branch.children.single.id, 'branch-message');
    expect(restored.validate(), isEmpty);
  });

  test('rejects empty Else If branch conditions and duplicate nested block ids', () {
    final document = VisualBuilderAst(
      id: 'invalid-else-if',
      name: 'Invalid',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'main',
          name: 'Main',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'button',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'tap',
                  name: 'onPressed',
                  trigger: 'tap',
                  blocks: [
                    VisualAstBlock(
                      id: 'if-root',
                      type: VisualAstBlockType.ifElse,
                      children: [
                        VisualAstBlock(id: 'duplicate', type: VisualAstBlockType.showMessage),
                      ],
                      elseIfBranches: [
                        VisualAstBranch(
                          id: 'branch-empty',
                          condition: ' ',
                          children: [
                            VisualAstBlock(id: 'duplicate', type: VisualAstBlockType.showMessage),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    final errors = document.validate();
    expect(errors.any((error) => error.contains('condition is required')), isTrue);
    expect(errors.any((error) => error.contains('duplicate block id')), isTrue);
  });

  test('reports duplicate event identifiers across the document', () {
    final document = VisualBuilderAst(
      id: 'events',
      name: 'Events',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'main',
          name: 'Main',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'button-one',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'same-event',
                  name: 'onPressed',
                  trigger: 'tap',
                ),
              ],
            ),
            VisualAstNode(
              id: 'button-two',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'same-event',
                  name: 'onChanged',
                  trigger: 'change',
                ),
              ],
            ),
          ],
        ),
      ],
    );
    expect(
      document.validate().any((error) => error.contains('duplicate event id')),
      isTrue,
    );
  });

  test('imports legacy Else If event blocks and exports compiler-compatible JSON', () {
    final legacy = <String, Object?>{
      'id': 'if-root',
      'type': 'ifElse',
      'inputs': {
        'expression': 'score > 90',
        'elseIfBranches': [
          {
            'condition': {
              'id': 'legacy-condition-1',
              'type': 'condition',
              'inputs': {'expression': 'score >= 70'},
            },
            'children': [
              {
                'id': 'legacy-message-1',
                'type': 'showMessage',
                'inputs': {'message': 'جيد جداً'},
              },
            ],
          },
        ],
      },
      'children': [],
    };

    final block = VisualAstBlock.fromJson(legacy);
    expect(block.elseIfBranches, hasLength(1));
    expect(block.elseIfBranches.single.id, 'legacy-condition-1');
    expect(block.elseIfBranches.single.condition, 'score >= 70');
    expect(block.elseIfBranches.single.children.single.id, 'legacy-message-1');

    final exported = block.toLegacyJson();
    final exportedInputs = Map<String, Object?>.from(exported['inputs'] as Map);
    final exportedBranches = exportedInputs['elseIfBranches'] as List;
    final exportedBranch = Map<String, Object?>.from(exportedBranches.single as Map);
    final exportedCondition = Map<String, Object?>.from(exportedBranch['condition'] as Map);
    final exportedConditionInputs = Map<String, Object?>.from(exportedCondition['inputs'] as Map);
    expect(exportedConditionInputs['expression'], 'score >= 70');
    final exportedBranchInputs = Map<String, Object?>.from(exportedBranch['inputs'] as Map);
    expect(exportedBranchInputs['expression'], 'score >= 70');
    expect((exportedBranch['children'] as List).single, isA<Map>());
    expect(exported.containsKey('elseIfBranches'), isFalse);
  });

  test('rejects duplicate Else If branch identifiers', () {
    final document = VisualBuilderAst(
      id: 'duplicate-branches',
      name: 'Duplicate branches',
      target: 'flutter',
      screens: [
        VisualAstScreen(
          id: 'main',
          name: 'Main',
          initial: true,
          nodes: [
            VisualAstNode(
              id: 'button',
              type: VisualAstNodeType.button,
              events: [
                VisualAstEvent(
                  id: 'tap',
                  name: 'onPressed',
                  trigger: 'tap',
                  blocks: [
                    VisualAstBlock(
                      id: 'if-root',
                      type: VisualAstBlockType.ifElse,
                      elseIfBranches: [
                        VisualAstBranch(id: 'same-branch', condition: 'a > 1'),
                        VisualAstBranch(id: 'same-branch', condition: 'b > 1'),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    expect(
      document.validate().any((error) => error.contains('duplicate branch id')),
      isTrue,
    );
  });

  test('preserves legacy while, forEach, break and continue blocks', () {
    final legacyTypes = ['while', 'forEach', 'break', 'continue'];
    final blocks = legacyTypes.map((type) => VisualAstBlock.fromJson({
      'id': 'block-$type',
      'type': type,
      'inputs': <String, Object?>{},
      'children': <Object?>[],
    })).toList();
    expect(blocks.map((block) => block.type), [
      VisualAstBlockType.whileLoop,
      VisualAstBlockType.forEachLoop,
      VisualAstBlockType.breakLoop,
      VisualAstBlockType.continueLoop,
    ]);
    expect(blocks.map((block) => block.toLegacyJson()['type']), legacyTypes);
    final restored = blocks.map((block) =>
      VisualAstBlock.fromJson(block.toJson())).toList();
    expect(restored.map((block) => block.toLegacyJson()['type']), legacyTypes);
  });

}
