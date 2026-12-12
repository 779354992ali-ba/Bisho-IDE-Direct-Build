import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/editor_lsp_diagnostics.dart';

void main() {
  group('EditorLspDiagnostics', () {
    Map<String, Object?> notification({
      Object? version = 4,
      Object? diagnostics = const <Object?>[],
      String uri = 'file:///workspace/project/main.dart',
    }) => <String, Object?>{
      'uri': uri,
      if (version != null) 'version': version,
      'diagnostics': diagnostics,
    };

    Map<String, Object?> diagnostic(int line, int character, String message) =>
        <String, Object?>{
          'range': <String, Object?>{
            'start': <String, Object?>{
              'line': line,
              'character': character,
            },
          },
          'message': message,
        };

    test('accepts diagnostics for the current document version', () {
      final result = EditorLspDiagnostics.parse(
        params: notification(diagnostics: <Object?>[diagnostic(0, 2, 'issue')]),
        documentUri: 'file:///workspace/project/main.dart',
        currentVersion: 4,
        source: 'abcdef',
      );
      expect(result, hasLength(1));
      expect(result!.single.offset, 2);
      expect(result.single.message, 'issue');
    });

    test('rejects stale, fractional, and non-numeric document versions', () {
      for (final version in <Object?>[3, 4.5, '4', true]) {
        final result = EditorLspDiagnostics.parse(
          params: notification(version: version),
          documentUri: 'file:///workspace/project/main.dart',
          currentVersion: 4,
          source: 'text',
        );
        expect(result, isNull, reason: 'version=$version');
      }
    });

    test('accepts unversioned notifications as allowed by LSP', () {
      final result = EditorLspDiagnostics.parse(
        params: notification(version: null),
        documentUri: 'file:///workspace/project/main.dart',
        currentVersion: 4,
        source: 'text',
      );
      expect(result, isEmpty);
    });

    test('ignores notifications for another document', () {
      expect(
        EditorLspDiagnostics.parse(
          params: notification(uri: 'file:///other.dart'),
          documentUri: 'file:///workspace/project/main.dart',
          currentVersion: 4,
          source: 'text',
        ),
        isNull,
      );
    });

    test('uses UTF-16 positions and clamps columns to the current line', () {
      final result = EditorLspDiagnostics.parse(
        params: notification(diagnostics: <Object?>[
          diagnostic(0, 3, 'after emoji'),
          diagnostic(1, 99, 'clamped'),
          diagnostic(8, 0, 'outside'),
          diagnostic(-1, 0, 'negative'),
          diagnostic(0, -1, 'negative column'),
          <String, Object?>{'message': 'malformed'},
        ]),
        documentUri: 'file:///workspace/project/main.dart',
        currentVersion: 4,
        source: 'a😀b\nxy',
      );
      expect(result, hasLength(2));
      expect(result![0].offset, 3);
      expect(result[0].column, 4);
      expect(result[1].offset, 6);
      expect(result[1].column, 3);
    });

    test('an empty valid diagnostics list clears previous diagnostics', () {
      final result = EditorLspDiagnostics.parse(
        params: notification(diagnostics: const <Object?>[]),
        documentUri: 'file:///workspace/project/main.dart',
        currentVersion: 4,
        source: 'text',
      );
      expect(result, isEmpty);
    });
  });
}
