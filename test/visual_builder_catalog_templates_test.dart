import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/catalog/visual_component_catalog.dart';
import 'package:bisho_ide/features/visual_builder/catalog/visual_template_catalog.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  test('component catalog has unique kinds and complete category metadata', () {
    final definitions = VisualComponentCatalog.definitions;
    final kinds = definitions.map((item) => item.kind).toList();
    expect(kinds.toSet().length, kinds.length);
    expect(definitions.length, greaterThanOrEqualTo(20));
    expect(VisualComponentCatalog.categories, containsAll([
      'المحتوى', 'التخطيط', 'التفاعل', 'الإدخال', 'البيانات', 'التنقل',
    ]));
    for (final item in definitions) {
      expect(item.label, isNotEmpty, reason: item.kind);
      expect(item.category, isNotEmpty, reason: item.kind);
      expect(item.defaultText, isA<String>(), reason: item.kind);
      expect(item.description, isNotEmpty, reason: '${item.kind} needs palette guidance');
      expect(VisualComponentCatalog.byKind(item.kind), same(item));
    }
  });

  test('every starter template references only registered components', () {
    expect(VisualTemplateCatalog.definitions.length, greaterThanOrEqualTo(13));
    final keys = VisualTemplateCatalog.definitions.map((item) => item.key).toSet();
    expect(keys.length, VisualTemplateCatalog.definitions.length);
    for (final template in VisualTemplateCatalog.definitions) {
      expect(template.title, isNotEmpty, reason: template.key);
      expect(template.screenTitle, isNotEmpty, reason: template.key);
      expect(template.elements, isNotEmpty, reason: template.key);
      for (final element in template.elements) {
        expect(
          VisualComponentCatalog.byKind(element.kind),
          isNotNull,
          reason: '${template.key} uses unknown component ${element.kind}',
        );
      }
    }
  });

  test('component showcase covers the extended interactive component set', () {
    final showcase = VisualTemplateCatalog.byKey('component_showcase');
    expect(showcase, isNotNull);
    final kinds = showcase!.elements.map((item) => item.kind).toSet();
    expect(kinds, containsAll(
      VisualComponentCatalog.definitions.map((definition) => definition.kind),
    ));
  });

  testWidgets('component showcase is visible and editable in the visual designer', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(
      home: VisualAppBuilderScreen(initialTemplateKey: 'component_showcase'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('مكتبة المكونات'), findsOneWidget);
    expect(find.text('زر بإطار'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_canvas_node_15')),
      280,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is TextField && widget.decoration?.hintText == 'اكتب وصفاً تفصيلياً'), findsWidgets);
    expect(find.text('ابحث هنا'), findsWidgets);
    expect(find.text('تفعيل الخيار'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_canvas_node_18')),
      280,
      scrollable: find.descendant(of: find.byType(ReorderableListView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('تشغيل الإشعارات'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('visual_builder_canvas_node_19')),
      280,
      scrollable: find.descendant(of: find.byType(ReorderableListView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_19')));
    await tester.pumpAndSettle();
    expect(find.text('الخيار الأول'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('التقدم'),
      280,
      scrollable: find.descendant(of: find.byType(ReorderableListView), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('التقدم'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('عنصر القائمة'),
      280,
      scrollable: find.descendant(of: find.byType(ReorderableListView), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('عنصر القائمة'), findsWidgets);
  });

  testWidgets('every catalog component can be inserted and selected for property editing', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    for (final definition in VisualComponentCatalog.definitions) {
      final paletteItem = find.text(definition.label).first;
      await tester.ensureVisible(paletteItem);
      await tester.tap(paletteItem);
      await tester.pumpAndSettle();
      expect(find.text(definition.kind.toUpperCase()), findsOneWidget,
          reason: 'The ${definition.kind} component should be selectable.');
      expect(find.byType(TextFormField), findsOneWidget,
          reason: 'The ${definition.kind} component should expose editable content.');
    }
  });

  testWidgets('user-defined templates preserve and restore the current component set', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(
      home: VisualAppBuilderScreen(initialTemplateKey: 'component_showcase'),
    ));
    await tester.pumpAndSettle();

    final checkboxNode=find.byKey(const ValueKey('visual_builder_canvas_node_17'));
    await tester.scrollUntilVisible(
      checkboxNode,
      280,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(checkboxNode);
    await tester.pumpAndSettle();
    final checkboxProperty = find.byType(CheckboxListTile).last;
    await tester.tap(checkboxProperty);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkboxProperty).value, isTrue);

    await tester.tap(find.byTooltip('حفظ الشاشة كقالب'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'قالب تجريبي');
    await tester.tap(find.text('حفظ القالب'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل الدخول'));
    await tester.pumpAndSettle();
    expect(find.text('البريد الإلكتروني'), findsWidgets);

    await tester.tap(find.byTooltip('إدراج قالب محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('قالب تجريبي'));
    await tester.pumpAndSettle();

    final restoredCanvasScroll = find.descendant(
      of: find.byType(ReorderableListView),
      matching: find.byType(Scrollable),
    ).first;
    for (var attempt = 0;
        attempt < 8 && find.text('تشغيل الإشعارات').evaluate().isEmpty;
        attempt++) {
      await tester.drag(restoredCanvasScroll, const Offset(0, -360));
      await tester.pumpAndSettle();
    }
    expect(find.text('تشغيل الإشعارات'), findsWidgets);
    for (var attempt = 0;
        attempt < 10 && find.text('عنصر القائمة').evaluate().isEmpty;
        attempt++) {
      final currentCanvasScroll = find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.drag(currentCanvasScroll, const Offset(0, -320));
      await tester.pumpAndSettle();
    }
    expect(find.text('عنصر القائمة'), findsWidgets);
    for (var attempt = 0;
        attempt < 10 && find.text('اكتب وصفاً تفصيلياً').evaluate().isEmpty;
        attempt++) {
      final currentCanvasScroll = find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.drag(currentCanvasScroll, const Offset(0, 320));
      await tester.pumpAndSettle();
    }
    expect(find.text('اكتب وصفاً تفصيلياً'), findsWidgets);
    await tester.tap(find.text('تفعيل الخيار').last);
    await tester.pumpAndSettle();
    final restoredCheckbox = find.byType(CheckboxListTile).last;
    expect(tester.widget<CheckboxListTile>(restoredCheckbox).value, isTrue);
  });

  testWidgets('saved component and template restore event flows and all editable fields', (tester) async {
    final savedNode = <String, Object?>{
      'id': 1,
      'kind': 'button',
      'text': 'زر بإجراء محفوظ',
      'color': 0xFFFFFFFF,
      'background': 0xFF2563EB,
      'size': 16,
      'padding': 12,
      'radius': 12,
      'height': 0,
      'width': 0,
      'spacing': 6,
      'alignment': 'stretch',
      'fontFamily': 'Cairo',
      'checked': false,
      'value': 0.5,
      'actionValue': '',
      'eventFlow': [
        {'type': 'set', 'variable': 'score', 'value': 9},
      ],
    };
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_widgets': jsonEncode([
        {'name': 'زر بإجراء', 'nodes': [savedNode], 'variables': [
          {'name': 'score', 'type': 'integer', 'value': 0},
        ]},
      ]),
      'bisho_visual_builder_saved_templates': jsonEncode([
        {'name': 'قالب بإجراء', 'screenTitle': 'قالب الأحداث', 'nodes': [savedNode], 'variables': [
          {'name': 'score', 'type': 'integer', 'value': 0},
        ]},
      ]),
    });
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('زر بإجراء'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualState['score'] = 9;"));

    exported = null;
    await tester.tap(find.byTooltip('إدراج قالب محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('قالب بإجراء'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualState['score'] = 9;"));
    expect(exported!.source, contains('قالب الأحداث'));
  });

  testWidgets('saved component and template entries can be deleted from their libraries', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_widgets': jsonEncode([
        {'name': 'مكوّن للحذف', 'nodes': [
          {'id': 1, 'kind': 'text', 'text': 'عنصر محفوظ'},
        ], 'variables': []},
      ]),
      'bisho_visual_builder_saved_templates': jsonEncode([
        {'name': 'قالب للحذف', 'screenTitle': 'قالب', 'nodes': [
          {'id': 1, 'kind': 'text', 'text': 'عنصر محفوظ'},
        ], 'variables': []},
      ]),
    });
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_saved_component_delete-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدراج قالب محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_saved_template_delete-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('bisho_visual_builder_widgets')!), isEmpty);
    expect(jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')!), isEmpty);
  });

  testWidgets('all six exporters include the component showcase', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const targets = <(int, String, List<String>)>[
      (0, 'Flutter', ['OutlinedButton', 'TextField(maxLines: 4', 'SearchBar', 'CheckboxListTile', 'SwitchListTile', 'Slider(value:', 'DropdownButton', 'CircleAvatar', 'LinearProgressIndicator', 'Chip(label:', 'ListTile(', 'Icons.favorite_rounded', 'SizedBox(height:']),
      (1, 'HTML', ['<button', '<textarea', 'type="search"', 'type="checkbox"', 'type="range"', '<select', 'border-radius:50%', '<progress', 'border-radius:999px', 'display:flex', '♥', 'height:']),
      (2, 'React', ['<button', '<textarea', 'type="search"', 'defaultChecked', 'type="range"', '<select', 'borderRadius:"50%"', '<progress', 'borderRadius:999', 'display:"flex"', '♥', 'height:']),
      (3, 'Vue', ['<button', '<textarea', 'type="search"', 'type="checkbox"', 'type="range"', '<select', 'border-radius:50%', '<progress', 'border-radius:999px', 'display:flex', '♥', 'height:']),
      (4, 'SwiftUI', ['buttonStyle(.bordered)', 'TextEditor', 'TextField(', 'Toggle(', 'Slider(value:', 'Menu(', 'AsyncImage', 'ProgressView(value:', 'Capsule()', 'Label(', 'heart.fill', 'frame(height:']),
      (5, 'Jetpack Compose', ['OutlinedButton', 'OutlinedTextField', 'Icons.Default.Search', 'Checkbox(', 'Switch(', 'Slider(value', 'DropdownMenu(', 'CircleShape', 'LinearProgressIndicator', 'AssistChip(', 'ListItem(', '♥', 'height(']),
    ];

    for (final target in targets) {
      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        home: VisualAppBuilderScreen(
          key: ValueKey('showcase-export-${target.$1}'),
          initialTemplateKey: 'component_showcase',
          initialTarget: target.$1,
          onExport: (value) => exported = value,
          exportOnInit: true,
        ),
      ));
      await tester.pump();
      expect(exported, isNotNull, reason: target.$2);
      for (final marker in target.$3) {
        expect(exported!.source, contains(marker), reason: '${target.$2} missing $marker');
      }
      expect(exported!.source, contains('الخيار الأول'), reason: target.$2);
      expect(exported!.source, contains('تشغيل الإشعارات'), reason: target.$2);
      expect(exported!.files, isNotEmpty, reason: target.$2);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
