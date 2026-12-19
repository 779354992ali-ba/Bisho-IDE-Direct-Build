import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'visual_api_binding.dart';
import 'visual_variable_store.dart';

/// Executes configured REST calls with bounded timeouts and response sizes.
class VisualApiClient {
  const VisualApiClient({this.client});

  final http.Client? client;


  /// Emits a self-contained REST handler for exported Flutter projects.
  static String generateDartSource(
    List<VisualApiBinding> bindings,
    Map<String, VisualVariableType> variableTypes,
  ) {
    final out = StringBuffer();
    out.writeln("import 'dart:convert';");
    out.writeln("import 'package:http/http.dart' as http;");
    out.writeln();
    out.writeln('dynamic _readVisualApiPath(dynamic source, String path) {');
    out.writeln("  var normalized = path.trim();");
    out.writeln("  if (normalized.startsWith(String.fromCharCode(36))) normalized = normalized.substring(1);");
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

      out.writeln('      final client = http.Client();');
      out.writeln('      try {');
      out.writeln('        final request = http.Request(${jsonEncode(binding.method)}, Uri.parse(${jsonEncode(binding.url)}));');
      out.writeln("        request.headers['Accept'] = 'application/json';");
      for (final header in binding.headers.entries) {
        out.writeln('        request.headers[${jsonEncode(header.key)}] = ${jsonEncode(header.value)};');
      }
      if (binding.body.trim().isNotEmpty) {
        out.writeln("        request.headers['Content-Type'] = 'application/json; charset=utf-8';");
        out.writeln('        request.body = ${jsonEncode(binding.body)};');
      }
      out.writeln('        final streamed = await client.send(request).timeout(const Duration(seconds: 20));');
      out.writeln('        final bytes = await streamed.stream.toBytes().timeout(const Duration(seconds: 20));');
      out.writeln('        if (bytes.length > 1048576) throw const FormatException("API response exceeds 1 MB");');
      out.writeln('        final responseText = utf8.decode(bytes);');
      out.writeln('        if (streamed.statusCode < 200 || streamed.statusCode >= 300) throw FormatException("HTTP " + streamed.statusCode.toString() + ": " + responseText.substring(0, responseText.length > 240 ? 240 : responseText.length));');
      out.writeln('        final decoded = jsonDecode(responseText);');
      out.writeln('        final rawValue = _readVisualApiPath(decoded, ${jsonEncode(binding.responsePath)});');
      out.writeln('        if (rawValue == null) throw FormatException("Missing JSON path: " + ${jsonEncode(binding.responsePath)});');
      final converted = switch (type) {
        VisualVariableType.string => 'rawValue is String ? rawValue : jsonEncode(rawValue)',
        VisualVariableType.integer => 'rawValue is num ? rawValue.toInt() : int.parse(rawValue.toString())',
        VisualVariableType.boolean => "rawValue is bool ? rawValue : (rawValue.toString().toLowerCase() == 'true' ? true : rawValue.toString().toLowerCase() == 'false' ? false : throw const FormatException('Expected boolean'))",
      };
      out.writeln('        state[${jsonEncode(binding.targetVariable)}] = $converted;');
      out.writeln('      } finally { client.close(); }');
      out.writeln('      break;');
    }
    out.writeln("    default: throw StateError('Unknown API action: ' + actionName);");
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
    final transport = client ?? http.Client();
    try {
      final request = http.Request(
        binding.method.toUpperCase(),
        Uri.parse(binding.url),
      );
      request.headers['Accept'] = 'application/json';
      request.headers.addAll(binding.headers);
      if (binding.body.trim().isNotEmpty) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.body = binding.body;
      }
      final streamed = await transport
          .send(request)
          .timeout(const Duration(seconds: 20));
      final bytes = await streamed.stream
          .fold<List<int>>(<int>[], (all, chunk) {
            if (all.length + chunk.length > 1024 * 1024) {
              throw const FormatException('استجابة API تجاوزت 1 ميغابايت.');
            }
            return all..addAll(chunk);
          })
          .timeout(const Duration(seconds: 20));
      final responseText = utf8.decode(bytes, allowMalformed: false);
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        final excerpt = responseText.length > 240
            ? responseText.substring(0, 240)
            : responseText;
        throw HttpException(
          'HTTP ${streamed.statusCode}: $excerpt',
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
            throw const FormatException('قيمة الاستجابة ليست عدداً صحيحاً.');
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
            throw const FormatException('قيمة الاستجابة ليست true أو false.');
          }
          return result;
      }
    } finally {
      if (client == null) transport.close();
    }
  }

  /// Emits a browser-native client shared by HTML, React and Vue exports.
  static String generateJavaScriptSource(
    List<VisualApiBinding> bindings,
    Map<String, VisualVariableType> variableTypes,
  ) {
    final config = <String, Object?>{
      for (final binding in bindings)
        binding.name: {
          'method': binding.method,
          'url': binding.url,
          'headers': binding.headers,
          'body': binding.body,
          'responsePath': binding.responsePath,
          'targetVariable': binding.targetVariable,
          'type': switch (variableTypes[binding.targetVariable]) {
            VisualVariableType.integer => 'integer',
            VisualVariableType.boolean => 'boolean',
            _ => 'string',
          },
        },
    };
    return '''
const VISUAL_API_BINDINGS = ${jsonEncode(config)};
function visualApiPath(source, path) {
  const parts = path.trim().replace(/^\\\$\\.?/, '').replace(/\\[(\\d+)\\]/g, '.\$1').split('.').filter(Boolean);
  return parts.reduce((value, key) => value == null ? undefined : value[key], source);
}
export async function runVisualApi(actionName, state = {}) {
  const binding = VISUAL_API_BINDINGS[actionName];
  if (!binding) throw new Error('Unknown visual API action: ' + actionName);
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 20000);
  try {
    const response = await fetch(binding.url, {
      method: binding.method,
      headers: { Accept: 'application/json', ...binding.headers,
        ...(binding.body ? { 'Content-Type': 'application/json; charset=utf-8' } : {}) },
      ...(binding.body ? { body: binding.body } : {}),
      signal: controller.signal
    });
    const raw = await response.text();
    if (raw.length > 1048576) throw new Error('API response exceeds 1 MB');
    if (!response.ok) throw new Error('HTTP ' + response.status + ': ' + raw.slice(0, 240));
    const value = visualApiPath(JSON.parse(raw), binding.responsePath);
    if (value === undefined || value === null) throw new Error('Missing JSON path: ' + binding.responsePath);
    let converted = value;
    if (binding.type === 'string') converted = typeof value === 'string' ? value : JSON.stringify(value);
    if (binding.type === 'integer') {
      converted = Number(value);
      if (!Number.isSafeInteger(converted)) throw new Error('Expected integer API value');
    }
    if (binding.type === 'boolean') {
      if (typeof value === 'boolean') converted = value;
      else if (String(value).toLowerCase() === 'true') converted = true;
      else if (String(value).toLowerCase() === 'false') converted = false;
      else throw new Error('Expected boolean API value');
    }
    state[binding.targetVariable] = converted;
    return converted;
  } finally { clearTimeout(timeout); }
}
''';
  }

  /// Emits a URLSession client for macOS/iOS SwiftUI projects.
  static String generateSwiftSource(
    List<VisualApiBinding> bindings,
    Map<String, VisualVariableType> variableTypes,
  ) {
    final out = StringBuffer()
      ..writeln('import Foundation')
      ..writeln('import CoreFoundation')
      ..writeln()
      ..writeln('enum VisualApiClient {')
      ..writeln('  struct Config { let method: String; let url: String; let headers: [String: String]; let body: String; let path: String; let target: String; let type: String }')
      ..writeln('  static let bindings: [String: Config] = [');
    for (final binding in bindings) {
      final type = switch (variableTypes[binding.targetVariable]) {
        VisualVariableType.integer => 'integer',
        VisualVariableType.boolean => 'boolean',
        _ => 'string',
      };
      final swiftHeaders=binding.headers.entries.map((entry)=>'${jsonEncode(entry.key)}: ${jsonEncode(entry.value)}').join(', ');
      out.writeln('    ${jsonEncode(binding.name)}: Config(method: ${jsonEncode(binding.method)}, url: ${jsonEncode(binding.url)}, headers: [$swiftHeaders], body: ${jsonEncode(binding.body)}, path: ${jsonEncode(binding.responsePath)}, target: ${jsonEncode(binding.targetVariable)}, type: ${jsonEncode(type)}),');
    }
    out.writeln('  ]');
    out.writeln('  static func run(_ name: String, state: inout [String: Any]) async throws {');
    out.writeln('    guard let config = bindings[name], let url = URL(string: config.url) else { throw URLError(.badURL) }');
    out.writeln('    var request = URLRequest(url: url); request.httpMethod = config.method; request.timeoutInterval = 20');
    out.writeln('    request.setValue("application/json", forHTTPHeaderField: "Accept")');
    out.writeln('    for (key, value) in config.headers { request.setValue(value, forHTTPHeaderField: key) }');
    out.writeln('    if !config.body.isEmpty { request.httpBody = Data(config.body.utf8); request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type") }');
    out.writeln('    let (data, response) = try await URLSession.shared.data(for: request)');
    out.writeln('    guard data.count <= 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }');
    out.writeln('    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }');
    out.writeln('    let root = try JSONSerialization.jsonObject(with: data)');
    out.writeln('    guard let value = readPath(root, config.path) else { throw URLError(.cannotParseResponse) }');
    out.writeln('    switch config.type {');
    out.writeln('    case "integer": guard let number = value as? NSNumber else { throw URLError(.cannotParseResponse) }; state[config.target] = number.intValue');
    out.writeln('    case "boolean": guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw URLError(.cannotParseResponse) }; state[config.target] = number.boolValue');
    out.writeln('    default: if let string = value as? String { state[config.target] = string } else { let encoded = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]); state[config.target] = String(data: encoded, encoding: .utf8) ?? "" }');
    out.writeln('    }');
    out.writeln('  }');
    out.writeln('  private static func readPath(_ root: Any, _ path: String) -> Any? {');
    out.writeln('    let normalized = path.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\$.", with: "").replacingOccurrences(of: "\$", with: "")');
    out.writeln('    let parts = normalized.replacingOccurrences(of: "[", with: ".").replacingOccurrences(of: "]", with: "").split(separator: ".").map(String.init)');
    out.writeln('    return parts.reduce(Optional<Any>.some(root)) { current, key in guard let current else { return nil }; if let object = current as? [String: Any] { return object[key] }; if let array = current as? [Any], let index = Int(key), array.indices.contains(index) { return array[index] }; return nil }');
    out.writeln('  }');
    out.writeln('}');
    return out.toString();
  }

  /// Emits an Android HttpURLConnection client executed on Dispatchers.IO.
  static String generateKotlinSource(
    List<VisualApiBinding> bindings,
    Map<String, VisualVariableType> variableTypes,
  ) {
    final out = StringBuffer()
      ..writeln('package com.example.visualapp')
      ..writeln()
      ..writeln('import kotlinx.coroutines.Dispatchers')
      ..writeln('import kotlinx.coroutines.withContext')
      ..writeln('import org.json.JSONArray')
      ..writeln('import org.json.JSONObject')
      ..writeln('import java.net.HttpURLConnection')
      ..writeln('import java.net.URL')
      ..writeln('import java.io.ByteArrayOutputStream')
      ..writeln()
      ..writeln('object VisualApiClient {')
      ..writeln('  data class Config(val method: String, val url: String, val headers: Map<String,String>, val body: String, val path: String, val target: String, val type: String)')
      ..writeln('  private val bindings = mapOf(');
    for (final binding in bindings) {
      final type = switch (variableTypes[binding.targetVariable]) {
        VisualVariableType.integer => 'integer',
        VisualVariableType.boolean => 'boolean',
        _ => 'string',
      };
      final headers = binding.headers.entries.map((entry) => '${jsonEncode(entry.key)} to ${jsonEncode(entry.value)}').join(', ');
      out.writeln('    ${jsonEncode(binding.name)} to Config(${jsonEncode(binding.method)}, ${jsonEncode(binding.url)}, mapOf($headers), ${jsonEncode(binding.body)}, ${jsonEncode(binding.responsePath)}, ${jsonEncode(binding.targetVariable)}, ${jsonEncode(type)}),');
    }
    out.writeln('  )');
    out.writeln('  suspend fun run(name: String, state: MutableMap<String, Any?>) = withContext(Dispatchers.IO) {');
    out.writeln('    val config = bindings[name] ?: error("Unknown visual API action: \$name")');
    out.writeln('    val connection = (URL(config.url).openConnection() as HttpURLConnection).apply { requestMethod = config.method; connectTimeout = 20000; readTimeout = 20000; setRequestProperty("Accept", "application/json"); config.headers.forEach { (key, value) -> setRequestProperty(key, value) } }');
    out.writeln('    try {');
    out.writeln('      if (config.body.isNotEmpty()) { connection.doOutput = true; connection.setRequestProperty("Content-Type", "application/json; charset=utf-8"); connection.outputStream.use { it.write(config.body.toByteArray(Charsets.UTF_8)) } }');
    out.writeln('      val status = connection.responseCode');
    out.writeln('      val stream = if (status in 200..299) connection.inputStream else connection.errorStream');
    out.writeln('      val bytes = stream.use { input -> val output = ByteArrayOutputStream(); val buffer = ByteArray(8192); var total = 0; while (true) { val count = input.read(buffer); if (count < 0) break; total += count; require(total <= 1_048_576) { "API response exceeds 1 MB" }; output.write(buffer, 0, count) }; output.toByteArray() }');
    out.writeln('      require(bytes.size <= 1_048_576) { "API response exceeds 1 MB" }');
    out.writeln('      val responseText = bytes.toString(Charsets.UTF_8)');
    out.writeln('      check(status in 200..299) { "HTTP \$status: \${responseText.take(240)}" }');
    out.writeln('      var value: Any? = if (responseText.trimStart().startsWith("[")) JSONArray(responseText) else JSONObject(responseText)');
    out.writeln('      val path = config.path.trim().removePrefix("\$.").removePrefix("\\\$").replace("[", ".").replace("]", "").split(".").filter { it.isNotEmpty() }');
    out.writeln('      for (part in path) { value = when (val current = value) { is JSONObject -> current.opt(part).takeUnless { it == JSONObject.NULL }; is JSONArray -> current.opt(part.toIntOrNull() ?: -1).takeUnless { it == JSONObject.NULL }; else -> null } }');
    out.writeln('      require(value != null) { "Missing JSON path: \${config.path}" }');
    out.writeln('      state[config.target] = when (config.type) { "integer" -> (value as? Number)?.toInt() ?: value.toString().toInt(); "boolean" -> value as? Boolean ?: value.toString().toBooleanStrict(); else -> if (value is String) value else value.toString() }');
    out.writeln('    } finally { connection.disconnect() }');
    out.writeln('  }');
    out.writeln('}');
    return out.toString();
  }

}
