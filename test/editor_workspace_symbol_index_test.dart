import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_workspace_symbol_index.dart';

void main() {
  group('EditorWorkspaceSymbolIndex', () {
    test('indexes declarations from sibling files in deterministic order', () {
      final result = EditorWorkspaceSymbolIndex.candidates(
        language: 'Dart',
        sources: {
          'lib/zeta.dart': 'class ZetaStore {}',
          'lib/alpha.dart': 'void loadAccount() {}\\nfinal accountName = "A";',
          'README.md': 'class NotSource {}',
        },
      );
      expect(result, ['loadAccount()', 'accountName', 'ZetaStore']);
    });

    test('excludes the active file and unsupported extensions', () {
      final result = EditorWorkspaceSymbolIndex.candidates(
        language: 'Python',
        excludePath: 'src/main.py',
        sources: {
          'src/main.py': 'def active_file(): pass',
          'src/helper.py': 'def helper_file(): pass',
          'src/helper.dart': 'class WrongLanguage {}',
        },
      );
      expect(result, ['helper_file()']);
      expect(result, isNot(contains('active_file()')));
    });

    test('ignores oversized files and caps aggregate source size', () {
      final oversized = List<String>.filled(\n        EditorWorkspaceSymbolIndex.maximumSourceLengthPerFile + 1,\n        'x',\n      ).join();
      final first = 'class FirstType {}';
      final tooMuch = 'class SecondType {}' *
          (EditorWorkspaceSymbolIndex.maximumTotalSourceLength ~/ 18);
      final result = EditorWorkspaceSymbolIndex.candidates(
        language: 'Dart',
        sources: {
          'a.dart': oversized,
          'b.dart': first,
          'c.dart': tooMuch,
        },
      );
      expect(result, contains('FirstType'));
      expect(result, isNot(contains('LastType')));
    });

    test('caps number of indexed files and returned symbols', () {
      final sources = <String, String>{
        for (var i = 0; i < 60; i++) 'lib/file_${i.toString().padLeft(2, '0')}.dart':
          'class Type${i.toString().padLeft(2, '0')} {}',
      };
      final cappedFiles = EditorWorkspaceSymbolIndex.candidates(
        language: 'Dart',
        sources: sources,
      );
      expect(cappedFiles, hasLength(EditorWorkspaceSymbolIndex.maximumFiles));

      final cappedResults = EditorWorkspaceSymbolIndex.candidates(
        language: 'Dart',
        sources: sources,
        maximumResults: 3,
      );
      expect(cappedResults, hasLength(3));
    });

    test('returns no symbols for unknown languages or disabled limits', () {
      expect(
        EditorWorkspaceSymbolIndex.candidates(
          language: 'Unknown',
          sources: {'main.unknown': 'class Example {}'},
        ),
        isEmpty,
      );
      expect(
        EditorWorkspaceSymbolIndex.candidates(
          language: 'Dart',
          sources: {'main.dart': 'class Example {}'},
          maximumResults: 0,
        ),
        isEmpty,
      );
    });
  });
}
