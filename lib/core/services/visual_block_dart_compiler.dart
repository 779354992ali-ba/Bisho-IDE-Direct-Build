import 'dart:convert';

class VisualBlockCompileResult {
  const VisualBlockCompileResult({required this.code, required this.imports, required this.isAsync, required this.diagnostics});
  final String code;
  final Set<String> imports;
  final bool isAsync;
  final List<String> diagnostics;
  bool get isValid => diagnostics.isEmpty;
}

/// Converts the persisted JSON block format to Dart statements.
/// Unsupported blocks are surfaced as diagnostics, never silently dropped.
class VisualBlockDartCompiler {
  const VisualBlockDartCompiler();

  VisualBlockCompileResult compile(List<Map<String, dynamic>> blocks, {required Set<int> validScreenIds}) {
    final imports = <String>{};
    final diagnostics = <String>[];
    var isAsync = false;

    String quote(Object? value) => jsonEncode(value?.toString() ?? '');
    String identifier(Object? value, String fallback) {
      final raw = value?.toString() ?? '';
      final normalized = raw.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '_');
      if (normalized.isEmpty) return fallback;
      return RegExp(r'^[A-Za-z_$]').hasMatch(normalized) ? normalized : '_$normalized';
    }

    String expression(Map<String, dynamic> block) {
      final inputs = Map<String, dynamic>.from((block['inputs'] as Map?) ?? const {});
      switch (block['type']) {
        case 'literal':
          final value = inputs['value'] ?? block['value'];
          if (value is num || value is bool) return value.toString();
          return quote(value);
        case 'getVariable':
          return identifier(inputs['name'] ?? block['value'], 'value');
        case 'compare':
          final left = inputs['left']?.toString() ?? 'false';
          final right = inputs['right']?.toString() ?? 'false';
          final op = inputs['operator']?.toString() ?? '==';
          if (!const {'==', '!=', '>', '<', '>=', '<='}.contains(op)) {
            diagnostics.add('عامل مقارنة غير مدعوم: $op');
            return 'false';
          }
          return '($left $op $right)';
        case 'logical':
          final left = inputs['left']?.toString() ?? 'false';
          final right = inputs['right']?.toString() ?? 'false';
          final op = inputs['operator']?.toString() ?? '&&';
          if (op != '&&' && op != '||') {
            diagnostics.add('عامل منطقي غير مدعوم: $op');
            return 'false';
          }
          return '($left $op $right)';
        case 'condition':
          return inputs['expression']?.toString() ?? 'false';
        default:
          diagnostics.add('الكتلة ${block['type']} لا تصلح كتعبير شرطي.');
          return 'false';
      }
    }

