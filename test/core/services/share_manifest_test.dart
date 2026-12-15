import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/share_manifest.dart';

void main() {
  test('excludes caches, outputs, credentials, and unsafe paths', () {
    const builder = ShareManifestBuilder(maxFileBytes: 1000);
    final manifest = builder.build([
      const ShareFileEntry(path: 'lib/main.dart', sizeBytes: 10, sha256: 'a'),
      const ShareFileEntry(path: '.dart_tool/package_config.json', sizeBytes: 10, sha256: 'b'),
      const ShareFileEntry(path: 'build/app.apk', sizeBytes: 10, sha256: 'c'),
      const ShareFileEntry(path: 'android/key.keystore', sizeBytes: 10, sha256: 'd'),
      const ShareFileEntry(path: '../secret.txt', sizeBytes: 10, sha256: 'e'),
      const ShareFileEntry(path: 'large.bin', sizeBytes: 1001, sha256: 'f'),
    ]);
    expect(manifest.entries.map((entry) => entry.path), ['lib/main.dart']);
    expect(manifest.totalBytes, 10);
  });

  test('sorts entries for deterministic archives', () {
    const builder = ShareManifestBuilder();
    final manifest = builder.build([
      const ShareFileEntry(path: 'z.txt', sizeBytes: 1, sha256: 'z'),
      const ShareFileEntry(path: 'a.txt', sizeBytes: 2, sha256: 'a'),
    ]);
    expect(manifest.entries.map((entry) => entry.path), ['a.txt', 'z.txt']);
  });
}
