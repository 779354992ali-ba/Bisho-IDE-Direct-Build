import 'dart:convert';

class VisualBlockCompileResult {
  const VisualBlockCompileResult({
    required this.code,
    required this.imports,
    required this.isAsync,
    required this.diagnostics,
  });

  final String code;
  final Set<String> imports;
  final bool isAsync;
  final List<String> diagnostics;

  bool get isValid => diagnostics.isEmpty;
}

/// Compiles persisted visual blocks into Dart statements.
/// Unsupported or invalid blocks are reported instead of silently disappearing.
class VisualBlockDartCompiler {
  const VisualBlockDartCompiler();

  VisualBlockCompileResult compile(
    List<Map<String, dynamic>> blocks, {
    required Set<int> validScreenIds,
    Set<int>? validNodeIds,
  }) {
    final imports = <String>{};
    final diagnostics = <String>[];
    var isAsync = false;

    String quote(Object? value) => jsonEncode(value?.toString() ?? '');

    String identifier(Object? value, String fallback) {
      final raw = value?.toString() ?? '';
      final normalized = raw.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '_');
      if (normalized.isEmpty) return fallback;
      return RegExp(r'^[A-Za-z_$]').hasMatch(normalized)
          ? normalized
          : '_$normalized';
    }

    String expression(Map<String, dynamic> block) {
      final inputs = Map<String, dynamic>.from(
        (block['inputs'] as Map?) ?? const {},
      );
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
          final operator = inputs['operator']?.toString() ?? '==';
          if (!const {'==', '!=', '>', '<', '>=', '<='}.contains(operator)) {
            diagnostics.add('عامل مقارنة غير مدعوم: $operator');
            return 'false';
          }
          return '($left $operator $right)';
        case 'logical':
          final left = inputs['left']?.toString() ?? 'false';
          final right = inputs['right']?.toString() ?? 'false';
          final operator = inputs['operator']?.toString() ?? '&&';
          if (operator != '&&' && operator != '||') {
            diagnostics.add('عامل منطقي غير مدعوم: $operator');
            return 'false';
          }
          return '($left $operator $right)';
        case 'condition':
          return inputs['expression']?.toString() ?? 'false';
        default:
          diagnostics.add('الكتلة ${block['type']} لا تصلح كتعبير شرطي.');
          return 'false';
      }
    }

    String compileList(List<Map<String, dynamic>> items, [int depth = 0]) {
      final output = <String>[];
      final indent = '  ' * depth;

      for (final block in items) {
        final type = block['type']?.toString() ?? '';
        final inputs = Map<String, dynamic>.from(
          (block['inputs'] as Map?) ?? const {},
        );

        switch (type) {
          case 'showMessage':
            output.add(
              "${indent}ScaffoldMessenger.of(context).showSnackBar("
              "SnackBar(content: Text(${quote(inputs['message'])})));",
            );
            break;
          case 'showDialog':
            isAsync = true;
            output.add(
              "${indent}await showDialog<void>(context: context, "
              "builder: (dialogContext) => AlertDialog("
              "title: Text(${quote(inputs['title'])}), "
              "content: Text(${quote(inputs['message'])}), "
              "actions: [TextButton("
              "onPressed: () => Navigator.of(dialogContext).pop(), "
              "child: const Text('حسناً'))]));",
            );
            break;
          case 'navigate':
            final screenId = (inputs['screenId'] as num?)?.toInt();
            if (screenId == null || !validScreenIds.contains(screenId)) {
              diagnostics.add('كتلة الانتقال تشير إلى شاشة غير موجودة.');
            } else {
              output.add(
                '${indent}Navigator.of(context).push('
                'MaterialPageRoute(builder: (_) => VisualScreen$screenId()));',
              );
            }
            break;
          case 'setVariable':
            final name = identifier(
              inputs['name'] ?? block['value'],
              'value',
            );
            final value = inputs['expression']?.toString() ??
                quote(inputs['value']);
            output.add('${indent}var $name = $value;');
            break;
          case 'ifElse':
            final conditionBlock = inputs['condition'];
            final condition = conditionBlock is Map
                ? expression(Map<String, dynamic>.from(conditionBlock))
                : (inputs['expression']?.toString() ?? 'false');
            final yesBlocks = (block['children'] as List? ?? const [])
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList();
            final noBlocks = (inputs['elseBlocks'] as List? ?? const [])
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList();

            output.add('${indent}if ($condition) {');
            final yesCode = compileList(yesBlocks, depth + 1);
            if (yesCode.isNotEmpty) output.add(yesCode);
            if (noBlocks.isNotEmpty) {
              output.add('${indent}} else {');
              final noCode = compileList(noBlocks, depth + 1);
              if (noCode.isNotEmpty) output.add(noCode);
            }
            output.add('${indent}}');
            break;
          case 'loop':
            final count = (inputs['count'] as num?)?.toInt();
            if (count == null || count < 0 || count > 10000) {
              diagnostics.add('عدد التكرارات يجب أن يكون بين 0 و10000.');
              break;
            }
            final index = identifier(inputs['index'] ?? 'index', 'index');
            final children = (block['children'] as List? ?? const [])
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList();
            output.add(
              '${indent}for (var $index = 0; $index < $count; $index++) {',
            );
            final body = compileList(children, depth + 1);
            if (body.isNotEmpty) output.add(body);
            output.add('${indent}}');
            break;
          case 'callFunction':
            final name = identifier(
              inputs['name'] ?? block['value'],
              'runAction',
            );
            output.add(
              '${indent}$name(${inputs['arguments']?.toString() ?? ''});',
            );
            break;
          case 'httpRequest':
            final method = (inputs['method']?.toString() ?? 'GET')
                .toLowerCase();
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
            final suffix = identifier(
              block['id'],
              'request',
            ).replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final variable = identifier(
              inputs['responseVariable'] ?? 'response_$suffix',
              'response_$suffix',
            );
            final uri = 'Uri.parse(${quote(url)})';
            if (method == 'get' || method == 'delete') {
              output.add(
                '${indent}final $variable = await http.$method($uri);',
              );
            } else {
              output.add(
                '${indent}final $variable = await http.$method('
                '$uri, body: ${quote(inputs['body'])});',
              );
            }
            break;
          case 'saveLocal':
          case 'readLocal':
            final key = inputs['key']?.toString() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة التخزين المحلي تحتاج إلى مفتاح.');
              break;
            }
            imports.add('package:shared_preferences/shared_preferences.dart');
            isAsync = true;
            final suffix = identifier(
              block['id'],
              'storage',
            ).replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final prefs = 'prefs_$suffix';
            output.add(
              '${indent}final $prefs = await SharedPreferences.getInstance();',
            );
            if (type == 'saveLocal') {
              output.add(
                '${indent}await $prefs.setString('
                '${quote(key)}, ${quote(inputs['value'])});',
              );
            } else {
              final variable = identifier(
                inputs['variable'] ?? 'savedValue_$suffix',
                'savedValue_$suffix',
              );
              output.add(
                '${indent}final $variable = $prefs.getString(${quote(key)});',
              );
            }
            break;
          case 'setText':
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final text = inputs['text']?.toString();
            if (targetId == null || text == null ||
                (validNodeIds != null && !validNodeIds.contains(targetId))) {
              diagnostics.add(
                'كتلة تغيير النص تحتاج إلى عنصر مستهدف موجود ونص جديد.',
              );
              break;
            }
            output.add(
              '${indent}setState(() { '
              '_visualText[$targetId] = ${quote(text)}; });',
            );
            break;
          case 'setColor':
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final rawColor = inputs['color']?.toString()
                    .replaceFirst('#', '') ??
                '';
            final property = inputs['property']?.toString() ?? 'background';
            if (targetId == null ||
                (validNodeIds != null && !validNodeIds.contains(targetId)) ||
                !RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})
              diagnostics.add(
                'كتلة تغيير اللون تحتاج إلى عنصر مستهدف ولون HEX صالح.',
              );
              break;
            }
            if (property != 'background' && property != 'text') {
              diagnostics.add('خاصية اللون غير مدعومة: $property');
              break;
            }
            final normalized =
                rawColor.length == 6 ? '0xFF$rawColor' : '0x$rawColor';
            final mapName = property == 'text'
                ? '_visualTextColors'
                : '_visualBackgroundColors';
            output.add(
              '${indent}setState(() { '
              '$mapName[$targetId] = const Color($normalized); });',
            );
            break;
          case 'openUrl':
            final url = inputs['url']?.toString() ?? '';
            if (url.isEmpty) {
              diagnostics.add('كتلة فتح الرابط تحتاج إلى URL.');
              break;
            }
            imports.add('package:url_launcher/url_launcher.dart');
            isAsync = true;
            output.add(
              '${indent}await launchUrl(Uri.parse(${quote(url)}), '
              'mode: LaunchMode.externalApplication);',
            );
            break;
          case 'pickFile':
            imports.add('package:file_picker/file_picker.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'file').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final resultName = 'fileResult_$suffix';
            final variable = identifier(inputs['variable'] ?? 'pickedFile', 'pickedFile');
            output.add('${indent}final $resultName = await FilePicker.platform.pickFiles();');
            output.add('${indent}final $variable = $resultName == null || $resultName.files.isEmpty ? null : $resultName.files.first.path;');
            break;
          case 'pickImage':
            imports.add('package:image_picker/image_picker.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'image').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final picker = 'imagePicker_$suffix';
            final image = 'pickedImage_$suffix';
            final variable = identifier(inputs['variable'] ?? 'pickedImagePath', 'pickedImagePath');
            final source = inputs['source']?.toString() == 'gallery' ? 'gallery' : 'camera';
            output.add('${indent}final $picker = ImagePicker();');
            output.add('${indent}final $image = await $picker.pickImage(source: ImageSource.$source);');
            output.add('${indent}final $variable = $image?.path;');
            break;
          case 'playAudio':
            final url = inputs['url']?.toString() ?? '';
            if (url.isEmpty) {
              diagnostics.add('كتلة تشغيل الصوت تحتاج إلى رابط صوت.');
              break;
            }
            imports.add('package:audioplayers/audioplayers.dart');
            isAsync = true;
            final playerKey = identifier(block['id'], 'player');
            output.add('${indent}_visualAudioPlayers.putIfAbsent(${quote(playerKey)}, () => AudioPlayer());');
            output.add('${indent}await _visualAudioPlayers[${quote(playerKey)}]!.play(UrlSource(${quote(url)}));');
            break;
          case 'hiveSave':
          case 'hiveRead':
            final boxName = inputs['box']?.toString() ?? 'app';
            final key = inputs['key']?.toString() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة Hive تحتاج إلى مفتاح.');
              break;
            }
            imports.add('package:hive_flutter/hive_flutter.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'hive').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final box = 'hiveBox_$suffix';
            output.add('${indent}final $box = await Hive.openBox(${quote(boxName)});');
            if (type == 'hiveSave') {
              output.add('${indent}await $box.put(${quote(key)}, ${quote(inputs['value'])});');
            } else {
              final variable = identifier(inputs['variable'] ?? 'hiveValue_$suffix', 'hiveValue_$suffix');
              output.add('${indent}final $variable = $box.get(${quote(key)});');
            }
            break;
          case 'firebaseSignIn':
            final emailNodeId = (inputs['emailNodeId'] as num?)?.toInt();
            final passwordNodeId = (inputs['passwordNodeId'] as num?)?.toInt();
            if (emailNodeId == null || passwordNodeId == null || emailNodeId == passwordNodeId ||
                (validNodeIds != null &&
                    (!validNodeIds.contains(emailNodeId) || !validNodeIds.contains(passwordNodeId)))) {
              diagnostics.add('كتلة Firebase تحتاج إلى حقلي بريد وكلمة مرور منفصلين.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:firebase_auth/firebase_auth.dart');
            isAsync = true;
            output.add(
              '${indent}await FirebaseAuth.instance.signInWithEmailAndPassword('
              'email: _visualInputValues[$emailNodeId] ?? "", '
              'password: _visualInputValues[$passwordNodeId] ?? "");',
            );
            break;
          case 'firestoreWrite':
            final collection = inputs['collection']?.toString() ?? '';
            final document = inputs['document']?.toString() ?? '';
            final json = inputs['json']?.toString() ?? '{}';
            if (collection.isEmpty || document.isEmpty) {
              diagnostics.add('كتلة Firestore تحتاج إلى اسم مجموعة ومعرّف مستند.');
              break;
            }
            try {
              if (jsonDecode(json) is! Map) {
                diagnostics.add('بيانات Firestore يجب أن تكون كائن JSON.');
                break;
              }
            } catch (_) {
              diagnostics.add('صيغة JSON في كتلة Firestore غير صالحة.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:cloud_firestore/cloud_firestore.dart');
            isAsync = true;
            output.add(
              '${indent}await FirebaseFirestore.instance.collection(${quote(collection)}).doc(${quote(document)}).set('
              'Map<String, dynamic>.from(jsonDecode(${quote(json)}) as Map));',
            );
            break;
          case 'firestoreRead':
            final collection = inputs['collection']?.toString() ?? '';
            final document = inputs['document']?.toString() ?? '';
            if (collection.isEmpty || document.isEmpty) {
              diagnostics.add('كتلة Firestore تحتاج إلى اسم مجموعة ومعرّف مستند.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:cloud_firestore/cloud_firestore.dart');
            isAsync = true;
            final variable = identifier(inputs['variable'] ?? 'documentData', 'documentData');
            output.add(
              '${indent}final $variable = (await FirebaseFirestore.instance.collection(${quote(collection)}).doc(${quote(document)}).get()).data();',
            );
            break;
          case 'returnValue':
            diagnostics.add(
              'كتلة returnValue غير مدعومة داخل حدث واجهة.',
            );
            break;
          default:
            diagnostics.add(
              'نوع كتلة غير معروف: ${type.isEmpty ? '(فارغ)' : type}.',
            );
        }
      }
      return output.join('\n');
    }

    return VisualBlockCompileResult(
      code: compileList(blocks),
      imports: Set.unmodifiable(imports),
      isAsync: isAsync,
      diagnostics: List.unmodifiable(diagnostics),
    );
  }
}
)
                    .hasMatch(rawColor)) {
              diagnostics.add(
                'كتلة تغيير اللون تحتاج إلى عنصر مستهدف ولون HEX صالح.',
              );
              break;
            }
            if (property != 'background' && property != 'text') {
              diagnostics.add('خاصية اللون غير مدعومة: $property');
              break;
            }
            final normalized =
                rawColor.length == 6 ? '0xFF$rawColor' : '0x$rawColor';
            final mapName = property == 'text'
                ? '_visualTextColors'
                : '_visualBackgroundColors';
            output.add(
              '${indent}setState(() { '
              '$mapName[$targetId] = const Color($normalized); });',
            );
            break;
          case 'openUrl':
            final url = inputs['url']?.toString() ?? '';
            if (url.isEmpty) {
              diagnostics.add('كتلة فتح الرابط تحتاج إلى URL.');
              break;
            }
            imports.add('package:url_launcher/url_launcher.dart');
            isAsync = true;
            output.add(
              '${indent}await launchUrl(Uri.parse(${quote(url)}), '
              'mode: LaunchMode.externalApplication);',
            );
            break;
          case 'pickFile':
            imports.add('package:file_picker/file_picker.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'file').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final resultName = 'fileResult_$suffix';
            final variable = identifier(inputs['variable'] ?? 'pickedFile', 'pickedFile');
            output.add('${indent}final $resultName = await FilePicker.platform.pickFiles();');
            output.add('${indent}final $variable = $resultName == null || $resultName.files.isEmpty ? null : $resultName.files.first.path;');
            break;
          case 'pickImage':
            imports.add('package:image_picker/image_picker.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'image').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final picker = 'imagePicker_$suffix';
            final image = 'pickedImage_$suffix';
            final variable = identifier(inputs['variable'] ?? 'pickedImagePath', 'pickedImagePath');
            final source = inputs['source']?.toString() == 'gallery' ? 'gallery' : 'camera';
            output.add('${indent}final $picker = ImagePicker();');
            output.add('${indent}final $image = await $picker.pickImage(source: ImageSource.$source);');
            output.add('${indent}final $variable = $image?.path;');
            break;
          case 'playAudio':
            final url = inputs['url']?.toString() ?? '';
            if (url.isEmpty) {
              diagnostics.add('كتلة تشغيل الصوت تحتاج إلى رابط صوت.');
              break;
            }
            imports.add('package:audioplayers/audioplayers.dart');
            isAsync = true;
            final playerKey = identifier(block['id'], 'player');
            output.add('${indent}_visualAudioPlayers.putIfAbsent(${quote(playerKey)}, () => AudioPlayer());');
            output.add('${indent}await _visualAudioPlayers[${quote(playerKey)}]!.play(UrlSource(${quote(url)}));');
            break;
          case 'hiveSave':
          case 'hiveRead':
            final boxName = inputs['box']?.toString() ?? 'app';
            final key = inputs['key']?.toString() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة Hive تحتاج إلى مفتاح.');
              break;
            }
            imports.add('package:hive_flutter/hive_flutter.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'hive').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final box = 'hiveBox_$suffix';
            output.add('${indent}final $box = await Hive.openBox(${quote(boxName)});');
            if (type == 'hiveSave') {
              output.add('${indent}await $box.put(${quote(key)}, ${quote(inputs['value'])});');
            } else {
              final variable = identifier(inputs['variable'] ?? 'hiveValue_$suffix', 'hiveValue_$suffix');
              output.add('${indent}final $variable = $box.get(${quote(key)});');
            }
            break;
          case 'firebaseSignIn':
            final emailNodeId = (inputs['emailNodeId'] as num?)?.toInt();
            final passwordNodeId = (inputs['passwordNodeId'] as num?)?.toInt();
            if (emailNodeId == null || passwordNodeId == null || emailNodeId == passwordNodeId) {
              diagnostics.add('كتلة Firebase تحتاج إلى حقلي بريد وكلمة مرور منفصلين.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:firebase_auth/firebase_auth.dart');
            isAsync = true;
            output.add(
              '${indent}await FirebaseAuth.instance.signInWithEmailAndPassword('
              'email: _visualInputValues[$emailNodeId] ?? "", '
              'password: _visualInputValues[$passwordNodeId] ?? "");',
            );
            break;
          case 'firestoreWrite':
            final collection = inputs['collection']?.toString() ?? '';
            final document = inputs['document']?.toString() ?? '';
            final json = inputs['json']?.toString() ?? '{}';
            if (collection.isEmpty || document.isEmpty) {
              diagnostics.add('كتلة Firestore تحتاج إلى اسم مجموعة ومعرّف مستند.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:cloud_firestore/cloud_firestore.dart');
            isAsync = true;
            output.add(
              '${indent}await FirebaseFirestore.instance.collection(${quote(collection)}).doc(${quote(document)}).set('
              'Map<String, dynamic>.from(jsonDecode(${quote(json)}) as Map));',
            );
            break;
          case 'firestoreRead':
            final collection = inputs['collection']?.toString() ?? '';
            final document = inputs['document']?.toString() ?? '';
            if (collection.isEmpty || document.isEmpty) {
              diagnostics.add('كتلة Firestore تحتاج إلى اسم مجموعة ومعرّف مستند.');
              break;
            }
            imports.add('package:firebase_core/firebase_core.dart');
            imports.add('package:cloud_firestore/cloud_firestore.dart');
            isAsync = true;
            final variable = identifier(inputs['variable'] ?? 'documentData', 'documentData');
            output.add(
              '${indent}final $variable = (await FirebaseFirestore.instance.collection(${quote(collection)}).doc(${quote(document)}).get()).data();',
            );
            break;
          case 'returnValue':
            diagnostics.add(
              'كتلة returnValue غير مدعومة داخل حدث واجهة.',
            );
            break;
          default:
            diagnostics.add(
              'نوع كتلة غير معروف: ${type.isEmpty ? '(فارغ)' : type}.',
            );
        }
      }
      return output.join('\n');
    }

    return VisualBlockCompileResult(
      code: compileList(blocks),
      imports: Set.unmodifiable(imports),
      isAsync: isAsync,
      diagnostics: List.unmodifiable(diagnostics),
    );
  }
}
