/// Strict metadata validation for optional, immutable ARM64 LSP packages.
///
/// This parser does not install or download packages. It is the trust boundary
/// used by the future package installer; until an artifact passes this contract
/// and is published, the corresponding server remains unavailable.
class LanguageServerPackageManifest {
  const LanguageServerPackageManifest({
    required this.packageId,
    required this.displayName,
    required this.version,
    required this.archiveUrl,
    required this.archiveSizeBytes,
    required this.expandedSizeBytes,
    required this.sha256,
    required this.installPrefix,
    required this.serverExecutable,
    required this.runtimeDependencies,
    required this.smokeTestArguments,
    required this.license,
    required this.source,
  });

  static const _repository = '779354992ali-ba/Bisho-IDE-Direct-Build';
  static const _releasePrefix = 'language-server-packs-';
  static const _dependencies = <String, Set<String>>{
    'pyright': <String>{'node'},
    'typescript-language-server': <String>{'node'},
    'gopls': <String>{'go'},
    'clangd': <String>{'clang'},
    'rust-analyzer': <String>{'rust'},
  };

  final String packageId;
  final String displayName;
  final String version;
  final Uri archiveUrl;
  final int archiveSizeBytes;
  final int expandedSizeBytes;
  final String sha256;
  final String installPrefix;
  final String serverExecutable;
  final Set<String> runtimeDependencies;
  final List<String> smokeTestArguments;
  final String license;
  final Uri source;

