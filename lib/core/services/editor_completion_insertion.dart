/// Safely replaces the active identifier prefix or selected editor text
/// with a completion candidate while preserving UTF-16 cursor semantics.
class EditorCompletionInsertionResult {
  final String text;
  final int cursorOffset;

  const EditorCompletionInsertionResult({
    required this.text,
    required this.cursorOffset,
  });
}

class EditorCompletionInsertion {
  const EditorCompletionInsertion._();

  static EditorCompletionInsertionResult? apply({
    required String source,
    required String suggestion,
    required int selectionBaseOffset,
    required int selectionExtentOffset,
    required bool selectionIsValid,
  }) {
    if (suggestion.isEmpty) return null;

    int start;
    int end;
    if (selectionIsValid &&
        selectionBaseOffset >= 0 &&
        selectionBaseOffset <= source.length &&
        selectionExtentOffset >= 0 &&
        selectionExtentOffset <= source.length) {
      start = selectionBaseOffset < selectionExtentOffset
          ? selectionBaseOffset
          : selectionExtentOffset;
      end = selectionBaseOffset > selectionExtentOffset
          ? selectionBaseOffset
          : selectionExtentOffset;
      if (start == end) {
        final prefix = source.substring(0, end);
        final match =
            RegExp(r'[A-Za-z_][A-Za-z0-9_]*$').firstMatch(prefix);
        start = match?.start ?? end;
      }
    } else {
      start = source.length;
      end = source.length;
    }

    final updated = source.replaceRange(start, end, suggestion);
    final insideCall = suggestion.endsWith('()');
    final cursor = start + suggestion.length - (insideCall ? 1 : 0);
    return EditorCompletionInsertionResult(
      text: updated,
      cursorOffset: cursor,
    );
  }
}
