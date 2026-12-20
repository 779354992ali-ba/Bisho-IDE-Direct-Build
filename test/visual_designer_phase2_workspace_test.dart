import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountAt(WidgetTester tester,Size size) async {
    tester.view.physicalSize=size;
    tester.view.devicePixelRatio=1;
    await tester.pumpWidget(const MaterialApp(home:VisualAppBuilderScreen()));
    await tester.pump();
  }

  testWidgets('phone workspace prioritizes canvas and exposes quick actions', (tester) async {
    await mountAt(tester,const Size(390,844));
    expect(find.byKey(const ValueKey('visual_builder_adaptive_mobile')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_phone_canvas')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_mobile_add')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_mobile_events')),findsOneWidget);
    expect(tester.takeException(),isNull);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('desktop workspace renders three independent work columns', (tester) async {
    await mountAt(tester,const Size(1200,900));
    expect(find.byKey(const ValueKey('visual_builder_adaptive_desktop')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_desktop_layers')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_phone_canvas')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_desktop_properties')),findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_desktop_events')),findsOneWidget);
    expect(tester.takeException(),isNull);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('tablet viewport uses the intermediate adaptive layout', (tester) async {
    await mountAt(tester,const Size(768,900));
    expect(find.byKey(const ValueKey('visual_builder_adaptive_tablet')),findsOneWidget);
    expect(tester.takeException(),isNull);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('live preview toggle switches between edit and run states', (tester) async {
    await mountAt(tester,const Size(390,844));
    final toggle=find.byKey(const ValueKey('visual_builder_live_preview_toggle'));
    expect(toggle,findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('وضع التشغيل'),findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('المعاينة الفورية'),findsOneWidget);
    expect(tester.takeException(),isNull);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('mobile properties inspector opens as a draggable sheet', (tester) async {
    await mountAt(tester,const Size(390,844));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_sheet_handle')));
    await tester.pumpAndSettle();
    expect(find.byType(DraggableScrollableSheet),findsOneWidget);
    expect(find.text('خصائص العنصر'),findsWidgets);
    expect(tester.takeException(),isNull);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });
}
