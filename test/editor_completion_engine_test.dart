import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_completion_engine.dart';

void main() {
  group('EditorCompletionEngine', () {
    test('puts prefix matches before inner substring matches', () {
      final result = EditorCompletionEngine.rank(
        language: 'JavaScript',
        prefix: 'con',
        snippets: ['function ', 'console.log()', 'const '],
      );
      expect(result.first, 'console.log()');
      expect(result, contains('const '));
    });

    test('prioritizes contextual snippets over generic keywords on ties', () {
      final result = EditorCompletionEngine.rank(
        language: 'JavaScript',
        prefix: 'con',
        snippets: ['console.log()', 'const '],
      );
      expect(result.first, 'console.log()');
      expect(result, contains('const'));
    });

    test('includes language keywords and supplied snippets', () {
      final result = EditorCompletionEngine.rank(
        language: 'Python',
        prefix: 'def',
        snippets: ['print()', 'def '],
      );
      expect(result, contains('def'));
      expect(result, contains('def '));
      expect(result, isNot(contains('print()')));
    });

    test('matches camelCase and snake_case word initials', () {
      final camelCase = EditorCompletionEngine.rank(
        language: 'JavaScript',
        prefix: 'cl',
        snippets: ['createLayout', 'clearCache', 'closeFile'],
      );
      expect(camelCase, contains('createLayout'));
      expect(camelCase, contains('clearCache'));
      expect(camelCase, contains('closeFile'));

      final snakeCase = EditorCompletionEngine.rank(
        language: 'Python',
        prefix: 'lf',
        snippets: ['load_file', 'list_files'],
      );
      expect(snakeCase, contains('load_file'));
    });

    test('supports subsequence matching when no direct match exists', () {
      final result = EditorCompletionEngine.rank(
        language: 'CSS',
        prefix: 'dsp',
        snippets: const [],
      );
      expect(result, contains('display'));
    });

    test('returns all unique options when prefix is empty', () {
      final result = EditorCompletionEngine.rank(
        language: 'Dart',
        prefix: '',
        snippets: ['class ', 'CUSTOM'],
      );
      expect(result.where((item) => item.toLowerCase() == 'class'), hasLength(1));
      expect(result, contains('CUSTOM'));
    });

    test('offers language keywords for additional supported runtimes', () {
      const expected = <String, List<String>>{
        'Java': ['class', 'public', 'switch'],
        'Kotlin': ['fun', 'val', 'when'],
        'Swift': ['func', 'guard', 'struct'],
        'C': ['int', 'typedef', 'while'],
        'C++': ['template', 'constexpr', 'namespace'],
        'C#': ['async', 'record', 'using'],
        'Go': ['func', 'package', 'defer'],
        'Rust': ['fn', 'match', 'impl'],
        'PHP': ['function', 'namespace', 'echo'],
        'Ruby': ['def', 'module', 'yield'],
        'Bash': ['function', 'export', 'done'],
        'PowerShell': ['param', 'foreach', 'function'],
        'Lua': ['local', 'function', 'repeat'],
        'Haskell': ['module', 'where', 'deriving'],
      };
      for (final entry in expected.entries) {
        final result = EditorCompletionEngine.rank(
          language: entry.key,
          prefix: '',
          snippets: const [],
          maximumResults: 100,
        );
        expect(result, containsAll(entry.value), reason: entry.key);
      }
    });

    test('extracts project identifiers but skips strings and comments', () {
      final result = EditorCompletionEngine.identifiersIn(
        'final customerName = "hiddenString";\n// hiddenComment\nvoid greetCustomer() { print(customerName); }',
        language: 'Dart',
      );
      expect(result, contains('customerName'));
      expect(result, contains('greetCustomer'));
      expect(result, isNot(contains('hiddenString')));
      expect(result, isNot(contains('hiddenComment')));
    });

    test('handles Python triple-quoted strings and SQL line comments', () {
      final python = EditorCompletionEngine.identifiersIn(
        '"""hiddenName\nmoreHidden"""\nvisibleName = 1',
        language: 'Python',
      );
      expect(python, contains('visibleName'));
      expect(python, isNot(contains('hiddenName')));

      final sql = EditorCompletionEngine.identifiersIn(
        'SELECT customer_id FROM customers -- hiddenColumn\nWHERE active = 1',
        language: 'SQL',
      );
      expect(sql, contains('customer_id'));
      expect(sql, isNot(contains('hiddenColumn')));
    });

    test('suggests declared functions as calls and variables by name', () {
      final result = EditorCompletionEngine.declarationCandidates(
        'final customerName = "Bisho";\n'
        'void greetCustomer() {}\n'
        'class ProjectStore {}\n'
        'def load_project():\n    pass\n',
        language: 'Dart',
      );
      expect(result, contains('customerName'));
      expect(result, contains('greetCustomer()'));
      expect(result, contains('ProjectStore'));
    });

    test('suggests receiver members for common APIs', () {
      expect(
        EditorCompletionEngine.contextualCandidates(
          receiver: 'console',
          language: 'JavaScript',
        ),
        containsAll(['log()', 'warn()', 'error()']),
      );
      expect(
        EditorCompletionEngine.contextualCandidates(
          receiver: 'Colors',
          language: 'Dart',
        ),
        containsAll(['red', 'blue', 'amber']),
      );
    });

    test('does not suggest members for unknown or incompatible receivers', () {
      expect(
        EditorCompletionEngine.contextualCandidates(
          receiver: 'unknownObject',
          language: 'Dart',
        ),
        isEmpty,
      );
      expect(
        EditorCompletionEngine.contextualCandidates(
          receiver: 'Colors',
          language: 'JavaScript',
        ),
        isEmpty,
      );
    });

    test('limits returned completion results', () {
      final result = EditorCompletionEngine.rank(
        language: 'Python',
        prefix: '',
        snippets: const ['customOne', 'customTwo'],
        maximumResults: 3,
      );
      expect(result, hasLength(3));
    });

    test('does not return unrelated options for an unmatched prefix', () {
      final result = EditorCompletionEngine.rank(
        language: 'JavaScript',
        prefix: 'zzq',
        snippets: ['console.log()', 'function '],
      );
      expect(result, isEmpty);
    });
  });
}
