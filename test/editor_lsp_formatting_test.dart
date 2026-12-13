import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_lsp_formatting.dart';

void main() {
  group('EditorLspFormatting.parse', () {
    test('converts valid multi-line edits to UTF-16 offsets', () {
      const source = 'alpha\n😀beta\nomega';
      final edits = EditorLspFormatting.parse(source, [
        {
          'range': {
            'start': {'line': 0, 'character': 0},
            'end': {'line': 0, 'character': 5},
          },
          'newText': 'first',
        },
        {
          'range': {
            'start': {'line': 1, 'character': 2},
            'end': {'line': 1, 'character': 6},
          },
          'newText': 'second',
        },
      ]);

      expect(edits, isNotNull);
      expect(edits!.map((edit) => (edit.start, edit.end)).toList(),
          [(0, 5), (8, 12)]);
    });

    test('rejects malformed positions instead of clamping to document start', () {
      final edits = EditorLspFormatting.parse('one\ntwo', [
        {
          'range': {
            'start': {'line': '0', 'character': 0},
            'end': {'line': 0, 'character': 1},
          },
          'newText': 'x',
        },
      ]);
      expect(edits, isNull);
    });

    test('rejects out-of-range lines and columns', () {
      for (final position in [
        {'line': 2, 'character': 0},
        {'line': 0, 'character': 4},
        {'line': -1, 'character': 0},
        {'line': 0, 'character': -1},
      ]) {
        expect(
          EditorLspFormatting.parse('one', [
            {
              'range': {'start': position, 'end': position},
              'newText': 'x',
            },
          ]),
          isNull,
        );
      }
    });

    test('rejects overlapping, duplicate, and malformed edits', () {
      final first = {
        'range': {
          'start': {'line': 0, 'character': 0},
          'end': {'line': 0, 'character': 2},
        },
        'newText': 'a',
      };
      final overlap = {
        'range': {
          'start': {'line': 0, 'character': 1},
          'end': {'line': 0, 'character': 3},
        },
        'newText': 'b',
      };
      expect(EditorLspFormatting.parse('abcd', [first, overlap]), isNull);
      expect(EditorLspFormatting.parse('abcd', [first, first]), isNull);
      expect(EditorLspFormatting.parse('abcd', [ {...first, 'newText': 7} ]), isNull);
      expect(EditorLspFormatting.parse('abcd', 'not-an-edit-list'), isNull);
      expect(EditorLspFormatting.parse('abcd', const []), isNull);
    });

    test('accepts adjacent edits and preserves empty insertions at distinct offsets', () {
      final edits = EditorLspFormatting.parse('abcd', [
        {
          'range': {
            'start': {'line': 0, 'character': 0},
            'end': {'line': 0, 'character': 2},
          },
          'newText': 'A',
        },
        {
          'range': {
            'start': {'line': 0, 'character': 2},
            'end': {'line': 0, 'character': 4},
          },
          'newText': 'B',
        },
      ]);
      expect(edits, hasLength(2));
    });
  });
}
