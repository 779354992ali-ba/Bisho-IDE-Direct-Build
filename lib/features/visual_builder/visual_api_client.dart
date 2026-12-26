import 'dart:convert';
import 'package:http/http.dart' as http;

class VisualApiEndpoint {
  const VisualApiEndpoint({
    required this.id,
    required this.name,
    required this.method,
    required this.url,
    this.headersJson = '{}',
    this.bodyJson = '',
    this.contentType = 'json',
    this.multipartJson = '{"fields":{},"files":{}}',
    this.timeoutSeconds = 20,
  });

  final String id, name, method, url, headersJson, bodyJson, contentType, multipartJson;
  final int timeoutSeconds;

  Map<String, Object?> toJson() => {
    'id': id, 'name': name, 'method': method, 'url': url,
    'headersJson': headersJson, 'bodyJson': bodyJson,
    'contentType': contentType, 'multipartJson': multipartJson,
    'timeoutSeconds': timeoutSeconds,
  };

  factory VisualApiEndpoint.fromJson(Map<String, dynamic> json) => VisualApiEndpoint(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    method: (json['method']?.toString() ?? 'GET').toUpperCase(),
    url: json['url']?.toString() ?? '',
    headersJson: json['headersJson']?.toString() ?? '{}',
    bodyJson: json['bodyJson']?.toString() ?? '',
    contentType: json['contentType']?.toString() == 'multipart' ? 'multipart' : 'json',
    multipartJson: json['multipartJson']?.toString() ?? '{"fields":{},"files":{}}',
    timeoutSeconds: ((json['timeoutSeconds'] as num?)?.toInt() ?? 20).clamp(1, 120).toInt(),
  );

  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty) throw const FormatException('API endpoint requires an ID and name.');
    if (!const {'GET', 'POST', 'PUT', 'DELETE', 'PATCH'}.contains(method.toUpperCase())) {
      throw const FormatException('Unsupported REST method.');
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !{'http', 'https'}.contains(uri.scheme.toLowerCase()) || uri.host.isEmpty) {
      throw const FormatException('Enter a valid HTTP or HTTPS URL.');
    }
    final headers = jsonDecode(headersJson);
    if (headers is! Map) throw const FormatException('Headers must be a JSON object.');
    if (contentType == 'multipart') {
      final config = jsonDecode(multipartJson);
      if (config is! Map || (config['fields'] != null && config['fields'] is! Map) ||
          (config['files'] != null && config['files'] is! Map)) {
        throw const FormatException('Multipart config must contain fields/files JSON objects.');
      }
    } else if (bodyJson.trim().isNotEmpty) {
      final body = jsonDecode(bodyJson);
      if (body is! Map && body is! List) throw const FormatException('Request body must be a JSON object or array.');
    }
  }
}

class VisualApiResponse {
  const VisualApiResponse({
    required this.statusCode, required this.durationMs, required this.data,
    required this.rawBody, this.errorMessage,
  });
  final int statusCode, durationMs;
  final Object? data;
  final String rawBody;
  final String? errorMessage;
  bool get isSuccess => statusCode >= 200 && statusCode < 300 && errorMessage == null;
  Map<String, Object?> toJson() => {
    'statusCode': statusCode, 'durationMs': durationMs, 'data': data,
    'rawBody': rawBody, 'errorMessage': errorMessage,
  };
}

class VisualApiClient {
  VisualApiClient({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<VisualApiResponse> send(
    VisualApiEndpoint endpoint, {
    Map<String, Object?> variables = const {},
    Map<String, Object?> state = const {},
  }) async {
    endpoint.validate();
    String interpolate(String value) => value.replaceAllMapped(
      RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_.]*)\s*\}\}'),
      (match) {
        Object? current = variables[match.group(1)] ?? state[match.group(1)];
        if (current == null && match.group(1)!.contains('.')) {
          final parts = match.group(1)!.split('.');
          current = variables[parts.first] ?? state[parts.first];
          for (final part in parts.skip(1)) {
            current = current is Map ? current[part] : null;
          }
        }
        return current?.toString() ?? '';
      },
    );

    final uri = Uri.parse(interpolate(endpoint.url));
    final rawHeaders = jsonDecode(interpolate(endpoint.headersJson)) as Map;
    final headers = <String, String>{
      for (final entry in rawHeaders.entries) entry.key.toString(): entry.value.toString(),
    };
    http.BaseRequest request;
    if (endpoint.contentType == 'multipart') {
      final multipart = http.MultipartRequest(endpoint.method.toUpperCase(), uri);
      multipart.headers.addAll(headers);
      // MultipartRequest must own the boundary-bearing Content-Type header.
      multipart.headers.removeWhere((key, _) => key.toLowerCase() == 'content-type');
      final config = jsonDecode(interpolate(endpoint.multipartJson)) as Map;
      final fields = config['fields'];
      if (fields is Map) {
        for (final entry in fields.entries) {
          multipart.fields[entry.key.toString()] = entry.value?.toString() ?? '';
        }
      }
      final files = config['files'];
      if (files is Map) {
        for (final entry in files.entries) {
          final rawPath = entry.value?.toString().trim() ?? '';
          if (rawPath.isEmpty) {
            throw FormatException('Multipart file path is missing for field ${entry.key}.');
          }
          multipart.files.add(await http.MultipartFile.fromPath(
            entry.key.toString(),
            rawPath,
          ));
        }
      }
      request = multipart;
    } else {
      final standard = http.Request(endpoint.method.toUpperCase(), uri)
        ..headers.addAll(headers);
      if (endpoint.bodyJson.trim().isNotEmpty &&
          !{'GET', 'DELETE'}.contains(endpoint.method.toUpperCase())) {
        final decoded = jsonDecode(interpolate(endpoint.bodyJson));
        standard.body = jsonEncode(decoded);
        standard.headers.putIfAbsent(
          'Content-Type',
          () => 'application/json; charset=utf-8',
        );
      }
      request = standard;
    }
    final watch = Stopwatch()..start();
    try {
      final streamed = await _client.send(request).timeout(Duration(seconds: endpoint.timeoutSeconds));
      final response = await http.Response.fromStream(streamed).timeout(Duration(seconds: endpoint.timeoutSeconds));
      watch.stop();
      Object? data;
      try { data = response.body.isEmpty ? null : jsonDecode(response.body); }
      on FormatException { data = response.body; }
      return VisualApiResponse(
        statusCode: response.statusCode, durationMs: watch.elapsedMilliseconds,
        data: data, rawBody: response.body,
        errorMessage: response.statusCode >= 400 ? 'HTTP ${response.statusCode}' : null,
      );
    } catch (error) {
      watch.stop();
      return VisualApiResponse(
        statusCode: 0, durationMs: watch.elapsedMilliseconds, data: null,
        rawBody: '', errorMessage: error.toString(),
      );
    }
  }

  void close() => _client.close();
}
