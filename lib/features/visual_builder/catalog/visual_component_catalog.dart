import 'package:flutter/material.dart';

/// Declarative palette metadata. Rendering and export remain owned by the visual builder.
class VisualComponentDefinition {
  const VisualComponentDefinition({
    required this.kind,
    required this.label,
    required this.category,
    required this.icon,
    required this.defaultText,
    this.description = '',
  });

  final String kind;
  final String label;
  final String category;
  final IconData icon;
  final String defaultText;
  final String description;
}

class VisualComponentCatalog {
  VisualComponentCatalog._();

  static const definitions = <VisualComponentDefinition>[
    VisualComponentDefinition(kind: 'heading', label: 'عنوان', category: 'المحتوى', icon: Icons.title, defaultText: 'عنوان رئيسي', description: 'عنوان بارز لتقسيم الصفحة وإبراز المحتوى.'),
    VisualComponentDefinition(kind: 'text', label: 'نص', category: 'المحتوى', icon: Icons.notes, defaultText: 'اكتب النص هنا', description: 'نص عادي قابل للتنسيق لشرح المعلومات.'),
    VisualComponentDefinition(kind: 'image', label: 'صورة', category: 'المحتوى', icon: Icons.image, defaultText: 'https://picsum.photos/640/360', description: 'عرض صورة من رابط أو مصدر صورة.'),
    VisualComponentDefinition(kind: 'avatar', label: 'صورة شخصية', category: 'المحتوى', icon: Icons.account_circle, defaultText: 'https://i.pravatar.cc/240', description: 'صورة مستخدم دائرية للملفات الشخصية.'),
    VisualComponentDefinition(kind: 'icon', label: 'أيقونة', category: 'المحتوى', icon: Icons.star, defaultText: 'star', description: 'أيقونة مرئية من مجموعة أيقونات Flutter.'),
    VisualComponentDefinition(kind: 'badge', label: 'شارة', category: 'المحتوى', icon: Icons.sell, defaultText: 'جديد', description: 'شارة قصيرة للحالة أو التصنيف.'),
    VisualComponentDefinition(kind: 'card', label: 'بطاقة', category: 'التخطيط', icon: Icons.credit_card, defaultText: 'بطاقة محتوى', description: 'حاوية لعرض محتوى مترابط داخل بطاقة.'),
    VisualComponentDefinition(kind: 'list_tile', label: 'عنصر قائمة', category: 'التخطيط', icon: Icons.view_list, defaultText: 'عنوان العنصر', description: 'صف قائمة مع عنوان ومظهر تفاعلي.'),
    VisualComponentDefinition(kind: 'divider', label: 'فاصل', category: 'التخطيط', icon: Icons.horizontal_rule, defaultText: '', description: 'خط فاصل بين أقسام الواجهة.'),
    VisualComponentDefinition(kind: 'spacer', label: 'مسافة', category: 'التخطيط', icon: Icons.space_bar, defaultText: '', description: 'مساحة مرنة للفصل بين العناصر.'),
    VisualComponentDefinition(kind: 'button', label: 'زر ممتلئ', category: 'التفاعل', icon: Icons.smart_button, defaultText: 'زر جديد', description: 'زر أساسي قابل لربط حدث بصري.'),
    VisualComponentDefinition(kind: 'outlined_button', label: 'زر بإطار', category: 'التفاعل', icon: Icons.crop_3_2, defaultText: 'زر بإطار', description: 'زر ثانوي بإطار قابل لربط حدث بصري.'),
    VisualComponentDefinition(kind: 'input', label: 'حقل إدخال', category: 'الإدخال', icon: Icons.input, defaultText: 'أدخل النص هنا', description: 'حقل لإدخال قيمة نصية قصيرة.'),
    VisualComponentDefinition(kind: 'text_area', label: 'نص متعدد الأسطر', category: 'الإدخال', icon: Icons.subject, defaultText: 'اكتب وصفاً تفصيلياً', description: 'حقل إدخال نص متعدد الأسطر.'),
    VisualComponentDefinition(kind: 'search', label: 'بحث', category: 'الإدخال', icon: Icons.search, defaultText: 'ابحث هنا', description: 'حقل بحث مخصص للاستعلامات النصية.'),
    VisualComponentDefinition(kind: 'dropdown', label: 'قائمة اختيار', category: 'الإدخال', icon: Icons.arrow_drop_down_circle, defaultText: 'الخيار الأول|الخيار الثاني|الخيار الثالث', description: 'قائمة لاختيار قيمة واحدة من عدة خيارات.'),
    VisualComponentDefinition(kind: 'checkbox', label: 'مربع اختيار', category: 'الإدخال', icon: Icons.check_box, defaultText: 'تفعيل الخيار', description: 'مربع اختيار لقيمة منطقية.'),
    VisualComponentDefinition(kind: 'switch', label: 'مفتاح تشغيل', category: 'الإدخال', icon: Icons.toggle_on, defaultText: 'تشغيل الإشعارات', description: 'مفتاح تبديل لحالة تشغيل أو إيقاف.'),
    VisualComponentDefinition(kind: 'slider', label: 'منزلق', category: 'الإدخال', icon: Icons.tune, defaultText: 'مستوى القيمة', description: 'منزلق لاختيار قيمة ضمن نطاق.'),
    VisualComponentDefinition(kind: 'progress', label: 'مؤشر تقدم', category: 'البيانات', icon: Icons.linear_scale, defaultText: 'التقدم', description: 'مؤشر مرئي لنسبة الإنجاز.'),
    VisualComponentDefinition(kind: 'nav', label: 'شريط تنقل', category: 'التنقل', icon: Icons.view_week, defaultText: 'الرئيسية|بحث|حسابي', description: 'روابط تنقل بين أقسام أو شاشات التطبيق.'),
  ];

  static VisualComponentDefinition? byKind(String kind) {
    for (final definition in definitions) {
      if (definition.kind == kind) return definition;
    }
    return null;
  }

  static List<VisualComponentDefinition> inCategory(String category) =>
      definitions.where((item) => item.category == category).toList(growable: false);

  static List<String> get categories =>
      definitions.map((item) => item.category).toSet().toList(growable: false);
}
