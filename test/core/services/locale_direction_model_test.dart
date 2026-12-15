import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/locale_direction_model.dart';

void main() {
  test('uses RTL for Arabic locales', () {
    const settings = AppLocaleSettings(languageCode: 'ar-YE');
    expect(settings.direction, AppTextDirection.rtl);
    expect(settings.isArabic, isTrue);
    expect(settings.normalizedLanguageCode, 'ar');
  });

  test('uses LTR for English locales', () {
    const settings = AppLocaleSettings(languageCode: 'en_US');
    expect(settings.direction, AppTextDirection.ltr);
    expect(settings.normalizedLanguageCode, 'en');
  });
}
