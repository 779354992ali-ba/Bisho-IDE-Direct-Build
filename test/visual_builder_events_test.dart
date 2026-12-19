import 'dart:convert';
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
    await tester.tap(find.byTooltip('تحرير الكتلة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'تم تعديل الحدث');
    await tester.tap(find.text('حفظ التعديل'));
    await tester.pumpAndSettle();
    expect(find.text('رسالة: تم تعديل الحدث'), findsOneWidget);
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حذف الكتلة'));
    await tester.pumpAndSettle();
    expect(find.text('رسالة: تم تعديل الحدث'), findsNothing);

    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('رسالة: تم تعديل الحدث'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('تم تعديل الحدث'));
    expect(exported!.source, contains('if (mounted) ScaffoldMessenger.of(context).showSnackBar'));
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

    await tester.tap(find.byTooltip('إضافة داخل Else If'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'فرع Else If');
    await tester.tap(find.text('متابعة'));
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
    expect(exported!.source, contains('فرع Else If'));
    expect(exported!.source, contains('فرع Else'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('for loop supports nested break and continue blocks', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حلقة For'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'var i = 0');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'i < 5');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'i++');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إيقاف الحلقة Break'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تخطي التكرار Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('for (var i = 0; i < 5; i++)'));
    expect(exported!.source, contains('Visual loop safety limit reached'));
    expect(exported!.source, contains('> 10000'));
    expect(exported!.source, contains('break;'));
    expect(exported!.source, contains('continue;'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('break outside a loop is rejected before export', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إيقاف الحلقة Break'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNull);
    expect(find.textContaining('يجب أن تكون داخل حلقة تكرار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen initialization and disposal events are generated in lifecycle hooks', (tester) async {
    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen(onExport: (value) => exported = value)));
    await tester.ensureVisible(find.byKey(const ValueKey('visual_event_selector_1')));
    await tester.tap(find.byKey(const ValueKey('visual_event_selector_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند بدء الشاشة onInit').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'بدأت الشاشة');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_selector_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند إغلاق الشاشة onDispose').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'cleanupFlag');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'true');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('addPostFrameCallback'));
    expect(exported!.source, contains('بدأت الشاشة'));
    expect(exported!.source, contains('void dispose()'));
    expect(exported!.source, contains('this.cleanupFlag = true;'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('while and for-each loops generate their conditions and bodies', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حلقة While'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعبير منطقي مباشر'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'isReady');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حلقة ForEach'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'product');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'products');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('while (isReady)'));
    expect(exported!.source, contains('for (final product in (products))'));
    expect(exported!.source, contains('Visual loop safety limit reached'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('try-catch supports nested try and catch actions', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('معالجة الأخطاء Try / Catch'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'failure');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('استدعاء دالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'loadData()');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة داخل Catch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'حدث خطأ');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('try {'));
    expect(exported!.source, contains('catch (failure)'));
    expect(exported!.source, contains('loadData();'));
    expect(exported!.source, contains('حدث خطأ'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('input on-changed event is generated as a TextField callback', (tester) async {
    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: VisualAppBuilderScreen(
      initialTemplateKey: 'login',
      onExport: (value) => exported = value,
    )));
    final emailOption=find.text('البريد الإلكتروني');
    final emailCanvasNode=find.ancestor(
      of:emailOption,
      matching:find.byType(GestureDetector),
    ).first;
    await tester.ensureVisible(emailCanvasNode);
    await tester.pumpAndSettle();
    await tester.tap(emailCanvasNode);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'تم تغيير الحقل');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('onChanged: (value) async'));
    expect(exported!.source, contains('تم تغيير الحقل'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed-count loop and async await blocks generate executable Dart statements', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تكرار بعدد محدد'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '2');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('انتظار Async / Await'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Future<void>.delayed(const Duration(milliseconds: 1))');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('for (var _visualIndex = 0; _visualIndex < 2; _visualIndex++)'));
    expect(exported!.source, contains('await Future<void>.delayed'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed-count loop rejects counts above the safety ceiling', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تكرار بعدد محدد'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '10001');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('بين 0 و10000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typed visual variables and comparison conditions generate Dart', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'counter');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '3');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('If / Else'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مقارنة قيمتين'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'counter');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('>='));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '3');
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إضافة كتلة داخل الفرع'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'القيمة كافية');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("counter = 3;"));
    expect(exported!.source, contains("_visualState['counter'] = this.counter;"));
    expect(exported!.source, contains('dynamic counter;'));
    expect(exported!.source, matches(RegExp(r'\n\s+dynamic counter;')));
    expect(exported!.source, contains('counter = 3;'));
    expect(exported!.source, contains('if ((counter >= 3))'));
    expect(exported!.source, contains('القيمة كافية'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reserved Dart identifiers are rejected as visual variable names', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'class');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '1');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNull);
    expect(find.textContaining('اسم المتغير غير صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('empty message events block export without deleting saved event data', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تصميم محفوظ","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"empty-message-1","type":"showMessage","inputs":{"message":"   "}}]}}],"pages":[{"id":1,"title":"تصميم محفوظ","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"empty-message-1","type":"showMessage","inputs":{"message":"   "}}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('تحتاج نصاً غير فارغ'), findsOneWidget);
    expect(prefs.getString('bisho_visual_builder_draft'), contains('empty-message-1'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy event blocks are preserved but block unsafe export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تصميم قديم","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"legacy-http-1","type":"httpRequestLegacyLegacy","inputs":{"url":"https://example.invalid/api"}}]}}],"pages":[{"id":1,"title":"تصميم قديم","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"legacy-http-1","type":"httpRequestLegacyLegacy","inputs":{"url":"https://example.invalid/api"}}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('محفوظة من تصميم قديم'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('State member names cannot be used as visual variables', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'context');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '1');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('اسم المتغير غير صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog event configures and generates an accessible Flutter dialog', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض مربع حوار'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'تأكيد الحذف');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'هل تريد حذف العنصر؟');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'حذف');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    expect(find.text('مربع حوار: تأكيد الحذف'), findsOneWidget);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('if (mounted) await showDialog<void>'));
    expect(exported!.source, contains('هل تريد حذف العنصر؟'));
    expect(exported!.source, contains("Text('حذف')"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('URL and local storage events generate required imports and dependencies', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    Future<void> addBlock(String label) async {
      final add = find.byKey(const ValueKey('visual_event_add_block'));
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await addBlock('فتح رابط');
    await tester.enterText(find.byType(TextFormField).last, 'https://example.com/help');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await addBlock('حفظ محلي');
    await tester.enterText(find.byType(TextFormField).last, 'profile_name');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, "'Ali'");
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await addBlock('قراءة محلية');
    await tester.enterText(find.byType(TextFormField).last, 'storedName');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'profile_name');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, "'Guest'");
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('توليد الكود'));
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains('launchUrl(_visualUri'));
    expect(exported!.source, contains('if (mounted) setState(() {'));
    expect(exported!.source, contains("_visualState['storedName'] = this.storedName;"));
    expect(exported!.source, contains("this.storedName = _visualPrefs.getString('profile_name')"));
    expect(exported!.source, contains('SharedPreferences.getInstance()'));
    expect(exported!.source, contains("_visualPrefs.setString('profile_name'"));
    expect(exported!.source, contains("storedName = _visualPrefs.getString('profile_name')"));
    expect(exported!.files['pubspec.yaml'], contains('shared_preferences:'));
    expect(exported!.files['pubspec.yaml'], contains('url_launcher:'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty visual variable expressions cannot be added', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'counter');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    expect(find.textContaining('متغير counter ='), findsNothing);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, isNot(contains("_visualState['counter'] = ;")));
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText and setColor update the selected page widget state', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"تجربة التحديث","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تحديث","events":{"onPressed":[{"id":"set-text-1","type":"setText","inputs":{"targetId":2,"expression":"\'النص الجديد\'"}},{"id":"set-color-1","type":"setColor","inputs":{"targetId":2,"expression":"0xFF00AA11"}}]}},{"id":2,"kind":"text","text":"النص الأصلي"}],"pages":[{"id":1,"title":"تجربة التحديث","nodes":[{"id":1,"kind":"button","text":"تحديث","events":{"onPressed":[{"id":"set-text-1","type":"setText","inputs":{"targetId":2,"expression":"\'النص الجديد\'"}},{"id":"set-color-1","type":"setColor","inputs":{"targetId":2,"expression":"0xFF00AA11"}}]}},{"id":2,"kind":"text","text":"النص الأصلي"}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains("_visualState['visual_text_2'] = 'النص الجديد'"));
    expect(exported!.source, contains("_visualState['visual_color_2'] = 0xFF00AA11"));
    expect(exported!.source, contains("(_visualState['visual_text_2'] ?? 'النص الأصلي').toString()"));
    expect(exported!.source, contains("(_visualState['visual_color_2'] as int? ?? 0xFF1F2937)"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText supports input hint text targets', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"نص حقل الإدخال","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تحديث","events":{"onPressed":[{"id":"input-text","type":"setText","inputs":{"targetId":2,"expression":"\'أدخل اسمك\'"}}]}},{"id":2,"kind":"input","text":"اكتب هنا"}],"pages":[{"id":1,"title":"نص حقل الإدخال","nodes":[{"id":1,"kind":"button","text":"تحديث","events":{"onPressed":[{"id":"input-text","type":"setText","inputs":{"targetId":2,"expression":"\'أدخل اسمك\'"}}]}},{"id":2,"kind":"input","text":"اكتب هنا"}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains("_visualState['visual_text_2'] = 'أدخل اسمك'"));
    expect(exported!.source, contains("hintText: (_visualState['visual_text_2'] ?? 'اكتب هنا').toString()"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText target picker includes input fields', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.text('حقل إدخال'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ الآن').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير نص عنصر'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('input · أدخل النص هنا'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'أدخل بريدك الإلكتروني');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    expect(find.textContaining('تغيير نص عنصر'), findsOneWidget);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains("hintText: (_visualState['visual_text_4'] ?? 'أدخل النص هنا').toString()"));
    expect(exported!.source, contains("_visualState['visual_text_4'] = 'أدخل بريدك الإلكتروني'"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('setColor rejects malformed color literals before export', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"لون غير صالح","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-color","type":"setColor","inputs":{"targetId":2,"expression":"blue"}}]}},{"id":2,"kind":"text","text":"نص"}],"pages":[{"id":1,"title":"لون غير صالح","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-color","type":"setColor","inputs":{"targetId":2,"expression":"blue"}}]}},{"id":2,"kind":"text","text":"نص"}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('صيغة ARGB مثل 0xFF2563EB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('UI mutation events are rejected during onDispose', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"إغلاق الشاشة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"text","text":"النص","events":{"onDispose":[{"id":"dispose-color","type":"setColor","inputs":{"targetId":1,"expression":"0xFF00AA11"}}]}}],"pages":[{"id":1,"title":"إغلاق الشاشة","nodes":[{"id":1,"kind":"text","text":"النص","events":{"onDispose":[{"id":"dispose-color","type":"setColor","inputs":{"targetId":1,"expression":"0xFF00AA11"}}]}}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('تحديث عناصر الواجهة أثناء إغلاق الشاشة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText accepts input hint text targets', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"حقل إدخال","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"input-target","type":"setText","inputs":{"targetId":2,"expression":"\'قيمة\'"}}]}},{"id":2,"kind":"input","text":"اكتب هنا"}],"pages":[{"id":1,"title":"حقل إدخال","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"input-target","type":"setText","inputs":{"targetId":2,"expression":"\'قيمة\'"}}]}},{"id":2,"kind":"input","text":"اكتب هنا"}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains("_visualState['visual_text_2'] = 'قيمة'"));
    expect(exported!.source, contains("hintText: (_visualState['visual_text_2'] ?? 'اكتب هنا').toString()"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed event inputs survive loading and block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"مدخلات تالفة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-input","type":"showMessage","inputs":"not-a-map"}]}}],"pages":[{"id":1,"title":"مدخلات تالفة","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-input","type":"showMessage","inputs":"not-a-map"}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('مدخلات الكتلة "showMessage" تالفة'), findsOneWidget);
    expect(prefs.getString('bisho_visual_builder_draft'), contains('not-a-map'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed root event entries survive loading and block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"حدث قديم تالف","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":["legacy-root-value"]}}],"pages":[{"id":1,"title":"حدث قديم تالف","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":["legacy-root-value"]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('كتلة "__invalid_legacy_event__"'), findsOneWidget);
    expect(prefs.getString('bisho_visual_builder_draft'), contains('legacy-root-value'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed nested event entries are preserved and block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"بيانات متداخلة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"if-malformed","type":"ifElse","inputs":{"condition":{"type":"literal","value":true}},"children":["legacy-invalid-entry"],"elseIf":[],"elseBlocks":[]}]}}],"pages":[{"id":1,"title":"بيانات متداخلة","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"if-malformed","type":"ifElse","inputs":{"condition":{"type":"literal","value":true}},"children":["legacy-invalid-entry"],"elseIf":[],"elseBlocks":[]}]} }]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('فروع منطقية غير سليمة'), findsOneWidget);

    // The editor normalizes nested lists for its widgets; saving afterward must
    // still retain the malformed legacy value instead of dropping it.
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    final saved = jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map<String, dynamic>;
    final savedPages = saved['pages'] as List;
    final savedNodes = (savedPages.first as Map<String, dynamic>)['nodes'] as List;
    final savedEvents = (savedNodes.first as Map<String, dynamic>)['events'] as Map<String, dynamic>;
    final rootEvent = (savedEvents['onPressed'] as List).first as Map<String, dynamic>;
    final nestedChildren = rootEvent['children'] as List;
    final preserved = nestedChildren.first as Map<String, dynamic>;
    expect(preserved['legacyValue'], 'legacy-invalid-entry');
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText target validation reaches nested else blocks', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"فرع بديل","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"if-nested","type":"ifElse","inputs":{"condition":{"type":"literal","value":true}},"children":[],"elseBlocks":[{"id":"nested-set-text","type":"setText","inputs":{"targetId":2,"expression":"\'تم التحديث\'"}}]}]}},{"id":2,"kind":"text","text":"قبل"}],"pages":[{"id":1,"title":"فرع بديل","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"if-nested","type":"ifElse","inputs":{"condition":{"type":"literal","value":true}},"children":[],"elseBlocks":[{"id":"nested-set-text","type":"setText","inputs":{"targetId":2,"expression":"\'تم التحديث\'"}}]}]}},{"id":2,"kind":"text","text":"قبل"}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains("_visualState['visual_text_2'] = 'تم التحديث'"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('setText rejects a missing target widget before export', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const draft =
        '{"title":"هدف غير موجود","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-target","type":"setText","inputs":{"targetId":999,"expression":"\'نص\'"}}]}}],"pages":[{"id":1,"title":"هدف غير موجود","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"bad-target","type":"setText","inputs":{"targetId":999,"expression":"\'نص\'"}}]}}]}]}';
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('تغيير النص أو اللون يحتاج عنصراً مستهدفاً'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all deferred legacy action types are preserved and block export', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const deferredTypes = <String>[
      'httpRequestLegacyLegacy', 'pickFile', 'pickImage',
      'playAudio', 'hiveSave', 'hiveRead', 'firebaseSignIn',
      'firestoreWrite', 'firestoreRead',
    ];
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final type in deferredTypes) {
      final block = '{"id":"legacy-$type","type":"$type","inputs":{}}';
      final draft =
          '{"title":"مشروع قديم","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[$block]}}],"pages":[{"id":1,"title":"مشروع قديم","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[$block]}}]}]}';
      await prefs.setString('bisho_visual_builder_draft', draft);

      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(type),
        home: VisualAppBuilderScreen(onExport: (value) => exported = value),
      ));
      await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('توليد الكود'));
      await tester.pumpAndSettle();

      expect(exported, isNull, reason: '$type must never be silently dropped');
      expect(find.textContaining('محفوظة من تصميم قديم'), findsOneWidget);
      expect(prefs.getString('bisho_visual_builder_draft'), contains('legacy-$type'));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('unknown legacy callback names are preserved and block export', (tester) async {
    const draft =
        '{"title":"تصميم قديم","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onTap":[{"id":"legacy-tap-1","type":"showMessage","inputs":{"message":"لا تفقدني"}}]}}],"pages":[{"id":1,"title":"تصميم قديم","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onTap":[{"id":"legacy-tap-1","type":"showMessage","inputs":{"message":"لا تفقدني"}}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('الحدث "onTap" غير مدعوم'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigate event selects a saved page and generates route code', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الانتقال إلى شاشة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شاشتي الجديدة').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('انتقال إلى:'), findsOneWidget);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('Navigator.of(context).push(MaterialPageRoute<void>'));
    expect(exported!.source, contains('if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>'));
    expect(exported!.source, contains('VisualScreen1()'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reserved local names are rejected in ForEach and Catch blocks', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cases = <(String, String, String)>[
      ('forEach', 'item', 'class'),
      ('tryCatch', 'errorVariable', 'context'),
      ('forEach', 'item', '_visualLoopGuard_invalid_forEach'),
      ('tryCatch', 'errorVariable', '_visualIndex'),
      ('tryCatch', 'errorVariable', '_'),
    ];
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final testCase in cases) {
      final type = testCase.$1;
      final field = testCase.$2;
      final invalidName = testCase.$3;
      final block = type == 'forEach'
          ? '{"id":"invalid-$type","type":"$type","inputs":{"item":"$invalidName","iterable":"items"},"children":[]}'
          : '{"id":"invalid-$type","type":"$type","inputs":{"errorVariable":"$invalidName"},"children":[],"catchBlocks":[]}';
      final draft =
          '{"title":"اختبار الأسماء","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[$block]}}],"pages":[{"id":1,"title":"اختبار الأسماء","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[$block]}}]}]}';
      await prefs.setString('bisho_visual_builder_draft', draft);

      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(type),
        home: VisualAppBuilderScreen(onExport: (value) => exported = value),
      ));
      await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('توليد الكود'));
      await tester.pumpAndSettle();

      expect(exported, isNull, reason: '$type should reject the reserved name in $field');
      expect(find.textContaining('اسم المتغير المحلي غير صالح'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('reserved names are rejected for local-storage result variables', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تصميم قديم","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"read-reserved-1","type":"readLocal","inputs":{"name":"context","key":"profile","fallback":"null"}}]}}],"pages":[{"id":1,"title":"تصميم قديم","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"read-reserved-1","type":"readLocal","inputs":{"name":"context","key":"profile","fallback":"null"}}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);
    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('اسم المتغير غير صالح أو محجوز'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sequential fixed-count loops use isolated counter scopes', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    for (final count in ['2', '3']) {
      await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تكرار بعدد محدد'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, count);
      await tester.tap(find.text('متابعة'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    final source = exported!.source;
    expect(RegExp(r'var _visualIndex').allMatches(source).length, 2);
    expect(source, contains('for (var _visualIndex = 0; _visualIndex < 2; _visualIndex++)'));
    expect(source, contains('for (var _visualIndex = 0; _visualIndex < 3; _visualIndex++)'));
    expect(source, contains('      {\n        for (var _visualIndex'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('visual variables use State fields when callback parameters share their names', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'value');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '42');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains('dynamic value;'));
    expect(exported!.source, contains('this.value = 42;'));
    expect(exported!.source, contains("_visualState['value'] = this.value;"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('visual variables cannot shadow inherited State lifecycle methods', (tester) async {
    await openBuilder(tester, onExport: (_) {});
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تعيين متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'didChangeDependencies');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'true');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(find.textContaining('اسم المتغير غير صالح أو محجوز'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('duplicate page identifiers block visual export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"شاشات متكررة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":3,"nodes":[{"id":1,"kind":"button","text":"تشغيل"}],"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":1,"kind":"button","text":"تشغيل"}]},{"id":1,"title":"نسخة مكررة","nodes":[]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('معرّف الشاشة 1 مكرر'), findsOneWidget);
    expect(prefs.getString('bisho_visual_builder_draft'), contains('نسخة مكررة'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate node identifiers block visual event export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"عناصر متكررة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"show-1","type":"showMessage","inputs":{"message":"اختبار"}}]}},{"id":1,"kind":"text","text":"هدف"}],"pages":[{"id":1,"title":"عناصر متكررة","nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"show-1","type":"showMessage","inputs":{"message":"اختبار"}}]}},{"id":1,"kind":"text","text":"هدف"}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('معرّف العنصر 1 مكرر'), findsOneWidget);
    expect(prefs.getString('bisho_visual_builder_draft'), contains('عناصر متكررة'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('page-only legacy drafts restore without a root nodes list', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"صفحات قديمة","target":0,"devicePreset":1,"activePageId":7,"pages":[{"id":7,"title":"الصفحة المحفوظة","nodes":[{"id":31,"kind":"heading","text":"عنوان محفوظ"}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains('class VisualScreen7'));
    expect(exported!.source, contains('عنوان محفوظ'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sequential URL actions keep generated temporary variables scoped', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    Future<void> addUrl(String url) async {
      final add = find.byKey(const ValueKey('visual_event_add_block'));
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('فتح رابط'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, url);
      await tester.tap(find.text('متابعة'));
      await tester.pumpAndSettle();
    }

    await addUrl('https://example.com/first');
    await addUrl('https://example.org/second');
    await tester.ensureVisible(find.byTooltip('توليد الكود'));
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect('final _visualUri ='.allMatches(exported!.source).length, 2);
    expect(exported!.source, contains("Uri.tryParse('https://example.com/first')"));
    expect(exported!.source, contains("Uri.tryParse('https://example.org/second')"));
    expect(tester.takeException(), isNull);
  });

  testWidgets('async operations are rejected in screen disposal events', (tester) async {
    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));

    final selector = find.byKey(const ValueKey('visual_event_selector_1'));
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند إغلاق الشاشة onDispose').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('انتظار Async / Await'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Future<void>.delayed(const Duration(seconds: 1))');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNull);
    expect(find.textContaining('أثناء إغلاق الشاشة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all UI and async event types are rejected during screen disposal', (tester) async {
    final cases = <Map<String, dynamic>>[
      {'type': 'await', 'inputs': {'expression': 'Future<void>.value()'}},
      {'type': 'callFunction', 'inputs': {'expression': 'refreshData()'}},
      {'type': 'showMessage', 'inputs': {'message': 'لا تعرض'}},
      {'type': 'showDialog', 'inputs': {'title': 'تنبيه', 'message': 'لا تعرض', 'buttonLabel': 'موافق'}},
      {'type': 'openUrl', 'inputs': {'url': 'https://example.com'}},
      {'type': 'saveLocal', 'inputs': {'key': 'x', 'expression': "'value'"}},
      {'type': 'readLocal', 'inputs': {'name': 'savedValue', 'key': 'x', 'fallback': 'null'}},
      {'type': 'navigate', 'inputs': {'pageId': 1}},
      {'type': 'setText', 'inputs': {'targetId': 1, 'expression': "'نص'"}},
      {'type': 'setColor', 'inputs': {'targetId': 1, 'expression': '0xFF00AA11'}},
    ];

    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (var index = 0; index < cases.length; index++) {
      final block = <String, dynamic>{
        'id': 'dispose-${cases[index]['type']}',
        ...cases[index],
      };
      final node = <String, dynamic>{
        'id': 1,
        'kind': 'text',
        'text': 'نص',
        'events': {'onDispose': [block]},
      };
      final draft = jsonEncode({
        'title': 'اختبار إغلاق الشاشة',
        'target': 0,
        'activePageId': 1,
        'nodes': [node],
        'pages': [
          {'id': 1, 'title': 'الشاشة', 'nodes': [node]},
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('bisho_visual_builder_draft', draft);
      VisualBuilderExport? exported;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey('dispose-case-$index'),
        home: VisualAppBuilderScreen(onExport: (value) => exported = value),
      ));
      await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('توليد الكود'));
      await tester.pumpAndSettle();

      expect(exported, isNull, reason: '${cases[index]['type']} must be rejected in onDispose');
      expect(find.textContaining('أثناء إغلاق الشاشة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('setText safely escapes quotes dollars and newlines in generated Dart', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final button = <String, dynamic>{
      'id': 1,
      'kind': 'button',
      'text': 'تحديث',
      'events': {
        'onPressed': [
          {
            'id': 'escaped-text',
            'type': 'setText',
            'inputs': {
              'targetId': 2,
              'expression': "'قيمة \\'مهمة\\' \\\$price\\nالسطر الثاني'",
            },
          },
        ],
      },
    };
    final textNode = <String, dynamic>{
      'id': 2,
      'kind': 'text',
      'text': 'قديم',
    };
    final draft = jsonEncode({
      'title': 'اختبار الهروب',
      'target': 0,
      'activePageId': 1,
      'nodes': [button, textNode],
      'pages': [
        {'id': 1, 'title': 'اختبار الهروب', 'nodes': [button, textNode]},
      ],
    });
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains(r"قيمة \'مهمة\' \$price\nالسطر الثاني"));
    expect(exported!.source, isNot(contains(r"قيمة 'مهمة' \$price")));
    expect(tester.takeException(), isNull);
  });

  testWidgets('For initializer cannot redeclare generated loop identifiers', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final button = <String, dynamic>{
      'id': 1,
      'kind': 'button',
      'text': 'تشغيل',
      'events': {
        'onPressed': [
          {
            'id': 'reserved-for-index',
            'type': 'for',
            'inputs': {
              'initializer': 'final List<String> _visualIndex = <String>[]',
              'condition': 'false',
              'update': '_visualIndex.clear()',
            },
            'children': <dynamic>[],
          },
        ],
      },
    };
    final draft = jsonEncode({
      'title': 'اسم داخلي محجوز',
      'target': 0,
      'activePageId': 1,
      'nodes': [button],
      'pages': [
        {'id': 1, 'title': 'اسم داخلي محجوز', 'nodes': [button]},
      ],
    });
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('متغير حلقة For غير صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('For expressions cannot access generated loop temporaries', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final button = <String, dynamic>{
      'id': 1,
      'kind': 'button',
      'text': 'تشغيل',
      'events': {
        'onPressed': [
          {
            'id': 'reserved-for-expression',
            'type': 'for',
            'inputs': {
              'initializer': '_visualIndex = 0',
              'condition': '_visualIndex < 1',
              'update': '_visualIndex++',
            },
            'children': <dynamic>[],
          },
        ],
      },
    };
    await prefs.setString('bisho_visual_builder_draft', jsonEncode({
      'title': 'تعارض متغير داخلي',
      'target': 0,
      'activePageId': 1,
      'nodes': [button],
      'pages': [
        {'id': 1, 'title': 'تعارض متغير داخلي', 'nodes': [button]},
      ],
    }));

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('أسماء داخلية محجوزة للمولّد'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('valid saved pages restore even when legacy root nodes are malformed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"مسودة مختلطة","target":0,"activePageId":9,"nodes":"corrupt-root-nodes","pages":[{"id":9,"title":"صفحة سليمة","nodes":[{"id":41,"kind":"heading","text":"استعادة الصفحات"}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect(exported!.source, contains('class VisualScreen9'));
    expect(exported!.source, contains('استعادة الصفحات'));
    expect(find.text('تعذر قراءة التصميم المحفوظ.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('explicit navigate event does not duplicate the button destination', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تنقل","target":0,"devicePreset":1,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"افتح","actionTargetPageId":2,"events":{"onPressed":[{"id":"nav-1","type":"navigate","inputs":{"pageId":2}}]}}]},{"id":2,"title":"التفاصيل","nodes":[{"id":22,"kind":"heading","text":"التفاصيل"}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    final source = exported!.source;
    expect(source, contains('if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>'));
    expect('Navigator.of(context).push(MaterialPageRoute<void>'.allMatches(source).length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate nested visual event identifiers block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"معرّفات الأحداث","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"duplicate-event","type":"ifElse","inputs":{"condition":"true"},"children":[{"id":"duplicate-event","type":"showMessage","inputs":{"message":"داخل الفرع"}}],"elseBlocks":[]}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('معرّف كتلة الحدث "duplicate-event" مكرر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('visual event identifiers must be unique across nodes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تعارض أحداث","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"الأول","events":{"onPressed":[{"id":"shared-event","type":"showMessage","inputs":{"message":"الأول"}}]}},{"id":12,"kind":"button","text":"الثاني","events":{"onPressed":[{"id":"shared-event","type":"showMessage","inputs":{"message":"الثاني"}}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('معرّف كتلة الحدث "shared-event" مكرر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });



  testWidgets('duplicating a node refreshes nested event identifiers before export', (tester) async {
    const draft =
        '{"title":"نسخ الأحداث المتداخلة","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"parent-event","type":"ifElse","inputs":{"condition":"true"},"children":[{"id":"child-event","type":"showMessage","inputs":{"message":"حدث متداخل"}}],"elseIf":[],"elseBlocks":[]}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(onExport: (value) => exported = value),
    ));
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تكرار العنصر المحدد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect('حدث متداخل'.allMatches(exported!.source).length, 2);
    expect(tester.takeException(), isNull);
  });



  testWidgets('reusing a saved component refreshes its visual event identifiers', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض رسالة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'حدث المكوّن المحفوظ');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ كمكوّن قابل لإعادة الاستخدام'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'مكوّن الأحداث');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن الأحداث'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNotNull);
    expect('حدث المكوّن المحفوظ'.allMatches(exported!.source).length, 2);
    expect(tester.takeException(), isNull);
  });


  testWidgets('malformed events containers are preserved and block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"أحداث تالفة","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":"corrupt-events-payload"}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('الحدث "onInvalidLegacyEvents" غير مدعوم'), findsOneWidget);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    final saved = jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map<String, dynamic>;
    final savedPages = saved['pages'] as List;
    final savedNodes = (savedPages.first as Map<String, dynamic>)['nodes'] as List;
    final savedEvents = (savedNodes.first as Map<String, dynamic>)['events'] as Map<String, dynamic>;
    final preserved = (savedEvents['onInvalidLegacyEvents'] as List).first as Map<String, dynamic>;
    expect(preserved['legacyValue'], 'corrupt-events-payload');
    expect(tester.takeException(), isNull);
  });


  testWidgets('For initializer validates every declared variable name', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"متغيرات For المتعددة","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"multi-for-vars","type":"for","inputs":{"initializer":"var index = 0, context = 1","condition":"false","update":"index++"},"children":[]} ]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('اسم متغير حلقة For غير صالح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('malformed else-if children are preserved through save and block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"فرع بديل تالف","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"if-else-if-malformed","type":"ifElse","inputs":{"condition":"true"},"children":[],"elseIf":[{"id":"branch-1","condition":"false","children":["legacy-else-if-child"]}],"elseBlocks":[]}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('فروع منطقية غير سليمة'), findsOneWidget);
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    final saved = jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map<String, dynamic>;
    final savedPages = saved['pages'] as List;
    final savedNodes = (savedPages.first as Map<String, dynamic>)['nodes'] as List;
    final savedEvents = (savedNodes.first as Map<String, dynamic>)['events'] as Map<String, dynamic>;
    final rootEvent = (savedEvents['onPressed'] as List).first as Map<String, dynamic>;
    final branches = rootEvent['elseIf'] as List;
    final branch = branches.first as Map<String, dynamic>;
    final preserved = (branch['children'] as List).first as Map<String, dynamic>;
    expect(preserved['legacyValue'], 'legacy-else-if-child');
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate event identifiers inside else-if children block export', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"تكرار داخل Else If","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"same-event","type":"ifElse","inputs":{"condition":"true"},"children":[],"elseIf":[{"id":"branch-1","condition":"false","children":[{"id":"same-event","type":"showMessage","inputs":{"message":"تكرار"}}]}],"elseBlocks":[]}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('معرّف كتلة الحدث "same-event" مكرر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('async actions nested inside onDispose are rejected', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft =
        '{"title":"عملية غير متزامنة عند الإغلاق","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","nodes":[{"id":11,"kind":"text","text":"نص","events":{"onDispose":[{"id":"dispose-if","type":"ifElse","inputs":{"condition":"true"},"children":[{"id":"dispose-await","type":"await","inputs":{"expression":"Future<void>.value()"}}],"elseBlocks":[]}]}}]}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft', draft);

    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported, isNull);
    expect(find.textContaining('أثناء إغلاق الشاشة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });


  testWidgets('component library inserts a styled product card template', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن: بطاقة المنتج'));
    await tester.pumpAndSettle();

    expect(find.text('اسم المنتج'), findsOneWidget);
    expect(find.text('وصف مختصر يوضح أهم مزايا المنتج'), findsOneWidget);
    expect(find.text('أضف إلى السلة'), findsOneWidget);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('49.99 ر.س'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('searchable Material and Cupertino icon picker updates preview and Flutter export', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.text('أيقونة'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('اختيار أيقونة'));
    await tester.pumpAndSettle();
    expect(find.text('اختيار أيقونة Material / Cupertino'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'home');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_icon_choice_home')));
    await tester.pumpAndSettle();

    expect(find.textContaining('اختيار أيقونة · home'), findsOneWidget);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('Icon(Icons.home_rounded'));
    expect(tester.takeException(), isNull);
  });


  testWidgets('variable manager creates typed variables and persists component bindings', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_builder_variables')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة متغير'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'displayName');
    await tester.enterText(find.byKey(const ValueKey('visual_variable_initial')), 'بشير');
    await tester.tap(find.text('إضافة').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ المتغيرات'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_builder_variables')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تعديل المتغير displayName'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_initial')), 'بشير المطور');
    await tester.tap(find.text('حفظ').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ المتغيرات'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('مرحباً بك 👋').first);
    await tester.pumpAndSettle();
    final textSourceDropdown=find.byType(DropdownButtonFormField<String>).first;
    await tester.ensureVisible(textSourceDropdown);
    await tester.pumpAndSettle();
    await tester.tap(textSourceDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('displayName').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();

    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_draft')!) as Map<String,dynamic>;
    final page=(saved['pages'] as List).first as Map<String,dynamic>;
    final variables=page['variables'] as Map<String,dynamic>;
    final savedNodes=page['nodes'] as List;
    final heading=savedNodes.first as Map<String,dynamic>;
    expect(variables['displayName'],containsPair('type','String'));
    expect(variables['displayName'],containsPair('initial','بشير المطور'));
    expect(heading['textVariable'],'displayName');
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported,isNotNull);
    expect(exported!.source,contains('this.displayName.toString()'));
    expect(tester.takeException(),isNull);
  });

  testWidgets('boolean switch preview controls visibility and all six targets export variable bindings', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft='{"title":"متغيرات","target":0,"devicePreset":1,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","variables":{"displayName":{"type":"String","initial":"سارة"},"showDetails":{"type":"bool","initial":true}},"nodes":[{"id":1,"kind":"heading","text":"اسم العميل","textVariable":"displayName"},{"id":2,"kind":"text","text":"تفاصيل تظهر عند التفعيل","visibleVariable":"showDetails"},{"id":3,"kind":"switch","text":"إظهار التفاصيل","controlVariable":"showDetails"},{"id":4,"kind":"input","text":"اكتب الاسم","textVariable":"displayName"}]}]}';
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',draft);
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();

    expect(find.text('تفاصيل تظهر عند التفعيل'),findsOneWidget);
    await tester.tap(find.descendant(of:find.byKey(const ValueKey('visual_preview_switch_3')),matching:find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(find.text('تفاصيل تظهر عند التفعيل'),findsNothing);
    await tester.tap(find.descendant(of:find.byKey(const ValueKey('visual_preview_switch_3')),matching:find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(find.text('تفاصيل تظهر عند التفعيل'),findsOneWidget);

    const targets=<int,String>{0:'Flutter',1:'HTML / CSS',2:'React',3:'Vue 3',4:'SwiftUI',5:'Jetpack Compose'};
    for(final entry in targets.entries){
      await tester.tap(find.byKey(const ValueKey('visual_builder_target')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.value).last);
      await tester.pumpAndSettle();
      exported=null;
      await tester.tap(find.byTooltip('توليد الكود'));
      await tester.pumpAndSettle();
      expect(exported,isNotNull,reason:'${entry.value} export should preserve variables');
      switch(entry.key){
        case 0:
          expect(exported!.source,contains("String displayName = 'سارة';"));
          expect(exported!.source,contains('SwitchListTile'));
          expect(exported!.source,contains('this.displayName.toString()'));
          break;
        case 1:
          expect(exported!.source,contains('data-bind-text="displayName"'));
          expect(exported!.source,contains('setVisualVar'));
          break;
        case 2:
          expect(exported!.source,contains('visualVars[1]?.displayName'));
          expect(exported!.source,contains('setVisualVar'));
          break;
        case 3:
          expect(exported!.source,contains('visualVars[1].displayName'));
          expect(exported!.source,contains('v-model'));
          break;
        case 4:
          expect(exported!.source,contains('@State private var displayName: String = "سارة"'));
          expect(exported!.source,contains('Toggle("إظهار التفاصيل", isOn: \$showDetails)'));
          break;
        case 5:
          expect(exported!.source,contains('visual_1_displayName'));
          expect(exported!.source,contains('Switch(checked = visual_1_showDetails'));
          break;
      }
    }
    expect(tester.takeException(),isNull);
  });

  testWidgets('component library inserts styled search and pricing components', (tester) async {
    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن: شريط البحث'));
    await tester.pumpAndSettle();
    expect(find.text('ابحث عما تريد'),findsWidgets);
    expect(find.text('اكتب كلمة البحث هنا'),findsOneWidget);
    expect(find.text('بحث'),findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن: بطاقة الأسعار'));
    await tester.pumpAndSettle();
    expect(find.text('الخطة الاحترافية'),findsWidgets);
    expect(find.text('99 ر.س / شهرياً'),findsOneWidget);
    expect(find.text('اشترك الآن'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });


  testWidgets('reusable custom components retain their required variable definitions and bindings', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft='{"title":"مكونات مرتبطة","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","variables":{"headline":{"type":"String","initial":"عنوان متغير"}},"nodes":[{"id":1,"kind":"heading","text":"عنوان افتراضي","textVariable":"headline"}]}]}';
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',draft);
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ كمكوّن قابل لإعادة الاستخدام'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last,'عنوان مرتبط');
    await tester.tap(find.text('حفظ').last);
    await tester.pumpAndSettle();

    final savedWidgets=jsonDecode(prefs.getString('bisho_visual_builder_widgets')!) as List;
    final widget=savedWidgets.first as Map<String,dynamic>;
    expect(widget['variables'],containsPair('headline',containsPair('type','String')));
    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عنوان مرتبط'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported,isNotNull);
    expect('this.headline.toString()'.allMatches(exported!.source).length,2);
    expect(exported!.source,contains("String headline = 'عنوان متغير';"));
    expect(tester.takeException(),isNull);
  });


  testWidgets('setVariable events update declared typed variables inside Flutter setState', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const draft='{"title":"تحديث المتغير","target":0,"activePageId":1,"pages":[{"id":1,"title":"الرئيسية","variables":{"counter":{"type":"int","initial":0}},"nodes":[{"id":1,"kind":"button","text":"زيادة العداد","events":{"onPressed":[{"id":"increment-counter","type":"setVariable","inputs":{"name":"counter","expression":"counter + 1"}}]}}]}]}';
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',draft);
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported,isNotNull);
    expect(exported!.source,contains('int counter = 0;'));
    expect(exported!.source,contains('if (mounted) setState(() { this.counter = counter + 1;'));
    expect(exported!.source,contains("_visualState['counter'] = this.counter;"));
    expect(tester.takeException(),isNull);
  });


  testWidgets('custom component library saves, inserts and deletes reusable groups', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن: شريط البحث'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('ابحث عما تريد').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('حفظ كمكوّن قابل لإعادة الاستخدام'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last,'شريط بحث محفوظ');
    await tester.tap(find.text('حفظ').last);
    await tester.pumpAndSettle();

    var prefs=await SharedPreferences.getInstance();
    var saved=jsonDecode(prefs.getString('bisho_visual_builder_widgets')!) as List<dynamic>;
    expect(saved,hasLength(1));
    expect((saved.single as Map)['name'],'شريط بحث محفوظ');
    expect((saved.single as Map)['nodes'],isNotEmpty);

    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شريط بحث محفوظ').last);
    await tester.pumpAndSettle();
    expect(find.text('ابحث عما تريد'),findsWidgets);

    await tester.tap(find.byTooltip('إدارة المكونات المحفوظة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شريط بحث محفوظ').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف').last);
    await tester.pumpAndSettle();
    prefs=await SharedPreferences.getInstance();
    saved=jsonDecode(prefs.getString('bisho_visual_builder_widgets')!) as List<dynamic>;
    expect(saved,isEmpty);
    expect(tester.takeException(),isNull);
  });


  testWidgets('custom component library safely ignores corrupted saved JSON', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_widgets':'{"broken":true}',
    });
    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('لا توجد مكونات صالحة محفوظة'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });


  testWidgets('multi-screen app templates create linked screens and export navigation targets', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق متجر متكامل · 3 شاشات'));
    await tester.pumpAndSettle();
    expect(find.text('متجري'),findsWidgets);
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported,isNotNull);
    expect(exported!.source,contains('class VisualScreen'));
    expect(RegExp(r'class VisualScreen\d+').allMatches(exported!.source).length,3);
    expect(exported!.source,contains('VisualScreen2'));
    expect(exported!.source,contains('VisualScreen3'));

    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تطبيق إدارة · 3 شاشات'));
    await tester.pumpAndSettle();
    expect(find.text('لوحة التحكم'),findsWidgets);
    exported=null;
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported,isNotNull);
    expect(RegExp(r'class VisualScreen\d+').allMatches(exported!.source).length,3);
    expect(exported!.source,contains('التقارير'));
    expect(exported!.source,contains('الإعدادات'));
    expect(tester.takeException(),isNull);
  });


  testWidgets('custom component insertion remaps internal event targets to fresh node IDs', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_widgets':jsonEncode([
        {
          'name':'مجموعة مرتبطة',
          'variables':{'counter':{'type':'int','initial':0}},
          'nodes':[
            {
              'id':100,'kind':'button','text':'تحديث',
              'events':{
                'onPressed':[
                  {'id':'saved-event','type':'setText','inputs':{'targetId':101,'expression':"'النص المحدث'"}},
                  {'id':'saved-variable-event','type':'setVariable','inputs':{'name':'counter','expression':'counter + 1'}}
                ]
              }
            },
            {'id':101,'kind':'text','text':'قبل التحديث'}
          ]
        }
      ])
    });
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byTooltip('إدراج مكوّن محفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مجموعة مرتبطة').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported,isNotNull);
    expect(exported!.source,contains("'النص المحدث'"));
    expect(exported!.source,contains('int counter = 0;'));
    expect(exported!.source,contains('this.counter = counter + 1'));
    expect(exported!.source,contains("_visualState['visual_text_"));
    expect(exported!.source,isNot(contains("_visualState['visual_text_101']")));
    expect(tester.takeException(),isNull);
  });



  testWidgets('undo and redo restore complete component template state', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester, onExport: (value) => exported = value);
    await tester.tap(find.byKey(const ValueKey('visual_builder_templates')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكوّن: بطاقة المنتج'));
    await tester.pumpAndSettle();

    expect(find.text('اسم المنتج'), findsOneWidget);
    expect(find.text('أضف إلى السلة'), findsOneWidget);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('اسم المنتج'), findsNothing);
    expect(find.text('أضف إلى السلة'), findsNothing);

    await tester.tap(find.byTooltip('إعادة'));
    await tester.pumpAndSettle();
    expect(find.text('اسم المنتج'), findsOneWidget);
    expect(find.text('أضف إلى السلة'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('49.99 ر.س'));
    expect(tester.takeException(), isNull);
  });


  testWidgets('multi-screen save and restore preserves page content and navigation targets', (tester) async {
    VisualBuilderExport? exported;
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: VisualAppBuilderScreen(
        initialTemplateKey: 'app_store',
        onExport: (value) => exported = value,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة شاشة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'شاشة مؤقتة');
    await tester.tap(find.text('إنشاء').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('4 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 شاشات'), findsOneWidget);

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported, isNotNull);
    expect(exported!.source, contains('class VisualScreen2'));
    expect(exported!.source, contains('class VisualScreen3'));
    expect(exported!.source, contains('class VisualScreen4'));
    expect(exported!.source, contains('متجري'));
    expect(exported!.source, contains('المنتجات'));
    expect(exported!.source, contains('حسابي'));
    expect(exported!.source, contains('تصفح المنتجات'));
    expect(exported!.source, contains('VisualScreen3'));
    expect(exported!.source, contains('VisualScreen4'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live preview executes button events and updates bound text and color', (tester) async {
    const draft = r'''{"title":"معاينة الأحداث","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"pages":[{"id":1,"title":"معاينة الأحداث","variables":{"displayName":{"type":"String","initial":"مستخدم"}},"nodes":[{"id":1,"kind":"button","text":"تحديث","events":{"onPressed":[{"id":"preview-text","type":"setText","inputs":{"targetId":2,"expression":"'النص الجديد'"}},{"id":"preview-color","type":"setColor","inputs":{"targetId":2,"expression":"0xFF00AA11"}},{"id":"preview-variable","type":"setVariable","inputs":{"name":"displayName","expression":"'سارة'"}}]}},{"id":2,"kind":"text","text":"النص الأصلي"},{"id":3,"kind":"text","text":"اسم المستخدم","textVariable":"displayName"}]}]}''';
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',draft);

    await openBuilder(tester,onExport:(_) {});
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    final button=find.widgetWithText(FilledButton,'تحديث');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('النص الجديد'),findsOneWidget);
    final renderedText=tester.widget<Text>(find.text('النص الجديد'));
    expect(renderedText.style?.color,const Color(0xFF00AA11));
    expect(find.text('سارة'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });;

  testWidgets('HTTP API event configures POST body and exports dependency and response binding', (tester) async {
    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);

    await tester.tap(find.byKey(const ValueKey('visual_event_add_block')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('طلب API HTTP'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last,'https://api.example.com/products');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POST'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last,'apiResponse');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last,'{"name":"Bisho"}');
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();
    expect(exported,isNotNull);
    expect(exported!.source,contains("import 'package:http/http.dart' as http;"));
    expect(exported!.source,contains('http.post(_visualApiUri'));
    expect(exported!.source,contains('this.apiResponse = _visualApiResponse.body;'));
    expect(exported!.source,contains('api.example.com/products'));
    expect(exported!.files['pubspec.yaml'],contains('http: ^1.2.2'));
    expect(tester.takeException(),isNull);
  });


  testWidgets('HTTP API response requires a String result variable', (tester) async {
    const draft = r'''{"title":"نتيجة API","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"pages":[{"id":1,"title":"نتيجة API","variables":{"apiResponse":{"type":"int","initial":0}},"nodes":[{"id":1,"kind":"button","text":"تحميل","events":{"onPressed":[{"id":"api-result-type","type":"httpRequest","inputs":{"url":"https://api.example.com/items","method":"GET","resultVariable":"apiResponse"}}]}}]}]}''';
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',draft);

    VisualBuilderExport? exported;
    await openBuilder(tester,onExport:(value)=>exported=value);
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('توليد الكود'));
    await tester.pumpAndSettle();

    expect(exported,isNull);
    expect(find.textContaining('متغير نتيجة API'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });


  testWidgets('live preview evaluates basic arithmetic when updating a bound numeric variable', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_draft': r'''{"title":"عداد مباشر","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"pages":[{"id":1,"title":"عداد مباشر","variables":{"counter":{"type":"int","initial":0}},"nodes":[{"id":1,"kind":"button","text":"زيادة","events":{"onPressed":[{"id":"increment-preview-counter","type":"setVariable","inputs":{"name":"counter","expression":"counter + 1"}}]}},{"id":2,"kind":"text","text":"0","textVariable":"counter"}]}]}''',
    });

    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    expect(find.text('0'),findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton,'زيادة'));
    await tester.pumpAndSettle();
    expect(find.text('1'),findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton,'زيادة'));
    await tester.pumpAndSettle();
    expect(find.text('2'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });


  testWidgets('live preview executes fixed-count loop blocks and updates variables', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_draft': r'''{"title":"حلقة مباشرة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"pages":[{"id":1,"title":"حلقة مباشرة","variables":{"counter":{"type":"int","initial":0}},"nodes":[{"id":1,"kind":"button","text":"تنفيذ الحلقة","events":{"onPressed":[{"id":"preview-fixed-loop","type":"loop","inputs":{"count":3},"children":[{"id":"preview-loop-increment","type":"setVariable","inputs":{"name":"counter","expression":"counter + 1"}}]}]}},{"id":2,"kind":"text","text":"0","textVariable":"counter"}]}]}''',
    });
    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton,'تنفيذ الحلقة'));
    await tester.pumpAndSettle();
    expect(find.text('3'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('live preview handles continue and break inside nested loop branches', (tester) async {
    SharedPreferences.setMockInitialValues({
      'bisho_visual_builder_draft': r'''{"title":"تحكم الحلقة","target":0,"devicePreset":1,"activePageId":1,"nextPageId":2,"pages":[{"id":1,"title":"تحكم الحلقة","variables":{"counter":{"type":"int","initial":0},"result":{"type":"int","initial":0}},"nodes":[{"id":1,"kind":"button","text":"تشغيل","events":{"onPressed":[{"id":"preview-control-loop","type":"loop","inputs":{"count":5},"children":[{"id":"preview-increment","type":"setVariable","inputs":{"name":"counter","expression":"counter + 1"}},{"id":"preview-continue-branch","type":"ifElse","inputs":{"condition":{"kind":"compare","left":"counter","operator":"==","right":"1"}},"children":[{"id":"preview-continue","type":"continue"}],"elseIf":[],"elseBlocks":[]},{"id":"preview-break-branch","type":"ifElse","inputs":{"condition":{"kind":"compare","left":"counter","operator":"==","right":"3"}},"children":[{"id":"preview-break","type":"break"}],"elseIf":[],"elseBlocks":[]}]},{"id":"preview-after-loop","type":"setVariable","inputs":{"name":"result","expression":"counter + 10"}}]}},{"id":2,"kind":"text","text":"0","textVariable":"result"}]}]}''',
    });
    await openBuilder(tester,onExport: (_) {});
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton,'تشغيل'));
    await tester.pumpAndSettle();
    expect(find.text('13'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

}
