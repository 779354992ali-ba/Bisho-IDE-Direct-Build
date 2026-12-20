import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_component_library.dart';
import 'package:bisho_ide/features/visual_builder/visual_preview_runtime.dart';

void main() {
  test('saves and reloads an independent versioned component JSON document', () {
    final source = <Map<String, dynamic>>[
      {
        'id': 1,
        'type': 'column',
        'properties': {'text': '', 'textVariable': null, 'visibilityVariable': null},
        'events': <String, String>{},
        'children': [
          {
            'id': 2,
            'type': 'button',
            'properties': {'text': 'حفظ', 'textVariable': null, 'visibilityVariable': null},
            'events': {
              '__visualBlocks_onPressed': jsonEncode([
                {'id': 'block-1', 'type': 'setVariable', 'inputs': {'name': 'isSaved', 'expression': true}},
              ]),
            },
            'children': <dynamic>[],
          },
        ],
      },
    ];
    final encoded = VisualBuilderComponentLibrary.encodeComponent(
      name: 'بطاقة المنتج',
      nodes: source,
      variables: [{'name': 'isSaved', 'type': 'bool', 'value': 'false'}],
    );
    final decoded = VisualBuilderComponentLibrary.decodeComponent(encoded);
    expect(decoded['format'], VisualBuilderComponentLibrary.format);
    expect(decoded['name'], 'بطاقة المنتج');
    expect((decoded['nodes'] as List).length, 1);
    expect((decoded['variables'] as List).single['name'], 'isSaved');
    final stored = VisualBuilderComponentLibrary.writeStored([decoded]);
    expect(VisualBuilderComponentLibrary.readStored(stored).single['name'], 'بطاقة المنتج');
  });

  test('reinserted components receive fresh node, event and variable IDs', () {
    final encoded = VisualBuilderComponentLibrary.encodeComponent(
      name: 'شريط علوي',
      nodes: [
        {
          'id': 1, 'type': 'column',
          'properties': {'text': '', 'actionTargetPageId': 8},
          'events': <String, String>{},
          'children': [
            {
              'id': 2, 'type': 'button',
              'properties': {'text': 'تبديل', 'textVariable': 'isOpen'},
              'events': {
                '__visualBlocks_onPressed': jsonEncode([
                  {'id': 'event-block-1', 'type': 'setVariable', 'inputs': {
                    'name': 'isOpen', 'expression': 'isOpen + 1', 'targetNodeId': 2,
                  }},
                ]),
              },
              'children': <dynamic>[],
            },
          ],
        },
      ],
      variables: [{'name': 'isOpen', 'type': 'int', 'value': '0'}],
    );
    final component = VisualBuilderComponentLibrary.decodeComponent(encoded);
    final first = VisualBuilderComponentLibrary.instantiate(component, firstNodeId: 100, blockIdSeed: 500);
    final second = VisualBuilderComponentLibrary.instantiate(component, firstNodeId: 200, blockIdSeed: 800);
    int childId(Map<String, dynamic> root) => ((root['children'] as List).single as Map)['id'] as int;
    expect(first.nodes.single['id'], 100);
    expect(childId(first.nodes.single), 101);
    expect(second.nodes.single['id'], 200);
    expect(childId(second.nodes.single), 201);
    expect(first.nextNodeId, 102);
    expect(second.nextNodeId, 202);
    expect(first.variables.single['name'], 'isOpen_component_100');
    expect(second.variables.single['name'], 'isOpen_component_200');
    final firstEvent = jsonDecode(((first.nodes.single['children'] as List).single as Map)['events']['__visualBlocks_onPressed'] as String) as List;
    final secondEvent = jsonDecode(((second.nodes.single['children'] as List).single as Map)['events']['__visualBlocks_onPressed'] as String) as List;
    expect(firstEvent.single['id'], isNot(secondEvent.single['id']));
    expect(firstEvent.single['inputs']['name'], 'isOpen_component_100');
    expect(firstEvent.single['inputs']['targetNodeId'], 101);
    expect(firstEvent.single['inputs']['expression'], 'isOpen_component_100 + 1');
    expect(first.nodes.single['properties']['actionTargetPageId'], isNull);
  });

  test('provides six responsive templates with expanded flex sections', () {
    final templates = VisualBuilderComponentLibrary.templates;
    expect(templates.map((item) => item['key']).toSet(), {
      'login', 'profile', 'products', 'settings', 'onboarding', 'stats',
    });
    for (final template in templates) {
      final nodes = template['nodes'] as List;
      var hasExpanded = false;
      void visit(Object? raw) {
        if (raw is! Map) return;
        if (raw['type'] == 'expanded') hasExpanded = true;
        for (final child in (raw['children'] as List? ?? const [])) { visit(child); }
      }
      for (final node in nodes) { visit(node); }
      expect(hasExpanded, isTrue, reason: 'Template ' + template['key'].toString() + ' must use flexible Expanded layout.');
      final component = VisualBuilderComponentLibrary.decodeComponent(jsonEncode({
        'format': VisualBuilderComponentLibrary.format,
        'schemaVersion': VisualBuilderComponentLibrary.schemaVersion,
        'id': 'template-' + template['key'].toString(),
        'name': template['title'],
        'description': template['description'],
        'nodes': nodes,
        'variables': <dynamic>[],
      }));
      expect(component['nodes'], isNotEmpty);
    }
  });

  test('template button actions execute as real AST blocks in live preview runtime', () {
    for (final template in VisualBuilderComponentLibrary.templates) {
      final nodes = template['nodes'] as List;
      final buttonEvents = <List<Map<String, dynamic>>>[];
      void visit(Object? raw) {
        if (raw is! Map) return;
        final events = raw['events'];
        if (events is Map && events['__visualBlocks_onPressed'] is String) {
          final decoded = jsonDecode(events['__visualBlocks_onPressed'] as String);
          if (decoded is List && decoded.isNotEmpty) {
            buttonEvents.add(decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList());
          }
        }
        for (final child in (raw['children'] as List? ?? const [])) { visit(child); }
      }
      for (final node in nodes) { visit(node); }
      expect(buttonEvents, isNotEmpty, reason: 'Template ' + template['key'].toString() + ' must contain a wired action.');
      for (final blocks in buttonEvents) {
        final result = VisualPreviewRuntime().execute(blocks);
        expect(result.steps, greaterThan(0));
        expect(result.messages, isNotEmpty);
      }
    }
  });
  test('migrates legacy saved-widget JSON into the versioned component library', () {
    final legacy = jsonEncode([
      {
        'name': 'Legacy header',
        'nodes': [
          {
            'id': 3,
            'type': 'heading',
            'properties': {'text': 'عنوان قديم'},
            'events': <String, String>{},
            'children': <dynamic>[],
          },
        ],
      },
    ]);
    final migrated = VisualBuilderComponentLibrary.readStored(null, legacyJson: legacy);
    expect(migrated.single['format'], VisualBuilderComponentLibrary.format);
    expect(migrated.single['name'], 'Legacy header');
    expect((migrated.single['nodes'] as List).single['id'], 3);
  });

}
