import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:saf/saf.dart';
import 'package:bisho_ide/core/services/saf_file_service.dart';

void main() {
  group('SafFileService', () {
    test('reuses an in-flight directory read until the cache is cleared', () async {
      final cache = SafDirectoryListingCache();
      final completer = Completer<List<SafDocumentFile>>();
      var calls = 0;

      Future<List<SafDocumentFile>> load() {
        calls++;
        return completer.future;
      }

      final first = cache.load('content://project', load);
      final second = cache.load('content://project', load);
      expect(identical(first, second), isTrue);
      expect(calls, 1);

      completer.complete(<SafDocumentFile>[]);
      await Future.wait([first, second]);

      cache.clear();
      await cache.load('content://project', () async {
        calls++;
        return <SafDocumentFile>[];
      });
      expect(calls, 2);
    });

    test('evicts the least recently used directory listing', () async {
      final cache = SafDirectoryListingCache(maxEntries: 2);
      final calls = <String, int>{};

      Future<List<SafDocumentFile>> load(String key) async {
        calls[key] = (calls[key] ?? 0) + 1;
        return <SafDocumentFile>[];
      }

      await cache.load('a', () => load('a'));
      await cache.load('b', () => load('b'));
      await cache.load('a', () => load('a')); // Make a the most recently used.
      await cache.load('c', () => load('c')); // Evicts b.
      await cache.load('b', () => load('b'));

      expect(calls, {'a': 1, 'b': 2, 'c': 1});
    });

    test('does not keep failed directory reads cached', () async {
      final cache = SafDirectoryListingCache();
      var calls = 0;

      Future<List<SafDocumentFile>> load() async {
        calls++;
        if (calls == 1) throw StateError('temporary provider failure');
        return <SafDocumentFile>[];
      }

      await expectLater(cache.load('content://project', load), throwsStateError);
      await expectLater(cache.load('content://project', load), completion(isEmpty));
      expect(calls, 2);
    });

    test('checks SAF document ancestry without scanning the directory tree', () {
      const root = 'content://com.android.externalstorage.documents/tree/primary%3AProjects%2FDemo/document/primary%3AProjects%2FDemo';
      const child = 'content://com.android.externalstorage.documents/tree/primary%3AProjects%2FDemo/document/primary%3AProjects%2FDemo%2Flib';
      const sibling = 'content://com.android.externalstorage.documents/tree/primary%3AProjects%2FDemo/document/primary%3AProjects%2FOther';
      const otherTree = 'content://com.android.externalstorage.documents/tree/primary%3AOther/document/primary%3AOther%2Flib';
      expect(SafFileService.isDocumentWithinTree(root, root), isTrue);
      expect(SafFileService.isDocumentWithinTree(root, child), isTrue);
      expect(SafFileService.isDocumentWithinTree(root, sibling), isFalse);
      expect(SafFileService.isDocumentWithinTree(root, otherTree), isFalse);
      expect(SafFileService.isDocumentWithinTree(root, 'not a uri'), isFalse);
    });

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
