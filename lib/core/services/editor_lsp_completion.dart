/// Normalizes LSP CompletionItem[] and CompletionList responses into safe,
/// lightweight insertion candidates for the editor's existing suggestion bar.
class EditorLspCompletion {
  const EditorLspCompletion._();

  static List<String> candidates(
    Object? response, {
    int maximumResults = 8,
  }) {
    if (maximumResults <= 0) return const [];
    final rawItems = response is List
        ? response
        : response is Map
            ? (response['items'] ?? response['value'])
            : null;
    if (rawItems is! List) return const [];

    final indexed = <({String value, String sort, int order})>[];
    final seen = <String>{};
    for (var index = 0; index < rawItems.length; index++) {
      final raw = rawItems[index];
      if (raw is! Map) continue;
      final item = raw.cast<Object?, Object?>();
      final label = item['label'];
      if (label is! String || label.trim().isEmpty) continue;

      final insertText = item['insertText'];
      // textEdit.newText is deliberately not applied here: the suggestion bar
      // replaces only the current identifier prefix, not the server's range.
      // Using newText without honoring that range could duplicate or delete
      // neighboring source text. A full range-aware edit uses WorkspaceEdit.
      final rawValue = insertText is String && insertText.isNotEmpty
          ? insertText
          : label;
      final value = _removeSnippetPlaceholders(rawValue).trim();
      if (value.isEmpty || !seen.add(value)) continue;
      final sortText = item['sortText'];
      indexed.add((
        value: value,
        sort: sortText is String ? sortText : label,
        order: index,
      ));
    }

    indexed.sort((a, b) {
      final bySort = a.sort.compareTo(b.sort);
      return bySort != 0 ? bySort : a.order.compareTo(b.order);
    });
    return indexed
        .take(maximumResults)
        .map((item) => item.value)
        .toList(growable: false);
  }

  static String _removeSnippetPlaceholders(String value) {
    return value
        .replaceAllMapped(
          RegExp(r'\$\{\d+:([^}]*)\}'),
          (match) => match.group(1) ?? '',
        )
        .replaceAll(RegExp(r'\$\{\d+\}'), '')
        .replaceAll(RegExp(r'\$\d+'), '');
  }
}
