/// Deterministic project detection and entry-point selection for SAF workspaces.
///
/// The resolver only selects files that belong to the selected project tree.
/// It does not infer that an editor-supported language has an installed runtime.
enum ProjectRunTargetKind { flutter, web, webCode, python, language, unsupported }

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
    this.runtimeId,
    this.message = '',
  });

  final ProjectRunTargetKind kind;
  final ProjectRunFile? entry;
  final String? runtimeId;
  final String message;
}

class ProjectRunTargetResolver {
  const ProjectRunTargetResolver._();

  static const _pythonEntryNames = <String>['main.py', 'app.py', 'run.py'];
  static const _javascriptEntryNames = <String>[
    'main.js', 'index.js', 'app.js', 'server.js',
  ];
  static const _languageEntryNames = <String>[
    'Main.java', 'main.c', 'main.cpp', 'main.go', 'main.rs',
    'index.php', 'main.php', 'main.rb', 'main.lua', 'main.pl',
    'main.sh', 'main.bash',
  ];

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
    final hasRootManifest = byRootName.containsKey('pubspec.yaml');

    if (hasRootManifest &&
        pubspecContent != null &&
        _isFlutterManifest(pubspecContent) &&
        byRootName.containsKey('lib')) {
      return const ProjectRunTarget(
        kind: ProjectRunTargetKind.flutter,
        message: 'تم التعرف على مشروع Flutter من ملف pubspec.yaml في الجذر.',
      );
    }

    // A root HTML entry is authoritative: it preserves relative CSS, JS,
    // image and nested asset paths in the existing project preview server.
    final htmlEntry = byRootName['index.html'] ?? byRootName['index.htm'];
    if (htmlEntry != null) {
      return ProjectRunTarget(kind: ProjectRunTargetKind.web, entry: htmlEntry);
    }

    final active = _findByUri(all, activeFileUri);
    if (active != null && _extension(active.name) == 'html') {
      return ProjectRunTarget(kind: ProjectRunTargetKind.web, entry: active);
    }
    if (active != null && _isJavaScript(active.name)) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.webCode,
        entry: active,
        message: 'سيتم تشغيل JavaScript في مشغل WebView المدمج.',
      );
    }

    // Prefer a conventional root entry, then the active file, then a
    // conventional nested entry. This avoids selecting examples over the
    // user's open file while keeping root entry points deterministic.
    final pythonEntry = _firstNamed(rootFiles, _pythonEntryNames) ??
        (active != null && _isPython(active.name) ? active : null) ??
        _firstNamed(all, _pythonEntryNames) ??
        _firstMatching(rootFiles, _isPython) ??
        _firstMatching(all, _isPython);
    if (pythonEntry != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.python,
        entry: pythonEntry,
        runtimeId: 'python',
        message: 'تم تحديد ملف Python كنقطة تشغيل للمشروع.',
      );
    }

    if (active != null) {
      final activeRuntime = runtimeIdForFile(active.name);
      if (activeRuntime != null) {
        return ProjectRunTarget(
          kind: ProjectRunTargetKind.language,
          entry: active,
          runtimeId: activeRuntime,
          message: 'تم اختيار الملف المفتوح لأنه يملك مسار تشغيل معروفًا.',
        );
      }
    }

    final javascriptEntry = _firstNamed(rootFiles, _javascriptEntryNames) ??
        _firstNamed(all, _javascriptEntryNames);
    if (javascriptEntry != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.webCode,
        entry: javascriptEntry,
        message: 'سيتم تشغيل JavaScript في مشغل WebView المدمج.',
      );
    }

    final languageEntry = _firstNamed(rootFiles, _languageEntryNames) ??
        _firstNamed(all, _languageEntryNames) ??
        _firstMatching(rootFiles, (file) => runtimeIdForFile(file.name) != null) ??
        _firstMatching(all, (file) => runtimeIdForFile(file.name) != null);
    if (languageEntry != null) {
      return ProjectRunTarget(
        kind: ProjectRunTargetKind.language,
        entry: languageEntry,
        runtimeId: runtimeIdForFile(languageEntry.name),
        message: 'تم العثور على ملف قابل للتشغيل في المشروع.',
      );
    }

    return const ProjectRunTarget(
      kind: ProjectRunTargetKind.unsupported,
      message: 'لم يتم العثور على نقطة تشغيل مدعومة. أضف ملف بداية معروفًا أو افتح الملف الذي تريد تشغيله.',
    );
  }

  static bool _isFlutterManifest(String source) {
    // Only dependencies/dev_dependencies entries declaring sdk: flutter
    // identify a Flutter package. A top-level "flutter:" configuration block
    // alone is not sufficient.
    final sections = RegExp(
      r'(?ms)^(?:dependencies|dev_dependencies)\s*:\s*\n((?:[ \t]+.*\n?)*)',
    ).allMatches(source);
    for (final section in sections) {
      final body = section.group(1) ?? '';
      if (RegExp(
        r'(?ms)^[ \t]{2,}flutter\s*:\s*\n[ \t]{4,}sdk\s*:\s*flutter\s*$',
      ).hasMatch(body)) {
        return true;
      }
    }
    return false;
  }

  static ProjectRunFile? _findByUri(
    List<ProjectRunFile> files,
    String? uri,
  ) {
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

  static ProjectRunFile? _firstMatching(
    List<ProjectRunFile> files,
    bool Function(ProjectRunFile file) predicate,
  ) {
    for (final file in files) {
      if (predicate(file)) return file;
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

  static bool _isJavaScript(String name) =>
      const {'js', 'mjs', 'cjs'}.contains(_extension(name));

  static String? runtimeIdForFile(String name) {
    switch (_extension(name)) {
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
      case 'cs': return 'dotnet';
      case 'kt':
      case 'kts': return 'kotlin';
      default: return null;
    }
  }
}
