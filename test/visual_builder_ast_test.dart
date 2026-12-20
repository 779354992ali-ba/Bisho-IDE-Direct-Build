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


  test('round-trips ordered Else If branches and their nested actions', () {
    final document = VisualBuilderAst(
      id: 'branch-flow',
      name: 'Branch flow',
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
                      id: 'decision',
                      type: VisualAstBlockType.ifElse,
                      inputs: const {'condition': 'score >= 90'},
                      children: [
                        VisualAstBlock(
                          id: 'excellent',
                          type: VisualAstBlockType.showMessage,
                          value: 'Excellent',
                        ),
                      ],
                      elseIfBranches: [
                        VisualAstBranch(
                          id: 'branch-1',
                          condition: 'score >= 70',
                          children: [
                            VisualAstBlock(
                              id: 'good',
                              type: VisualAstBlockType.showMessage,
                              value: 'Good',
                            ),
                          ],
                        ),
                        VisualAstBranch(
                          id: 'branch-2',
                          condition: 'score >= 50',
                        ),
                      ],
                      elseChildren: [
                        VisualAstBlock(
                          id: 'retry',
                          type: VisualAstBlockType.showMessage,
                          value: 'Retry',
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

    final decoded = VisualBuilderAst.fromJson(
      jsonDecode(jsonEncode(document.toJson())) as Map<String, Object?>,
    );
    final decision = decoded.screens.single.nodes.single.events.single.blocks.single;
    expect(decision.elseIfBranches.map((branch) => branch.condition),
        ['score >= 70', 'score >= 50']);
    expect(decision.elseIfBranches.first.children.single.value, 'Good');
    expect(decision.elseChildren.single.value, 'Retry');
    expect(decoded.validate(), isEmpty);
  });

  test('reports empty and duplicate Else If branch identifiers', () {
    final document = VisualBuilderAst(
      id: 'invalid-branches',
      name: 'Invalid branches',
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
                      id: 'decision',
                      type: VisualAstBlockType.ifElse,
                      elseIfBranches: [
                        VisualAstBranch(id: 'same', condition: 'x > 1'),
                        VisualAstBranch(id: 'same', condition: '   '),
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
    expect(errors.any((error) => error.contains('duplicate branch id')), isTrue);
    expect(errors.any((error) => error.contains('condition is required')), isTrue);
  });

  test('round-trips the expanded event control block types', () {
    for (final type in [
      VisualAstBlockType.forLoop,
      VisualAstBlockType.whileLoop,
      VisualAstBlockType.forEachLoop,
      VisualAstBlockType.breakLoop,
      VisualAstBlockType.continueLoop,
      VisualAstBlockType.awaitResult,
      VisualAstBlockType.tryCatch,
    ]) {
      final block = VisualAstBlock.fromJson({
        'id': type.name,
        'type': type.name,
      });
      expect(block.type, type);
      expect(block.toJson()['type'], type.name);
    }
  });

  test('rejects event logic nested beyond the safety depth', () {
    VisualAstBlock nested = VisualAstBlock(
      id: 'depth-0',
      type: VisualAstBlockType.showMessage,
    );
    for (var i = 1; i <= 66; i++) {
      nested = VisualAstBlock(
        id: 'depth-$i',
        type: VisualAstBlockType.ifElse,
        children: [nested],
      );
    }
    final document = VisualBuilderAst(
      id: 'deep',
      name: 'Deep',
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
                  blocks: [nested],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    expect(
      document.validate().any((error) => error.contains('maximum visual block nesting depth')),
      isTrue,
    );
  });


  test('round-trips asynchronous success, error and catch action branches', () {
    final asyncBlock = VisualAstBlock(
      id: 'request',
      type: VisualAstBlockType.awaitResult,
      inputs: const {'operation': 'loadProfile', 'resultVariable': 'profile'},
      successChildren: [
        VisualAstBlock(
          id: 'show-profile',
          type: VisualAstBlockType.showMessage,
          value: 'Loaded',
        ),
      ],
      errorChildren: [
        VisualAstBlock(
          id: 'show-error',
          type: VisualAstBlockType.showMessage,
          value: 'Failed',
        ),
      ],
      catchChildren: [
        VisualAstBlock(
          id: 'recover',
          type: VisualAstBlockType.setVariable,
          inputs: const {'name': 'hasError', 'expression': 'true'},
        ),
      ],
    );
    final decoded = VisualAstBlock.fromJson(
      jsonDecode(jsonEncode(asyncBlock.toJson())) as Map<String, Object?>,
    );
    expect(decoded.successChildren.single.value, 'Loaded');
    expect(decoded.errorChildren.single.value, 'Failed');
    expect(decoded.catchChildren.single.type, VisualAstBlockType.setVariable);
  });

  test('validates duplicate IDs inside async and catch branches', () {
    final duplicate = VisualAstBlock(
      id: 'same',
      type: VisualAstBlockType.awaitResult,
      successChildren: [
        VisualAstBlock(id: 'same-child', type: VisualAstBlockType.showMessage),
      ],
      errorChildren: [
        VisualAstBlock(id: 'same-child', type: VisualAstBlockType.showMessage),
      ],
    );
    final document = VisualBuilderAst(
      id: 'async-duplicate',
      name: 'Async duplicate',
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
                  blocks: [duplicate],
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


  test('rejects break and continue outside loops but accepts nested loop controls', () {
    VisualBuilderAst documentWith(VisualAstBlock block) => VisualBuilderAst(
      id: 'loop-validation',
      name: 'Loop validation',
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
                  blocks: [block],
                ),
              ],
            ),
          ],
        ),
      ],
    );

    final outside = documentWith(
      VisualAstBlock(id: 'break-outside', type: VisualAstBlockType.breakLoop),
    );
    expect(outside.validate().any((error) => error.contains('inside a loop')), isTrue);

    final inside = documentWith(
      VisualAstBlock(
        id: 'for-loop',
        type: VisualAstBlockType.forLoop,
        inputs: const {
          'initializer': 'var i = 0',
          'condition': 'i < 3',
          'update': 'i++',
        },
        children: [
          VisualAstBlock(id: 'continue-inside', type: VisualAstBlockType.continueLoop),
          VisualAstBlock(id: 'break-inside', type: VisualAstBlockType.breakLoop),
        ],
      ),
    );
    expect(inside.validate(), isEmpty);
  });

  test('validates loop and async required inputs', () {
    final document = VisualBuilderAst(
      id: 'invalid-control-inputs',
      name: 'Invalid control inputs',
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
                    VisualAstBlock(id: 'for-empty', type: VisualAstBlockType.forLoop),
                    VisualAstBlock(id: 'while-empty', type: VisualAstBlockType.whileLoop),
                    VisualAstBlock(id: 'each-empty', type: VisualAstBlockType.forEachLoop),
                    VisualAstBlock(id: 'await-empty', type: VisualAstBlockType.awaitResult),
                    VisualAstBlock(id: 'try-empty', type: VisualAstBlockType.tryCatch),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    final errors = document.validate();
    expect(errors.where((error) => error.contains('for-loop')), hasLength(3));
    expect(errors.any((error) => error.contains('while-loop condition')), isTrue);
    expect(errors.any((error) => error.contains('for-each iterable')), isTrue);
    expect(errors.any((error) => error.contains('await expression')), isTrue);
    expect(errors.any((error) => error.contains('error variable')), isTrue);
  });

  test('rejects control-flow branches attached to incompatible block types', () {
    final document = VisualBuilderAst(
      id: 'wrong-branches',
      name: 'Wrong branches',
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
                      id: 'message-with-else',
                      type: VisualAstBlockType.showMessage,
                      elseChildren: [
                        VisualAstBlock(id: 'else-message', type: VisualAstBlockType.showMessage),
                      ],
                    ),
                    VisualAstBlock(
                      id: 'http-with-success',
                      type: VisualAstBlockType.httpRequest,
                      successChildren: [
                        VisualAstBlock(id: 'success-message', type: VisualAstBlockType.showMessage),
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
    expect(errors.any((error) => error.contains('only valid on ifElse')), isTrue);
    expect(errors.any((error) => error.contains('only valid on await blocks')), isTrue);
  });


  test('accepts legacy UI event block names and serializes canonical AST names', () {
    const aliases = <String, VisualAstBlockType>{
      'for': VisualAstBlockType.forLoop,
      'while': VisualAstBlockType.whileLoop,
      'forEach': VisualAstBlockType.forEachLoop,
      'break': VisualAstBlockType.breakLoop,
      'continue': VisualAstBlockType.continueLoop,
      'await': VisualAstBlockType.awaitResult,
    };
    for (final entry in aliases.entries) {
      final block = VisualAstBlock.fromJson({
        'id': 'legacy-${entry.key}',
        'type': entry.key,
      });
      expect(block.type, entry.value);
      expect(block.toJson()['type'], entry.value.name);
    }
  });

  test('rejects unknown visual block types with a format error', () {
    expect(
      () => VisualAstBlock.fromJson({'id': 'bad', 'type': 'notARealBlock'}),
      throwsFormatException,
    );
  });

  test('enforces unique identity across blocks and Else If branches', () {
    final document = VisualBuilderAst(
      id: 'cross-identity',
      name: 'Cross identity',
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
                      id: 'shared-id',
                      type: VisualAstBlockType.ifElse,
                      elseIfBranches: [
                        VisualAstBranch(id: 'shared-id', condition: 'ready'),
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
      document.validate().any((error) => error.contains('block/branch id')),
      isTrue,
    );
  });

}

  test('preserves visual function calls separately from raw Dart source records', () {
    final visualCall = VisualAstBlock(
      id: 'visual-call',
      type: VisualAstBlockType.callFunction,
      inputs: const {'name': 'refreshData', 'arguments': 'userId'},
    );
    final sourceCode = VisualAstBlock(
      id: 'source-code',
      type: VisualAstBlockType.callFunction,
      inputs: const {'source': 'counter++;', 'language': 'dart'},
    );

    final restoredVisualCall = VisualAstBlock.fromJson(
      jsonDecode(jsonEncode(visualCall.toJson())) as Map<String, Object?>,
    );
    final restoredSourceCode = VisualAstBlock.fromJson(
      jsonDecode(jsonEncode(sourceCode.toJson())) as Map<String, Object?>,
    );

    expect(restoredVisualCall.type, VisualAstBlockType.callFunction);
    expect(restoredVisualCall.inputs['name'], 'refreshData');
    expect(restoredVisualCall.inputs['arguments'], 'userId');
    expect(restoredSourceCode.inputs['source'], 'counter++;');
    expect(restoredSourceCode.inputs['language'], 'dart');
  });

  test('round-trips Else If and asynchronous branches without losing nested actions', () {
    final block = VisualAstBlock(
      id: 'async-if',
      type: VisualAstBlockType.ifElse,
      children: [
        VisualAstBlock(
          id: 'if-action',
          type: VisualAstBlockType.awaitResult,
          inputs: const {'expression': 'loadUser()'},
          successChildren: [
            VisualAstBlock(
              id: 'success-action',
              type: VisualAstBlockType.callFunction,
              inputs: const {'name': 'showUser', 'arguments': ''},
            ),
          ],
          errorChildren: [
            VisualAstBlock(
              id: 'error-action',
              type: VisualAstBlockType.showMessage,
              inputs: const {'message': 'تعذر التحميل'},
            ),
          ],
        ),
      ],
      elseIfBranches: [
        VisualAstBranch(
          id: 'else-if-branch',
          condition: 'score >= 70',
          children: [
            VisualAstBlock(
              id: 'else-if-action',
              type: VisualAstBlockType.callFunction,
              inputs: const {'name': 'grantBadge'},
            ),
          ],
        ),
      ],
      elseChildren: [
        VisualAstBlock(
          id: 'else-action',
          type: VisualAstBlockType.showMessage,
          inputs: const {'message': 'حاول مجدداً'},
        ),
      ],
    );

    final restored = VisualAstBlock.fromJson(
      jsonDecode(jsonEncode(block.toJson())) as Map<String, Object?>,
    );

    expect(restored.elseIfBranches.single.condition, 'score >= 70');
    expect(restored.elseIfBranches.single.children.single.inputs['name'], 'grantBadge');
    expect(restored.children.single.successChildren.single.id, 'success-action');
    expect(restored.children.single.errorChildren.single.id, 'error-action');
    expect(restored.elseChildren.single.inputs['message'], 'حاول مجدداً');
  });
}
