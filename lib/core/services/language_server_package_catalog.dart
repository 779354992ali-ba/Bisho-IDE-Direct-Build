import 'language_server_package_manifest.dart';

/// Validates the immutable catalog of optional language-server packages.
///
/// The catalog is metadata only. Callers must still verify archive size and
/// SHA-256 before handing an archive to the native installer.
class LanguageServerPackageCatalog {
  const LanguageServerPackageCatalog({
    required this.releaseTag,
    required this.packages,
  });

  static const packageIds = <String>{
    'pyright',
    'typescript-language-server',
    'gopls',
    'clangd',
    'rust-analyzer',
  };

  final String releaseTag;
  final Map<String, LanguageServerPackageManifest> packages;

  static LanguageServerPackageCatalog? tryParse(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
    final data = Map<String, Object?>.from(raw);
    const allowedKeys = <String>{
      'schema_version',
      'release_tag',
      'platform',
      'libc',
      'abi',
      'packages',
    };
    if (data.keys.any((key) => !allowedKeys.contains(key)) ||
        data['schema_version'] != 1 ||
        data['libc'] != 'musl' ||
        data['abi'] != 'alpine-musl-aarch64') {
      return null;
    }

    final releaseTag = data['release_tag'];
    final platform = data['platform'];
    final rawPackages = data['packages'];
    if (releaseTag is! String ||
        !RegExp(r'^language-server-packs-[a-f0-9]{40}$')
            .hasMatch(releaseTag) ||
        platform is! Map ||
        platform.keys.any((key) => key is! String ||
            !<String>{'os', 'architecture'}.contains(key)) ||
        platform.length != 2 ||
        platform['os'] != 'android-linux' ||
        platform['architecture'] != 'aarch64' ||
        rawPackages is! Map ||
        rawPackages.isEmpty ||
        rawPackages.length > packageIds.length ||
        rawPackages.keys.any((key) => key is! String)) {
      return null;
    }

    final parsed = <String, LanguageServerPackageManifest>{};
    for (final entry in rawPackages.entries) {
      final packageId = entry.key as String;
      if (!packageIds.contains(packageId)) return null;
      final manifest = LanguageServerPackageManifest.tryParse(
        entry.value,
        expectedPackageId: packageId,
      );
      if (manifest == null ||
          !manifest.archiveUrl.path.contains('/releases/download/$releaseTag/')) {
        return null;
      }
      parsed[packageId] = manifest;
    }

    return LanguageServerPackageCatalog(
      releaseTag: releaseTag,
      packages: Map<String, LanguageServerPackageManifest>.unmodifiable(parsed),
    );
  }

  LanguageServerPackageManifest? packageFor(String packageId) =>
      packages[packageId];
}
