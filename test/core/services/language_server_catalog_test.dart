import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_server_catalog.dart';

void main() {
  group('LanguageServerCatalog', () {
    test('maps supported language names to one semantic server', () {
      expect(LanguageServerCatalog.forLanguage('Dart')?.id, 'dart-analysis-server');
      expect(LanguageServerCatalog.forLanguage('python')?.id, 'pyright');
      expect(LanguageServerCatalog.forLanguage('TypeScript')?.id, 'typescript-language-server');
      expect(LanguageServerCatalog.forLanguage('unknown'), isNull);
    });

    test('declares shared runtime prerequisites instead of per-project runtimes', () {
      expect(
        LanguageServerCatalog.forLanguage('Dart')!.requiredRuntimePackIds,
        contains('dart'),
      );
      expect(
        LanguageServerCatalog.forLanguage('Python')!.requiredRuntimePackIds,
        containsAll(<String>['python', 'node']),
      );
      expect(
        LanguageServerCatalog.forLanguage('TypeScript')!.requiredRuntimePackIds,
        contains('node'),
      );
    });

    test('does not bundle server binaries in catalog metadata', () {
      for (final profile in LanguageServerCatalog.profiles) {
        expect(profile.probeCommand, isNotEmpty);
        expect(profile.launchCommand, isNotEmpty);
      }
    });
  });

  group('LanguageServerResourcePolicy', () {
    const policy = LanguageServerResourcePolicy();

    test('allows one light or standard server when idle', () {
      expect(policy.canStart(
        activeServerCount: 0,
        anotherServerIsHeavy: false,
        requestedClass: ServerMemoryClass.standard,
      ), isTrue);
    });

    test('prevents concurrent servers on constrained devices', () {
      expect(policy.canStart(
        activeServerCount: 1,
        anotherServerIsHeavy: false,
        requestedClass: ServerMemoryClass.light,
      ), isFalse);
    });

    test('does not start a heavy server alongside another server', () {
      expect(policy.canStart(
        activeServerCount: 1,
        anotherServerIsHeavy: false,
        requestedClass: ServerMemoryClass.heavy,
      ), isFalse);
    });
  });
}
