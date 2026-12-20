import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_event_codec.dart';

void main() {
  test('round-trips every legacy control-flow branch through the typed AST', () {
    final legacy = <String, dynamic>{
      'id': 'if-root',
      'type': 'ifElse',
      'inputs': {
        'condition': {
          'id': 'if-condition',
          'type': 'logical',
          'inputs': {
            'left': 'isSignedIn',
            'operator': '&&',
            'right': 'hasPermission',
          },
        },
        'elseBlocks': [
          {
            'id': 'else-action',
            'type': 'showMessage',
            'inputs': {'message': 'رفض الدخول'},
          },
        ],
      },
      'children': [
        {
          'id': 'await-root',
          'type': 'await',
          'inputs': {'expression': 'loadProfile()'},
          'successBlocks': [
            {
              'id': 'success-action',
              'type': 'callFunction',
              'inputs': {'name': 'showProfile', 'arguments': ''},
            },
          ],
          'errorBlocks': [
            {
              'id': 'error-action',
              'type': 'showMessage',
              'inputs': {'message': 'تعذر التحميل'},
            },
          ],
        },
      ],
      'elseIf': [
        {
          'id': 'branch-1',
          'condition': {
            'id': 'branch-condition',
            'type': 'compare',
            'inputs': {'left': 'score', 'operator': '>=', 'right': '70'},
          },
          'children': [
            {
              'id': 'elseif-action',
              'type': 'callFunction',
              'inputs': {'name': 'grantBadge'},
            },
          ],
        },
      ],
      'next': {
        'id': 'try-root',
        'type': 'tryCatch',
        'inputs': {'errorVariable': 'failure'},
        'children': [
          {
            'id': 'try-action',
            'type': 'callFunction',
            'inputs': {'name': 'saveRecord'},
          },
        ],
        'catchBlocks': [
          {
            'id': 'catch-action',
            'type': 'showMessage',
            'inputs': {'message': 'فشل الحفظ'},
          },
        ],
      },
    };

    final ast = VisualBuilderEventCodec.legacyBlockToAst(legacy);
    final restored = VisualBuilderEventCodec.astBlockToLegacyJson(ast);
    final encoded = jsonEncode(restored);
    final decoded = jsonDecode(encoded) as Map<String, dynamic>;

    expect(decoded['elseIf'], hasLength(1));
    expect(
      decoded['elseIf'][0]['condition']['inputs']['expression'],
      '(score >= 70)',
    );
    expect(decoded['inputs']['elseBlocks'][0]['id'], 'else-action');
    expect(decoded['children'][0]['type'], 'await');
    expect(decoded['children'][0]['successBlocks'][0]['inputs']['name'], 'showProfile');
    expect(decoded['children'][0]['errorBlocks'][0]['id'], 'error-action');
    expect(decoded['next']['catchBlocks'][0]['id'], 'catch-action');
    expect(decoded['next']['children'][0]['inputs']['name'], 'saveRecord');
  });

  test('keeps visual callFunction blocks distinct from raw Dart source blocks', () {
    final visual = VisualBuilderEventCodec.legacyBlockToAst({
      'id': 'visual-call',
      'type': 'callFunction',
      'inputs': {'name': 'refreshData', 'arguments': 'userId'},
    });
    final source = VisualBuilderEventCodec.legacyBlockToAst({
      'id': 'raw-source',
      'type': 'callFunction',
      'inputs': {'source': 'counter++;', 'language': 'dart'},
    });

    final restoredVisual = VisualBuilderEventCodec.astBlockToLegacyJson(visual);
    final restoredSource = VisualBuilderEventCodec.astBlockToLegacyJson(source);

    expect(restoredVisual['inputs']['name'], 'refreshData');
    expect(restoredVisual['inputs']['arguments'], 'userId');
    expect(restoredSource['inputs']['source'], 'counter++;');
    expect(restoredSource['inputs']['language'], 'dart');
  });

  test('rejects malformed legacy branch structures instead of silently dropping them', () {
    expect(
      () => VisualBuilderEventCodec.legacyBlockToAst({
        'id': 'bad-if',
        'type': 'ifElse',
        'elseIf': 'not-a-list',
      }),
      throwsFormatException,
    );
    expect(
      () => VisualBuilderEventCodec.legacyBlockToAst({
        'id': 'bad-loop',
        'type': 'while',
        'children': ['not-a-block'],
      }),
      throwsFormatException,
    );
  });
}
