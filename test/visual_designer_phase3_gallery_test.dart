import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('responsive template gallery loads a template and runs its AST action', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_template_gallery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_template_gallery_grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('visual_template_login')), findsOneWidget);
    expect(find.byKey(const ValueKey('visual_template_stats')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_template_login')));
    await tester.pumpAndSettle();
    expect(find.text('مرحباً بعودتك'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'تسجيل الدخول'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_builder_live_preview_toggle')));
    await tester.pump();
    final loginAction = find.widgetWithText(FilledButton, 'تسجيل الدخول');
    await tester.drag(find.byKey(const ValueKey('visual_builder_canvas_nodes')), const Offset(0, -520));
    await tester.pumpAndSettle();
    await tester.ensureVisible(loginAction);
    await tester.pumpAndSettle();
    await tester.tap(loginAction);
    await tester.pumpAndSettle();
    expect(find.textContaining('تم التحقق التجريبي من بيانات الدخول.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
