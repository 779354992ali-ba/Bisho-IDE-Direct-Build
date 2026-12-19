import 'dart:convert';

/// A saved REST endpoint and a JSON response-to-variable mapping.
class VisualApiBinding {
  const VisualApiBinding({
    required this.name,
    required this.method,
    required this.url,
    this.headers = const <String, String>{},
    this.body = '',
    required this.responsePath,
    required this.targetVariable,
  });

  final String name;
  final String method;
  final String url;
  final Map<String, String> headers;
  final String body;
  final String responsePath;
  final String targetVariable;

  static const methods = <String>['GET', 'POST', 'PUT', 'PATCH', 'DELETE'];

  String? validate({Set<String> variableNames = const <String>{}}) {
    final normalizedMethod = method.toUpperCase();
    if (name.trim().isEmpty || !RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name.trim())) {
      return 'اسم إجراء API يجب أن يبدأ بحرف أو _ ويحتوي أحرفاً وأرقاماً فقط.';
    }
    if (!methods.contains(normalizedMethod)) return 'طريقة HTTP غير مدعومة.';
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasAuthority || !const <String>['http', 'https'].contains(uri.scheme)) {
      return 'أدخل عنوان HTTP أو HTTPS صالحاً.';
    }
    if (targetVariable.trim().isEmpty || (variableNames.isNotEmpty && !variableNames.contains(targetVariable))) {
      return 'اختر متغيراً موجوداً لاستقبال نتيجة API.';
    }
    if (responsePath.trim().isEmpty || responsePath.length > 300) {
      return 'مسار JSON مطلوب ويجب ألا يتجاوز 300 حرف.';
    }
    if (headers.keys.any((key) => key.trim().isEmpty) || headers.keys.any((key) => key.contains('\n'))) {
      return 'يوجد اسم ترويسة HTTP غير صالح.';
    }
    if (headers.values.any((value) => value.contains('\r') || value.contains('\n'))) {
      return 'قيمة ترويسة HTTP لا يمكن أن تحتوي أسطر جديدة.';
    }
    if (body.length > 100000) return 'حجم جسم الطلب أكبر من الحد المسموح.';
    if (normalizedMethod == 'GET' && body.trim().isNotEmpty) {
      return 'طلبات GET لا تقبل جسم طلب في هذا المصمم.';
    }
    if (body.trim().isNotEmpty) {
      try { jsonDecode(body); } on FormatException { return 'جسم الطلب يجب أن يكون JSON صالحاً.'; }
    }
    return null;
  }

  /// Supports JSONPath-like dot paths: $, $.data.user.name, data.items[0].title.
  static Object? readJsonPath(Object? source, String path) {
    var normalized = path.trim();
    if (normalized.startsWith(r'$')) normalized = normalized.substring(1);
    if (normalized.startsWith('.')) normalized = normalized.substring(1);
    final tokens = normalized
        .replaceAll('[', '.')
        .replaceAll(']', '')
        .split('.')
        .where((token) => token.isNotEmpty);
    var current = source;
    for (final token in tokens) {
      if (current is Map) {
        if (!current.containsKey(token)) return null;
        current = current[token];
      } else if (current is List) {
        final index = int.tryParse(token);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
    }
    return current;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name, 'method': method, 'url': url,
    'headers': headers, 'body': body,
    'responsePath': responsePath, 'targetVariable': targetVariable,
  };

  factory VisualApiBinding.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = entry.value as String;
        }
      }
    }
    return VisualApiBinding(
      name: json['name']?.toString() ?? '',
      method: (json['method']?.toString() ?? 'GET').toUpperCase(),
      url: json['url']?.toString() ?? '',
      headers: Map<String, String>.unmodifiable(headers),
      body: json['body']?.toString() ?? '',
      responsePath: json['responsePath']?.toString() ?? r'$',
      targetVariable: json['targetVariable']?.toString() ?? '',
    );
  }

  static List<VisualApiBinding> decodeList(Object? raw) {
    if (raw is! List) return const <VisualApiBinding>[];
    final result = <VisualApiBinding>[];
    final names = <String>{};
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        final binding = VisualApiBinding.fromJson(Map<String, dynamic>.from(item));
        if (binding.validate() != null) continue;
        final key = binding.name.trim().toLowerCase();
        if (key.isNotEmpty && names.add(key)) result.add(binding);
      } catch (_) {
        // Ignore malformed saved entries without losing the rest of the project.
      }
    }
    return List<VisualApiBinding>.unmodifiable(result);
  }
}
