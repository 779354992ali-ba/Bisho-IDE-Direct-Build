import 'package:flutter/material.dart';
import 'dart:ui' show Rect;
import 'package:bisho_ide/features/visual_builder/visual_design_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  runVisualDesignGeometryTests();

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
  testWidgets('group dimension tools match heights and restore automatic dimensions', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('visual_builder_canvas_node_1')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('visual_builder_canvas_node_2')));
    await tester.pumpAndSettle();

    final matchHeight = find.text('توحيد الارتفاع');
    final resetDimensions = find.text('إعادة الأبعاد');
    expect(matchHeight, findsOneWidget);
    expect(resetDimensions, findsOneWidget);
    await tester.tap(matchHeight);
    await tester.pumpAndSettle();
    await tester.tap(resetDimensions);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

}

void runVisualDesignGeometryTests() {
  group('VisualDesignTools geometry', () {
    test('matches the largest finite non-negative dimension', () {
      expect(VisualDesignTools.matchDimension([42, 88, 64]), 88);
    });
    test('rejects invalid dimensions', () {
      expect(() => VisualDesignTools.matchDimension([-1, double.nan]), throwsArgumentError);
    });
    test('equalizes adjacent vertical gaps from symmetric margins', () {
      expect(VisualDesignTools.equalOuterMargin([2, 8, 4]), 5.5);
    });
    test('aligns rectangles to shared start, center and end edges', () {
      final rects=[Rect.fromLTWH(10,0,20,10),Rect.fromLTWH(30,20,40,10)];
      expect(VisualDesignTools.alignHorizontally(rects,alignment:'start').map((r)=>r.left),[10,10]);
      expect(VisualDesignTools.alignHorizontally(rects,alignment:'center').map((r)=>r.center.dx),[40,40]);
      expect(VisualDesignTools.alignHorizontally(rects,alignment:'end').map((r)=>r.right),[70,70]);
    });
    test('distributes rectangles vertically with equal gaps and preserved bounds', () {
      final rects=[Rect.fromLTWH(0,10,20,10),Rect.fromLTWH(5,35,30,10),Rect.fromLTWH(2,80,10,10)];
      final result=VisualDesignTools.distributeVertically(rects);
      expect(result.map((r)=>r.top),[10,45,80]);
      expect(result.first.top,10);
      expect(result.last.bottom,90);
    });
    test('distributes rectangles horizontally with equal gaps', () {
      final rects=[Rect.fromLTWH(10,0,10,10),Rect.fromLTWH(35,2,20,10),Rect.fromLTWH(75,4,10,10)];
      final result=VisualDesignTools.distributeHorizontally(rects);
      expect(result.map((r)=>r.left),[10,37.5,75]);
    });
    test('rejects overlapping rectangle distribution', () {
      final rects=[Rect.fromLTWH(0,0,20,20),Rect.fromLTWH(10,10,20,20)];
      expect(() => VisualDesignTools.distributeVertically(rects),throwsArgumentError);
    });
  });
}
