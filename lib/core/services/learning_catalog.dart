enum LearningItemKind { template, component, lesson, challenge }

enum LearningDifficulty { beginner, intermediate, advanced }

class LearningCatalogItem {
  const LearningCatalogItem({
    required this.id,
    required this.title,
    required this.description,
    required this.kind,
    required this.difficulty,
    this.tags = const <String>[],
    this.offlineAvailable = false,
    this.points = 0,
  });

  final String id;
  final String title;
  final String description;
  final LearningItemKind kind;
  final LearningDifficulty difficulty;
  final List<String> tags;
  final bool offlineAvailable;
  final int points;
}

class LearningProgress {
  const LearningProgress({
    this.completed = const <String>{},
    this.points = 0,
  });

  final Set<String> completed;
  final int points;

  LearningProgress complete(LearningCatalogItem item) {
    if (completed.contains(item.id)) return this;
    return LearningProgress(
      completed: {...completed, item.id},
      points: points + item.points,
    );
  }
}

class LearningCatalog {
  const LearningCatalog(this.items);

  final List<LearningCatalogItem> items;

  List<LearningCatalogItem> search({
    String query = '',
    LearningItemKind? kind,
    LearningDifficulty? difficulty,
    bool offlineOnly = false,
  }) {
    final normalized = query.trim().toLowerCase();
    return List.unmodifiable(items.where((item) {
      if (kind != null && item.kind != kind) return false;
      if (difficulty != null && item.difficulty != difficulty) return false;
      if (offlineOnly && !item.offlineAvailable) return false;
      if (normalized.isEmpty) return true;
      final haystack = [
        item.title,
        item.description,
        ...item.tags,
      ].join(' ').toLowerCase();
      return haystack.contains(normalized);
    }));
  }

  LearningCatalogItem? find(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }
}
