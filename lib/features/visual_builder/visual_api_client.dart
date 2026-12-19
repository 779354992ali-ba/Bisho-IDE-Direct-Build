import 'dart:convert';
import 'dart:io';

import 'visual_api_binding.dart';
import 'visual_variable_store.dart';

/// Executes configured REST calls with bounded timeouts and response sizes.
class VisualApiClient {
  const VisualApiClient();


  /// Emits a self-contained REST handler for exported Flutter projects.
  static String generateDartSource(
    List<VisualApiBinding> bindings,
    Map<String, VisualVariableType> variableTypes,
  ) {
    final out = StringBuffer();
    out.writeln("import 'dart:convert';");
    out.writeln("import 'dart:io';");
    out.writeln();
    out.writeln('dynamic _readVisualApiPath(dynamic source, String path) {');
    out.writeln("  var normalized = path.trim();");
    out.writeln("  if (normalized.startsWith(r'\
    VisualApiBinding binding, {
    required VisualVariableType targetType,
    required Set<String> variableNames,
  }) async {
    final issue = binding.validate(variableNames: variableNames);
    if (issue != null) throw FormatException(issue);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client
          .openUrl(binding.method, Uri.parse(binding.url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      for (final entry in binding.headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (binding.body.trim().isNotEmpty) {
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.write(binding.body);
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        bytes.addAll(chunk);
        if (bytes.length > 1024 * 1024) {
          throw const FormatException('استجابة API تجاوزت 1 ميغابايت.');
        }
      }
      final responseText = utf8.decode(bytes, allowMalformed: false);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final excerpt = responseText.length > 240
            ? responseText.substring(0, 240)
            : responseText;
        throw HttpException(
          'HTTP ${response.statusCode}: $excerpt',
          uri: Uri.parse(binding.url),
        );
      }
      final decoded = jsonDecode(responseText);
      final value = VisualApiBinding.readJsonPath(
        decoded,
        binding.responsePath,
      );
      if (value == null) {
        throw FormatException(
          'لم يتم العثور على مسار JSON: ${binding.responsePath}',
        );
      }
      switch (targetType) {
        case VisualVariableType.string:
          return value is String ? value : jsonEncode(value);
        case VisualVariableType.integer:
          final result = value is int
              ? value
              : value is num
                  ? value.toInt()
                  : int.tryParse(value.toString());
          if (result == null) {
            throw const FormatException(
              'قيمة الاستجابة ليست عدداً صحيحاً.',
            );
          }
          return result;
        case VisualVariableType.boolean:
          final result = value is bool
              ? value
              : value.toString().toLowerCase() == 'true'
                  ? true
                  : value.toString().toLowerCase() == 'false'
                      ? false
                      : null;
          if (result == null) {
            throw const FormatException(
              'قيمة الاستجابة ليست true أو false.',
            );
          }
          return result;
      }
    } finally {
      client.close(force: true);
    }
  }
}
)) normalized = normalized.substring(1);");
    out.writeln("  if (normalized.startsWith('.')) normalized = normalized.substring(1);");
    out.writeln("  final segments = normalized.replaceAll('[', '.').replaceAll(']', '').split('.').where((part) => part.isNotEmpty);");
    out.writeln('  dynamic current = source;');
    out.writeln('  for (final segment in segments) {');
    out.writeln('    if (current is Map) { if (!current.containsKey(segment)) return null; current = current[segment]; }');
    out.writeln('    else if (current is List) { final index = int.tryParse(segment); if (index == null || index < 0 || index >= current.length) return null; current = current[index]; }');
    out.writeln('    else { return null; }');
    out.writeln('  }');
    out.writeln('  return current;');
    out.writeln('}');
    out.writeln('Future<void> runVisualApi(String actionName, Map<String, dynamic> state) async {');
    out.writeln('  switch (actionName) {');
    for (final binding in bindings) {
      final type = variableTypes[binding.targetVariable];
      if (type == null) continue;
      out.writeln('    case ${jsonEncode(binding.name)}:');
      out.writeln('      final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);');
      out.writeln('      try {');
      out.writeln('        final request = await client.openUrl(${jsonEncode(binding.method)}, Uri.parse(${jsonEncode(binding.url)})).timeout(const Duration(seconds: 15));');
      out.writeln("        request.headers.set(HttpHeaders.acceptHeader, 'application/json');");
      for (final header in binding.headers.entries) {
        out.writeln('        request.headers.set(${jsonEncode(header.key)}, ${jsonEncode(header.value)});');
      }
      if (binding.body.trim().isNotEmpty) {
        out.writeln("        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');");
        out.writeln('        request.write(${jsonEncode(binding.body)});');
      }
      out.writeln('        final response = await request.close().timeout(const Duration(seconds: 20));');
      out.writeln('        final bytes = await response.fold<List<int>>(<int>[], (all, chunk) { if (all.length + chunk.length > 1048576) throw const FormatException("API response exceeds 1 MB"); return all..addAll(chunk); });');
      out.writeln('        final responseText = utf8.decode(bytes);');
      out.writeln('        if (response.statusCode < 200 || response.statusCode >= 300) throw HttpException("HTTP ${response.statusCode}: ${responseText.substring(0, responseText.length > 240 ? 240 : responseText.length)}");');
      out.writeln('        final decoded = jsonDecode(responseText);');
      out.writeln('        final rawValue = _readVisualApiPath(decoded, ${jsonEncode(binding.responsePath)});');
      out.writeln('        if (rawValue == null) throw FormatException("Missing JSON path: ${binding.responsePath}");');
      final converted = switch (type) {
        VisualVariableType.string => 'rawValue is String ? rawValue : jsonEncode(rawValue)',
        VisualVariableType.integer => 'rawValue is num ? rawValue.toInt() : int.parse(rawValue.toString())',
        VisualVariableType.boolean => "rawValue is bool ? rawValue : (rawValue.toString().toLowerCase() == 'true' ? true : rawValue.toString().toLowerCase() == 'false' ? false : throw const FormatException('Expected boolean'))",
      };
      out.writeln('        state[${jsonEncode(binding.targetVariable)}] = $converted;');
      out.writeln('      } finally { client.close(force: true); }');
      out.writeln('      break;');
    }
    out.writeln("    default: throw StateError('Unknown API action: \$actionName');");
    out.writeln('  }');
    out.writeln('}');
    return out.toString();
  }

  Future<Object?> execute(
    VisualApiBinding binding, {
    required VisualVariableType targetType,
    required Set<String> variableNames,
  }) async {
    final issue = binding.validate(variableNames: variableNames);
    if (issue != null) throw FormatException(issue);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client
          .openUrl(binding.method, Uri.parse(binding.url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      for (final entry in binding.headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (binding.body.trim().isNotEmpty) {
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.write(binding.body);
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        bytes.addAll(chunk);
        if (bytes.length > 1024 * 1024) {
          throw const FormatException('استجابة API تجاوزت 1 ميغابايت.');
        }
      }
      final responseText = utf8.decode(bytes, allowMalformed: false);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final excerpt = responseText.length > 240
            ? responseText.substring(0, 240)
            : responseText;
        throw HttpException(
          'HTTP ${response.statusCode}: $excerpt',
          uri: Uri.parse(binding.url),
        );
      }
      final decoded = jsonDecode(responseText);
      final value = VisualApiBinding.readJsonPath(
        decoded,
        binding.responsePath,
      );
      if (value == null) {
        throw FormatException(
          'لم يتم العثور على مسار JSON: ${binding.responsePath}',
        );
      }
      switch (targetType) {
        case VisualVariableType.string:
          return value is String ? value : jsonEncode(value);
        case VisualVariableType.integer:
          final result = value is int
              ? value
              : value is num
                  ? value.toInt()
                  : int.tryParse(value.toString());
          if (result == null) {
            throw const FormatException(
              'قيمة الاستجابة ليست عدداً صحيحاً.',
            );
          }
          return result;
        case VisualVariableType.boolean:
          final result = value is bool
              ? value
              : value.toString().toLowerCase() == 'true'
                  ? true
                  : value.toString().toLowerCase() == 'false'
                      ? false
                      : null;
          if (result == null) {
            throw const FormatException(
              'قيمة الاستجابة ليست true أو false.',
            );
          }
          return result;
      }
    } finally {
      client.close(force: true);
    }
  }
}
