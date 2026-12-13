import 'editor_symbol_index.dart';

/// Bounded lexical index for declarations in sibling project files.
///
/// This deliberately avoids parsing every file or retaining source buffers.
/// The caller supplies only small, already-read files from the trusted project
/// tree. Semantic completion remains the responsibility of an optional LSP.
class EditorWorkspaceSymbolIndex {
  const EditorWorkspaceSymbolIndex._();

  static const int maximumFiles = 48;
  static const int maximumSourceLengthPerFile = 64 * 1024;
  static const int maximumTotalSourceLength = 256 * 1024;
  static const int maximumSymbolsPerFile = 48;

  static const Map<String, Set<String>> _extensions = {
    'Dart': {'.dart'},
    'Python': {'.py', '.pyw'},
    'JavaScript': {'.js', '.jsx', '.mjs', '.cjs'},
    'TypeScript': {'.ts', '.tsx', '.mts', '.cts'},
    'Java': {'.java'},
    'Kotlin': {'.kt', '.kts'},
    'Swift': {'.swift'},
    'C': {'.c', '.h'},
    'C++': {'.cc', '.cpp', '.cxx', '.hh', '.hpp', '.hxx'},
    'Go': {'.go'},
    'Rust': {'.rs'},
    'PHP': {'.php'},
    'Ruby': {'.rb'},
    'Bash': {'.sh', '.bash'},
    'CSS': {'.css', '.scss', '.sass'},
    'HTML': {'.html', '.htm'},
    'XML': {'.xml'},
    'SQL': {'.sql'},
  };

  /// Returns declaration completions from at most 48 sibling source files.
  ///
  /// Paths are sorted to make results deterministic. The active document is
  /// excluded because its declarations are already indexed by the editor.
  /// Large files and unsupported extensions are ignored without throwing.
  static List<String> candidates({
    required Map<String, String> sources,
    required String language,
    String? excludePath,
    int maximumResults = 100,
  }) {
    if (maximumResults <= 0 || sources.isEmpty) return const [];
    final extensions = _extensions[language];
    if (extensions == null) return const [];

    final excluded = _normalizePath(excludePath ?? '');
    final paths = sources.keys.toList()..sort();
    final seen = <String>{};
    final result = <String>[];
    var indexedFiles = 0;
    var totalLength = 0;

    for (final path in paths) {
      if (indexedFiles >= maximumFiles ||
          result.length >= maximumResults ||
          _normalizePath(path) == excluded ||
          !_hasSupportedExtension(path, extensions)) {
        continue;
      }
      final source = sources[path];
      if (source == null ||
          source.isEmpty ||
          source.length > maximumSourceLengthPerFile ||
          totalLength + source.length > maximumTotalSourceLength) {
        continue;
      }

      indexedFiles++;
      totalLength += source.length;
      final symbols = EditorSymbolIndex.scan(
        source,
        language: language,
        maximumResults: maximumSymbolsPerFile,
      );
      for (final symbol in symbols) {
        final candidate = symbol.kind == 'function' || symbol.kind == 'method'
            ? '${symbol.name}()'
            : symbol.name;
        if (seen.add(candidate.toLowerCase())) result.add(candidate);
        if (result.length >= maximumResults) break;
      }
    }
    return result;
  }

  static bool supportsPath(String path, String language) {\n    final extensions = _extensions[language];\n    return extensions != null && _hasSupportedExtension(path, extensions);\n  }\n\n  static bool _hasSupportedExtension(String path, Set<String> extensions) {
    final name = path.replaceAll('\\', '/').split('/').last.toLowerCase();
    final dot = name.lastIndexOf('.');
    return dot >= 0 && extensions.contains(name.substring(dot));
  }

  static String _normalizePath(String path) =>
      path.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');
}
