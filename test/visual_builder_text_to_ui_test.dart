import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_text_to_ui_generator.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';
import 'package:bisho_ide/features/visual_builder/catalog/visual_component_catalog.dart';

void main() {
  const generator = VisualTextToUiGenerator();

  group('VisualTextToUiGenerator', () {
    test('creates an Arabic login page and recognizes requested fields', () {
      final result = generator.generate('أنشئ شاشة تسجيل دخول تحتوي على الاسم والبريد الإلكتروني ورقم الهاتف وكلمة المرور وزر دخول');
      expect(result.isValid, isTrue);
      expect(result.title, 'تسجيل الدخول');
      expect(result.elements.map((item) => item.kind), containsAll(['heading', 'input', 'button']));
      expect(result.elements.map((item) => item.text), containsAll(['الاسم', 'رقم الهاتف', 'كلمة المرور']));
      expect(result.elements.every((item) => VisualComponentCatalog.byKind(item.kind) != null), isTrue);
    });

    test('creates an English shop page with searchable product content', () {
      final result = generator.generate('Build an online shop with product cards, search and add to cart button');
      expect(result.isValid, isTrue);
      expect(result.title, 'المتجر');
      expect(result.elements.map((item) => item.kind), containsAll(['search', 'nav', 'card', 'image', 'button']));
    });

    test('creates dashboard widgets for Arabic and English prompts', () {
      final arabic = generator.generate('لوحة تحكم لإدارة الطلبات والإحصائيات');
      final english = generator.generate('Create an admin dashboard with analytics');
      expect(arabic.elements.where((item) => item.kind == 'card').length, greaterThanOrEqualTo(2));
      expect(english.elements.where((item) => item.kind == 'list_tile'), isNotEmpty);
    });

    test('creates a contact form with requested input types', () {
      final result = generator.generate('Create a contact form with name, email, phone and message');
      expect(result.isValid, isTrue);
      expect(result.elements.map((item) => item.text), containsAll(['الاسم', 'البريد الإلكتروني', 'رقم الهاتف', 'اكتب رسالتك هنا']));
    });

    test('reports empty, unclear and unsupported descriptions without throwing', () {
      expect(generator.generate('  ').isValid, isFalse);
      expect(generator.generate('asdf qwer zxcv').isValid, isFalse);
      final result = generator.generate('Create a video map and calendar page');
      expect(result.isValid, isTrue);
      expect(result.warnings, isNotEmpty);
      expect(() => generator.generate('   '), returnsNormally);
    });

    test('generic description remains editable and uses catalog kinds only', () {
      final result = generator.generate('صفحة تعريفية عن خدمات الشركة');
      expect(result.isValid, isTrue);
      expect(result.elements.first.kind, 'heading');
      expect(result.elements.every((item) => VisualComponentCatalog.byKind(item.kind) != null), isTrue);
    });
  });

  testWidgets('prompt preview applies generated nodes and one-step undo restores prior screen', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('إنشاء واجهة من وصف نصي'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('visual_text_to_ui_prompt')),
      'أنشئ شاشة تسجيل دخول بالبريد وكلمة المرور وزر دخول',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('معاينة: تسجيل الدخول'), findsOneWidget);
    expect(find.textContaining('حقل إدخال'), findsWidgets);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('visual_text_to_ui_apply'))).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('visual_text_to_ui_apply')));
    await tester.pumpAndSettle();
    expect(find.text('مصمم التطبيقات · 1 شاشات'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsWidgets);
    expect(find.text('تسجيل الدخول', skipOffstage: false), findsWidgets);

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pumpAndSettle();
    expect(find.text('ابدأ الآن'), findsWidgets);
  });

  testWidgets('unclear prompt cannot be applied and leaves the canvas unchanged', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.tap(find.byTooltip('إنشاء واجهة من وصف نصي'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_text_to_ui_prompt')), 'asdf qwer');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('visual_text_to_ui_error')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('visual_text_to_ui_apply'))).onPressed, isNull);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('ابدأ الآن'), findsOneWidget);
  });
}
