import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_variable_cleanup.dart';

// Regression suite for recursive deletion of variable references.
void main() {
  test('removes deleted variable actions recursively from every branch', () {
    final source = <dynamic>[
      {
        'id': 'loop',
        'type': 'for',
        'inputs': {'condition': 'i < 3'},
        'children': [
          {
            'id': 'if',
            'type': 'ifElse',
            'children': [
              {
                'id': 'async',
                'type': 'await',
                'successBlocks': [
                  {
                    'id': 'write-success',
                    'type': 'setVariable',
                    'inputs': {'name': 'profile', 'expression': 'value'},
                  },
                  {
                    'id': 'keep-success',
                    'type': 'showMessage',
                    'inputs': {'message': 'done'},
                  },
                ],
                'errorBlocks': [
                  {
                    'id': 'read-error',
                    'type': 'getVariable',
                    'inputs': {'name': 'profile'},
                  },
                  {
                    'id': 'keep-error',
                    'type': 'showMessage',
                    'inputs': {'message': 'failed'},
                  },
                ],
              },
            ],
            'elseIf': [
              {
                'id': 'else-if-branch',
                'condition': {
                  'id': 'condition-profile',
                  'type': 'getVariable',
                  'inputs': {'name': 'profile'},
                },
                'children': [
                  {
                    'id': 'write-elseif',
                    'type': 'setVariable',
                    'inputs': {'name': 'profile', 'expression': 'x'},
                  },
                ],
              },
            ],
            'elseBlocks': [
              {
                'id': 'write-else',
                'type': 'setVariable',
                'inputs': {'name': 'profile', 'expression': 'false'},
              },
            ],
          },
        ],
        'next': {
          'id': 'write-next',
          'type': 'setVariable',
          'inputs': {'name': 'profile', 'expression': 'null'},
        },
      },
      {
        'id': 'keep-root',
        'type': 'showMessage',
        'inputs': {'message': 'still here'},
      },
    ];

    final cleaned = VisualBuilderVariableCleanup.removeActions(source, 'profile');
    final encoded = jsonEncode(cleaned);
    final restored = jsonDecode(encoded) as List<dynamic>;

    expect(encoded, isNot(contains('write-success')));
    expect(encoded, isNot(contains('read-error')));
    expect(encoded, isNot(contains('write-elseif')));
    expect(encoded, isNot(contains('write-else')));
    expect(encoded, isNot(contains('write-next')));
    expect(encoded, contains('keep-success'));
    expect(encoded, contains('keep-error'));
    expect(encoded, contains('keep-root'));
    expect(restored, hasLength(2));
  });

  test('preserves unrelated variables and non-variable blocks', () {
    final cleaned = VisualBuilderVariableCleanup.removeActions([
      {
        'id': 'write-other',
        'type': 'setVariable',
        'inputs': {'name': 'counter', 'expression': 'counter + 1'},
      },
      {
        'id': 'write-target',
        'type': 'setVariable',
        'inputs': {'name': 'profile', 'expression': 'null'},
      },
    ], 'profile');

    expect(cleaned, hasLength(1));
    expect(cleaned.single['id'], 'write-other');
  });

  test('removes variable reads embedded in condition expression inputs', () {
    final cleaned = VisualBuilderVariableCleanup.removeActions([
      {
        'id': 'if-condition',
        'type': 'ifElse',
        'inputs': {
          'condition': {
            'id': 'read-profile',
            'type': 'getVariable',
            'inputs': {'name': 'profile'},
          },
          'fallback': 'true',
        },
        'children': [],
      },
    ], 'profile');

    final inputs = cleaned.single['inputs'] as Map<String, dynamic>;
    expect(inputs.containsKey('condition'), isFalse);
    expect(inputs['fallback'], 'true');
  });

  test('malformed event JSON is reported for safe caller cleanup', () {
    expect(
      () => VisualBuilderVariableCleanup.cleanEventJson('{broken', 'profile'),
      throwsFormatException,
    );
  });

  test('event JSON round trip preserves unrelated branch data', () {
    final source = jsonEncode([
      {
        'id': 'root',
        'type': 'ifElse',
        'children': [
          {
            'id': 'keep',
            'type': 'showMessage',
            'inputs': {'message': 'hello'},
          },
        ],
      },
    ]);

    final cleaned = VisualBuilderVariableCleanup.cleanEventJson(source, 'missing');
    expect(jsonDecode(cleaned), equals(jsonDecode(source)));
  });
}
