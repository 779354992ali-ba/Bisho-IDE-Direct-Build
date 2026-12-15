enum CompletionSource { local, languageServer, assistant }

class SmartCompletionItem {
  const SmartCompletionItem({
    required this.label,
    required this.insertText,
    this.detail = '',
    this.score = 0,
    this.source = CompletionSource.local,
  });

  final String label;
  final String insertText;
  final String detail;
  final double score;
  final CompletionSource source;
}

class SmartCompletionEngine {
  const SmartCompletionEngine();

  List<SmartCompletionItem> rank(
    Iterable<SmartCompletionItem> items, {
    required String prefix,
    int limit = 20,
  }) {
    final normalized = prefix.toLowerCase();
    final ranked = items.map((item) {
      final label = item.label.toLowerCase();
      final starts = normalized.isEmpty || label.startsWith(normalized);
      final contains = normalized.isNotEmpty && label.contains(normalized);
      final matchBoost = starts ? 100 : (contains ? 40 : 0);
      final sourceBoost = switch (item.source) {
        CompletionSource.languageServer => 8,
        CompletionSource.assistant => 4,
        CompletionSource.local => 0,
      };
      return (item: item, value: item.score + matchBoost + sourceBoost);
    }).where((entry) => normalized.isEmpty ||
        entry.item.label.toLowerCase().contains(normalized)).toList();
    ranked.sort((a, b) {
      final score = b.value.compareTo(a.value);
      return score != 0 ? score : a.item.label.compareTo(b.item.label);
    });
    return ranked.take(limit.clamp(0, ranked.length))
        .map((entry) => entry.item).toList(growable: false);
  }
}
