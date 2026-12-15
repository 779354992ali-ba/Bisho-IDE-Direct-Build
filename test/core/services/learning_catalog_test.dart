import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/learning_catalog.dart';

void main() {
  const catalog = LearningCatalog([
    LearningCatalogItem(
      id: 'dart-basics',
      title: 'Dart basics',
      description: 'Variables and functions',
      kind: LearningItemKind.lesson,
      difficulty: LearningDifficulty.beginner,
      tags: ['dart', 'offline'],
      offlineAvailable: true,
      points: 10,
    ),
    LearningCatalogItem(
      id: 'shop-card',
      title: 'Shop card',
      description: 'Reusable Flutter component',
      kind: LearningItemKind.component,
      difficulty: LearningDifficulty.intermediate,
      tags: ['flutter', 'ui'],
    ),
  ]);

  test('searches title, description, and tags with filters', () {
    expect(catalog.search(query: 'FUNCTION').single.id, 'dart-basics');
    expect(catalog.search(kind: LearningItemKind.component).single.id, 'shop-card');
    expect(
      catalog.search(offlineOnly: true).single.id,
      'dart-basics',
    );
  });

  test('tracks points once per completed item', () {
    final item = catalog.find('dart-basics')!;
    final progress = const LearningProgress().complete(item);
    expect(progress.points, 10);
    expect(progress.complete(item).points, 10);
    expect(progress.completed, contains('dart-basics'));
  });
}
