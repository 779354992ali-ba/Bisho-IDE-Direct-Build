import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> openBuilder(WidgetTester tester, {required ValueChanged<VisualBuilderExport> onExport}) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen(onExport: onExport)));
    await tester.tap(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('visual_event_add_block')));
  }

  testWidgets('button event blocks are saved and emitted into Flutter output', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'تم حفظ الحدث');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    expect(find.text('رسالة: تم حفظ الحدث'), findsOneWidget);
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حذف الكتلة'));
    await tester.pumpAndSettle();
    expect(find.text('رسالة: تم حفظ الحدث'), findsNothing);

    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('رسالة: تم حفظ الحدث'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('تم حفظ الحدث'));
    expect(exported!.source, contains('ScaffoldMessenger.of(context).showSnackBar'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('if else-if else and nested loop actions generate structured Dart', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('If / Else'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شرط مركب AND / OR'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'isLoggedIn');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('&&'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'hasPermission');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'فرع If');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('إضافة Else If'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعبير منطقي مباشر'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'isAdmin');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة داخل Else'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'فرع Else');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('if ((isLoggedIn && hasPermission))'));
    expect(exported!.source, contains('else if (isAdmin)'));
    expect(exported!.source, contains('فرع If'));
    expect(exported!.source, contains('فرع Else'));
    expect(tester.takeException(), isNull);
  });
}
