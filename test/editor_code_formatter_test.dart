import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_code_formatter.dart';

void main() {
  group('EditorCodeFormatter', () {
    test('pretty prints valid JSON in one operation', () {
      final result = EditorCodeFormatter.format('{"name":"Bisho","items":[1,2]}', 'JSON');
      expect(result.changed, isTrue);
      expect(result.usedLanguageFormatter, isTrue);
      expect(result.text, contains('\n  "name": "Bisho"'));
      expect(result.message, contains('JSON'));
    });

    test('does not replace invalid JSON', () {
      const source = '{"name": }';
      final result = EditorCodeFormatter.format(source, 'JSON');
      expect(result.changed, isFalse);
      expect(result.text, source);
      expect(result.message, contains('تعذر التنسيق'));
    });

    test('formats XML using the XML parser', () {
      final result = EditorCodeFormatter.format('<root><item>one</item></root>', 'XML');
      expect(result.changed, isTrue);
      expect(result.usedLanguageFormatter, isTrue);
      expect(result.text, contains('\n'));
    });

    test('uses whitespace-only cleanup for languages without a formatter', () {
      final result = EditorCodeFormatter.format('print("ok");   \r\n\r\n', 'Dart');
      expect(result.changed, isTrue);
      expect(result.usedLanguageFormatter, isFalse);
      expect(result.text, 'print("ok");\n');
      expect(result.message, contains('فقط'));
    });

    test('maps cursor by logical line and column', () {
      expect(
        EditorCodeFormatter.mapOffsetByLineColumn('one\ntwo', 'one\nsecond', 5),
        5,
      );
    });
  });
}
