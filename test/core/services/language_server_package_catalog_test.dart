import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_server_package_catalog.dart';

void main() {
  const releaseTag =
      'language-server-packs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  Map<String, Object?> packageManifest(String id, List<String> dependencies) {
    const version = '1.1.400';
    final prefix = '/opt/bisho/language-servers/$id/$version';
    return <String, Object?>{
      'schema_version': 1,
      'package_id': id,
      'display_name': id,
      'version': version,
      'platform': <String, Object?>{
        'os': 'android-linux',
        'architecture': 'aarch64',
      },
      'libc': 'musl',
      'abi': 'alpine-musl-aarch64',
      'archive': <String, Object?>{
        'format': 'tar.gz',
        'url':
            'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$releaseTag/$id.tar.gz',
        'size_bytes': 1024,
        'expanded_size_bytes': 4096,
        'sha256':
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      },
      'install': <String, Object?>{'prefix': prefix},
      'executables': <String, Object?>{'server': '$prefix/bin/server'},
      'runtime_dependencies': dependencies,
      'smoke_test': <String, Object?>{
        'arguments': <String>['--version'],
        'expected_exit_code': 0,
        'timeout_seconds': 15,
      },
      'license': 'MIT',
      'source': 'https://example.org/$id',
    };
  }

  Map<String, Object?> catalog({
    String tag = releaseTag,
    Map<String, Object?>? packages,
  }) =>
      <String, Object?>{
        'schema_version': 1,
        'release_tag': tag,
        'platform': <String, Object?>{
          'os': 'android-linux',
          'architecture': 'aarch64',
        },
        'libc': 'musl',
        'abi': 'alpine-musl-aarch64',
        'packages': packages ??
            <String, Object?>{
              'pyright': packageManifest('pyright', <String>['node']),
              'gopls': packageManifest('gopls', <String>['go']),
            },
      };

  group('LanguageServerPackageCatalog', () {
    test('accepts a catalog with pinned packages', () {
      final result = LanguageServerPackageCatalog.tryParse(catalog());
      expect(result, isNotNull);
      expect(result!.releaseTag, releaseTag);
      expect(result.packages.keys, containsAll(<String>['pyright', 'gopls']));
      expect(result.packageFor('pyright')?.runtimeDependencies, <String>{'node'});
      expect(result.packageFor('clangd'), isNull);
    });

    test('rejects wrong platform, ABI, schema and unknown catalog fields', () {
      final wrongPlatform = catalog();
      (wrongPlatform['platform'] as Map)['architecture'] = 'x86_64';
      expect(LanguageServerPackageCatalog.tryParse(wrongPlatform), isNull);

      final wrongAbi = catalog()..['abi'] = 'glibc';
      expect(LanguageServerPackageCatalog.tryParse(wrongAbi), isNull);

      final wrongSchema = catalog()..['schema_version'] = 2;
      expect(LanguageServerPackageCatalog.tryParse(wrongSchema), isNull);

      final unknownField = catalog()..['mutable_latest'] = true;
      expect(LanguageServerPackageCatalog.tryParse(unknownField), isNull);
    });

    test('rejects invalid release tags and package artifacts from other tags', () {
      expect(LanguageServerPackageCatalog.tryParse(
        catalog(tag: 'latest'),
      ), isNull);

      final mismatched = packageManifest('pyright', <String>['node']);
      (mismatched['archive'] as Map)['url'] =
          'https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/language-server-packs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/pyright.tar.gz';
      expect(LanguageServerPackageCatalog.tryParse(
        catalog(packages: <String, Object?>{'pyright': mismatched}),
      ), isNull);
    });

    test('rejects unknown package ids and malformed package manifests', () {
      expect(LanguageServerPackageCatalog.tryParse(
        catalog(packages: <String, Object?>{
          'unreviewed-server': packageManifest('pyright', <String>['node']),
        }),
      ), isNull);

      expect(LanguageServerPackageCatalog.tryParse(
        catalog(packages: <String, Object?>{'pyright': <String, Object?>{}}),
      ), isNull);
    });

    test('rejects empty, oversized and non-map package collections', () {
      expect(LanguageServerPackageCatalog.tryParse(
        catalog(packages: <String, Object?>{}),
      ), isNull);
      expect(LanguageServerPackageCatalog.tryParse(
        catalog(packages: <String, Object?>{
          for (final id in <String>[
            'pyright',
            'typescript-language-server',
            'gopls',
            'clangd',
            'rust-analyzer',
            'extra',
          ])
            id: packageManifest(
              id == 'extra' ? 'pyright' : id,
              id == 'gopls' ? <String>['go'] :
                  id == 'clangd' ? <String>['clang'] :
                  id == 'rust-analyzer' ? <String>['rust'] : <String>['node'],
            ),
        }),
      ), isNull);
      final invalid = catalog()..['packages'] = <String>[];
      expect(LanguageServerPackageCatalog.tryParse(invalid), isNull);
    });
  });
}
