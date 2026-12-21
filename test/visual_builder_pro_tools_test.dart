import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

Future<void> _ensureCanvasNodeVisible(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {});

  testWidgets('canvas micro toolbar exposes responsive frames and generated Dart preview', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));

    expect(find.byTooltip('تراجع'), findsWidgets);
    expect(find.byTooltip('إعادة'), findsWidgets);
    expect(find.byTooltip('حدود العناصر'), findsOneWidget);
    expect(find.byTooltip('مقاس الشاشة'), findsOneWidget);
    expect(find.byTooltip('معاينة الكود'), findsOneWidget);

    await tester.tap(find.byTooltip('مقاس الشاشة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tablet · 768px'));
    await tester.pumpAndSettle();
    expect(find.text('768px'), findsOneWidget);

    await tester.tap(find.byTooltip('معاينة الكود'));
    await tester.pumpAndSettle();
    expect(find.text('الكود الناتج'), findsOneWidget);
    expect(find.text('نسخ الكود'), findsOneWidget);
    expect(find.textContaining('class VisualScreen'), findsWidgets);
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected canvas widgets expose wrap, reorder, duplicate, delete and inline edit actions', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    final heading = find.text('مرحباً بك 👋').first;
    await _ensureCanvasNodeVisible(tester, heading);
    await tester.tap(heading);
    await tester.pumpAndSettle();

    expect(find.byTooltip('تغليف بـ'), findsOneWidget);
    expect(find.byTooltip('تحريك لأعلى'), findsOneWidget);
    expect(find.byTooltip('تحريك لأسفل'), findsOneWidget);
    expect(find.byTooltip('تكرار'), findsOneWidget);
    expect(find.byTooltip('حذف'), findsOneWidget);
    expect(find.byTooltip('تعديل مباشر'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_builder_inline_edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of:find.byKey(const ValueKey('visual_builder_request_text_field')),matching:find.byType(EditableText)), 'عنوان تم تعديله مباشرة');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    expect(find.text('عنوان تم تعديله مباشرة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('components tab includes all four templates and icon and image pickers', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();

    expect(find.text('نموذج تسجيل دخول'), findsOneWidget);
    expect(find.text('بطاقة منتج'), findsOneWidget);
    expect(find.text('شريط تنقل سفلي'), findsOneWidget);
    expect(find.text('ترويسة ملف شخصي'), findsOneWidget);
    expect(find.text('الأيقونات'), findsOneWidget);
    expect(find.text('ربط صورة'), findsOneWidget);

    await tester.tap(find.text('الأيقونات'));
    await tester.pumpAndSettle();
    expect(find.text('الأيقونات والصور'), findsOneWidget);
    expect(find.text('cupertino_home'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready-made search and checkout templates insert complete editable groups', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_template_search')));
    await tester.pumpAndSettle();
    expect(find.text('نموذج بحث'), findsWidgets);

    // Opening the preview automatically reveals the newly inserted template.
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    final searchInput = find.byWidgetPredicate(
      (widget) => widget is TextField &&
          widget.decoration?.hintText == 'ابحث عن منتج أو خدمة',
    );
    expect(searchInput, findsOneWidget);
    expect(find.text('بحث'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_template_checkout')));
    await tester.pumpAndSettle();
    // The palette remains visible on this tab; verify the inserted group in preview below.
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    for (final hint in const ['رقم الهاتف', 'عنوان التوصيل']) {
      final input = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.hintText == hint,
      );
      expect(input, findsOneWidget);
    }
    expect(find.text('تأكيد الطلب'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen initialization visual blocks compile into post-frame Dart actions', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند بدء الشاشة initState').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('رسالة').last);
    await tester.pumpAndSettle();
    final messageField = find.byKey(const ValueKey('visual_builder_request_text_field'));
    await tester.enterText(messageField, 'تم تشغيل الشاشة');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    // Close the event editor through its own control; pageBack expects a
    // platform navigation route, but this editor is a modal workspace panel.
    await tester.tap(find.byTooltip('إغلاق اللوحة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('معاينة الكود'));
    await tester.pumpAndSettle();

    expect(find.textContaining('WidgetsBinding.instance.addPostFrameCallback'), findsOneWidget);
    expect(find.textContaining('تم تشغيل الشاشة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('component palette search filters items and reports empty results', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();

    final search = find.byKey(const ValueKey('visual_builder_palette_search'));
    expect(search, findsOneWidget);
    await tester.enterText(search, 'زر');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('visual_builder_add_button')), findsOneWidget);
    expect(find.byKey(const ValueKey('visual_builder_add_heading')), findsNothing);

    await tester.enterText(search, 'عنصر غير موجود');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد عناصر مطابقة. جرّب كلمة بحث أخرى أو غيّر التصنيف.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conditional visual blocks accept configurable nested actions in the yes branch', (tester) async {
    // Keep the real phone viewport: nested controls must remain reachable
    // through the event editor's own scrollable area.
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('شرط').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('شرط مباشر true / false'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('صحيح · true'));
    await tester.pumpAndSettle();

    final requestField = find.byKey(const ValueKey('visual_builder_request_text_field'));
    await tester.enterText(requestField, 'الشرط تحقق');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    await tester.enterText(requestField, '');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    await tester.pumpAndSettle();
    expect(find.byTooltip('إضافة إجراء لفرع نعم'), findsOneWidget);
    final addYes = find.byTooltip('إضافة إجراء لفرع نعم');
    await tester.ensureVisible(addYes);
    await tester.pumpAndSettle();
    await tester.tap(addYes);
    await tester.pumpAndSettle();
    await tester.tap(find.text('فتح رابط'));
    await tester.pumpAndSettle();
    await tester.enterText(requestField, 'https://example.com/profile');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    expect(find.textContaining('نعم 2 / لا 0'), findsOneWidget);

    final editYes = find.byTooltip('تعديل إجراء فرع نعم');
    final editScrollable = find.ancestor(
      of: editYes,
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(editYes, 240, scrollable: editScrollable);
    await tester.pumpAndSettle();
    // IconButton exposes its tooltip as the finder target in this tree;
    // tapping the tooltip finder itself activates the button's hit region.
    await tester.tap(editYes);
    await tester.pump();
    await tester.pumpAndSettle();
    final editRequestField = find.byKey(const ValueKey('visual_builder_request_text_field'));
    expect(editRequestField, findsOneWidget);
    await tester.enterText(editRequestField, 'رسالة محدثة');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final editSecondYes = find.byTooltip('تعديل إجراء فرع نعم 2');
    await tester.ensureVisible(editSecondYes);
    await tester.tap(editSecondYes);
    await tester.pumpAndSettle();
    await tester.enterText(editRequestField, 'https://example.com/profile-updated');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final deleteYes = find.byTooltip('حذف إجراء فرع نعم');
    final deleteScrollable = find.ancestor(
      of: deleteYes,
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(deleteYes, 240, scrollable: deleteScrollable);
    await tester.tap(deleteYes);
    await tester.pumpAndSettle();
    expect(find.textContaining('نعم 1 / لا 0'), findsOneWidget);

    // Delete the remaining child after the first deletion has synchronized
    // the editor tree. This catches stale-list writes that can make a second
    // removal appear successful in memory but disappear after page sync.
    final deleteRemainingYes = find.byTooltip('حذف إجراء فرع نعم');
    await tester.ensureVisible(deleteRemainingYes);
    await tester.tap(deleteRemainingYes);
    await tester.pumpAndSettle();
    expect(find.textContaining('نعم 0 / لا 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('events tab opens the typed visual variables manager', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));

    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();
    expect(find.text('الحدث المستهدف'), findsOneWidget);
    await tester.tap(find.text('المتغيرات والحالة'));
    await tester.pumpAndSettle();
    expect(find.text('String · int · bool — الحالة تُولد داخل StatefulWidget.'), findsOneWidget);
    expect(find.text('متغير جديد'), findsOneWidget);
    await tester.tap(find.text('متغير جديد'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'counter');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('int'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '0');
    await tester.tap(find.text('إنشاء'));
    await tester.pumpAndSettle();
    expect(find.text('counter'), findsOneWidget);
    expect(find.text('int = 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Else If branches can be added, populated, edited and removed', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شرط').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('شرط مباشر true / false'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('صحيح · true'));
    await tester.pumpAndSettle();

    final field = find.byKey(const ValueKey('visual_builder_request_text_field'));
    await tester.enterText(field, 'base condition');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    await tester.enterText(field, '');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final addBranch = find.byTooltip('إضافة فرع Else If');
    await tester.ensureVisible(addBranch);
    await tester.tap(addBranch);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'score >= 70');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('تحرير شرط Else If'), findsOneWidget);
    expect(find.byTooltip('حذف فرع Else If'), findsOneWidget);

    final addAction = find.byTooltip('إضافة إجراء لفرع Else If');
    await tester.ensureVisible(addAction);
    await tester.tap(addAction);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'فرع النجاح');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Else If 1'), findsOneWidget);

    // Add a second, different nested action. Its edit/delete controls must
    // target child index 1, not silently operate on the first action.
    await tester.ensureVisible(addAction);
    await tester.tap(addAction);
    await tester.pumpAndSettle();
    await tester.tap(find.text('فتح رابط'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'https://example.com/elseif');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('تعديل إجراء Else If 2'), findsOneWidget);

    final editSecondAction=find.byTooltip('تعديل إجراء Else If 2');
    await tester.ensureVisible(editSecondAction);
    await tester.tap(editSecondAction);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'https://example.com/elseif-updated');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final deleteSecondAction=find.byTooltip('حذف إجراء Else If 2');
    await tester.ensureVisible(deleteSecondAction);
    await tester.tap(deleteSecondAction);
    await tester.pumpAndSettle();
    expect(find.byTooltip('تعديل إجراء Else If 2'), findsNothing);
    expect(find.textContaining('Else If 1'), findsOneWidget);

    final editBranch = find.byTooltip('تحرير شرط Else If');
    await tester.ensureVisible(editBranch);
    await tester.tap(editBranch);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'score >= 80');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final removeBranch = find.byTooltip('حذف فرع Else If');
    await tester.ensureVisible(removeBranch);
    await tester.tap(removeBranch);
    await tester.pumpAndSettle();
    expect(find.textContaining('Else If 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Await blocks expose editable success and error branches and survive save/restore', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    final awaitTool = find.byKey(const ValueKey('visual_builder_logic_tool_await'));
    await tester.ensureVisible(awaitTool);
    await tester.pumpAndSettle();
    await tester.tap(awaitTool);
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('visual_builder_request_text_field'));
    await tester.ensureVisible(field);
    await tester.enterText(field, 'loadProfile()');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final addSuccess = find.byTooltip('إضافة إجراء عند النجاح');
    await tester.ensureVisible(addSuccess);
    await tester.tap(addSuccess);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field);
    await tester.enterText(field, 'تم تحميل الملف الشخصي');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    final addError = find.byTooltip('إضافة إجراء عند الخطأ');
    await tester.ensureVisible(addError);
    await tester.tap(addError);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'تعذر تحميل الملف الشخصي');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('تعديل إجراء النجاح'), findsOneWidget);
    expect(find.byTooltip('تعديل إجراء الخطأ'), findsOneWidget);
    expect(find.textContaining('نجاح 1 / خطأ 1'), findsOneWidget);

    final editSuccess = find.byTooltip('تعديل إجراء النجاح');
    await tester.ensureVisible(editSuccess);
    await tester.tap(editSuccess);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'تم تحديث الملف الشخصي');
    await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
    await tester.pumpAndSettle();

    // Exercise the actual SharedPreferences draft boundary, then restore
    // into a fresh screen state without relying on a Navigator pop from root.
    final designerMenu = find.byTooltip('أدوات المصمم');
    await tester.ensureVisible(designerMenu);
    await tester.tap(designerMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ التصميم'));
    await tester.pumpAndSettle();
    expect(find.text('تم حفظ التصميم محلياً على الجهاز.'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('تعديل إجراء النجاح'), findsOneWidget);
    expect(find.byTooltip('تعديل إجراء الخطأ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

}
