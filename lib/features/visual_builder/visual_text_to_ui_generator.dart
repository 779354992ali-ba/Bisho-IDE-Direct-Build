import 'catalog/visual_component_catalog.dart';

class VisualTextElement {
  const VisualTextElement(this.kind, this.text);
  final String kind;
  final String text;
}

class VisualTextToUiResult {
  const VisualTextToUiResult({
    required this.title,
    required this.elements,
    this.warnings = const <String>[],
    this.error,
  });

  final String title;
  final List<VisualTextElement> elements;
  final List<String> warnings;
  final String? error;
  bool get isValid => error == null && elements.isNotEmpty;
}

/// Offline Arabic/English prompt interpreter. It produces editable nodes only
/// from the real component catalog and reports unsupported or unclear intent.
class VisualTextToUiGenerator {
  const VisualTextToUiGenerator();

  VisualTextToUiResult generate(String prompt) {
    final source = prompt.trim();
    if (source.isEmpty) {
      return const VisualTextToUiResult(
        title: 'واجهة جديدة',
        elements: <VisualTextElement>[],
        error: 'اكتب وصفاً للواجهة أولاً.',
      );
    }

    final text = source.toLowerCase();
    final title = _titleFor(text);
    final elements = <VisualTextElement>[VisualTextElement('heading', title)];
    final warnings = <String>[];

    void add(String kind, String label) {
      if (VisualComponentCatalog.byKind(kind) == null) {
        warnings.add('تم تجاهل عنصر غير مدعوم: $kind');
        return;
      }
      if (!elements.any((item) => item.kind == kind && item.text == label)) {
        elements.add(VisualTextElement(kind, label));
      }
    }

    final login = _has(text, const ['login', 'sign in', 'تسجيل الدخول', 'دخول', 'حساب جديد', 'إنشاء حساب']);
    final shop = _has(text, const ['shop', 'store', 'e-commerce', 'ecommerce', 'متجر', 'تسوق', 'منتجات', 'سلة']);
    final dashboard = _has(text, const ['dashboard', 'admin', 'analytics', 'لوحة تحكم', 'إدارة', 'إحصائيات', 'تقارير']);
    final profile = _has(text, const ['profile', 'account', 'personal information', 'الملف الشخصي', 'حسابي', 'الملف']);
    final search = _has(text, const ['search', 'بحث', 'ابحث']);
    final form = _has(text, const ['form', 'contact', 'feedback', 'نموذج', 'تواصل', 'اتصل', 'رسالة']);
    final list = _has(text, const ['list', 'items', 'tasks', 'قائمة', 'مهام', 'عناصر']);
    final button = _has(text, const ['button', 'زر', 'submit', 'إرسال', 'حفظ', 'متابعة', 'اشتر']);
    final image = _has(text, const ['image', 'photo', 'banner', 'صورة', 'صور', 'شعار']);
    final card = _has(text, const ['card', 'cards', 'بطاقة', 'بطاقات']);
    final nav = _has(text, const ['navigation', 'bottom bar', 'tabs', 'تنقل', 'شريط سفلي', 'تبويبات']);
    final about = _has(text, const ['about', 'company', 'services', 'landing', 'صفحة', 'تعريفية', 'خدمات', 'شركة', 'موقع']);
    final unsupported = RegExp(r'\\b(video|map|chart|calendar)\\b|فيديو|خريطة|مخطط|تقويم')
        .allMatches(text)
        .map((match) => match.group(0)!)
        .toSet();

    if (login) {
      add('text', 'أدخل بياناتك للمتابعة');
      if (_has(text, const ['name', 'الاسم'])) add('input', 'الاسم');
      add('input', _has(text, const ['phone', 'mobile', 'الهاتف', 'الجوال']) ? 'رقم الهاتف' : 'البريد الإلكتروني');
      add('input', 'كلمة المرور');
      if (_has(text, const ['remember', 'تذكرني'])) add('checkbox', 'تذكرني');
      add('button', _has(text, const ['register', 'sign up', 'إنشاء حساب', 'حساب جديد']) ? 'إنشاء حساب' : 'تسجيل الدخول');
      if (_has(text, const ['forgot', 'نسيت'])) add('text', 'نسيت كلمة المرور؟');
    } else if (shop) {
      add('search', 'ابحث عن المنتجات');
      add('nav', 'الرئيسية|الأقسام|السلة|حسابي');
      add('heading', 'منتجات مميزة');
      add('image', 'صورة المنتج');
      add('card', 'اسم المنتج · السعر');
      add('button', 'أضف إلى السلة');
    } else if (dashboard) {
      add('text', 'نظرة عامة على الأداء');
      add('card', 'إجمالي المستخدمين');
      add('card', 'إجمالي الطلبات');
      add('card', 'الإيرادات');
      add('heading', 'آخر النشاطات');
      add('list_tile', 'عنصر نشاط حديث');
    } else if (profile) {
      add('avatar', 'الصورة الشخصية');
      add('heading', 'معلومات الحساب');
      add('list_tile', 'الاسم');
      add('list_tile', 'البريد الإلكتروني');
      add('list_tile', 'الإعدادات');
      add('outlined_button', 'تسجيل الخروج');
    } else if (form) {
      if (_has(text, const ['name', 'الاسم'])) add('input', 'الاسم');
      if (_has(text, const ['email', 'البريد'])) add('input', 'البريد الإلكتروني');
      if (_has(text, const ['phone', 'الهاتف', 'الجوال'])) add('input', 'رقم الهاتف');
      add('text_area', 'اكتب رسالتك هنا');
      add('button', _has(text, const ['send', 'إرسال']) ? 'إرسال' : 'حفظ');
    } else if (about || search || list || button || image || card || nav) {
      final cleaned = source.replaceAll(RegExp(r'\\s+'), ' ');
      add('text', cleaned.length > 100 ? '${cleaned.substring(0, 100)}…' : cleaned);
      if (search) add('search', 'ابحث هنا');
      if (image) add('image', 'الصورة الرئيسية');
      if (card) add('card', 'بطاقة محتوى');
      if (list) {
        add('heading', 'القائمة');
        add('list_tile', 'العنصر الأول');
        add('list_tile', 'العنصر الثاني');
      }
      if (form) {
        add('input', 'أدخل القيمة');
        add('text_area', 'التفاصيل');
      }
      if (button) add('button', 'متابعة');
      if (nav) add('nav', 'الرئيسية|استكشاف|حسابي');
      if (elements.length == 2 && unsupported.isEmpty) {
        add('button', 'ابدأ الآن');
        warnings.add('الوصف عام؛ أُنشئت نقطة بداية قابلة للتعديل. أضف نوع الصفحة والعناصر المطلوبة لمزيد من الدقة.');
      }
    } else if (unsupported.isNotEmpty) {
      add('text', 'هذا القسم يحتاج مكونات إضافية');
      warnings.add('تم إنشاء هيكل أولي، لكن العناصر التالية غير مدعومة حالياً: ${unsupported.join('، ')}.');
    } else {
      return VisualTextToUiResult(
        title: title,
        elements: const <VisualTextElement>[],
        error: 'الوصف غير واضح بما يكفي لإنشاء واجهة. اذكر نوع الصفحة أو مكوناً مثل: تسجيل دخول، متجر، قائمة، بحث، نموذج أو لوحة تحكم.',
      );
    }

    if (search && !elements.any((item) => item.kind == 'search')) add('search', 'ابحث هنا');
    if (list && !elements.any((item) => item.kind == 'list_tile')) {
      add('list_tile', 'العنصر الأول');
      add('list_tile', 'العنصر الثاني');
    }
    if (button && !elements.any((item) => item.kind == 'button')) add('button', 'متابعة');
    if (nav && !elements.any((item) => item.kind == 'nav')) add('nav', 'الرئيسية|استكشاف|حسابي');
    if (image && !elements.any((item) => item.kind == 'image')) add('image', 'الصورة الرئيسية');

    if (unsupported.isNotEmpty && !warnings.any((warning) => warning.contains('غير مدعومة'))) {
      warnings.add('بعض العناصر المذكورة تحتاج مكونات غير متاحة حالياً: ${unsupported.join('، ')}.');
    }

    final valid = elements.where((item) => VisualComponentCatalog.byKind(item.kind) != null).toList(growable: false);
    if (valid.length < 2) {
      return VisualTextToUiResult(
        title: title,
        elements: valid,
        warnings: warnings,
        error: 'لم أتمكن من تحديد عناصر واجهة مناسبة. صف الصفحة مثل: شاشة تسجيل دخول تحتوي على بريد إلكتروني وكلمة مرور وزر دخول.',
      );
    }
    return VisualTextToUiResult(title: title, elements: valid, warnings: warnings);
  }

  bool _has(String text, List<String> terms) => terms.any(text.contains);

  String _titleFor(String text) {
    if (_has(text, const ['login', 'sign in', 'تسجيل الدخول', 'دخول'])) return 'تسجيل الدخول';
    if (_has(text, const ['shop', 'store', 'e-commerce', 'متجر', 'تسوق'])) return 'المتجر';
    if (_has(text, const ['dashboard', 'admin', 'لوحة تحكم', 'إدارة'])) return 'لوحة التحكم';
    if (_has(text, const ['profile', 'account', 'الملف الشخصي', 'حسابي'])) return 'الملف الشخصي';
    if (_has(text, const ['contact', 'feedback', 'تواصل', 'اتصل'])) return 'تواصل معنا';
    if (_has(text, const ['task', 'مهام'])) return 'قائمة المهام';
    return 'واجهة جديدة';
  }
}
