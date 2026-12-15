import 'dart:convert';

class ReusableComponent {
  const ReusableComponent({
    required this.id, required this.name, required this.kind, required this.tree,
    this.description = '', this.tags = const <String>[], this.version = 1,
  });
  final String id, name, kind, description;
  final Map<String, dynamic> tree;
  final List<String> tags;
  final int version;

  Map<String, Object?> toJson() => {
    'id': id, 'name': name, 'kind': kind, 'tree': tree,
    'description': description, 'tags': tags, 'version': version,
  };

  factory ReusableComponent.fromJson(Map<String, dynamic> json) {
    final tree = json['tree'];
    if (tree is! Map) throw const FormatException('بنية المكون غير صالحة.');
    return ReusableComponent(
      id: json['id']?.toString() ?? '', name: json['name']?.toString() ?? '',
      kind: json['kind']?.toString() ?? '', tree: Map<String, dynamic>.from(tree),
      description: json['description']?.toString() ?? '',
      tags: (json['tags'] as List? ?? const []).map((e) => e.toString()).toList(),
      version: (json['version'] as num?)?.toInt() ?? 1,
    );
  }
}

class ReusableComponentLibrary {
  const ReusableComponentLibrary({this.maxDepth = 32, this.maxNodes = 2000, this.maxPackageBytes = 4 * 1024 * 1024});
  final int maxDepth, maxNodes, maxPackageBytes;

  List<ReusableComponent> search(Iterable<ReusableComponent> items, {String query = '', String? kind}) {
    final q = query.trim().toLowerCase();
    return List.unmodifiable(items.where((item) {
      if (kind != null && item.kind != kind) return false;
      return q.isEmpty || <String>[item.name, item.description, item.kind, ...item.tags]
          .join(' ').toLowerCase().contains(q);
    }));
  }

  void validate(ReusableComponent component) {
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{1,79}$').hasMatch(component.id) ||
        component.name.trim().isEmpty || component.kind.trim().isEmpty || component.version < 1) {
      throw const FormatException('بيانات المكون غير مكتملة أو غير صالحة.');
    }
    var count = 0;
    void visit(dynamic value, int depth) {
      if (depth > maxDepth) throw const FormatException('شجرة المكون أعمق من الحد المسموح.');
      if (value is Map) {
        count++;
        if (count > maxNodes) throw const FormatException('المكون يحتوي عناصر أكثر من الحد المسموح.');
        for (final child in value.values) {
          if (child is Map || child is List) visit(child, depth + 1);
        }
      } else if (value is List) {
        for (final child in value) {
          if (child is Map || child is List) visit(child, depth + 1);
        }
      }
    }
    visit(component.tree, 1);
    if (utf8.encode(jsonEncode(component.toJson())).length > maxPackageBytes) {
      throw const FormatException('حجم المكون يتجاوز الحد المسموح.');
    }
  }

  String exportPackage(Iterable<ReusableComponent> components) {
    final list = components.toList();
    if (list.isEmpty) throw const FormatException('لا توجد مكونات للتصدير.');
    final ids = <String>{};
    for (final item in list) {
      validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف مكون مكرر.');
    }
    final result = jsonEncode({'format': 'bisho-component-library', 'schemaVersion': 1,
      'components': list.map((item) => item.toJson()).toList()});
    if (utf8.encode(result).length > maxPackageBytes) throw const FormatException('حزمة المكونات أكبر من الحد المسموح.');
    return result;
  }

  List<ReusableComponent> importPackage(String source) {
    if (utf8.encode(source).length > maxPackageBytes) throw const FormatException('حزمة المكونات أكبر من الحد المسموح.');
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['format'] != 'bisho-component-library' ||
        decoded['schemaVersion'] != 1 || decoded['components'] is! List) {
      throw const FormatException('صيغة مكتبة المكونات غير مدعومة.');
    }
    final items = <ReusableComponent>[];
    final ids = <String>{};
    for (final raw in decoded['components'] as List) {
      if (raw is! Map) throw const FormatException('سجل مكون غير صالح.');
      final item = ReusableComponent.fromJson(Map<String, dynamic>.from(raw));
      validate(item);
      if (!ids.add(item.id)) throw const FormatException('معرّف مكون مكرر.');
      items.add(item);
    }
    if (items.isEmpty) throw const FormatException('الحزمة لا تحتوي مكونات.');
    return List.unmodifiable(items);
  }
}
