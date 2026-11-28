/// Catalog for optional, app-private language runtimes.
///
/// A runtime is downloadable only after a release artifact, immutable HTTPS
/// URL, SHA-256 digest, license review and Android ARM64 smoke test are
/// published. Editor syntax support never implies runtime availability.
enum RuntimeReleaseState { preparing, available }

class LanguageRuntimeDescriptor {
  const LanguageRuntimeDescriptor({
    required this.id,
    required this.name,
    required this.description,
    required this.estimatedSize,
    required this.state,
    this.downloadUrl,
    this.sha256,
    this.license,
  });

  final String id;
  final String name;
  final String description;
  final String estimatedSize;
  final RuntimeReleaseState state;
  final String? downloadUrl;
  final String? sha256;
  final String? license;

  bool get canDownload {
    final url = downloadUrl;
    final digest = sha256;
    return state == RuntimeReleaseState.available &&
        url != null &&
        Uri.tryParse(url)?.scheme == 'https' &&
        digest != null &&
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest) &&
        license != null &&
        license!.trim().isNotEmpty;
  }
}

class LanguageRuntimeCatalog {
  LanguageRuntimeCatalog._();

  static const runtimes = <LanguageRuntimeDescriptor>[
    LanguageRuntimeDescriptor(
      id: 'python', name: 'Python',
      description: 'مفسر Python لتشغيل السكربتات والحزم الشائعة.',
      estimatedSize: '15–40 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'node', name: 'Node.js',
      description: 'بيئة Node.js لتشغيل JavaScript خارج WebView.',
      estimatedSize: '25–60 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'java', name: 'Java Runtime',
      description: 'بيئة JRE لتشغيل تطبيقات وأدوات Java.',
      estimatedSize: '50–100 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'php', name: 'PHP',
      description: 'مفسر PHP لتشغيل السكربتات محلياً.',
      estimatedSize: '10–25 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'ruby', name: 'Ruby',
      description: 'مفسر Ruby وأدواته الأساسية.',
      estimatedSize: '10–25 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'go', name: 'Go',
      description: 'أدوات Go لبناء وتشغيل برامج Go.',
      estimatedSize: '40–90 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'rust', name: 'Rust',
      description: 'Rust compiler وCargo لبناء مشاريع Rust.',
      estimatedSize: '100–250 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'clang', name: 'C / C++',
      description: 'Clang/LLVM لبناء برامج C وC++ على ARM64.',
      estimatedSize: '40–120 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'dart', name: 'Dart SDK',
      description: 'مترجم Dart وأدوات التحليل والبناء خارج محرك Flutter الحالي.',
      estimatedSize: '80–160 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'kotlin', name: 'Kotlin Compiler',
      description: 'مترجم Kotlin للمشاريع المستقلة.',
      estimatedSize: '70–150 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'dotnet', name: '.NET SDK',
      description: 'أدوات بناء وتشغيل C# و.NET على ARM64.',
      estimatedSize: '120–250 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'swift', name: 'Swift',
      description: 'أدوات Swift compiler وواجهات التشغيل المتوافقة.',
      estimatedSize: '150–300 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'lua', name: 'Lua',
      description: 'مفسر Lua للسكربتات.',
      estimatedSize: '3–10 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'perl', name: 'Perl',
      description: 'مفسر Perl ومكتباته الأساسية.',
      estimatedSize: '10–30 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'powershell', name: 'PowerShell',
      description: 'بيئة PowerShell المعتمدة على .NET.',
      estimatedSize: '80–180 MB', state: RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(
      id: 'bash', name: 'Bash',
      description: 'مفسر أوامر Bash وأدواته الأساسية.',
      estimatedSize: '2–8 MB', state: RuntimeReleaseState.preparing),
  ];

  static LanguageRuntimeDescriptor? byId(String id) {
    for (final runtime in runtimes) {
      if (runtime.id == id) return runtime;
    }
    return null;
  }

  static List<LanguageRuntimeDescriptor> get downloadable =>
      runtimes.where((runtime) => runtime.canDownload).toList(growable: false);
}
