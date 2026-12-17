import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

    // Template insertion keeps the user on the components tab. Switch to the
    // preview tab before asserting the editable controls rendered on canvas.
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    final canvasScroll = find.descendant(
      of: find.byKey(const ValueKey('visual_builder_canvas_nodes')),
      matching: find.byType(Scrollable),
    ).first;
    final searchInput = find.byWidgetPredicate(
      (widget) => widget is TextField &&
          widget.decoration?.hintText == 'ابحث عن منتج أو خدمة',
    );
    await tester.scrollUntilVisible(searchInput, 120, scrollable: canvasScroll);
    expect(searchInput, findsOneWidget);
    expect(find.text('بحث'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_template_checkout')));
    await tester.pumpAndSettle();
    expect(find.text('نموذج إتمام الطلب'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();
    for (final hint in const ['رقم الهاتف', 'عنوان التوصيل']) {
      final input = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.hintText == hint,
      );
      await tester.scrollUntilVisible(input, 120, scrollable: canvasScroll);
      expect(input, findsOneWidget);
    }
    expect(find.text('تأكيد الطلب'), findsOneWidget);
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
}
