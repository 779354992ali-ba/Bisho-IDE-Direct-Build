import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/saf_file_service.dart';

void main() {
  group('SafFileService', () {
    test('preserves valid names and rejects leading or trailing spaces', () {
      expect(SafFileService.validateChildName('main.dart'), 'main.dart');
      expect(SafFileService.validateChildName('my project'), 'my project');
      expect(
        () => SafFileService.validateChildName('  main.dart  '),
        throwsArgumentError,
      );
      expect(
        () => SafFileService.validateChildName('main.dart '),
        throwsArgumentError,
      );
    });

    test('rejects empty names and path traversal segments', () {
      for (final name in [
        '', '   ', '.', '..', '../secret', r'folder\file',
        'bad:name', 'trailing.', 'CON.txt', 'CON .txt', 'LPT1.log',
        'control\u0001name',
      ]) {
        expect(() => SafFileService.validateChildName(name),
            throwsArgumentError, reason: 'name: $name');
      }
    });


    test('enforces UTF-8 child-name length without rejecting Unicode', () {
      expect(
        SafFileService.validateChildName(List<String>.filled(SafFileService.maxChildNameUtf8Bytes, 'a').join()),
        hasLength(SafFileService.maxChildNameUtf8Bytes),
      );
      expect(
        () => SafFileService.validateChildName(
          List<String>.filled(SafFileService.maxChildNameUtf8Bytes + 1, 'a').join(),
        ),
        throwsArgumentError,
      );
      expect(SafFileService.validateChildName('ملف-📁.dart'), 'ملف-📁.dart');
      expect(
        () => SafFileService.validateChildName(List<String>.filled(64, '📁').join()),
        throwsArgumentError,
      );
    });

    test('maps common source extensions to MIME types', () {
      expect(SafFileService.mimeTypeForName('index.HTML'), 'text/html');
      expect(SafFileService.mimeTypeForName('app.dart'), 'text/x-dart');
      expect(SafFileService.mimeTypeForName('data.json'), 'application/json');
      expect(SafFileService.mimeTypeForName('unknown.bin'),
          'application/octet-stream');
      expect(SafFileService.mimeTypeForName('settings.gradle'),
          'application/octet-stream');
      expect(SafFileService.mimeTypeForName('gradle.properties'),
          'application/octet-stream');
      expect(SafFileService.mimeTypeForName('gradlew.bat'),
          'application/octet-stream');
      expect(SafFileService.mimeTypeForName('gradlew'),
          'application/octet-stream');
    });
  });
}
