import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_runtime_catalog.dart';

void main() {
  group('LanguageRuntimeCatalog', () {
    test('lists optional runtime families without bundling them in the APK', () {
      expect(LanguageRuntimeCatalog.runtimes.map((item) => item.id),
        containsAll(['python', 'node', 'java', 'php', 'ruby', 'go', 'rust', 'clang',
          'dart', 'kotlin', 'dotnet', 'swift', 'lua', 'perl', 'powershell', 'bash']));
      expect(LanguageRuntimeCatalog.runtimes, isNotEmpty);
    });

    test('does not expose downloads without a verified package definition', () {
      expect(LanguageRuntimeCatalog.downloadable, isEmpty);
      for (final runtime in LanguageRuntimeCatalog.runtimes) {
        expect(runtime.canDownload, isFalse, reason: runtime.id);
      }
    });

    test('looks up runtimes by stable id', () {
      expect(LanguageRuntimeCatalog.byId('python')?.name, 'Python');
      expect(LanguageRuntimeCatalog.byId('missing'), isNull);
    });
  });
}
