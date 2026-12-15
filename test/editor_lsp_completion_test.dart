import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_lsp_completion.dart';

void main() {
  group('EditorLspCompletion', () {
    Map<String, Object?> item(
      String label, {
      String? insertText,
      String? newText,
      String? sortText,
    }) => <String, Object?>{
      'label': label,
      if (insertText != null) 'insertText': insertText,
      if (newText != null)
        'textEdit': <String, Object?>{'newText': newText},
      if (sortText != null) 'sortText': sortText,
    };

    test('accepts both CompletionList and legacy item arrays', () {
      expect(
        EditorLspCompletion.candidates(<String, Object?>{
          'isIncomplete': true,
          'items': <Object?>[item('print')],
        }),
        <String>['print'],
      );
      expect(
        EditorLspCompletion.candidates(<String, Object?>{
          'value': <Object?>[item('wrapped')],
        }),
        <String>['wrapped'],
      );
      expect(
        EditorLspCompletion.candidates(<Object?>[item('return')]),
        <String>['return'],
      );
    });

    test('prefers insertText and falls back to label safely', () {
      expect(
        EditorLspCompletion.candidates(<Object?>[
          item('display label', insertText: 'inserted'),
          item('edited label', newText: 'unsafe-range-edit'),
          item('plain label'),
        ]),
        <String>['inserted', 'edited label', 'plain label'],
      );
    });

    test('removes snippet placeholders without leaving LSP markers', () {
      expect(
        EditorLspCompletion.candidates(<Object?>[
          item('method', insertText: r'method(${1:value}, ${2})${0}'),
          item('simple', insertText: r'simple$1'),
        ]),
        <String>['method(value, )', 'simple'],
      );
    });

    test('sorts by sortText, removes duplicates, and respects the limit', () {
      expect(
        EditorLspCompletion.candidates(<Object?>[
          item('later', sortText: 'z'),
          item('first', sortText: 'a'),
          item('duplicate', insertText: 'first', sortText: 'b'),
          item('middle', sortText: 'm'),
        ], maximumResults: 2),
        <String>['first', 'middle'],
      );
    });

    test('ignores malformed entries and empty responses', () {
      expect(
        EditorLspCompletion.candidates(<Object?>[
          null,
          <String, Object?>{'label': 42},
          item('   '),
          item('valid'),
        ]),
        <String>['valid'],
      );
      expect(EditorLspCompletion.candidates(null), isEmpty);
      expect(EditorLspCompletion.candidates(<Object?>[item('x')], maximumResults: 0), isEmpty);
    });
  });
}