    String compileList(List<Map<String, dynamic>> items, [int depth = 0]) {
      final out = <String>[];
      final indent = '  ' * depth;
      for (final block in items) {
        final type = block['type']?.toString() ?? '';
        final inputs = Map<String, dynamic>.from((block['inputs'] as Map?) ?? const {});
        switch (type) {
          case 'showMessage':
            out.add("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(${quote(inputs['message'])})));");
            break;
          case 'showDialog':
            isAsync = true;
            out.add("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text(${quote(inputs['title'])}), content: Text(${quote(inputs['message'])}), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('حسناً'))]));");
            break;
          case 'navigate':
            final id = (inputs['screenId'] as num?)?.toInt();
            if (id == null || !validScreenIds.contains(id)) {
              diagnostics.add('كتلة الانتقال تشير إلى شاشة غير موجودة.');
            } else {
              out.add("${indent}Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen$id()));");
            }
            break;
          case 'setVariable':
            final name = identifier(inputs['name'] ?? block['value'], 'value');
            final value = inputs['expression']?.toString() ?? quote(inputs['value']);
            out.add('${indent}var $name = $value;');
            break;
          case 'ifElse':
            final conditionBlock = inputs['condition'];
            final condition = conditionBlock is Map
                ? expression(Map<String, dynamic>.from(conditionBlock))
                : (inputs['expression']?.toString() ?? 'false');
            final yesBlocks = (block['children'] as List? ?? const []).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
            final noBlocks = (inputs['elseBlocks'] as List? ?? const []).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
            out.add('${indent}if ($condition) {');
            final yes = compileList(yesBlocks, depth + 1);
            if (yes.isNotEmpty) out.add(yes);
            if (noBlocks.isNotEmpty) {
              out.add('${indent}} else {');
              final no = compileList(noBlocks, depth + 1);
              if (no.isNotEmpty) out.add(no);
            }
            out.add('${indent}}');
            break;
          case 'loop':
            final count = (inputs['count'] as num?)?.toInt();
            if (count == null || count < 0 || count > 10000) {
              diagnostics.add('عدد التكرارات يجب أن يكون بين 0 و10000.');
              break;
            }
            final index = identifier(inputs['index'] ?? 'index', 'index');
            final children = (block['children'] as List? ?? const []).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
            out.add('${indent}for (var $index = 0; $index < $count; $index++) {');
            final body = compileList(children, depth + 1);
            if (body.isNotEmpty) out.add(body);
            out.add('${indent}}');
            break;
          case 'callFunction':
            final name = identifier(inputs['name'] ?? block['value'], 'runAction');
            out.add('${indent}$name(${inputs['arguments']?.toString() ?? ''});');
            break;
          case 'httpRequest':
            final method = (inputs['method']?.toString() ?? 'GET').toLowerCase();
            final url = inputs['url']?.toString() ?? '';
            if (!const {'get', 'post', 'put', 'delete'}.contains(method)) {
              diagnostics.add('طريقة HTTP غير مدعومة: $method');
              break;
            }
            if (url.isEmpty) {
              diagnostics.add('كتلة HTTP تحتاج إلى رابط URL.');
              break;
            }
            imports.add("package:http/http.dart' as http");
            isAsync = true;
            final suffix = identifier(block['id'], 'request').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final variable = identifier(inputs['responseVariable'] ?? 'response_$suffix', 'response_$suffix');
            final uri = 'Uri.parse(${quote(url)})';
            if (method == 'get' || method == 'delete') {
              out.add('${indent}final $variable = await http.$method($uri);');
            } else {
              out.add('${indent}final $variable = await http.$method($uri, body: ${quote(inputs['body'])});');
            }
            break;
          case 'saveLocal':
          case 'readLocal':
            final keyValue = inputs['key']?.toString() ?? '';
            if (keyValue.isEmpty) {
              diagnostics.add('كتلة التخزين المحلي تحتاج إلى مفتاح.');
              break;
            }
            imports.add("package:shared_preferences/shared_preferences.dart");
            isAsync = true;
            final suffix = identifier(block['id'], 'storage').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final prefsName = 'prefs_$suffix';
            out.add('${indent}final $prefsName = await SharedPreferences.getInstance();');
            if (type == 'saveLocal') {
              out.add('${indent}await $prefsName.setString(${quote(keyValue)}, ${quote(inputs['value'])});');
            } else {
              final variable = identifier(inputs['variable'] ?? 'savedValue_$suffix', 'savedValue_$suffix');
              out.add('${indent}final $variable = $prefsName.getString(${quote(keyValue)});');
            }
            break;
          case 'setText': {
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final text = inputs['text']?.toString();
            if (targetId == null || text == null) {
              diagnostics.add('كتلة تغيير النص تحتاج إلى عنصر مستهدف ونص جديد.');
              break;
            }
            out.add('${indent}setState(() { _visualText[$targetId] = ${quote(text)}; });');
            break;
          }
          case 'setColor': {
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final rawColor = inputs['color']?.toString().replaceFirst('#', '') ?? '';
            final property = inputs['property']?.toString() ?? 'background';
            if (targetId == null || !RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})
          default:
            diagnostics.add('نوع كتلة غير معروف: ${type.isEmpty ? '(فارغ)' : type}.');
        }
      }
      return out.join('\n');
    }

    return VisualBlockCompileResult(
      code: compileList(blocks),
      imports: Set.unmodifiable(imports),
      isAsync: isAsync,
      diagnostics: List.unmodifiable(diagnostics),
    );
  }
}
).hasMatch(rawColor)) {
              diagnostics.add('كتلة تغيير اللون تحتاج إلى عنصر مستهدف ولون HEX صالح.');
              break;
            }
            if (property != 'background' && property != 'text') {
              diagnostics.add('خاصية اللون غير مدعومة: $property');
              break;
            }
            final normalized = rawColor.length == 6 ? '0xFF$rawColor' : '0x$rawColor';
            final mapName = property == 'text' ? '_visualTextColors' : '_visualBackgroundColors';
            out.add('${indent}setState(() { $mapName[$targetId] = const Color($normalized); });');
            break;
          }
          case 'returnValue':
            diagnostics.add('كتلة returnValue غير مدعومة داخل حدث واجهة.');
            break;
          default:
            diagnostics.add('نوع كتلة غير معروف: ${type.isEmpty ? '(فارغ)' : type}.');
        }
      }
      return out.join('\n');
    }

    return VisualBlockCompileResult(
      code: compileList(blocks),
      imports: Set.unmodifiable(imports),
      isAsync: isAsync,
      diagnostics: List.unmodifiable(diagnostics),
    );
  }
}
