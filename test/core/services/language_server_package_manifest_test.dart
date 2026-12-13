import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_server_package_manifest.dart';

void main() {
  Map<String, Object?> manifest({
    String packageId = 'pyright',
    String? archiveUrl,
    String? executable,
    String? prefix,
    String sha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    int archiveSize = 1024,
    int expandedSize = 4096,
    List<String> dependencies = const <String>['node'],
  }) {
    const version = '1.1.400';
    final installPrefix = '/opt/bisho/language-servers/$packageId/$version';
    return <String, Object?>{
      'schema_version': 1,
      'package_id': packageId,
      'display_name': 'Pyright Language Server',
      'version': version,
      'platform': <String, Object?>{
        'os': 'android-linux',
        'architecture': 'aarch64',
      },
      'libc': 'musl',
      'abi': 'alpine-musl-aarch64',
      'archive': <String, Object?>{
        'format': 'tar.gz',
        'url': archiveUrl ??
            'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/language-server-packs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/pyright.tar.gz',
        'size_bytes': archiveSize,
        'expanded_size_bytes': expandedSize,
        'sha256': sha,
      },
      'install': <String, Object?>{
        'prefix': prefix ?? installPrefix,
      },
      'executables': <String, Object?>{
        'server': executable ?? '$installPrefix/bin/pyright-langserver',
      },
      'runtime_dependencies': dependencies,
      'smoke_test': <String, Object?>{
        'arguments': <String>['--version'],
        'expected_exit_code': 0,
        'timeout_seconds': 15,
      },
      'license': 'MIT',
      'source': 'https://github.com/microsoft/pyright',
    };
  }

  group('LanguageServerPackageManifest', () {
    test('accepts a pinned ARM64 musl package manifest', () {
      final result = LanguageServerPackageManifest.tryParse(
        manifest(),
        expectedPackageId: 'pyright',
      );
      expect(result, isNotNull);
      expect(result!.packageId, 'pyright');
      expect(result.archiveSizeBytes, 1024);
      expect(result.expandedSizeBytes, 4096);
      expect(result.runtimeDependencies, <String>{'node'});
      expect(result.archiveUrl.scheme, 'https');
    });

    test('rejects unknown fields and wrong package identity', () {
      final unknown = manifest()..['unreviewed'] = true;
      expect(LanguageServerPackageManifest.tryParse(
        unknown,
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(),
        expectedPackageId: 'gopls',
      ), isNull);
    });

    test('rejects non-ARM64, non-musl, and non-HTTPS artifacts', () {
      final wrongAbi = manifest();
      (wrongAbi['platform'] as Map)['architecture'] = 'x64';
      expect(LanguageServerPackageManifest.tryParse(
        wrongAbi,
        expectedPackageId: 'pyright',
      ), isNull);
      final wrongLibc = manifest()..['libc'] = 'glibc';
      expect(LanguageServerPackageManifest.tryParse(
        wrongLibc,
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(archiveUrl: 'http://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/language-server-packs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/pyright.tar.gz'),
        expectedPackageId: 'pyright',
      ), isNull);
    });

    test('rejects arbitrary hosts and unpinned release paths', () {
      expect(LanguageServerPackageManifest.tryParse(
        manifest(archiveUrl: 'https://example.com/pyright.tar.gz'),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(archiveUrl: 'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/latest/download/pyright.tar.gz'),
        expectedPackageId: 'pyright',
      ), isNull);
    });

    test('rejects path traversal and paths outside immutable version prefix', () {
      const prefix = '/opt/bisho/language-servers/pyright/1.1.400';
      expect(LanguageServerPackageManifest.tryParse(
        manifest(executable: '$prefix/bin/../evil'),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(executable: '/tmp/pyright-langserver'),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(prefix: '/opt/bisho/language-servers/pyright/current'),
        expectedPackageId: 'pyright',
      ), isNull);
    });

    test('rejects wrong dependencies, malformed digests, and unsafe sizes', () {
      expect(LanguageServerPackageManifest.tryParse(
        manifest(dependencies: <String>['node', 'node']),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(dependencies: <String>['python']),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(sha: 'not-a-digest'),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(archiveSize: 0),
        expectedPackageId: 'pyright',
      ), isNull);
      expect(LanguageServerPackageManifest.tryParse(
        manifest(expandedSize: 2 * 1024 * 1024 * 1024),
        expectedPackageId: 'pyright',
      ), isNull);
    });

    test('rejects malformed smoke tests and missing license/source', () {
      final badSmoke = manifest();
      (badSmoke['smoke_test'] as Map)['timeout_seconds'] = 120;
      expect(LanguageServerPackageManifest.tryParse(
        badSmoke,
        expectedPackageId: 'pyright',
      ), isNull);
      final noLicense = manifest()..remove('license');
      expect(LanguageServerPackageManifest.tryParse(
        noLicense,
        expectedPackageId: 'pyright',
      ), isNull);
    });

    test('rejects actual NUL characters in smoke-test arguments', () {
      final invalid = manifest();
      (invalid['smoke_test'] as Map)['arguments'] = <String>['--version\u0000;id'];
      expect(
        LanguageServerPackageManifest.tryParse(
          invalid,
          expectedPackageId: 'pyright',
        ),
        isNull,
      );
    });

    test('maps exact runtime dependencies for every optional server', () {
      final cases = <String, List<String>>{
        'pyright': <String>['node'],
        'typescript-language-server': <String>['node'],
        'gopls': <String>['go'],
        'clangd': <String>['clang'],
        'rust-analyzer': <String>['rust'],
      };
      for (final entry in cases.entries) {
        final raw = manifest(
          packageId: entry.key,
          dependencies: entry.value,
        );
        expect(LanguageServerPackageManifest.tryParse(
          raw,
          expectedPackageId: entry.key,
        ), isNotNull, reason: entry.key);
      }
    });
  });
}
