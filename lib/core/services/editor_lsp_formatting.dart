/// Safely validates and converts LSP TextEdits into Dart UTF-16 offsets.
class EditorLspFormatting {
  EditorLspFormatting._();

  /// Returns null when any edit is malformed, out of bounds, or overlapping.
  ///
  /// LSP positions and Dart string offsets both count UTF-16 code units.
  /// Edits are returned in ascending source order and should be applied from
  /// the end of the document toward the beginning.
  static List<({int start, int end, String text})>? parse(
    String source,
    Object? rawEdits,
  ) {
    if (rawEdits is! List || rawEdits.isEmpty) return null;

    final lines = source.split('\n');
    final lineOffsets = <int>[];
    var offset = 0;
    for (final line in lines) {
      lineOffsets.add(offset);
      offset += line.length + 1;
    }

    int? positionOffset(Object? rawPosition) {
      if (rawPosition is! Map) return null;
      final rawLine = rawPosition['line'];
      final rawCharacter = rawPosition['character'];
      if (rawLine is! int || rawCharacter is! int) return null;
      if (rawLine < 0 || rawLine >= lines.length) return null;
      if (rawCharacter < 0 || rawCharacter > lines[rawLine].length) {
        return null;
      }
      return lineOffsets[rawLine] + rawCharacter;
    }

    final edits = <({int start, int end, String text})>[];
    for (final raw in rawEdits) {
      if (raw is! Map) return null;
      final range = raw['range'];
      if (range is! Map) return null;
      final start = positionOffset(range['start']);
      final end = positionOffset(range['end']);
      final newText = raw['newText'];
      if (start == null || end == null || end < start || newText is! String) {
        return null;
      }
      edits.add((start: start, end: end, text: newText));
    }

    edits.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });
    for (var i = 1; i < edits.length; i++) {
      final previous = edits[i - 1];
      final current = edits[i];
      if (current.start < previous.end ||
          current.start == previous.start) {
        return null;
      }
    }
    return edits;
  }
}
