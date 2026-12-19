import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() => registerVisualLogicPersistenceTests();

void registerVisualLogicPersistenceTests() {
  testWidgets('event flow is stored in the design draft and restored', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    VisualBuilderExport? exported;
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen(onExport: (value) => exported = value)));
    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'counter');
    await tester.tap(find.byKey(const ValueKey('visual_variable_type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('int · عدد صحيح').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_logic_editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '7');
    await tester.tap(find.text('إضافة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ التدفق'));
    await tester.pumpAndSettle();
    expect(find.text('محرر تدفق الأحداث · 1 إجراءات'), findsOneWidget);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('محرر تدفق الأحداث · 0 إجراءات'), findsOneWidget);
    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(find.text('محرر تدفق الأحداث · 1 إجراءات'), findsOneWidget);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("visualState['counter'] = 7;"));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map;
    final pages = saved['pages'] as List;
    final pageNodes = (pages.first as Map)['nodes'] as List;
    final button = pageNodes.firstWhere((entry) => (entry as Map)['id'] == 3) as Map;
    expect((button['logic'] as Map)['actions'], hasLength(1));

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_3')));
    await tester.pumpAndSettle();
    expect(find.text('محرر تدفق الأحداث · 1 إجراءات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
