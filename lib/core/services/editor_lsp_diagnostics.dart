import 'editor_syntax_diagnostics.dart';

/// Converts versioned LSP diagnostics into editor offsets without allowing
/// stale or malformed server messages to overwrite the current document state.
class EditorLspDiagnostics {
  const EditorLspDiagnostics._();

  /// Returns null when the notification is unrelated or invalid. An empty
  /// list is a valid publishDiagnostics notification that clears diagnostics.
  static List<EditorSyntaxDiagnostic>? parse({
    required Object? params,
    required String documentUri,
    required int currentVersion,
    required String source,
  }) {
    if (params is! Map || params['uri']?.toString() != documentUri) {
      return null;
    }

    final rawVersion = params['version'];
    if (rawVersion != null &&
        (rawVersion is! int || rawVersion != currentVersion)) {
      return null;
    }

    final rawDiagnostics = params['diagnostics'];
    if (rawDiagnostics is! List) return null;

    final lines = source.split('\n');
    final converted = <EditorSyntaxDiagnostic>[];
    for (final raw in rawDiagnostics) {
      if (raw is! Map) continue;
      final diagnostic = raw.cast<Object?, Object?>();
      final range = diagnostic['range'];
      final start = range is Map ? range['start'] : null;
      if (start is! Map) continue;

      final rawLine = start['line'];
      final rawCharacter = start['character'];
      if (rawLine is! int || rawCharacter is! int) continue;
      if (rawLine < 0 || rawLine >= lines.length || rawCharacter < 0) {
        continue;
      }

      // Dart string indices are UTF-16 code units, matching LSP positions.
      final safeColumn = rawCharacter.clamp(0, lines[rawLine].length).toInt();
      var offset = safeColumn;
      for (var i = 0; i < rawLine; i++) {
        offset += lines[i].length + 1;
      }
      converted.add(EditorSyntaxDiagnostic(
        offset: offset,
        line: rawLine + 1,
        column: safeColumn + 1,
        message: diagnostic['message']?.toString() ?? 'مشكلة غير محددة',
      ));
    }
    return converted;
  }
}
