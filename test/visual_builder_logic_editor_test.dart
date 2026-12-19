import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() => registerVisualLogicEditorTests();

void registerVisualLogicEditorTests() {
  testWidgets('selected button exposes the visual event-flow editor', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_3')));
    await tester.pumpAndSettle();

    final editorButton = find.byKey(const ValueKey('visual_logic_editor'));
    expect(editorButton, findsOneWidget);
    await tester.tap(editorButton);
    await tester.pumpAndSettle();

    expect(find.text('تدفق أحداث العنصر'), findsOneWidget);
    expect(find.text('تغيير متغير'), findsOneWidget);
    expect(find.text('شرط if / else'), findsOneWidget);
    expect(find.text('تكرار'), findsOneWidget);
    expect(find.text('تنقل'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_logic_editor')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
