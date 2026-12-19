import 'dart:convert';
import 'dart:io';

import 'visual_api_binding.dart';
import 'visual_variable_store.dart';

/// Executes configured REST calls with bounded timeouts and response sizes.
class VisualApiClient {
  const VisualApiClient();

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
