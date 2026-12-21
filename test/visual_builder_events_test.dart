import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';

Future<void> _openEvents(WidgetTester tester) async {
  tester.view.physicalSize = const Size(393, 873);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
  await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
  await tester.pumpAndSettle();
}

Future<void> _enterVisualValue(WidgetTester tester, String value) async {
  final field = find.byKey(const ValueKey('visual_builder_request_text_field'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
  await tester.tap(find.byKey(const ValueKey('visual_builder_request_text_confirm')));
  await tester.pumpAndSettle();
}

Future<void> _openCodePreview(WidgetTester tester) async {
  await tester.tap(find.byTooltip('إغلاق اللوحة'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('معاينة الكود'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('For, While and ForEach compile with nested loop control flow', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('For').last);
    await tester.tap(find.text('For').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'var i = 0');
    await _enterVisualValue(tester, 'i < 3');
    await _enterVisualValue(tester, 'i++');

    final addNestedCondition = find.byTooltip('إضافة شرط متداخل');
    await tester.ensureVisible(addNestedCondition);
    await tester.tap(addNestedCondition);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'i > 0');
    await _enterVisualValue(tester, 'تكرار متداخل');
    await _enterVisualValue(tester, '');

    final addNestedLoop = find.byTooltip('إضافة حلقة متداخلة');
    await tester.ensureVisible(addNestedLoop);
    await tester.tap(addNestedLoop);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, '2');
    await _enterVisualValue(tester, 'تكرار داخلي');

    final addBreak = find.byTooltip('إضافة Break داخل الحلقة');
    await tester.ensureVisible(addBreak);
    await tester.tap(addBreak);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('إضافة Continue داخل الحلقة'));
    await tester.tap(find.byTooltip('إضافة Continue داخل الحلقة'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('While').last);
    await tester.tap(find.text('While').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'isRunning');

    await tester.ensureVisible(find.text('ForEach').last);
    await tester.tap(find.text('ForEach').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'product');
    await _enterVisualValue(tester, 'products');

    await _openCodePreview(tester);
    expect(find.textContaining('for (var i = 0; i < 3; i++)'), findsOneWidget);
    expect(find.textContaining('break;'), findsOneWidget);
    expect(find.textContaining('continue;'), findsOneWidget);
    expect(find.textContaining('if (i > 0)'), findsOneWidget);
    expect(find.textContaining('تكرار متداخل'), findsOneWidget);
    expect(find.textContaining('for (var nestedIndex_'), findsOneWidget);
    expect(find.textContaining('تكرار داخلي'), findsOneWidget);
    expect(find.textContaining('while (isRunning)'), findsOneWidget);
    expect(find.textContaining('for (final product in (products))'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('If Else If Else supports compound conditions and nested branch actions', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('شرط').last);
    await tester.tap(find.text('شرط').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('شرط مباشر true / false'));
    await tester.tap(find.text('شرط مباشر true / false'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('صحيح · true'));
    await tester.tap(find.text('صحيح · true'));
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'فرع If');
    await _enterVisualValue(tester, '');

    final addElseIf = find.byTooltip('إضافة فرع Else If');
    await tester.ensureVisible(addElseIf);
    await tester.tap(addElseIf);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'isAdmin');

    final addElseIfAction = find.byTooltip('إضافة إجراء لفرع Else If').first;
    await tester.ensureVisible(addElseIfAction);
    await tester.tap(addElseIfAction);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'فرع Else If');

    final editElseIfAction = find.byTooltip('تعديل إجراء Else If').first;
    await tester.ensureVisible(editElseIfAction);
    await tester.tap(editElseIfAction);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'تحديث فرع Else If');

    await _openCodePreview(tester);
    expect(find.textContaining('if (true)'), findsOneWidget);
    expect(find.textContaining('else if (isAdmin)'), findsOneWidget);
    expect(find.textContaining('تحديث فرع Else If'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Try Catch and Await generate nested asynchronous Dart', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('Try/Catch').last);
    await tester.tap(find.text('Try/Catch').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'failure');

    final addTry = find.byTooltip('إضافة إجراء داخل Try');
    await tester.ensureVisible(addTry);
    await tester.tap(addTry);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'داخل Try');

    final addCatch = find.byTooltip('إضافة إجراء إلى Catch');
    await tester.ensureVisible(addCatch);
    await tester.tap(addCatch);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'حدث خطأ');

    await tester.ensureVisible(find.text('Await').last);
    await tester.tap(find.text('Await').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'Future<void>.delayed(const Duration(milliseconds: 1))');

    await _openCodePreview(tester);
    expect(find.textContaining('try {'), findsOneWidget);
    expect(find.textContaining('catch (failure)'), findsOneWidget);
    expect(find.textContaining('await Future<void>.delayed'), findsOneWidget);
    expect(find.textContaining('داخل Try'), findsOneWidget);
    expect(find.textContaining('حدث خطأ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('visual onDispose accepts synchronous cleanup calls and emits dispose code', (tester) async {
    await _openEvents(tester);

    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند إغلاق الشاشة dispose').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('دالة').last);
    await tester.tap(find.text('دالة').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'releaseResources');
    await _enterVisualValue(tester, '');

    await _openCodePreview(tester);
    expect(find.textContaining('void dispose()'), findsOneWidget);
    expect(find.textContaining('releaseResources();'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compound conditions can read and update visual variables', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('متغير').last);
    await tester.tap(find.text('متغير').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'counter');
    await _enterVisualValue(tester, '3');

    await tester.ensureVisible(find.text('شرط').last);
    await tester.tap(find.text('شرط').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('شرط منطقي AND / OR'));
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'counter > 0');
    await tester.tap(find.text('AND · &&'));
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'isLoggedIn');
    await _enterVisualValue(tester, 'نجح الشرط');
    await _enterVisualValue(tester, '');

    await _openCodePreview(tester);
    expect(find.textContaining('var counter = 3;'), findsOneWidget);
    expect(find.textContaining('(counter > 0 && isLoggedIn)'), findsOneWidget);
    expect(find.textContaining('نجح الشرط'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('break outside a loop is rejected before code generation', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('Break').last);
    await tester.tap(find.text('Break').last);
    await tester.pumpAndSettle();

    await _openCodePreview(tester);
    expect(find.textContaining('يجب أن تكون داخل حلقة تكرار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('declared state variables are updated through setState in visual events', (tester) async {
    await _openEvents(tester);

    await tester.ensureVisible(find.text('المتغيرات والحالة'));
    await tester.tap(find.text('المتغيرات والحالة'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('متغير جديد'));
    await tester.tap(find.text('متغير جديد'));
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'counter');
    await tester.ensureVisible(find.text('int'));
    await tester.tap(find.text('int'));
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, '0');
    await tester.ensureVisible(find.text('إنشاء').last);
    await tester.tap(find.text('إنشاء').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('متغير').last);
    await tester.tap(find.text('متغير').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'counter');
    await _enterVisualValue(tester, '3');

    await _openCodePreview(tester);
    expect(find.textContaining('int counter = 0;'), findsOneWidget);
    expect(find.textContaining('setState(() { counter = 3; });'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-Flutter export refuses to silently drop visual events', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen(initialTarget: 1)));
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('رسالة').last);
    await tester.tap(find.text('رسالة').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'حدث لا يجب فقدانه');

    await _openCodePreview(tester);
    expect(find.textContaining('Flutter فقط'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('async onChanged event callbacks are awaited by the generated input handler', (tester) async {
    tester.view.physicalSize = const Size(393, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byKey(const ValueKey('visual_builder_mobile_tab_0')));
    await tester.pumpAndSettle();

    final emailInput = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.hintText == 'البريد الإلكتروني',
    );
    await tester.ensureVisible(emailInput);
    await tester.tap(emailInput);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_builder_inspector_tab_2')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند التغيير onChanged').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Await').last);
    await tester.tap(find.text('Await').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'Future<void>.delayed(const Duration(milliseconds: 1))');

    await _openCodePreview(tester);
    expect(find.textContaining('onChanged: (value) async'), findsOneWidget);
    expect(find.textContaining('await ((value) async'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('async onInit blocks run after the first frame in an async lifecycle runner', (tester) async {
    await _openEvents(tester);
    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عند بدء الشاشة initState').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Await').last);
    await tester.tap(find.text('Await').last);
    await tester.pumpAndSettle();
    await _enterVisualValue(tester, 'Future<void>.delayed(const Duration(milliseconds: 1))');

    await _openCodePreview(tester);
    expect(find.textContaining('WidgetsBinding.instance.addPostFrameCallback'), findsOneWidget);
    expect(find.textContaining('() async {'), findsOneWidget);
    expect(find.textContaining('await Future<void>.delayed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

}
