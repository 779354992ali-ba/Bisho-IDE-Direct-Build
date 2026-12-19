import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('interactive preview accepts input and dropdown changes', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('visual_builder_measurement_readout')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('visual_builder_canvas_node_1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('المقاس الفعلي:'), findsOneWidget);
    await tester.ensureVisible(find.text('حقل إدخال').first);
    await tester.tap(find.text('حقل إدخال').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_toggle_interactive_preview')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('visual_preview_input_4'));
    expect(input, findsOneWidget);
    await tester.enterText(input, 'اختبار تفاعلي');
    await tester.pump();
    expect(find.text('اختبار تفاعلي'), findsOneWidget);

    await tester.ensureVisible(find.text('قائمة اختيار').first);
    await tester.tap(find.text('قائمة اختيار').first);
    await tester.pumpAndSettle();
    final dropdown = find.byKey(const ValueKey('visual_preview_dropdown_5'));
    expect(dropdown, findsOneWidget);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('الخيار الثاني').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('measurement visibility and equal vertical distribution controls are available', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('visual_builder_measurement_readout')), findsOneWidget);
    await tester.tap(find.byTooltip('إظهار القياسات'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_builder_measurement_readout')), findsNothing);

    await tester.longPress(find.byKey(const ValueKey('visual_builder_canvas_node_1')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('visual_builder_canvas_node_3')));
    await tester.pumpAndSettle();
    final distribute = find.text('توزيع عمودي متساوٍ');
    expect(distribute, findsOneWidget);
    await tester.tap(distribute);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
