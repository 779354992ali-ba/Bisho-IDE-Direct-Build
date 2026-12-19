import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';
import 'package:bisho_ide/features/visual_builder/visual_variable_store.dart';
import 'visual_builder_logic_flow_test.dart' as phase4_logic;
import 'visual_builder_logic_editor_test.dart' as phase4_editor;
import 'visual_builder_logic_persistence_test.dart' as phase4_persistence;

void main() {
  phase4_logic.registerVisualLogicFlowTests();
  phase4_editor.registerVisualLogicEditorTests();
  phase4_persistence.registerVisualLogicPersistenceTests();
  group('VisualVariableStore', () {
    test('creates typed variables with safe defaults', () {
      final store = VisualVariableStore();
      expect(store.add('title', VisualVariableType.string), isTrue);
      expect(store.add('count', VisualVariableType.integer), isTrue);
      expect(store.add('fraction', VisualVariableType.integer, initialValue: 1.5), isFalse);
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
      expect(store.setValue('count', 1.5), isFalse);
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
          {'name': 'unknown', 'type': 'decimal', 'value': 2.5},
          {'name': 'count', 'type': 'integer', 'value': 99},
        ]);

      expect(restored.length, 3);
      expect(restored.textValue('title'), 'مرحبا');
      expect(restored['count']?.value, 7);
      expect(restored.booleanValue('enabled'), isTrue);
    });
  });

  testWidgets('designer binds text and visibility, mutates state, and exports Stateful Flutter code',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'headline');
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual-variable-headline')), 'مرحبا');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'showTitle');
    await tester.tap(find.byKey(const ValueKey('visual_variable_type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bool · منطقي'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual-variable-showTitle')), 'true');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'counter');
    await tester.tap(find.byKey(const ValueKey('visual_variable_type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('int · عدد صحيح'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_binding_text')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('headline · string').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_binding_visibility')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('showTitle · boolean').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إعادة تسمية headline'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'pageTitle');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual-variable-pageTitle')), 'مرحبا');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
    expect(find.text('مرحبا'), findsOneWidget);

    await tester.tap(find.text('مربع اختيار').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_binding_action')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('showTitle · boolean').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_4')));
    await tester.pumpAndSettle();
    expect(find.text('مرحبا'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_4')));
    await tester.pumpAndSettle();
    expect(find.text('مرحبا'), findsOneWidget);

    await tester.tap(find.text('زر ممتلئ').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_binding_action')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('counter · integer').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_binding_action_value')), '8');
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(
        find.byKey(const ValueKey('visual-variable-counter')),
      ).initialValue,
      '8',
    );
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(
        find.byKey(const ValueKey('visual-variable-counter')),
      ).initialValue,
      '0',
    );
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(
        find.byKey(const ValueKey('visual-variable-counter')),
      ).initialValue,
      '8',
    );
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('مرحبا'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('final Map<String, dynamic> visualState'));
    expect(exported!.source, contains("visualState['pageTitle'].toString()"));
    expect(exported!.source, contains("visualState['showTitle'] == true"));
    expect(exported!.source, contains("CheckboxListTile(value: visualState['showTitle'] as bool"));
    expect(exported!.source, contains("visualState['showTitle'] = next ?? false;"));
    expect(exported!.source, contains("visualState['counter'] = 8;"));
    expect(exported!.source, contains('extends StatefulWidget'));
    expect(exported!.source, contains('setState(()'));
  });
}
