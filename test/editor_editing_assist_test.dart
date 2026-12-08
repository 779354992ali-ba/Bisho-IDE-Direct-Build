import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_editing_assist.dart';

void main() {
  group('EditorEditingAssist', () {
    test('skips an existing closer instead of duplicating it', () {
      final result = EditorEditingAssist.skipExistingClosingDelimiter(
        previousText: '()',
        currentText: '())',
        cursorOffset: 2,
      );
      expect(result, isNotNull);
      expect(result!.text, '()');
      expect(result.cursorOffset, 2);
    });

    test('backspace removes the matching closer with its opener', () {
      final result = EditorEditingAssist.deletePairedOpeningDelimiter(
        previousText: '()',
        currentText: ')',
        cursorOffset: 0,
      );
      expect(result, isNotNull);
      expect(result!.text, '');
      expect(result.cursorOffset, 0);
    });

    test('copies indentation on a normal newline', () {
      final result = EditorEditingAssist.autoIndentNewline(
        previousText: '  print(1);',
        currentText: '  print(1);\n',
        cursorOffset: 12,
      );
      expect(result, isNotNull);
      expect(result!.text, '  print(1);\n  ');
      expect(result.cursorOffset, 14);
    });

    test('indents one level after an opening brace', () {
      final result = EditorEditingAssist.autoIndentNewline(
        previousText: '  {',
        currentText: '  {\n',
        cursorOffset: 4,
      );
      expect(result, isNotNull);
      expect(result!.text, '  {\n    ');
      expect(result.cursorOffset, 8);
    });

    test('creates an inner line and aligns a matching closing brace', () {
      final result = EditorEditingAssist.autoIndentNewline(
        previousText: '{}',
        currentText: '{\n}',
        cursorOffset: 2,
      );
      expect(result, isNotNull);
      expect(result!.text, '{\n  \n}');
      expect(result.cursorOffset, 4);
    });

    test('aligns a typed closing brace with its matching opener', () {
      final result = EditorEditingAssist.alignClosingDelimiter(
        previousText: '  {\n    ',
        currentText: '  {\n    }',
        cursorOffset: 9,
        language: 'Dart',
      );
      expect(result, isNotNull);
      expect(result!.text, '  {\n  }');
      expect(result.cursorOffset, 7);
    });

    test('does not align delimiters typed after code on the same line', () {
      final result = EditorEditingAssist.alignClosingDelimiter(
        previousText: '  {\n    value',
        currentText: '  {\n    value}',
        cursorOffset: 14,
        language: 'Dart',
      );
      expect(result, isNull);
    });

    test('uses the previous caret to skip a closer without scanning the full source', () {
      final prefix = List<String>.filled(20000, 'x').join();
      final result = EditorEditingAssist.skipExistingClosingDelimiter(
        previousText: '${prefix}()',
        currentText: '${prefix}())',
        cursorOffset: prefix.length + 2,
        previousCursorOffset: prefix.length + 1,
      );
      expect(result, isNotNull);
      expect(result!.text, '${prefix}()');
    });

    test('uses the previous caret to remove an automatically paired closer', () {
      final result = EditorEditingAssist.deletePairedOpeningDelimiter(
        previousText: '()',
        currentText: ')',
        cursorOffset: 0,
        previousCursorOffset: 1,
      );
      expect(result, isNotNull);
      expect(result!.text, isEmpty);
    });

    test('uses the previous caret to indent a typed newline', () {
      final result = EditorEditingAssist.autoIndentNewline(
        previousText: '  {',
        currentText: '  {\n',
        cursorOffset: 4,
        previousCursorOffset: 3,
      );
      expect(result, isNotNull);
      expect(result!.text, '  {\n    ');
    });

    test('does not alter a multi-character paste', () {
      final result = EditorEditingAssist.autoIndentNewline(
        previousText: 'abc',
        currentText: 'a\n  bc',
        cursorOffset: 3,
      );
      expect(result, isNull);
    });
  });
}
