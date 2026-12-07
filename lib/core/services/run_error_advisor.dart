/// Converts common project discovery and run-target failures into actionable
/// messages without hiding the original diagnostic.
class RunErrorAdvisor {
  const RunErrorAdvisor._();

  static String describe(Object error) {
    final detail = error.toString();
    final normalized = detail.toLowerCase();

    if (normalized.contains('permission') ||
        normalized.contains('securityexception') ||
        normalized.contains('access denied')) {
      return 'تعذر الوصول إلى ملفات المشروع. أعد اختيار مجلد المشروع وامنح Bisho IDE صلاحية الوصول إليه.\nالتفاصيل: $detail';
    }
    if (normalized.contains('not found') ||
        normalized.contains('does not exist') ||
        normalized.contains('no such file')) {
      return 'تعذر العثور على ملف أو مجلد مطلوب. تحقق من أن المشروع لم يُنقل أو تُحذف ملفاته.\nالتفاصيل: $detail';
    }
    if (normalized.contains('runtime') ||
        normalized.contains('engine') ||
        normalized.contains('محرك')) {
      return 'محرك اللغة المطلوب غير جاهز أو غير مثبت. افتح صفحة المحركات وافحص حالة المحرك دون إعادة ضبط بيئة المشروع.\nالتفاصيل: $detail';
    }
    if (normalized.contains('format') ||
        normalized.contains('manifest') ||
        normalized.contains('pubspec')) {
      return 'تعذر تحليل إعدادات المشروع. تحقق من ملف الإعدادات ونقطة البداية.\nالتفاصيل: $detail';
    }
    return 'تعذر تحديد المشروع أو تشغيل نقطة البداية. تحقق من صلاحية مجلد المشروع ووجود ملف بداية مدعوم.\nالتفاصيل: $detail';
  }
}
