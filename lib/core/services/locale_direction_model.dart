enum AppTextDirection { ltr, rtl }

class AppLocaleSettings {
  const AppLocaleSettings({required this.languageCode});

  final String languageCode;

  AppTextDirection get direction =>
      languageCode.toLowerCase().startsWith('ar')
          ? AppTextDirection.rtl
          : AppTextDirection.ltr;

  bool get isArabic => direction == AppTextDirection.rtl;
  String get normalizedLanguageCode =>
      languageCode.toLowerCase().split(RegExp('[-_]')).first;
}
