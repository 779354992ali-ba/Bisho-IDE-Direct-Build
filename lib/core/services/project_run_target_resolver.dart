/// Selects a real project entry point without confusing editor support
/// with an executable runtime. Paths are SAF document identities, not OS paths.
enum ProjectRunTargetKind { flutter, web, python, language, unsupported }

class ProjectRunFile {
  const ProjectRunFile({
    required this.name,
    required this.uri,
    required this.parentUri,
  });

  final String name;
  final String uri;
  final String? parentUri;
}

class ProjectRunTarget {
  const ProjectRunTarget({
    required this.kind,
    this.entry,
    this.message = '',
  });

  final ProjectRunTargetKind kind;
  final ProjectRunFile? entry;
  final String message;
}

class ProjectRunTargetResolver {
  const ProjectRunTargetResolver._();

  static ProjectRunTarget resolve({
    required String rootUri,
    required Iterable<ProjectRunFile> files,
    String? activeFileUri,
    String? pubspecContent,
  }) {
    final all = files.toList(growable: false);
    final rootFiles = all.where((file) => file.parentUri == rootUri).toList();
    final byRootName = <String, ProjectRunFile>{
      for (final file in rootFiles) file.name.toLowerCase(): file,
    };

    if (pubspecContent != null && _isFlutterManifest(pubspecContent)) {
      return const ProjectRunTarget(
        kind: ProjectRunTargetKind.flutter,
        message: 'تم التعرف على مشروع Flutter من pubspec.yaml في جذر المشروع.',
      );
    }

    // A project preview must start from its root index so relative CSS,
    // JavaScript, images and nested assets resolve from the same directory.
    final webEntry = byRootName['index.html'] ?? byRootName['index.htm'];
    if (webEntry != null) {
      return ProjectRunTarget(kind: ProjectRunTargetKind.web, entry: webEntry);
    }

    final active = _findByUri(all, activeFileUri);
    if (active != null && _extension(active.name) == 'html') {
      return ProjectRunTarget(kind: ProjectRunTargetKind.web, entry: active);
    }

    const pythonEntrypoints = ['main.py', 'app.py', 'run.py'];
    final pythonEntry = _firstNamed(rootFiles, pythonEntrypoints) ??
        (active != null && _isPython(active.name) ? active : null) ??
        _firstNamed(all, pythonEntrypoints) ??
        rootFiles.cast<ProjectRunFile?>().firstWhere(
          (file) => file != null && _isPython(file.name),
          orElse: () => null,
        ) ??
        all.cast<ProjectRunFile?>().firstWhere(
          (file) => file != null && _isPython(file.name),
          orElse: () => null,
        );
    if (pythonEntry != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.python,
        entry: pythonEntry,
        message: 'تم اختيار نقطة تشغيل Python؛ تُشغّل الملفات التي يدعمها المحرك الحالي.',
      );
    }

    final activeRuntime = active != null
        ? _runtimeId(active.name)
        : null;
    if (active != null && activeRuntime != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.language,
        entry: active,
        message: 'تم اختيار الملف المفتوح لأنه يملك محرك تشغيل معروفًا.',
      );
    }

    const languageEntrypoints = [
      'main.js', 'index.js', 'app.js', 'server.js',
      'Main.java', 'main.c', 'main.cpp', 'main.go', 'main.rs',
      'index.php', 'main.php', 'main.rb', 'main.lua', 'main.pl',
      'main.sh', 'main.bash',
    ];
    final languageEntry = _firstNamed(rootFiles, languageEntrypoints) ??
        _firstNamed(all, languageEntrypoints) ??
        rootFiles.cast<ProjectRunFile?>().firstWhere(
          (file) => file != null && _runtimeId(file.name) != null,
          orElse: () => null,
        ) ??
        all.cast<ProjectRunFile?>().firstWhere(
          (file) => file != null && _runtimeId(file.name) != null,
          orElse: () => null,
        );
    if (languageEntry != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.language,
        entry: languageEntry,
      );
    }

    return const ProjectRunTarget(
      kind: ProjectRunTargetKind.unsupported,
      message: 'لم يتم العثور على نقطة تشغيل معروفة في جذر المشروع أو ملفاته.',
    );
  }

  static bool _isFlutterManifest(String source) =>
      RegExp(r'^\s+sdk\s*:\s*flutter\s*$', multiLine: true)
          .hasMatch(source);

  static ProjectRunFile? _findByUri(List<ProjectRunFile> files, String? uri) {
    if (uri == null || uri.isEmpty) return null;
    for (final file in files) {
      if (file.uri == uri) return file;
    }
    return null;
  }

  static ProjectRunFile? _firstNamed(
    List<ProjectRunFile> files,
    List<String> names,
  ) {
    for (final name in names) {
      for (final file in files) {
        if (file.name.toLowerCase() == name.toLowerCase()) return file;
      }
    }
    return null;
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1
        ? ''
        : name.substring(dot + 1).toLowerCase();
  }

  static bool _isPython(String name) =>
      const {'py', 'pyw'}.contains(_extension(name));

  static String? _runtimeId(String name) {
    switch (_extension(name)) {
      case 'js':
      case 'mjs':
      case 'cjs': return 'node';
      case 'java': return 'java';
      case 'c':
      case 'h':
      case 'cc':
      case 'cpp':
      case 'cxx':
      case 'hh':
      case 'hpp':
      case 'hxx': return 'clang';
      case 'go': return 'go';
      case 'rs': return 'rust';
      case 'php':
      case 'phtml': return 'php';
      case 'rb':
      case 'rake':
      case 'gemspec': return 'ruby';
      case 'lua': return 'lua';
      case 'pl':
      case 'pm': return 'perl';
      case 'sh':
      case 'bash':
      case 'zsh': return 'bash';
      default: return null;
    }
  }
}
, multiLine: true)
          .hasMatch(source);

  static ProjectRunFile? _findByUri(List<ProjectRunFile> files, String? uri) {
    if (uri == null || uri.isEmpty) return null;
    for (final file in files) {
      if (file.uri == uri) return file;
    }
    return null;
  }

  static ProjectRunFile? _firstNamed(
    List<ProjectRunFile> files,
    List<String> names,
  ) {
    for (final name in names) {
      for (final file in files) {
        if (file.name.toLowerCase() == name.toLowerCase()) return file;
      }
    }
    return null;
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1
        ? ''
        : name.substring(dot + 1).toLowerCase();
  }

  static bool _isPython(String name) =>
      const {'py', 'pyw'}.contains(_extension(name));

  static String? _runtimeId(String name) {
    switch (_extension(name)) {
      case 'js':
      case 'mjs':
      case 'cjs': return 'node';
      case 'java': return 'java';
      case 'c':
      case 'h':
      case 'cc':
      case 'cpp':
      case 'cxx':
      case 'hh':
      case 'hpp':
      case 'hxx': return 'clang';
      case 'go': return 'go';
      case 'rs': return 'rust';
      case 'php':
      case 'phtml': return 'php';
      case 'rb':
      case 'rake':
      case 'gemspec': return 'ruby';
      case 'lua': return 'lua';
      case 'pl':
      case 'pm': return 'perl';
      case 'sh':
      case 'bash':
      case 'zsh': return 'bash';
      default: return null;
    }
  }
}
