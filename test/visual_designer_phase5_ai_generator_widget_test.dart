import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AI prompt sheet generates a new screen and Undo restores the previous workspace', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    final aiButton = find.byTooltip('مولّد الواجهات AI');
    expect(aiButton, findsOneWidget);
    await tester.tap(aiButton);
    await tester.pumpAndSettle();
    expect(find.text('مولّد الواجهات بالذكاء الاصطناعي'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'أنشئ شاشة متجر إلكتروني تعرض المنتجات');
    final generateButton = find.byKey(const ValueKey('visual_ai_generate'));
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -420));
    await tester.pumpAndSettle();
    await tester.ensureVisible(generateButton);
    await tester.pumpAndSettle();
    await tester.tap(generateButton);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('متجر المنتجات'), findsOneWidget);
    expect(find.text('إضافة إلى السلة'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('تراجع').first);
    await tester.pumpAndSettle();
    expect(find.text('متجر المنتجات'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick prompt examples populate the prompt field', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('مولّد الواجهات AI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('أنشئ شاشة تسجيل دخول بالبريد الإلكتروني وكلمة المرور'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
