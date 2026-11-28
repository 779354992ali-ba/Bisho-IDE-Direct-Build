import 'dart:convert';

class ApiRequestUtils {
  const ApiRequestUtils._();

  static Uri parseUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('أدخل عنوان HTTP أو HTTPS صحيحاً دون بيانات دخول داخل الرابط.');
    }
    return uri;
  }

  static Map<String, String> parseHeaders(String source) {
    if (source.trim().isEmpty) return <String, String>{};
    final decoded = jsonDecode(source);
    if (decoded is! Map) throw const FormatException('يجب أن تكون الترويسات كائن JSON.');
    final result = <String, String>{};
    for (final entry in decoded.entries) {
      final key = entry.key.toString().trim();
      if (key.isEmpty || key.contains('\n') || key.contains('\r')) {
        throw const FormatException('يوجد اسم ترويسة غير صالح.');
      }
      if (entry.value is Map || entry.value is List || entry.value == null) {
        throw FormatException('قيمة الترويسة "$key" يجب أن تكون نصاً أو رقماً أو قيمة منطقية.');
      }
      final value = entry.value.toString();
      if (value.contains('\n') || value.contains('\r')) {
        throw FormatException('قيمة الترويسة "$key" تحتوي على سطر غير صالح.');
      }
      result[key] = value;
    }
    return result;
  }

  static bool _isSensitiveKey(String key) => RegExp(
        r'(authorization|token|secret|password|passwd|api[_-]?key|access[_-]?key|client[_-]?secret|credential|session|jwt|signature)',
        caseSensitive: false,
      ).hasMatch(key);

  /// Removes common credentials from URLs before they are written to history.
  static String sanitizeHistoryUrl(String value) {
    final uri = parseUri(value);
    final safeQuery = <String, List<String>>{};
    uri.queryParametersAll.forEach((key, values) {
      safeQuery[key] = _isSensitiveKey(key)
          ? List<String>.filled(values.length, '[REDACTED]')
          : values;
    });
    return uri.replace(queryParametersAll: safeQuery).toString();
  }

  /// Retains JSON request shape but redacts values under credential-like keys.
  /// Non-JSON bodies are omitted because their structure cannot be inspected safely.
  static String sanitizeHistoryBody(String body) {
    if (body.trim().isEmpty) return '';
    dynamic redact(dynamic value) {
      if (value is Map) {
        return <String, dynamic>{
          for (final entry in value.entries)
            entry.key.toString(): _isSensitiveKey(entry.key.toString())
                ? '[REDACTED]'
                : redact(entry.value),
        };
      }
      if (value is List) return value.map(redact).toList();
      return value;
    }

    try {
      final decoded = jsonDecode(body);
      return const JsonEncoder.withIndent('  ').convert(redact(decoded));
    } on FormatException {
      return '[تم حذف جسم غير JSON من سجل الطلب لحماية البيانات]';
    }
  }

  static String formatBody(String body, {String? contentType}) {
    if (body.isEmpty) return '';
    final isJson = (contentType ?? '').toLowerCase().contains('json') ||
        body.trimLeft().startsWith('{') || body.trimLeft().startsWith('[');
    if (!isJson) return body;
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
    } catch (_) {
      return body;
    }
  }
}
