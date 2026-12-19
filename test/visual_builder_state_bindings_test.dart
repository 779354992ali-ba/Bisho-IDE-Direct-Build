import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_variable_store.dart';

void main() {
  group('VisualVariableStore', () {
    test('creates typed variables with safe defaults', () {
      final store = VisualVariableStore();
      expect(store.add('title', VisualVariableType.string), isTrue);
      expect(store.add('count', VisualVariableType.integer), isTrue);
      expect(store.add('enabled', VisualVariableType.boolean), isTrue);
      expect(store['title']?.value, '');
      expect(store['count']?.value, 0);
      expect(store['enabled']?.value, false);
    });

    test('rejects invalid and duplicate identifiers', () {
      final store = VisualVariableStore();
      expect(store.add('2title', VisualVariableType.string), isFalse);
      expect(store.add('user-name', VisualVariableType.string), isFalse);
      expect(store.add('title', VisualVariableType.string), isTrue);
      expect(store.add('title', VisualVariableType.boolean), isFalse);
      expect(store.length, 1);
    });

    test('updates values without allowing invalid typed values', () {
      final store = VisualVariableStore();
      store.add('count', VisualVariableType.integer);
      store.add('enabled', VisualVariableType.boolean);
      expect(store.setValue('count', '42'), isTrue);
      expect(store['count']?.value, 42);
      expect(store.setValue('count', 'not-a-number'), isFalse);
      expect(store.setValue('enabled', 'true'), isTrue);
      expect(store.booleanValue('enabled'), isTrue);
      expect(store.setValue('enabled', 'perhaps'), isFalse);
      expect(store.setValue('missing', 1), isFalse);
    });

    test('renames and removes variables safely', () {
      final store = VisualVariableStore();
      store.add('first', VisualVariableType.string, initialValue: 'one');
      store.add('second', VisualVariableType.string);
      expect(store.rename('first', 'renamed'), isTrue);
      expect(store['renamed']?.value, 'one');
      expect(store.rename('renamed', 'second'), isFalse);
      expect(store.remove('renamed'), isTrue);
      expect(store.remove('renamed'), isFalse);
    });

    test('round-trips typed values and ignores malformed entries', () {
      final store = VisualVariableStore();
      store.add('title', VisualVariableType.string, initialValue: 'مرحبا');
      store.add('count', VisualVariableType.integer, initialValue: 7);
      store.add('enabled', VisualVariableType.boolean, initialValue: true);

      final restored = VisualVariableStore()
        ..replaceFromJson([
          ...store.toJson(),
          {'name': 'bad-name', 'type': 'integer', 'value': 2},
          {'name': 'count', 'type': 'integer', 'value': 99},
        ]);

      expect(restored.length, 3);
      expect(restored.textValue('title'), 'مرحبا');
      expect(restored['count']?.value, 7);
      expect(restored.booleanValue('enabled'), isTrue);
    });
  });
}
