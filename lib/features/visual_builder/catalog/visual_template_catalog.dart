class VisualTemplateElement {
  const VisualTemplateElement(this.kind, this.text);
  final String kind;
  final String text;
}

class VisualTemplateDefinition {
  const VisualTemplateDefinition({
    required this.key,
    required this.title,
    required this.screenTitle,
    required this.description,
    required this.elements,
  });

  final String key;
  final String title;
  final String screenTitle;
  final String description;
  final List<VisualTemplateElement> elements;
}

/// Curated, editable single-screen starter layouts.
class VisualTemplateCatalog {
  VisualTemplateCatalog._();

  static const definitions = <VisualTemplateDefinition>[
    VisualTemplateDefinition(key: 'landing', title: 'صفحة تعريفية', screenTitle: 'الصفحة الرئيسية', description: 'واجهة ترحيبية مع دعوة لاتخاذ إجراء.', elements: [
      VisualTemplateElement('heading', 'أنشئ شيئاً رائعاً'),
      VisualTemplateElement('text', 'واجهة بسيطة لعرض فكرتك أو منتجك'),
      VisualTemplateElement('image', 'https://picsum.photos/640/360'),
      VisualTemplateElement('button', 'ابدأ الآن'),
    ]),
    VisualTemplateDefinition(key: 'login', title: 'تسجيل الدخول', screenTitle: 'تسجيل الدخول', description: 'نموذج دخول مع حقول قابلة للتعديل.', elements: [
      VisualTemplateElement('heading', 'تسجيل الدخول'),
      VisualTemplateElement('text', 'مرحباً بعودتك، أدخل بياناتك للمتابعة'),
      VisualTemplateElement('input', 'البريد الإلكتروني'),
      VisualTemplateElement('input', 'كلمة المرور'),
      VisualTemplateElement('button', 'تسجيل الدخول'),
      VisualTemplateElement('text', 'ليس لديك حساب؟ أنشئ حساباً'),
    ]),
    VisualTemplateDefinition(key: 'store', title: 'متجر إلكتروني', screenTitle: 'المتجر', description: 'بطاقة منتج وزر إضافة إلى السلة.', elements: [
      VisualTemplateElement('heading', 'متجري الإلكتروني'),
      VisualTemplateElement('text', 'اكتشف أحدث المنتجات والعروض'),
      VisualTemplateElement('image', 'https://picsum.photos/640/360'),
      VisualTemplateElement('card', 'منتج مميز — أضف وصف المنتج والسعر'),
      VisualTemplateElement('badge', 'الأكثر مبيعاً'),
      VisualTemplateElement('button', 'أضف إلى السلة'),
    ]),
    VisualTemplateDefinition(key: 'dashboard', title: 'لوحة تحكم', screenTitle: 'لوحة التحكم', description: 'ملخص بيانات ومؤشر تقدم.', elements: [
      VisualTemplateElement('heading', 'لوحة التحكم'),
      VisualTemplateElement('text', 'ملخص سريع لنشاطك اليوم'),
      VisualTemplateElement('card', 'إجمالي الطلبات: 128'),
      VisualTemplateElement('card', 'المبيعات هذا الشهر: 4,820'),
      VisualTemplateElement('progress', 'إنجاز الهدف الشهري'),
      VisualTemplateElement('button', 'عرض التقارير'),
    ]),
    VisualTemplateDefinition(key: 'profile', title: 'ملف شخصي', screenTitle: 'الملف الشخصي', description: 'صورة شخصية وبيانات المستخدم.', elements: [
      VisualTemplateElement('heading', 'الملف الشخصي'),
      VisualTemplateElement('avatar', 'https://i.pravatar.cc/240'),
      VisualTemplateElement('text', 'الاسم الكامل'),
      VisualTemplateElement('text', 'نبذة قصيرة عن المستخدم'),
      VisualTemplateElement('button', 'تعديل الملف'),
    ]),
    VisualTemplateDefinition(key: 'products', title: 'قائمة منتجات', screenTitle: 'المنتجات', description: 'قائمة منتجات قابلة للتخصيص.', elements: [
      VisualTemplateElement('heading', 'منتجاتنا'),
      VisualTemplateElement('search', 'ابحث عن منتج'),
      VisualTemplateElement('text', 'اكتشف المنتجات الأكثر طلباً'),
      VisualTemplateElement('image', 'https://picsum.photos/640/360'),
      VisualTemplateElement('card', 'اسم المنتج — السعر'),
      VisualTemplateElement('button', 'أضف إلى السلة'),
    ]),
    VisualTemplateDefinition(key: 'navigation', title: 'تنقل سفلي', screenTitle: 'التنقل السفلي', description: 'محتوى أساسي وشريط تنقل.', elements: [
      VisualTemplateElement('heading', 'الرئيسية'),
      VisualTemplateElement('text', 'محتوى الشاشة'),
      VisualTemplateElement('divider', ''),
      VisualTemplateElement('nav', 'الرئيسية|بحث|حسابي'),
    ]),
    VisualTemplateDefinition(key: 'onboarding', title: 'بدء الاستخدام', screenTitle: 'مرحباً بك', description: 'صفحة ترحيب وإرشادات أولية.', elements: [
      VisualTemplateElement('heading', 'مرحباً بك في التطبيق'),
      VisualTemplateElement('image', 'https://picsum.photos/640/360'),
      VisualTemplateElement('text', 'اكتشف الميزات الأساسية وابدأ رحلتك الآن.'),
      VisualTemplateElement('progress', 'إكمال الإعداد'),
      VisualTemplateElement('button', 'متابعة'),
    ]),
    VisualTemplateDefinition(key: 'settings', title: 'الإعدادات', screenTitle: 'إعدادات التطبيق', description: 'خيارات وتفضيلات المستخدم.', elements: [
      VisualTemplateElement('heading', 'الإعدادات'),
      VisualTemplateElement('list_tile', 'الحساب والملف الشخصي'),
      VisualTemplateElement('switch', 'تشغيل الإشعارات'),
      VisualTemplateElement('checkbox', 'الموافقة على التحديثات'),
      VisualTemplateElement('divider', ''),
      VisualTemplateElement('list_tile', 'الخصوصية والأمان'),
    ]),
    VisualTemplateDefinition(key: 'checkout', title: 'إتمام الطلب', screenTitle: 'إتمام الشراء', description: 'نموذج بيانات الشحن وطريقة الدفع.', elements: [
      VisualTemplateElement('heading', 'إتمام الطلب'),
      VisualTemplateElement('badge', 'ملخص الطلب'),
      VisualTemplateElement('input', 'الاسم الكامل'),
      VisualTemplateElement('input', 'رقم الهاتف'),
      VisualTemplateElement('text_area', 'عنوان التوصيل بالتفصيل'),
      VisualTemplateElement('dropdown', 'الدفع عند الاستلام|بطاقة بنكية|محفظة إلكترونية'),
      VisualTemplateElement('button', 'تأكيد الطلب'),
    ]),
    VisualTemplateDefinition(key: 'chat', title: 'محادثة', screenTitle: 'المحادثة', description: 'واجهة محادثة أولية قابلة للتخصيص.', elements: [
      VisualTemplateElement('heading', 'المحادثة'),
      VisualTemplateElement('avatar', 'https://i.pravatar.cc/240'),
      VisualTemplateElement('list_tile', 'المستخدم متصل الآن'),
      VisualTemplateElement('card', 'مرحباً، كيف يمكنني مساعدتك؟'),
      VisualTemplateElement('text_area', 'اكتب رسالتك'),
      VisualTemplateElement('outlined_button', 'إرسال'),
    ]),
    VisualTemplateDefinition(key: 'product_detail', title: 'تفاصيل منتج', screenTitle: 'تفاصيل المنتج', description: 'صفحة تفاصيل منتج مع السعر والتقييم.', elements: [
      VisualTemplateElement('heading', 'اسم المنتج'),
      VisualTemplateElement('image', 'https://picsum.photos/640/360'),
      VisualTemplateElement('badge', 'متوفر'),
      VisualTemplateElement('text', 'وصف المنتج ومميزاته الأساسية.'),
      VisualTemplateElement('progress', 'مستوى التقييم'),
      VisualTemplateElement('button', 'أضف إلى السلة'),
    ]),
    VisualTemplateDefinition(key: 'component_showcase', title: 'معرض المكونات', screenTitle: 'معرض المكونات', description: 'صفحة تجريبية تعرض جميع مكونات المصمم.', elements: [
      VisualTemplateElement('heading', 'معرض المكونات'),
      VisualTemplateElement('text', 'نص تجريبي'),
      VisualTemplateElement('button', 'زر ممتلئ'),
      VisualTemplateElement('image', 'https://picsum.photos/640/200'),
      VisualTemplateElement('card', 'بطاقة تجريبية'),
      VisualTemplateElement('icon', 'heart'),
      VisualTemplateElement('divider', ''),
      VisualTemplateElement('spacer', ''),
      VisualTemplateElement('input', 'حقل تجريبي'),
      VisualTemplateElement('nav', 'الرئيسية|بحث|حسابي'),
      VisualTemplateElement('outlined_button', 'زر بإطار'),
      VisualTemplateElement('text_area', 'اكتب وصفاً تفصيلياً'),
      VisualTemplateElement('search', 'ابحث هنا'),
      VisualTemplateElement('checkbox', 'تفعيل الخيار'),
      VisualTemplateElement('switch', 'تشغيل الإشعارات'),
      VisualTemplateElement('slider', 'مستوى القيمة'),
      VisualTemplateElement('dropdown', 'الخيار الأول|الخيار الثاني|الخيار الثالث'),
      VisualTemplateElement('avatar', 'https://i.pravatar.cc/240'),
      VisualTemplateElement('progress', 'التقدم'),
      VisualTemplateElement('badge', 'جديد'),
      VisualTemplateElement('list_tile', 'عنصر القائمة'),
    ]),
  ];

  static VisualTemplateDefinition? byKey(String key) {
    for (final definition in definitions) {
      if (definition.key == key) return definition;
    }
    return null;
  }
}
