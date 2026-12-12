/// On-demand language intelligence catalog.
///
/// This catalog deliberately contains metadata only: it does not bundle,
/// download, or install language servers. A server becomes eligible only after
/// its runtime/package is verified inside the existing Alpine environment.
enum LanguageServerInstallKind { existingRuntime, optionalPackage, externalToolchain }

class LanguageServerProfile {
  const LanguageServerProfile({
    required this.id,
    required this.languages,
    required this.displayName,
    required this.installKind,
    required this.probeCommand,
    required this.launchCommand,
    this.projectMarkers = const [],
    this.requiredRuntimePackIds = const [],
    this.memoryClass = ServerMemoryClass.standard,
  });

  final String id;
  final List<String> languages;
  final String displayName;
  final LanguageServerInstallKind installKind;
  final String probeCommand;
  final String launchCommand;
  final List<String> projectMarkers;
  /// Existing shared runtime packs required before this server can be enabled.
  final List<String> requiredRuntimePackIds;
  final ServerMemoryClass memoryClass;
}

enum ServerMemoryClass { light, standard, heavy }

class LanguageServerCatalog {
  const LanguageServerCatalog._();

  /// Only list launchers with a deterministic executable probe.
  /// Commands are executed in the project's existing PRoot environment.
  static const profiles = <LanguageServerProfile>[
    LanguageServerProfile(
      id: 'dart-analysis-server',
      languages: ['dart'],
      displayName: 'Dart Analysis Server',
      installKind: LanguageServerInstallKind.existingRuntime,
      probeCommand: 'dart --version',
      launchCommand: 'dart language-server --protocol=lsp',
      projectMarkers: ['pubspec.yaml', 'analysis_options.yaml'],
      requiredRuntimePackIds: ['dart'],
      memoryClass: ServerMemoryClass.standard,
    ),
    LanguageServerProfile(
      id: 'pyright',
      languages: ['python'],
      displayName: 'Pyright',
      installKind: LanguageServerInstallKind.optionalPackage,
      probeCommand: 'pyright --version',
      launchCommand: 'pyright-langserver --stdio',
      projectMarkers: ['pyproject.toml', 'pyrightconfig.json', 'requirements.txt'],
      requiredRuntimePackIds: ['python', 'node'],
      memoryClass: ServerMemoryClass.standard,
    ),
    LanguageServerProfile(
      id: 'typescript-language-server',
      languages: ['javascript', 'typescript'],
      displayName: 'TypeScript Language Server',
      installKind: LanguageServerInstallKind.optionalPackage,
      probeCommand: 'typescript-language-server --version',
      launchCommand: 'typescript-language-server --stdio',
      projectMarkers: ['package.json', 'tsconfig.json', 'jsconfig.json'],
      requiredRuntimePackIds: ['node'],
      memoryClass: ServerMemoryClass.heavy,
    ),
    LanguageServerProfile(
      id: 'gopls',
      languages: ['go'],
      displayName: 'gopls',
      installKind: LanguageServerInstallKind.externalToolchain,
      probeCommand: 'gopls version',
      launchCommand: 'gopls',
      projectMarkers: ['go.mod'],
      requiredRuntimePackIds: ['go'],
      memoryClass: ServerMemoryClass.standard,
    ),
    LanguageServerProfile(
      id: 'clangd',
      languages: ['c', 'c++'],
      displayName: 'clangd',
      installKind: LanguageServerInstallKind.optionalPackage,
      probeCommand: 'clangd --version',
      launchCommand: 'clangd --background-index=false',
      projectMarkers: ['compile_commands.json', 'CMakeLists.txt', 'Makefile'],
      requiredRuntimePackIds: ['clang'],
      memoryClass: ServerMemoryClass.heavy,
    ),
    LanguageServerProfile(
      id: 'rust-analyzer',
      languages: ['rust'],
      displayName: 'rust-analyzer',
      installKind: LanguageServerInstallKind.externalToolchain,
      probeCommand: 'rust-analyzer --version',
      launchCommand: 'rust-analyzer',
      projectMarkers: ['Cargo.toml'],
      requiredRuntimePackIds: ['rust'],
      memoryClass: ServerMemoryClass.heavy,
    ),
  ];

  static LanguageServerProfile? forLanguage(String language) {
    final normalized = language.trim().toLowerCase();
    for (final profile in profiles) {
      if (profile.languages.contains(normalized)) return profile;
    }
    return null;
  }
}

/// Conservative process policy for phones: one semantic server at a time by
/// default. Heavy servers are never started concurrently with another server.
class LanguageServerResourcePolicy {
  const LanguageServerResourcePolicy({
    this.maxConcurrentServers = 1,
    this.idleTimeoutSeconds = 90,
    this.maxOpenProjects = 1,
  });

  final int maxConcurrentServers;
  final int idleTimeoutSeconds;
  final int maxOpenProjects;

  bool canStart({
    required int activeServerCount,
    required bool anotherServerIsHeavy,
    required ServerMemoryClass requestedClass,
  }) {
    if (activeServerCount >= maxConcurrentServers) return false;
    if (requestedClass == ServerMemoryClass.heavy && activeServerCount > 0) {
      return false;
    }
    if (anotherServerIsHeavy) return false;
    return true;
  }
}
