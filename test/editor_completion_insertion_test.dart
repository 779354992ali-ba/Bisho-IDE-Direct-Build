import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_completion_insertion.dart';

void main() {
  group('EditorCompletionInsertion', () {
    test('replaces the identifier prefix before a collapsed caret', () {
      final result = EditorCompletionInsertion.apply(
        source: 'pri suffix',
        suggestion: 'print',
        selectionBaseOffset: 3,
        selectionExtentOffset: 3,
        selectionIsValid: true,
      );
      expect(result?.text, 'print suffix');
      expect(result?.cursorOffset, 5);
    });

    test('replaces the entire selected range', () {
      final result = EditorCompletionInsertion.apply(
        source: 'before oldName after',
        suggestion: 'newName',
        selectionBaseOffset: 14,
        selectionExtentOffset: 7,
        selectionIsValid: true,
      );
      expect(result?.text, 'before newName after');
      expect(result?.cursorOffset, 14);
    });

    test('places the caret inside inserted function parentheses', () {
      final result = EditorCompletionInsertion.apply(
        source: 'pri',
        suggestion: 'print()',
        selectionBaseOffset: 3,
        selectionExtentOffset: 3,
        selectionIsValid: true,
      );
      expect(result?.text, 'print()');
      expect(result?.cursorOffset, 6);
    });

    test('uses end of document for an invalid selection', () {
      final result = EditorCompletionInsertion.apply(
        source: 'value',
        suggestion: '!',
        selectionBaseOffset: -1,
        selectionExtentOffset: -1,
        selectionIsValid: false,
      );
      expect(result?.text, 'value!');
      expect(result?.cursorOffset, 6);
    });

    test('does not modify text for an empty suggestion', () {
      expect(
        EditorCompletionInsertion.apply(
          source: 'value',
          suggestion: '',
          selectionBaseOffset: 5,
          selectionExtentOffset: 5,
          selectionIsValid: true,
        ),
        isNull,
      );
    });

    test('uses UTF-16 offsets when replacing after a supplementary character', () {
      final result = EditorCompletionInsertion.apply(
        source: '😀 pri',
        suggestion: 'print',
        selectionBaseOffset: 6,
        selectionExtentOffset: 6,
        selectionIsValid: true,
      );
      expect(result?.text, '😀 print');
      expect(result?.cursorOffset, 8);
    });
  });
}
