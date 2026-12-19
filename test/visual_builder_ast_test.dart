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

}
