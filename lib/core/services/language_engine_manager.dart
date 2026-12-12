/// Runtime routing and language capability registry.
///
/// Editing/highlighting support is deliberately separate from execution:
/// recognizing a source file never implies that Bisho can compile or run it.
enum LanguageEngine {
  webProject,
  webCode,
  jsonViewer,
  pythonRuntime,
  languageRuntime,
  unsupported,
}

class LanguageCapabilities {
  const LanguageCapabilities({
    required this.language,
    required this.extensions,
    required this.syntaxHighlighting,
    required this.structuralDiagnostics,
    required this.executionEngine,
    this.note = '',
  });

  final String language;
  final List<String> extensions;
  final bool syntaxHighlighting;
  final bool structuralDiagnostics;
  final bool executionEngine;
  final String note;
}

class LanguageEngineManager {
  const LanguageEngineManager._();

  static const List<LanguageCapabilities> capabilities = [
    LanguageCapabilities(language: 'Dart', extensions: ['dart'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر Dart SDK ARM64/musl المثبت في بيئة Alpine المعزولة.'),
    LanguageCapabilities(language: 'Python', extensions: ['py', 'pyw', 'pyi'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر مفسر Python المثبت في بيئة Alpine ARM64.'),
    LanguageCapabilities(language: 'JavaScript', extensions: ['js', 'mjs', 'cjs'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تنفيذ JavaScript داخل WebView؛ ليس Node.js.'),
    LanguageCapabilities(language: 'TypeScript', extensions: ['ts', 'tsx'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false, note: 'تلوين وفحص بنيوي فقط؛ يلزم مترجم TypeScript قبل التشغيل.'),
    LanguageCapabilities(language: 'Java', extensions: ['java'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر Java JDK المثبت في Alpine ARM64.'),
    LanguageCapabilities(language: 'Kotlin', extensions: ['kt', 'kts'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'Swift', extensions: ['swift'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'C', extensions: ['c', 'h'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'ترجمة وتشغيل محلي عبر Clang ARM64 المثبت.'),
    LanguageCapabilities(language: 'C++', extensions: ['cc', 'cpp', 'cxx', 'hh', 'hpp', 'hxx'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'ترجمة وتشغيل محلي عبر Clang++ ARM64 المثبت.'),
    LanguageCapabilities(language: 'Go', extensions: ['go'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر Go toolchain المثبت.'),
    LanguageCapabilities(language: 'Rust', extensions: ['rs'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'ترجمة وتشغيل محلي عبر rustc المثبت.'),
    LanguageCapabilities(language: 'PHP', extensions: ['php', 'phtml'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر PHP المثبت.'),
    LanguageCapabilities(language: 'C#', extensions: ['cs'], syntaxHighlighting: true, structuralDiagnostics: false, executionEngine: false, note: 'تلوين الكود متاح؛ يلزم تثبيت محرك .NET لتجميع وتشغيل C#.'),
    LanguageCapabilities(language: 'Ruby', extensions: ['rb', 'rake', 'gemspec'], syntaxHighlighting: true, structuralDiagnostics: false, executionEngine: true, note: 'تشغيل محلي عبر مفسر Ruby المثبت.'),
    LanguageCapabilities(language: 'TOML', extensions: ['toml'], syntaxHighlighting: false, structuralDiagnostics: false, executionEngine: false),
    LanguageCapabilities(language: 'GraphQL', extensions: ['graphql', 'gql'], syntaxHighlighting: false, structuralDiagnostics: false, executionEngine: false),
    LanguageCapabilities(language: 'PowerShell', extensions: ['ps1', 'psm1'], syntaxHighlighting: false, structuralDiagnostics: false, executionEngine: false),
    LanguageCapabilities(language: 'CSS', extensions: ['css'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true),
    LanguageCapabilities(language: 'HTML', extensions: ['html', 'htm'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true),
    LanguageCapabilities(language: 'XML', extensions: ['xml', 'xhtml', 'xsd', 'xsl'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'SVG', extensions: ['svg'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true),
    LanguageCapabilities(language: 'JSON', extensions: ['json'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'YAML', extensions: ['yaml', 'yml'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'SQL', extensions: ['sql'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: false),
    LanguageCapabilities(language: 'Bash', extensions: ['sh', 'bash', 'zsh'], syntaxHighlighting: true, structuralDiagnostics: true, executionEngine: true, note: 'تشغيل محلي عبر Bash المثبت.'),
    LanguageCapabilities(language: 'Lua', extensions: ['lua'], syntaxHighlighting: true, structuralDiagnostics: false, executionEngine: true, note: 'تشغيل محلي عبر Lua المثبت.'),
    LanguageCapabilities(language: 'Perl', extensions: ['pl', 'pm'], syntaxHighlighting: true, structuralDiagnostics: false, executionEngine: true, note: 'تشغيل محلي عبر Perl المثبت.'),
    LanguageCapabilities(language: 'Markdown', extensions: ['md', 'markdown', 'mdown'], syntaxHighlighting: true, structuralDiagnostics: false, executionEngine: false),
    LanguageCapabilities(language: 'Plain Text', extensions: ['txt', 'log'], syntaxHighlighting: false, structuralDiagnostics: false, executionEngine: false),
  ];

  static String extensionOf(String fileName) {
    final name = fileName.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1
        ? ''
        : name.substring(dot + 1).toLowerCase();
  }

  static LanguageCapabilities? capabilitiesForFile(String fileName) {
    final extension = extensionOf(fileName);
    for (final item in capabilities) {
      if (item.extensions.contains(extension)) return item;
    }
    return null;
  }

  static String? languageForFile(String fileName) =>
      capabilitiesForFile(fileName)?.language;

  static bool hasStructuralDiagnostics(String fileName) =>
      capabilitiesForFile(fileName)?.structuralDiagnostics ?? false;

  static bool hasExecutionEngine(String fileName) {
    if (extensionOf(fileName) == 'pyi') return false;
    return capabilitiesForFile(fileName)?.executionEngine ?? false;
  }

  static String? runtimeIdForFile(String fileName) {
    switch (extensionOf(fileName)) {
      case 'dart': return 'dart';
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

  static LanguageEngine engineForFile(String fileName) {
    switch (extensionOf(fileName)) {
      case 'html':
      case 'htm':
        return LanguageEngine.webProject;
      case 'js':
      case 'mjs':
      case 'cjs':
      case 'css':
      case 'svg':
      case 'md':
      case 'markdown':
      case 'mdown':
      case 'xml':
      case 'xhtml':
      case 'xsd':
      case 'xsl':
      case 'yaml':
      case 'yml':
        return LanguageEngine.webCode;
      case 'json':
        return LanguageEngine.jsonViewer;
      case 'py':
      case 'pyw':
        return LanguageEngine.pythonRuntime;
      default:
        if (runtimeIdForFile(fileName) != null) return LanguageEngine.languageRuntime;

        return LanguageEngine.unsupported;
    }
  }

  static String? webModeForFile(String fileName) {
    switch (extensionOf(fileName)) {
      case 'js':
      case 'mjs':
      case 'cjs':
        return 'javascript';
      case 'css':
        return 'css';
      case 'svg':
        return 'svg';
      case 'md':
      case 'markdown':
      case 'mdown':
        return 'markdown';
      case 'xml':
      case 'xhtml':
      case 'xsd':
      case 'xsl':
        return 'xml';
      case 'yaml':
      case 'yml':
        return 'yaml';
      default:
        return null;
    }
  }
}
