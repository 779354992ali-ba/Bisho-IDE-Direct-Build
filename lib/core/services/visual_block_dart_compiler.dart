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

/// Converts saved visual blocks into Dart statements and reports invalid references.
class VisualBlockDartCompiler {
  const VisualBlockDartCompiler();

  VisualBlockCompileResult compile(
    List<Map<String, dynamic>> blocks, {
    required Set<int> validScreenIds,
    Set<int>? validNodeIds,
    Set<String>? validVariableNames,
  }) {
    final imports = <String>{};
    final diagnostics = <String>[];
    var isAsync = false;

    String quote(Object? value) => jsonEncode(value?.toString() ?? '');

    const reservedWords = <String>{
      'assert', 'break', 'case', 'catch', 'class', 'const', 'continue',
      'covariant', 'default', 'do', 'dynamic', 'else', 'enum', 'extends',
      'extension', 'external', 'factory', 'false', 'final', 'finally',
      'for', 'get', 'if', 'implements', 'import', 'in',
      'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'of',
      'on', 'operator', 'part', 'required', 'rethrow', 'return', 'set',
      'static', 'super', 'switch', 'sync', 'this', 'throw', 'true', 'try',
      'typedef', 'var', 'void', 'while', 'with', 'yield',
    };

    String identifier(Object? value, String fallback) {
      final raw = value?.toString() ?? '';
      final normalized = raw.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '_');
      if (normalized.isEmpty) return fallback;
      final prefixed = RegExp(r'^[A-Za-z_$]').hasMatch(normalized)
          ? normalized
          : '_$normalized';
      return reservedWords.contains(prefixed) ? '_$prefixed' : prefixed;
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
        case 'getVariable': {
          final rawName = inputs['name'] ?? block['value'];
          final name = identifier(rawName, 'value');
          if (validVariableNames != null &&
              !validVariableNames.contains(name)) {
            diagnostics.add('المتغير غير معرّف: $name');
          }
          return name;
        }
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
          case 'authSignUp':
          case 'authSignIn':
          case 'authSignOut':
          case 'authResetPassword': {
            final identity = inputs['identity']?.toString() ?? '';
            final password = inputs['password']?.toString() ?? '';
            final username = inputs['username']?.toString() ?? '';
            final role = inputs['role']?.toString() ?? 'user';
            final provider = inputs['provider']?.toString() ?? 'local';
            final base = inputs['baseUrl']?.toString() ?? '';
            final suffix = identifier(block['id'], 'auth').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final db = 'authDb_$suffix';
            final prefs = 'authPrefs_$suffix';
            final secure = 'authSecure_$suffix';
            final user = 'authUser_$suffix';
            final changed = 'authChanged_$suffix';
            final identityExpr = validVariableNames?.contains(identity) == true ? identity : quote(identity);
            final passwordExpr = validVariableNames?.contains(password) == true ? password : quote(password);
            final usernameExpr = validVariableNames?.contains(username) == true ? username : quote(username);
            imports.add('dart:convert');
            imports.add('package:crypto/crypto.dart');
            imports.add('package:shared_preferences/shared_preferences.dart');
            imports.add('package:flutter_secure_storage/flutter_secure_storage.dart');
            isAsync = true;
            if (provider == 'api' && type == 'authResetPassword') {
              final path = inputs['resetPasswordPath']?.toString() ?? '/auth/reset-password';
              final emailField = inputs['emailField']?.toString() ?? 'email';
              final passwordField = inputs['passwordField']?.toString() ?? 'password';
              imports.add("package:http/http.dart' as http");
              output.add("${indent}final ${user}ResetResponse = await http.post(Uri.parse(${quote(base + path)}), headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'}, body: jsonEncode({${quote(emailField)}: ${identityExpr}, ${quote(passwordField)}: ${passwordExpr}}));");
              output.add("${indent}if (${user}ResetResponse.statusCode < 200 || ${user}ResetResponse.statusCode >= 300) { throw StateError('Password reset failed: ${user}ResetResponse.statusCode'); }");
            } else if (provider == 'api' && type != 'authSignOut') {
              final path = type == 'authSignUp'
                  ? (inputs['signUpPath']?.toString() ?? '/auth/signup')
                  : type == 'authResetPassword'
                      ? (inputs['resetPasswordPath']?.toString() ?? '/auth/reset-password')
                      : (inputs['signInPath']?.toString() ?? '/auth/login');
              final emailField = inputs['emailField']?.toString() ?? 'email';
              final usernameField = inputs['usernameField']?.toString() ?? 'username';
              final usernamePayload = type == 'authSignUp' ? usernameExpr : identityExpr;
              final passwordField = inputs['passwordField']?.toString() ?? 'password';
              final tokenField = inputs['tokenField']?.toString() ?? 'token';
              final roleField = inputs['roleField']?.toString() ?? 'role';
              final idField = inputs['userIdField']?.toString() ?? 'id';
              final userPath = inputs['userObjectPath']?.toString() ?? '';
              imports.add("package:http/http.dart' as http");
              output.add("${indent}final ${user}Response = await http.post(Uri.parse(${quote(base + path)}), headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'}, body: jsonEncode({${quote(emailField)}: ${identityExpr}, ${quote(usernameField)}: ${usernamePayload}, ${quote(passwordField)}: ${passwordExpr}, ${quote(roleField)}: ${quote(role)}}));");
              output.add("${indent}if (${user}Response.statusCode < 200 || ${user}Response.statusCode >= 300) { throw StateError('Authentication request failed: ${user}Response.statusCode'); }");
              output.add("${indent}final Map<String, dynamic> ${user}Json = jsonDecode(${user}Response.body) as Map<String, dynamic>;");
              if (userPath.isEmpty) {
                output.add("${indent}final Map<String, dynamic> ${user}Data = ${user}Json;");
              } else {
                output.add("${indent}Object? ${user}Cursor = ${user}Json;");
                output.add("${indent}for (final segment in ${quote(userPath)}.split('.')) { if (${user}Cursor is Map) { ${user}Cursor = ${user}Cursor[segment]; } else { ${user}Cursor = null; break; } }");
                output.add("${indent}final Map<String, dynamic> ${user}Data = Map<String, dynamic>.from(${user}Cursor as Map);");
              }
              output.add("${indent}final String? ${user}Token = ${user}Json[${quote(tokenField)}]?.toString();");
              output.add("${indent}final ${prefs} = await SharedPreferences.getInstance();");
              output.add("${indent}final ${secure} = const FlutterSecureStorage();");
              output.add("${indent}await ${prefs}.setString('visual_auth_current_user_v1', jsonEncode({'id': ${user}Data[${quote(idField)}], 'email': ${user}Data[${quote(emailField)}], 'username': ${user}Data[${quote(usernameField)}], 'role': ${user}Data[${quote(roleField)}] ?? 'user', 'isLoggedIn': true}));");
              output.add("${indent}if (${user}Token != null && ${user}Token.isNotEmpty) { await ${secure}.write(key: 'visual_auth_token_v1', value: ${user}Token); } else { await ${secure}.delete(key: 'visual_auth_token_v1'); }");
              output.add("${indent}widget.appState.write('currentUser.isLoggedIn', true); widget.appState.write('currentUser.id', ${user}Data[${quote(idField)}]); widget.appState.write('currentUser.email', ${user}Data[${quote(emailField)}]); widget.appState.write('currentUser.role', ${user}Data[${quote(roleField)}] ?? 'user'); widget.appState.write('currentUser.token', ${user}Token);");
            } else if (type == 'authSignOut') {
              output.add("${indent}final ${prefs} = await SharedPreferences.getInstance(); await ${prefs}.remove('visual_auth_current_user_v1');");
              output.add("${indent}const ${secure} = FlutterSecureStorage(); await ${secure}.delete(key: 'visual_auth_token_v1');");
              output.add("${indent}widget.appState.write('currentUser.isLoggedIn', false); widget.appState.write('currentUser.id', null); widget.appState.write('currentUser.email', null); widget.appState.write('currentUser.role', null); widget.appState.write('currentUser.token', null);");
            } else {
              imports.add('dart:math');
              imports.add("package:sqflite/sqflite.dart");
              imports.add("package:path/path.dart' as p");
              output.add("${indent}final ${db} = await openDatabase(p.join(await getDatabasesPath(), 'visual_auth_users_v1.db'), version: 1, onCreate: (database, version) async { await database.execute('CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, username TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, password_salt TEXT NOT NULL, role TEXT NOT NULL)'); });");
              if (type == 'authSignUp') {
                output.add("${indent}final ${user}Id = DateTime.now().microsecondsSinceEpoch.toString();");
                output.add("${indent}final ${user}Salt = List<int>.generate(16, (_) => Random.secure().nextInt(256)).map((value) => value.toRadixString(16).padLeft(2, '0')).join();");
                output.add("${indent}await ${db}.insert('users', {'id': ${user}Id, 'email': ${identityExpr}, 'username': ${usernameExpr}, 'password_hash': sha256.convert(utf8.encode(${user}Salt + ':' + (${passwordExpr}).toString())).toString(), 'password_salt': ${user}Salt, 'role': ${quote(role)}});");
              } else if (type == 'authSignIn') {
                output.add("${indent}final ${user}Rows = await ${db}.query('users', where: 'email = ? OR username = ?', whereArgs: [${identityExpr}, ${identityExpr}], limit: 1);");
                output.add("${indent}if (${user}Rows.isEmpty || ${user}Rows.first['password_hash'] != sha256.convert(utf8.encode((${user}Rows.first['password_salt']?.toString() ?? '') + ':' + (${passwordExpr}).toString())).toString()) { throw const FormatException('Invalid credentials'); }");
              } else {
                output.add("${indent}final ${user}Salt = List<int>.generate(16, (_) => Random.secure().nextInt(256)).map((value) => value.toRadixString(16).padLeft(2, '0')).join();");
                output.add("${indent}final ${changed} = await ${db}.update('users', {'password_hash': sha256.convert(utf8.encode(${user}Salt + ':' + (${passwordExpr}).toString())).toString(), 'password_salt': ${user}Salt}, where: 'email = ? OR username = ?', whereArgs: [${identityExpr}, ${identityExpr}]);");
                output.add("${indent}if (${changed} == 0) { throw const FormatException('User not found'); }");
              }
              if (type != 'authResetPassword') {
                if (type == 'authSignUp') {
                  output.add("${indent}final ${user}Map = <String, dynamic>{'id': ${user}Id, 'email': ${identityExpr}, 'username': ${usernameExpr}, 'role': ${quote(role)}};");
                } else {
                  output.add("${indent}final ${user}Map = Map<String, dynamic>.from(${user}Rows.first);");
                }
                output.add("${indent}final ${prefs} = await SharedPreferences.getInstance(); await ${prefs}.setString('visual_auth_current_user_v1', jsonEncode({'id': ${user}Map['id'], 'email': ${user}Map['email'], 'username': ${user}Map['username'], 'role': ${user}Map['role'], 'isLoggedIn': true}));");
                output.add("${indent}for (final entry in <String, Object?>{'isLoggedIn': true, 'id': ${user}Map['id'], 'email': ${user}Map['email'], 'role': ${user}Map['role'], 'token': null}.entries) { widget.appState.write('currentUser.' + entry.key, entry.value); }");
              }
            }
            break;
          }

          case 'await': {
            final expression = inputs['expression']?.toString().trim() ?? '';
            if (expression.isEmpty) {
              diagnostics.add('كتلة Await تحتاج إلى تعبير Future صالح.');
              break;
            }
            isAsync = true;
            final statement = expression.endsWith(';') ? expression : '$expression;';
            output.add('${indent}await $statement');
            break;
          }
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
          case 'navigate': {
            final mode = inputs['navigationMode']?.toString() ?? 'push';
            final navigator = 'Navigator.of(context)';
            if (mode == 'pop') {
              output.add('${indent}if ($navigator.canPop()) { $navigator.pop(); }');
              break;
            }
            if (!const {'push', 'replace', 'clearStack'}.contains(mode)) {
              diagnostics.add('نوع تنقل غير مدعوم: $mode');
              break;
            }
            final screenId = (inputs['screenId'] as num?)?.toInt();
            if (screenId == null || !validScreenIds.contains(screenId)) {
              diagnostics.add('كتلة الانتقال تشير إلى شاشة غير موجودة.');
              break;
            }
            final rawArguments = inputs['arguments'];
            if (rawArguments != null && rawArguments is! Map) {
              diagnostics.add('وسائط التنقل يجب أن تكون كائن Map.');
              break;
            }
            final routeArguments = rawArguments is Map
                ? rawArguments.entries.map((entry) {
                    final key = jsonEncode(entry.key.toString());
                    final value = entry.value;
                    if (value is Map && value[r'$state'] is String) {
                      final stateKey = value[r'$state'].toString().trim();
                      if (stateKey.isEmpty) {
                        diagnostics.add('مفتاح الحالة المشتركة في وسيط التنقل لا يمكن أن يكون فارغاً.');
                        return '$key: null';
                      }
                      return '$key: widget.appState[${quote(stateKey)}]';
                    }
                    if (value is Map && value[r'$expression'] is String) {
                      final expression = value[r'$expression'].toString().trim();
                      if (expression.isEmpty) {
                        diagnostics.add('تعبير وسيط التنقل لا يمكن أن يكون فارغاً.');
                        return '$key: null';
                      }
                      return '$key: ($expression)';
                    }
                    return '$key: ${jsonEncode(value)}';
                  }).join(', ')
                : '';
            final route = 'MaterialPageRoute(builder: (_) => VisualScreen$screenId('
                'appState: widget.appState, routeArgs: <String, Object?>{$routeArguments}))';
            if (mode == 'replace') {
              output.add('${indent}$navigator.pushReplacement($route);');
            } else if (mode == 'clearStack') {
              output.add('${indent}$navigator.pushAndRemoveUntil($route, (route) => false);');
            } else {
              output.add('${indent}$navigator.push($route);');
            }
            break;
          }
          case 'readRouteArgument': {
            final key = inputs['key']?.toString().trim() ?? '';
            final variable = identifier(inputs['variable'], 'routeValue');
            final fallback = inputs['fallback']?.toString().trim() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة قراءة وسيط الشاشة تحتاج إلى مفتاح غير فارغ.');
              break;
            }
            final read = 'widget.routeArgs[${quote(key)}]';
            output.add(fallback.isEmpty
                ? '${indent}final $variable = $read;'
                : '${indent}final $variable = $read ?? ($fallback);');
            break;
          }
          case 'readAppState': {
            final key = inputs['key']?.toString().trim() ?? '';
            final variable = identifier(inputs['variable'], 'sharedValue');
            final fallback = inputs['fallback']?.toString().trim() ?? 'null';
            if (key.isEmpty) {
              diagnostics.add('كتلة قراءة الحالة المشتركة تحتاج إلى مفتاح غير فارغ.');
              break;
            }
            output.add('${indent}final $variable = widget.appState.read<Object?>(${quote(key)}, $fallback);');
            break;
          }
          case 'writeAppState': {
            final key = inputs['key']?.toString().trim() ?? '';
            final value = inputs['expression']?.toString().trim() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة كتابة الحالة المشتركة تحتاج إلى مفتاح غير فارغ.');
              break;
            }
            if (value.isEmpty) {
              diagnostics.add('كتلة كتابة الحالة المشتركة تحتاج إلى تعبير قيمة.');
              break;
            }
            output.add('${indent}widget.appState.write(${quote(key)}, ($value));');
            break;
          }
          case 'setVariable': {
            final name = identifier(inputs['name'] ?? block['value'], 'value');
            final value = inputs['expression']?.toString() ?? quote(inputs['value']);
            if (inputs['state'] == true &&
                validVariableNames != null &&
                !validVariableNames.contains(name)) {
              diagnostics.add('لا يمكن تحديث متغير حالة غير معرّف: $name');
              break;
            }
            output.add(inputs['state'] == true
                ? '${indent}setState(() { $name = $value; });'
                : '${indent}var $name = $value;');
            if (inputs['state'] == true) {
              output.add("${indent}widget.appState.write('$name', $name);");
            }
            break;
          }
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
            output.add('${indent}for (var $index = 0; $index < $count; $index++) {');
            final body = compileList(children, depth + 1);
            if (body.isNotEmpty) output.add(body);
            output.add('${indent}}');
            break;
          case 'callFunction':
            final name = identifier(inputs['name'] ?? block['value'], 'runAction');
            output.add('${indent}$name(${inputs['arguments']?.toString() ?? ''});');
            break;
          case 'httpRequest':
            final method = (inputs['method']?.toString() ?? 'GET').toLowerCase();
            final url = inputs['url']?.toString() ?? '';
            if (!const {'get', 'post', 'put', 'delete'}.contains(method)) {
              diagnostics.add('طريقة HTTP غير مدعومة: $method');
              break;
            }
            final uri = Uri.tryParse(url);
            if (uri == null || !uri.hasScheme) {
              diagnostics.add('كتلة HTTP تحتاج إلى رابط URL صالح.');
              break;
            }
            imports.add("package:http/http.dart' as http");
            isAsync = true;
            final suffix = identifier(block['id'], 'request')
                .replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final variable = identifier(
              inputs['responseVariable'] ?? 'response_$suffix',
              'response_$suffix',
            );
            final uriExpression = 'Uri.parse(${quote(url)})';
            if (method == 'get' || method == 'delete') {
              output.add('${indent}final $variable = await http.$method($uriExpression);');
            } else {
              output.add(
                '${indent}final $variable = await http.$method('
                '$uriExpression, body: ${quote(inputs['body'])});',
              );
            }
            break;
          case 'extractJsonField': {
            final path=inputs['path']?.toString().trim()??'';
            final sourceStateKey=inputs['sourceStateKey']?.toString().trim()??'';
            final sourceVariable=identifier(inputs['sourceVariable']??'apiResponse','apiResponse');
            final variable=identifier(inputs['variable']??'extractedValue','extractedValue');
            final stateKey=inputs['stateKey']?.toString().trim()??'';
            if(path.isEmpty){diagnostics.add('Extract JSON Field يحتاج إلى مسار JSON.');break;}
            final parts=<String>[];
            for(final match in RegExp(r'[^.\[\]]+|\[(\d+)\]').allMatches(path)){
              final index=match.group(1);
              final token=index??match.group(0)??'';
              if(token.isNotEmpty)parts.add(index==null?quote(token):index);
            }
            if(parts.isEmpty){diagnostics.add('مسار JSON غير صالح.');break;}
            final source=sourceStateKey.isNotEmpty?'widget.appState[${quote(sourceStateKey)}]':sourceVariable;
            final pathList='<Object?>[${parts.map((part)=>part.startsWith('"')?part:part).join(', ')}]';
            final suffix=identifier(block['id'],'jsonPath').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
            final cursor='jsonValue_$suffix';
            output.add('${indent}Object? $cursor = $source;');
            output.add('${indent}for (final segment in $pathList) {');
            output.add("${indent}  if (segment is int) { if ($cursor is List && segment >= 0 && segment < $cursor.length) { $cursor = $cursor[segment]; } else { $cursor = null; break; } }");
            output.add("${indent}  else { if ($cursor is Map) { $cursor = $cursor[segment]; } else { $cursor = null; break; } }");
            output.add('${indent}}');
            output.add('${indent}final $variable = $cursor;');
            if(stateKey.isNotEmpty)output.add('${indent}widget.appState.write(${quote(stateKey)}, $cursor);');
            break;
          }
          case 'callApi': {
            final method=(inputs['method']?.toString()??'GET').toUpperCase();
            final url=inputs['url']?.toString().trim()??'';
            final headersJson=inputs['headers']?.toString().trim().isNotEmpty==true?inputs['headers'].toString():'{}';
            final bodyJson=inputs['body']?.toString()??'';
            final contentType=inputs['contentType']?.toString()=='multipart'?'multipart':'json';
            final multipartJson=inputs['multipartJson']?.toString()??'{"fields":{},"files":{}}';
            if(!const {'GET','POST','PUT','DELETE','PATCH'}.contains(method)){
              diagnostics.add('طريقة REST غير مدعومة: $method');break;
            }
            final uri=Uri.tryParse(url.replaceAllMapped(RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\}'),(m)=>'value'));
            if(uri==null||!uri.hasScheme||!const {'http','https'}.contains(uri.scheme)){
              diagnostics.add('كتلة Call API تحتاج إلى رابط HTTP/HTTPS صالح.');break;
            }
            try{
              if(jsonDecode(headersJson) is! Map)throw const FormatException();
              if(contentType=='multipart'){
                final config=jsonDecode(multipartJson);
                if(config is! Map||(config['fields']!=null&&config['fields'] is! Map)||(config['files']!=null&&config['files'] is! Map))throw const FormatException();
              }else if(bodyJson.trim().isNotEmpty){final parsed=jsonDecode(bodyJson);if(parsed is! Map&&parsed is! List)throw const FormatException();}
            }catch(_){diagnostics.add('ترويسات API وBody يجب أن تكون JSON صالحاً.');break;}
            imports.add('dart:convert');
            imports.add("package:http/http.dart' as http");
            isAsync=true;
            final suffix=identifier(block['id'],'api').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
            final responseName=identifier(inputs['responseVariable']??'apiResponse_$suffix','apiResponse_$suffix');
            final statusName=identifier(inputs['statusVariable']??'apiStatus_$suffix','apiStatus_$suffix');
            final errorName=identifier(inputs['errorVariable']??'apiError_$suffix','apiError_$suffix');
            final loadingKey=inputs['loadingStateKey']?.toString().trim()??'';
            final responseKey=inputs['responseStateKey']?.toString().trim()??'';
            final statusKey=inputs['statusStateKey']?.toString().trim()??'';
            final timeoutSeconds=((inputs['timeoutSeconds'] as num?)?.toInt()??20).clamp(1,120).toInt();
            final errorKey=inputs['errorStateKey']?.toString().trim()??'';
            String interpolate(String value) {
              final names=RegExp(r'\{\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\}')
                  .allMatches(value).map((match)=>match.group(1)!).toSet();
              final variableCases=names.where((name)=>validVariableNames?.contains(name)==true)
                  .map((name)=>"case " + quote(name) + ": return " + name + ".toString();").join(' ');
              return "(${quote(value)}).replaceAllMapped(RegExp(r'\\{\\{\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*\\}\\}'), (match) { switch (match.group(1)) { $variableCases default: return (widget.appState[match.group(1)!] ?? '').toString(); } })";
            }
            final urlExpr=interpolate(url);
            final headersExpr=interpolate(headersJson);
            final bodyExpr=interpolate(bodyJson);
            final multipartExpr=interpolate(multipartJson);
            if(loadingKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(loadingKey)}, true);");
            output.add("${indent}Object? $responseName;");
            output.add("${indent}int $statusName = 0;");
            output.add("${indent}String? $errorName;");
            output.add("${indent}final apiClient = http.Client();");
            output.add("${indent}try {");
            output.add("${indent}  final apiHeaders = Map<String, String>.from(jsonDecode($headersExpr) as Map);");
            if(contentType=='multipart'){
              output.add("${indent}  final apiRequest = http.MultipartRequest(${quote(method)}, Uri.parse($urlExpr))..headers.addAll(apiHeaders);");
              output.add("${indent}  apiRequest.headers.removeWhere((key, value) => key.toLowerCase() == 'content-type');");
              output.add("${indent}  final apiMultipart = jsonDecode($multipartExpr) as Map;");
              output.add("${indent}  final apiFields = apiMultipart['fields'];");
              output.add("${indent}  if (apiFields is Map) { for (final entry in apiFields.entries) { apiRequest.fields[entry.key.toString()] = entry.value?.toString() ?? ''; } }");
              output.add("${indent}  final apiFiles = apiMultipart['files'];");
              output.add("${indent}  if (apiFiles is Map) { for (final entry in apiFiles.entries) { final path = entry.value?.toString().trim() ?? ''; if (path.isEmpty) { throw FormatException('Missing multipart file: ' + entry.key.toString()); } apiRequest.files.add(await http.MultipartFile.fromPath(entry.key.toString(), path)); } }");
            }else{
              output.add("${indent}  final apiRequest = http.Request(${quote(method)}, Uri.parse($urlExpr))..headers.addAll(apiHeaders);");
              if(bodyJson.trim().isNotEmpty&&method!='GET'&&method!='DELETE'){
                output.add("${indent}  apiRequest.body = jsonEncode(jsonDecode($bodyExpr));");
                output.add("${indent}  apiRequest.headers.putIfAbsent('Content-Type', () => 'application/json; charset=utf-8');");
              }
            }
            output.add("${indent}  final apiStreamed = await apiClient.send(apiRequest).timeout(Duration(seconds: $timeoutSeconds));");
            output.add("${indent}  final apiHttpResponse = await http.Response.fromStream(apiStreamed).timeout(Duration(seconds: $timeoutSeconds));");
            output.add("${indent}  $statusName = apiHttpResponse.statusCode;");
            output.add("${indent}  try { $responseName = apiHttpResponse.body.isEmpty ? null : jsonDecode(apiHttpResponse.body); } on FormatException { $responseName = apiHttpResponse.body; }");
            output.add("${indent}  if ($statusName >= 400) $errorName = 'HTTP ' + $statusName.toString();");
            output.add("${indent}} catch (error) { $errorName = error.toString(); } finally {");
            output.add("${indent}  apiClient.close();");
            if(loadingKey.isNotEmpty)output.add("${indent}  widget.appState.write(${quote(loadingKey)}, false);");
            output.add("${indent}}");
            if(responseKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(responseKey)}, $responseName);");
            if(statusKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(statusKey)}, $statusName);");
            if(errorKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(errorKey)}, $errorName ?? '');");
            output.add("${indent}if ($errorName != null) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text($errorName!))); }");
            break;
          }
          case 'saveLocal':
          case 'readLocal':
            final key = inputs['key']?.toString() ?? '';
            if (key.isEmpty) {
              diagnostics.add('كتلة التخزين المحلي تحتاج إلى مفتاح.');
              break;
            }
            imports.add('package:shared_preferences/shared_preferences.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'storage')
                .replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final prefs = 'prefs_$suffix';
            output.add('${indent}final $prefs = await SharedPreferences.getInstance();');
            if (type == 'saveLocal') {
              final valueType=inputs['valueType']?.toString()??'auto';
              final value=inputs['value']?.toString()??'';
              switch(valueType){
                case 'int':output.add('${indent}await $prefs.setInt(${quote(key)}, int.parse(${quote(value)}));');break;
                case 'double':output.add('${indent}await $prefs.setDouble(${quote(key)}, double.parse(${quote(value)}));');break;
                case 'bool':output.add('${indent}await $prefs.setBool(${quote(key)}, ${value.toLowerCase()=='true'});');break;
                default:output.add('${indent}await $prefs.setString(${quote(key)}, ${quote(value)});');
              }
            } else {
              final variable = identifier(inputs['variable'] ?? 'savedValue_$suffix', 'savedValue_$suffix');
              final valueType=inputs['valueType']?.toString()??'string';
              final getter=switch(valueType){'int'=>'getInt','double'=>'getDouble','bool'=>'getBool','string'=>'getString',_=>'get'};
              output.add('${indent}final $variable = $prefs.$getter(${quote(key)});');
            }
            break;
          case 'setText':
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final textValue = inputs['text']?.toString();
            if (targetId == null || textValue == null ||
                (validNodeIds != null && !validNodeIds.contains(targetId))) {
              diagnostics.add('كتلة تغيير النص تحتاج إلى عنصر مستهدف موجود ونص جديد.');
              break;
            }
            output.add(
              '${indent}setState(() { '
              '_visualText[$targetId] = ${quote(textValue)}; });',
            );
            break;
          case 'setColor':
            final targetId = (inputs['targetNodeId'] as num?)?.toInt();
            final rawColor = inputs['color']?.toString().replaceFirst('#', '') ?? '';
            final property = inputs['property']?.toString() ?? 'background';
            if (targetId == null ||
                (validNodeIds != null && !validNodeIds.contains(targetId)) ||
                !RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(rawColor)) {
              diagnostics.add('كتلة تغيير اللون تحتاج إلى عنصر مستهدف موجود ولون HEX صالح.');
              break;
            }
            if (property != 'background' && property != 'text') {
              diagnostics.add('خاصية اللون غير مدعومة: $property');
              break;
            }
            final normalized = rawColor.length == 6 ? '0xFF$rawColor' : '0x$rawColor';
            final mapName = property == 'text' ? '_visualTextColors' : '_visualBackgroundColors';
            output.add('${indent}setState(() { $mapName[$targetId] = const Color($normalized); });');
            break;
          case 'showLocalNotification':
          case 'scheduleNotification': {
            imports.add('package:flutter_local_notifications/flutter_local_notifications.dart');
            imports.add("package:timezone/data/latest.dart' as tzdata");
            imports.add("package:timezone/timezone.dart' as tz");
            isAsync = true;
            final suffix = identifier(block['id'], 'notification').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final plugin = 'localNotifications_$suffix';
            final rawTitle = inputs['title']?.toString() ?? 'Bisho';
            final rawBody = inputs['body']?.toString() ?? '';
            final titleExpr = validVariableNames?.contains(rawTitle) == true ? identifier(rawTitle, 'title') : quote(rawTitle);
            final bodyExpr = validVariableNames?.contains(rawBody) == true ? identifier(rawBody, 'body') : quote(rawBody);
            final notificationId = int.tryParse(inputs['id']?.toString() ?? '') ?? (suffix.hashCode & 0x7fffffff);
            output.add('\${indent}tzdata.initializeTimeZones();');
            output.add('\${indent}final $plugin = FlutterLocalNotificationsPlugin();');
            output.add('\${indent}await $plugin.initialize(const InitializationSettings(android: AndroidInitializationSettings("@mipmap/ic_launcher"), iOS: DarwinInitializationSettings()));');
            output.add('\${indent}const \${plugin}Details = NotificationDetails(android: AndroidNotificationDetails("bisho_local_notifications", "Local notifications", channelDescription: "Notifications from this app", importance: Importance.high, priority: Priority.high), iOS: DarwinNotificationDetails());');
            if (type == 'showLocalNotification') {
              output.add('\${indent}await $plugin.show($notificationId, $titleExpr, $bodyExpr, \${plugin}Details);');
            } else {
              final delay = num.tryParse(inputs['delay']?.toString() ?? '') ?? 5;
              final unit = inputs['unit']?.toString() == 'minutes' ? 'minutes' : 'seconds';
              output.add('\${indent}final scheduledAt_$suffix = tz.TZDateTime.now(tz.local).add(Duration($unit: \${delay.toString()}));');
              output.add('\${indent}await $plugin.zonedSchedule($notificationId, $titleExpr, $bodyExpr, scheduledAt_$suffix, \${plugin}Details, androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);');
            }
            final variable = identifier(inputs['variable'] ?? 'notificationResult', 'notificationResult');
            output.add('\${indent}final $variable = true;');
            final stateKey = inputs['stateKey']?.toString().trim().isNotEmpty == true ? inputs['stateKey'].toString().trim() : variable;
            output.add('\${indent}widget.appState.write(\${quote(stateKey)}, $variable);');
            break;
          }
          case 'shareText':
          case 'shareFile': {
            imports.add('package:share_plus/share_plus.dart');
            isAsync = true;
            if (type == 'shareText') {
              final rawText = inputs['text']?.toString() ?? '';
              final textExpr = validVariableNames?.contains(rawText) == true ? identifier(rawText, 'shareText') : quote(rawText);
              output.add('\${indent}await Share.share($textExpr);');
            } else {
              final rawPath = inputs['path']?.toString() ?? '';
              final pathExpr = validVariableNames?.contains(rawPath) == true ? identifier(rawPath, 'shareFilePath') : quote(rawPath);
              final message = inputs['message']?.toString() ?? '';
              final suffix = identifier(block['id'], 'share').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
              final filePath = 'sharedFilePath_$suffix';
              output.add('\${indent}final $filePath = $pathExpr;');
              output.add("\${indent}if ($filePath.trim().isNotEmpty) { await Share.shareXFiles([XFile($filePath)], text: \${quote(message)}); }");
            }
            break;
          }
          case 'vibrate': {
            isAsync = true;
            final duration = int.tryParse(inputs['durationMs']?.toString() ?? '') ?? 0;
            if (duration > 0) {
              imports.add('package:vibration/vibration.dart');
              output.add('\${indent}await Vibration.vibrate(duration: \${duration.clamp(1, 10000)});');
            } else {
              imports.add('package:flutter/services.dart');
              output.add('\${indent}await HapticFeedback.mediumImpact();');
            }
            break;
          }
          case 'callPhone':
          case 'launchAction': {
            final action = inputs['action']?.toString() ?? '';
            final phone = inputs['phone']?.toString() ?? '';
            final rawUrl = inputs['url']?.toString() ?? '';
            final target = type == 'callPhone'
                ? 'tel:\${phone.replaceAll(RegExp(r'[^0-9+*#]'), '')}'
                : action == 'whatsapp'
                    ? 'https://wa.me/\${phone.replaceAll(RegExp(r'[^0-9]'), '')}'
                    : action == 'email'
                        ? (rawUrl.startsWith('mailto:') ? rawUrl : 'mailto:$rawUrl')
                        : rawUrl;
            final uri = Uri.tryParse(target);
            if (uri == null || !const {'http', 'https', 'tel', 'mailto'}.contains(uri.scheme.toLowerCase())) {
              diagnostics.add('كتلة الإجراء الخارجي تقبل فقط http/https أو tel أو mailto.');
              break;
            }
            imports.add('package:url_launcher/url_launcher.dart');
            isAsync = true;
            final actionUri = 'actionUri_\${identifier(block['id'], 'action')}';
            output.add('\${indent}final $actionUri = Uri.parse(\${quote(target)});');
            output.add('\${indent}if (!await launchUrl($actionUri, mode: LaunchMode.externalApplication)) { throw StateError("Unable to launch external action."); }');
            break;
          }
          case 'copyToClipboard': {
            imports.add('package:flutter/services.dart');
            isAsync = true;
            final rawText = inputs['text']?.toString() ?? '';
            final textExpr = validVariableNames?.contains(rawText) == true ? identifier(rawText, 'clipboardText') : quote(rawText);
            output.add('\${indent}await Clipboard.setData(ClipboardData(text: $textExpr));');
            break;
          }
          case 'openUrl':
            final url = inputs['url']?.toString() ?? '';
            final uri = Uri.tryParse(url);
            if (uri == null || !const {'http', 'https', 'tel', 'mailto'}.contains(uri.scheme.toLowerCase())) {
              diagnostics.add('كتلة فتح الرابط تقبل فقط http/https أو tel أو mailto.');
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
            final stateKey=inputs['stateKey']?.toString().trim().isNotEmpty==true?inputs['stateKey'].toString().trim():variable;
            output.add('${indent}widget.appState.write(${quote(stateKey)}, $variable);');
            break;
          case 'capturePhoto':
          case 'pickImage': {
            imports.add('package:image_picker/image_picker.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'image').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final picker = 'imagePicker_$suffix';
            final image = 'pickedImage_$suffix';
            final variable = identifier(inputs['variable'] ?? (type == 'capturePhoto' ? 'capturedPhotoPath' : 'pickedImagePath'), 'pickedImagePath');
            final source = type == 'capturePhoto' || inputs['source']?.toString() == 'camera' ? 'camera' : 'gallery';
            output.add('${indent}final $picker = ImagePicker();');
            output.add('${indent}final $image = await $picker.pickImage(source: ImageSource.$source);');
            output.add('${indent}final $variable = $image?.path;');
            final stateKey=inputs['stateKey']?.toString().trim().isNotEmpty==true?inputs['stateKey'].toString().trim():variable;
            output.add('${indent}widget.appState.write(${quote(stateKey)}, $variable);');
            break;
          }
          case 'getCurrentLocation': {
            imports.add('package:geolocator/geolocator.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'location').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final position = 'position_$suffix';
            final service = 'locationServiceEnabled_$suffix';
            final permission = 'locationPermission_$suffix';
            final variable = identifier(inputs['variable'] ?? 'currentLocation', 'currentLocation');
            output.add('${indent}final $service = await Geolocator.isLocationServiceEnabled();');
            output.add("${indent}if (!$service) { throw StateError('Location services are disabled.'); }");
            output.add('${indent}var $permission = await Geolocator.checkPermission();');
            output.add('${indent}if ($permission == LocationPermission.denied) { $permission = await Geolocator.requestPermission(); }');
            output.add("${indent}if ($permission == LocationPermission.denied || $permission == LocationPermission.deniedForever) { throw StateError('Location permission was not granted.'); }");
            output.add('${indent}final $position = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));');
            output.add("${indent}final $variable = <String, double>{'latitude': $position.latitude, 'longitude': $position.longitude, 'accuracy': $position.accuracy};");
            final stateKey=inputs['stateKey']?.toString().trim().isNotEmpty==true?inputs['stateKey'].toString().trim():variable;
            output.add('${indent}widget.appState.write(${quote(stateKey)}, $variable);');
            break;
          }
          case 'openMapCoordinates': {
            final latitude = inputs['latitude']?.toString().trim() ?? '';
            final longitude = inputs['longitude']?.toString().trim() ?? '';
            final lat = double.tryParse(latitude), lon = double.tryParse(longitude);
            if (lat == null || lon == null || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
              diagnostics.add('كتلة فتح الخرائط تحتاج إلى إحداثيات latitude/longitude صالحة.');
              break;
            }
            imports.add('package:url_launcher/url_launcher.dart');
            isAsync = true;
            final suffix = identifier(block['id'], 'map').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final mapUri = 'mapUri_$suffix';
            output.add("${indent}final $mapUri = Uri.parse('https://www.google.com/maps/search/?api=1&query=${lat.toString()},${lon.toString()}');");
            output.add('${indent}await launchUrl($mapUri, mode: LaunchMode.externalApplication);');
            break;
          }
            isAsync = true;
            final suffix = identifier(block['id'], 'image').replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
            final picker = 'imagePicker_$suffix';
            final image = 'pickedImage_$suffix';
            final variable = identifier(inputs['variable'] ?? 'pickedImagePath', 'pickedImagePath');
            final source = inputs['source']?.toString() == 'gallery' ? 'gallery' : 'camera';
            output.add('${indent}final $picker = ImagePicker();');
            output.add('${indent}final $image = await $picker.pickImage(source: ImageSource.$source);');
            output.add('${indent}final $variable = $image?.path;');
            final stateKey=inputs['stateKey']?.toString().trim().isNotEmpty==true?inputs['stateKey'].toString().trim():variable;
            output.add('${indent}widget.appState.write(${quote(stateKey)}, $variable);');
            break;
          case 'playAudio':
            final url = inputs['url']?.toString() ?? '';
            final uri = Uri.tryParse(url);
            if (uri == null || !uri.hasScheme) {
              diagnostics.add('كتلة تشغيل الصوت تحتاج إلى رابط صوت صالح.');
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
              diagnostics.add('كتلة Firebase تحتاج إلى حقلي بريد وكلمة مرور منفصلين موجودين.');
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

          case 'dbInsert': {
            final table=inputs['table']?.toString().trim()??'';
            final json=inputs['values']?.toString()??'{}';
            final variable=identifier(inputs['variable'],'insertedId');
            if(!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(table)){diagnostics.add('DB Insert requires a valid table.');break;}
            try{if(jsonDecode(json) is! Map)throw const FormatException();}catch(_){diagnostics.add('DB Insert values must be a JSON object.');break;}
            isAsync=true;
            output.add("${indent}final $variable = await VisualLocalDatabase.instance.insert(${quote(table)}, Map<String, Object?>.from(jsonDecode(${quote(json)}) as Map));");
            final stateKey=inputs['stateKey']?.toString().trim()??'';
            if(stateKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(stateKey)}, await VisualLocalDatabase.instance.query(${quote(table)}));");
            break;
          }
          case 'dbQuery': {
            final table=inputs['table']?.toString().trim()??'';
            final where=inputs['where']?.toString()??'{}';
            final variable=identifier(inputs['variable'],'records');
            if(!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(table)){diagnostics.add('DB Query requires a valid table.');break;}
            try{if(jsonDecode(where) is! Map)throw const FormatException();}catch(_){diagnostics.add('DB Query where must be a JSON object.');break;}
            final order=inputs['orderBy']?.toString().trim()??'';
            isAsync=true;
            output.add("${indent}final $variable = await VisualLocalDatabase.instance.query(${quote(table)}, where: Map<String, Object?>.from(jsonDecode(${quote(where)}) as Map), orderBy: ${order.isEmpty?'null':quote(order)}, descending: ${inputs['descending']==true||inputs['descending']?.toString()=='true'});");
            final stateKey=inputs['stateKey']?.toString().trim()??'';
            if(stateKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(stateKey)}, $variable);");
            break;
          }
          case 'dbUpdate': {
            final table=inputs['table']?.toString().trim()??'';
            final json=inputs['values']?.toString()??'{}',where=inputs['where']?.toString()??'{}';
            final variable=identifier(inputs['variable'],'affectedRows');
            if(!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(table)){diagnostics.add('DB Update requires a valid table.');break;}
            try{if(jsonDecode(json) is! Map||jsonDecode(where) is! Map)throw const FormatException();}catch(_){diagnostics.add('DB Update values and where must be JSON objects.');break;}
            isAsync=true;
            output.add("${indent}final $variable = await VisualLocalDatabase.instance.update(${quote(table)}, Map<String, Object?>.from(jsonDecode(${quote(json)}) as Map), where: Map<String, Object?>.from(jsonDecode(${quote(where)}) as Map));");
            final stateKey=inputs['stateKey']?.toString().trim()??'';
            if(stateKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(stateKey)}, await VisualLocalDatabase.instance.query(${quote(table)}));");
            break;
          }
          case 'dbDelete': {
            final table=inputs['table']?.toString().trim()??'',where=inputs['where']?.toString()??'{}';
            final variable=identifier(inputs['variable'],'deletedRows');
            if(!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(table)){diagnostics.add('DB Delete requires a valid table.');break;}
            try{if(jsonDecode(where) is! Map)throw const FormatException();}catch(_){diagnostics.add('DB Delete where must be a JSON object.');break;}
            isAsync=true;
            output.add("${indent}final $variable = await VisualLocalDatabase.instance.delete(${quote(table)}, where: Map<String, Object?>.from(jsonDecode(${quote(where)}) as Map));");
            final stateKey=inputs['stateKey']?.toString().trim()??'';
            if(stateKey.isNotEmpty)output.add("${indent}widget.appState.write(${quote(stateKey)}, await VisualLocalDatabase.instance.query(${quote(table)}));");
            break;
          }
          case 'returnValue':
            diagnostics.add('كتلة returnValue غير مدعومة داخل حدث واجهة.');
            break;
          default:
            diagnostics.add('نوع كتلة غير معروف: ${type.isEmpty ? '(فارغ)' : type}.');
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
