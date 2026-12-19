import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_myapp/features/visual_builder/visual_text_to_ui_generator.dart';
import 'package:bisho_myapp/features/visual_builder/catalog/visual_component_catalog.dart';

void main() {
  const generator = VisualTextToUiGenerator();

  group('VisualTextToUiGenerator', () {
    test('creates an Arabic login page from natural language', () {
      final result = generator.generate('أنشئ شاشة تسجيل دخول تحتوي على البريد الإلكتروني وكلمة المرور وزر دخول');
      expect(result.isValid, isTrue);
      expect(result.title, 'تسجيل الدخول');
      expect(result.elements.map((item) => item.kind), containsAll(['heading', 'input', 'checkbox', 'button']));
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

    test('reports empty and unsupported descriptions without throwing', () {
      expect(generator.generate('  ').isValid, isFalse);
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
}