  static LanguageServerPackageManifest? tryParse(
    Object? raw, {
    required String expectedPackageId,
  }) {
    if (raw is! Map) return null;
    if (raw.keys.any((key) => key is! String)) return null;
    final data = Map<String, Object?>.from(raw);
    final allowedKeys = <String>{
      'schema_version',
      'package_id',
      'display_name',
      'version',
      'platform',
      'libc',
      'abi',
      'archive',
      'install',
      'executables',
      'runtime_dependencies',
      'smoke_test',
      'license',
      'source',
    };
    if (data.keys.any((key) => !allowedKeys.contains(key)) ||
        data['schema_version'] != 1 ||
        data['package_id'] != expectedPackageId ||
        !_dependencies.containsKey(expectedPackageId)) {
      return null;
    }

    final displayName = data['display_name'];
    final version = data['version'];
    final platform = data['platform'];
    final archive = data['archive'];
    final install = data['install'];
    final executables = data['executables'];
    final dependencies = data['runtime_dependencies'];
    final smoke = data['smoke_test'];
    if (displayName is! String ||
        displayName.trim().isEmpty ||
        displayName.length > 80 ||
        version is! String ||
        !RegExp(r'^[0-9][A-Za-z0-9.+_-]{0,63}$').hasMatch(version) ||
        platform is! Map ||
        archive is! Map ||
        install is! Map ||
        executables is! Map ||
        dependencies is! List ||
        smoke is! Map) {
      return null;
    }

    if (platform['os'] != 'android-linux' ||
        platform['architecture'] != 'aarch64' ||
        data['libc'] != 'musl' ||
        data['abi'] != 'alpine-musl-aarch64') {
      return null;
    }

    final expectedPrefix =
        '/opt/bisho/language-servers/$expectedPackageId/$version';
    final prefix = install['prefix'];
    final executable = executables['server'];
    if (prefix != expectedPrefix ||
        executable is! String ||
        !executable.startsWith('$expectedPrefix/')) {
      return null;
    }
    final executableRelativePath =
        executable.substring(expectedPrefix.length + 1);
    if (executableRelativePath.isEmpty ||
        executableRelativePath.contains(r'\') ||
        executableRelativePath.split('/').any(
          (part) => part.isEmpty || part == '.' || part == '..',
        )) {
      return null;
    }

    final dependencySet = <String>{};
    for (final dependency in dependencies) {
      if (dependency is! String || !dependencySet.add(dependency)) {
        return null;
      }
    }
    if (!_sameSet(dependencySet, _dependencies[expectedPackageId]!)) {
      return null;
    }

    if (archive['format'] != 'tar.gz') return null;
    final archiveUrlText = archive['url'];
    final archiveSize = archive['size_bytes'];
    final expandedSize = archive['expanded_size_bytes'];
    final digest = archive['sha256'];
    if (archiveUrlText is! String ||
        archiveSize is! int ||
        archiveSize <= 0 ||
        archiveSize > 512 * 1024 * 1024 ||
        expandedSize is! int ||
        expandedSize <= 0 ||
        expandedSize > 1024 * 1024 * 1024 ||
        digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      return null;
    }

    final archiveUri = Uri.tryParse(archiveUrlText);
    final releasePattern = RegExp(
      '^/$_repository/releases/download/$_releasePrefix[a-f0-9]{40}/[A-Za-z0-9._+-]+\\.tar\\.gz\\
    );
    if (archiveUri == null ||
        archiveUri.scheme != 'https' ||
        archiveUri.host != 'github.com' ||
        archiveUri.userInfo.isNotEmpty ||
        archiveUri.hasQuery ||
        archiveUri.hasFragment ||
        !releasePattern.hasMatch(archiveUri.path)) {
      return null;
    }

    final smokeArguments = smoke['arguments'];
    if (smoke['expected_exit_code'] != 0 ||
        smoke['timeout_seconds'] is! int ||
        (smoke['timeout_seconds'] as int) < 1 ||
        (smoke['timeout_seconds'] as int) > 60 ||
        smokeArguments is! List ||
        smokeArguments.any((item) => item is! String)) {
      return null;
    }

    final license = data['license'];
    final sourceText = data['source'];
    final sourceUri = sourceText is String ? Uri.tryParse(sourceText) : null;
    if (license is! String ||
        license.trim().isEmpty ||
        license.length > 120 ||
        sourceUri == null ||
        sourceUri.scheme != 'https' ||
        sourceUri.host.isEmpty) {
      return null;
    }

    return LanguageServerPackageManifest(
      packageId: expectedPackageId,
      displayName: displayName,
      version: version,
      archiveUrl: archiveUri,
      archiveSizeBytes: archiveSize,
      expandedSizeBytes: expandedSize,
      sha256: digest,
      installPrefix: expectedPrefix,
      serverExecutable: executable,
      runtimeDependencies: Set<String>.unmodifiable(dependencySet),
      smokeTestArguments: List<String>.unmodifiable(
        smokeArguments.cast<String>(),
      ),
      license: license,
      source: sourceUri,
    );
  }

  static bool _sameSet(Set<String> left, Set<String> right) =>
      left.length == right.length && left.containsAll(right);
}
,
    );
    if (archiveUri == null ||
        archiveUri.scheme != 'https' ||
        archiveUri.host != 'github.com' ||
        archiveUri.userInfo.isNotEmpty ||
        archiveUri.hasQuery ||
        archiveUri.hasFragment ||
        !releasePattern.hasMatch(archiveUri.path)) {
      return null;
    }

    final smokeArguments = smoke['arguments'];
    if (smoke['expected_exit_code'] != 0 ||
        smoke['timeout_seconds'] is! int ||
        (smoke['timeout_seconds'] as int) < 1 ||
        (smoke['timeout_seconds'] as int) > 60 ||
        smokeArguments is! List ||
        smokeArguments.any((item) => item is! String)) {
      return null;
    }

    final license = data['license'];
    final sourceText = data['source'];
    final sourceUri = sourceText is String ? Uri.tryParse(sourceText) : null;
    if (license is! String ||
        license.trim().isEmpty ||
        license.length > 120 ||
        sourceUri == null ||
        sourceUri.scheme != 'https' ||
        sourceUri.host.isEmpty) {
      return null;
    }

    return LanguageServerPackageManifest(
      packageId: expectedPackageId,
      displayName: displayName,
      version: version,
      archiveUrl: archiveUri,
      archiveSizeBytes: archiveSize,
      expandedSizeBytes: expandedSize,
      sha256: digest,
      installPrefix: expectedPrefix,
      serverExecutable: executable,
      runtimeDependencies: Set<String>.unmodifiable(dependencySet),
      smokeTestArguments: List<String>.unmodifiable(
        smokeArguments.cast<String>(),
      ),
      license: license,
      source: sourceUri,
    );
  }

  static bool _sameSet(Set<String> left, Set<String> right) =>
      left.length == right.length && left.containsAll(right);
}
