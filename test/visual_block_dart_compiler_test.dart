import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/visual_block_dart_compiler.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';

void main() {
  const compiler = VisualBlockDartCompiler();

  test('compiles variables, conditions, nested branches and navigation', () {
    final result = compiler.compile([
      {'id': 'v1', 'type': 'setVariable', 'inputs': {'name': 'total', 'expression': '3'}},
      {
        'id': 'if1', 'type': 'ifElse',
        'inputs': {'expression': 'total > 0', 'elseBlocks': [
          {'id': 'm2', 'type': 'showMessage', 'inputs': {'message': 'empty'}},
        ]},
        'children': [
          {'id': 'm1', 'type': 'showMessage', 'inputs': {'message': 'ready'}},
        ],
      },
      {'id': 'nav', 'type': 'navigate', 'inputs': {'screenId': 2}},
    ], validScreenIds: {1, 2});
    expect(result.isValid, isTrue);
    expect(result.code, contains('var total = 3;'));
    expect(result.code, contains('if (total > 0)'));
    expect(result.code, contains('else'));
    expect(result.code, contains('VisualScreen2'));
  });

  test('state-backed variables compile to setState updates', () {
    final result=compiler.compile([
      {'id':'state-counter','type':'setVariable','inputs':{'name':'counter','expression':'counter + 1','state':true}},
    ],validScreenIds:{});
    expect(result.isValid,isTrue);
    expect(result.code,contains('setState(() { counter = counter + 1; });'));
  });

  test('compiles bounded loops and rejects invalid loop bounds', () {
    final valid = compiler.compile([
      {'id': 'loop', 'type': 'loop', 'inputs': {'count': 4, 'index': 'i'},
       'children': [{'id': 'm', 'type': 'showMessage', 'inputs': {'message': 'tick'}}]},
    ], validScreenIds: {});
    expect(valid.isValid, isTrue);
    expect(valid.code, contains('for (var i = 0; i < 4; i++)'));
    final invalid = compiler.compile([
      {'id': 'loop', 'type': 'loop', 'inputs': {'count': -1}},
    ], validScreenIds: {});
    expect(invalid.isValid, isFalse);
  });

  test('declares async dependencies for HTTP and local persistence', () {
    final result = compiler.compile([
      {'id': 'http', 'type': 'httpRequest', 'inputs': {'url': 'https://example.com', 'method': 'GET'}},
      {'id': 'save', 'type': 'saveLocal', 'inputs': {'key': 'token', 'value': 'abc'}},
      {'id': 'read', 'type': 'readLocal', 'inputs': {'key': 'token', 'variable': 'token'}},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.isAsync, isTrue);
    expect(result.imports, contains("package:http/http.dart' as http"));
    expect(result.imports, contains('package:shared_preferences/shared_preferences.dart'));
    expect(result.code, contains('await http.get'));
    expect(result.code, contains('await prefs_save.setString'));
    expect(result.code, contains('final prefs_read = await SharedPreferences.getInstance();'));
    expect(result.code, contains('SharedPreferences.getInstance'));
  });

  test('compiles setText and setColor into live state updates', () {
    final result = compiler.compile([
      {'id': 'text', 'type': 'setText', 'inputs': {'targetNodeId': 12, 'text': 'تم التحديث'}},
      {'id': 'color', 'type': 'setColor', 'inputs': {'targetNodeId': 12, 'color': '#12ABEF', 'property': 'background'}},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.code, contains('_visualText[12]'));
    expect(result.code, contains('_visualBackgroundColors[12] = const Color(0xFF12ABEF)'));
  });

  test('compiles nested comparison and logical condition blocks with an else branch', () {
    final result = compiler.compile([
      {
        'id': 'if-advanced',
        'type': 'ifElse',
        'inputs': {
          'condition': {
            'id': 'condition',
            'type': 'logical',
            'inputs': {
              'left': 'counter >= 2',
              'operator': '&&',
              'right': 'isReady',
            },
          },
          'elseBlocks': [
            {'id': 'else-message', 'type': 'showMessage', 'inputs': {'message': 'غير جاهز'}},
          ],
        },
        'children': [
          {'id': 'if-message', 'type': 'showMessage', 'inputs': {'message': 'جاهز'}},
        ],
      },
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.code, contains('if ((counter >= 2 && isReady))'));
    expect(result.code, contains('} else {'));
    expect(result.code, contains('غير جاهز'));
  });

  test('compiles ordered Else If branches before the final Else branch', () {
    final result = compiler.compile([
      {
        'id': 'if-chain',
        'type': 'ifElse',
        'inputs': {
          'condition': {'id': 'first', 'type': 'condition', 'inputs': {'expression': 'score >= 90'}},
          'elseIfBranches': [
            {
              'condition': {'id': 'second', 'type': 'condition', 'inputs': {'expression': 'score >= 70'}},
              'children': [{'id': 'good', 'type': 'showMessage', 'inputs': {'message': 'جيد'}}],
            },
            {
              'condition': {'id': 'third', 'type': 'condition', 'inputs': {'expression': 'score >= 50'}},
              'children': [{'id': 'pass', 'type': 'showMessage', 'inputs': {'message': 'مقبول'}}],
            },
          ],
          'elseBlocks': [{'id': 'fail', 'type': 'showMessage', 'inputs': {'message': 'راسب'}}],
        },
        'children': [{'id': 'excellent', 'type': 'showMessage', 'inputs': {'message': 'ممتاز'}}],
      },
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    final first = result.code.indexOf('if (score >= 90)');
    final second = result.code.indexOf('else if (score >= 70)');
    final third = result.code.indexOf('else if (score >= 50)');
    final last = result.code.indexOf('else {');
    expect(first, lessThan(second));
    expect(second, lessThan(third));
    expect(third, lessThan(last));
    expect(result.code, contains('جيد'));
    expect(result.code, contains('مقبول'));
    expect(result.code, contains('راسب'));
  });

  test('reports malformed Else If branches and empty branch conditions', () {
    final result = compiler.compile([
      {
        'id': 'bad-chain',
        'type': 'ifElse',
        'inputs': {
          'condition': {'id': 'first', 'type': 'condition', 'inputs': {'expression': 'ready'}},
          'elseIfBranches': [
            {'condition': {'id': 'empty', 'type': 'condition', 'inputs': {'expression': '  '}}},
            'not-a-map',
            {'condition': {'id': 'ok', 'type': 'condition', 'inputs': {'expression': 'retry'}}},
          ],
        },
      },
    ], validScreenIds: {});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, contains('شرط فرع Else If 1 لا يمكن أن يكون فارغاً.'));
    expect(result.diagnostics, contains('فرع Else If رقم 2 غير صالح.'));
  });

  test('compiles a configurable confirmation dialog', () {
    final result = compiler.compile([
      {'id': 'dialog', 'type': 'showDialog', 'inputs': {
        'title': 'تأكيد',
        'message': 'هل تريد الحفظ؟',
      }},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.isAsync, isTrue);
    expect(result.code, contains('showDialog<void>'));
    expect(result.code, contains('AlertDialog'));
    expect(result.code, contains('هل تريد الحفظ؟'));
  });

  test('compiles device, Hive and Firebase integration blocks with dependencies', () {
    final result = compiler.compile([
      {'id': 'url', 'type': 'openUrl', 'inputs': {'url': 'https://example.com'}},
      {'id': 'file', 'type': 'pickFile', 'inputs': {'variable': 'pickedPath'}},
      {'id': 'image', 'type': 'pickImage', 'inputs': {'source': 'camera', 'variable': 'imagePath'}},
      {'id': 'audio', 'type': 'playAudio', 'inputs': {'url': 'https://example.com/audio.mp3'}},
      {'id': 'hive-save', 'type': 'hiveSave', 'inputs': {'box': 'settings', 'key': 'theme', 'value': 'dark'}},
      {'id': 'hive-read', 'type': 'hiveRead', 'inputs': {'box': 'settings', 'key': 'theme', 'variable': 'savedTheme'}},
      {'id': 'auth', 'type': 'firebaseSignIn', 'inputs': {'emailNodeId': 10, 'passwordNodeId': 11}},
      {'id': 'firestore-write', 'type': 'firestoreWrite', 'inputs': {'collection': 'users', 'document': 'user1', 'json': '{"name":"Ali"}'}},
      {'id': 'firestore-read', 'type': 'firestoreRead', 'inputs': {'collection': 'users', 'document': 'user1', 'variable': 'userData'}},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.isAsync, isTrue);
    expect(result.imports, contains('package:url_launcher/url_launcher.dart'));
    expect(result.imports, contains('package:file_picker/file_picker.dart'));
    expect(result.imports, contains('package:image_picker/image_picker.dart'));
    expect(result.imports, contains('package:audioplayers/audioplayers.dart'));
    expect(result.imports, contains('package:hive_flutter/hive_flutter.dart'));
    expect(result.imports, contains('package:firebase_core/firebase_core.dart'));
    expect(result.imports, contains('package:firebase_auth/firebase_auth.dart'));
    expect(result.imports, contains('package:cloud_firestore/cloud_firestore.dart'));
    expect(result.code, contains('FilePicker.platform.pickFiles()'));
    expect(result.code, contains('ImageSource.camera'));
    expect(result.code, contains('Hive.openBox'));
    expect(result.code, contains('FirebaseAuth.instance.signInWithEmailAndPassword'));
    expect(result.code, contains('_visualInputValues[10]'));
    expect(result.code, contains('_visualInputValues[11]'));
    expect(result.code, contains('FirebaseFirestore.instance.collection'));
  });

  test('supports POST and PUT requests with JSON bodies', () {
    final result = compiler.compile([
      {'id': 'post', 'type': 'httpRequest', 'inputs': {
        'url': 'https://example.com/items',
        'method': 'POST',
        'body': '{"name":"item"}',
      }},
      {'id': 'put', 'type': 'httpRequest', 'inputs': {
        'url': 'https://example.com/items/1',
        'method': 'PUT',
        'body': '{"name":"updated"}',
      }},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.isAsync, isTrue);
    expect(result.code, contains('await http.post'));
    expect(result.code, contains('await http.put'));
    expect(result.code, contains('body:'));
  });

  test('rejects invalid Firestore JSON payloads before export', () {
    final result = compiler.compile([
      {'id': 'write', 'type': 'firestoreWrite', 'inputs': {
        'collection': 'users',
        'document': 'user1',
        'json': '{invalid json}',
      }},
    ], validScreenIds: {});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, contains('صيغة JSON في كتلة Firestore غير صالحة.'));
  });

  test('rejects visual blocks that reference deleted widgets', () {
    final result = compiler.compile([
      {'id': 'text', 'type': 'setText', 'inputs': {'targetNodeId': 99, 'text': 'Hi'}},
      {'id': 'auth', 'type': 'firebaseSignIn', 'inputs': {'emailNodeId': 1, 'passwordNodeId': 99}},
    ], validScreenIds: {}, validNodeIds: {1, 2});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, hasLength(2));
  });

  test('reports invalid navigation and blocks not yet wired to widget state', () {
    final result = compiler.compile([
      {'id': 'nav', 'type': 'navigate', 'inputs': {'screenId': 99}},
      {'id': 'text', 'type': 'setText', 'inputs': {'text': 'Hi'}},
      {'id': 'unknown', 'type': 'madeUp'},
    ], validScreenIds: {1});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, hasLength(3));
  });
  test('rejects state updates and reads of undeclared visual variables', () {
    final result = compiler.compile([
      {'id': 'set-missing', 'type': 'setVariable', 'inputs': {
        'name': 'missingCounter',
        'expression': 'missingCounter + 1',
        'state': true,
      }},
      {'id': 'read-missing', 'type': 'condition', 'inputs': {
        'expression': 'missingCounter > 0',
      }},
      {'id': 'get-missing', 'type': 'ifElse', 'inputs': {
        'condition': {
          'id': 'get',
          'type': 'getVariable',
          'inputs': {'name': 'missingCounter'},
        },
      }},
    ], validScreenIds: {}, validVariableNames: {'counter'});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, contains('لا يمكن تحديث متغير حالة غير معرّف: missingCounter'));
    expect(result.diagnostics, contains('المتغير غير معرّف: missingCounter'));
  });

  test('accepts state updates for declared visual variables', () {
    final result = compiler.compile([
      {'id': 'set-counter', 'type': 'setVariable', 'inputs': {
        'name': 'counter',
        'expression': 'counter + 1',
        'state': true,
      }},
    ], validScreenIds: {}, validVariableNames: {'counter'});
    expect(result.isValid, isTrue);
    expect(result.code, contains('setState(() { counter = counter + 1; });'));
  });


  test('compiles while and forEach loops with nested break and continue', () {
    final result = compiler.compile([
      {
        'id': 'while-loop',
        'type': 'while',
        'inputs': {'expression': 'counter < 5'},
        'children': [
          {
            'id': 'branch',
            'type': 'ifElse',
            'inputs': {'expression': 'counter == 2', 'elseBlocks': [
              {'id': 'stop', 'type': 'break'},
            ]},
            'children': [
              {'id': 'skip', 'type': 'continue'},
            ],
          },
        ],
      },
      {
        'id': 'each-loop',
        'type': 'forEach',
        'inputs': {'iterable': 'users', 'item': 'user'},
        'children': [
          {'id': 'message', 'type': 'showMessage', 'inputs': {'message': 'user.name'}},
        ],
      },
    ], validScreenIds: {});
    expect(result.isValid, isTrue, reason: result.diagnostics.join('; '));
    expect(result.code, contains('while (counter < 5)'));
    expect(result.code, contains('continue;'));
    expect(result.code, contains('break;'));
    expect(result.code, contains('for (final user in users)'));
  });

  test('rejects loop control outside loops and empty while or forEach inputs', () {
    final result = compiler.compile([
      {'id': 'bad-break', 'type': 'break'},
      {'id': 'bad-continue', 'type': 'continue'},
      {'id': 'empty-while', 'type': 'while', 'inputs': {'expression': ' '}},
      {'id': 'empty-each', 'type': 'forEach', 'inputs': {'iterable': ''}},
    ], validScreenIds: {});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, contains('كتلة break لا يمكن استخدامها خارج حلقة تكرار.'));
    expect(result.diagnostics, contains('كتلة continue لا يمكن استخدامها خارج حلقة تكرار.'));
    expect(result.diagnostics, contains('حلقة while تحتاج إلى شرط غير فارغ.'));
    expect(result.diagnostics, contains('حلقة forEach تحتاج إلى تعبير قائمة أو Iterable.'));
  });

  test('escapes reserved Dart keywords in generated identifiers', () {
    final result = compiler.compile([
      {'id': 'reserved-variable', 'type': 'setVariable', 'inputs': {
        'name': 'class',
        'expression': '1',
      }},
      {'id': 'reserved-function', 'type': 'callFunction', 'inputs': {
        'name': 'switch',
      }},
    ], validScreenIds: {});
    expect(result.isValid, isTrue);
    expect(result.code, contains('var _class = 1;'));
    expect(result.code, contains('_switch();'));
  });

  test('rejects an empty primary If condition instead of silently compiling false', () {
    final result = compiler.compile([
      {
        'id': 'if-empty',
        'type': 'ifElse',
        'inputs': {'expression': '   '},
        'children': [],
      },
    ], validScreenIds: {1});
    expect(result.isValid, isFalse);
    expect(result.diagnostics, contains('شرط كتلة If لا يمكن أن يكون فارغاً.'));
    expect(result.code, contains('if (false)'));
  });

  test('compiles Else If branches after AST legacy normalization', () {
    final astBlock = VisualAstBlock.fromJson({
      'id': 'if-root',
      'type': 'ifElse',
      'inputs': {
        'expression': 'score > 90',
        'elseIfBranches': [
          {
            'condition': {
              'id': 'condition-70',
              'type': 'condition',
              'inputs': {'expression': 'score >= 70'},
            },
            'children': [
              {
                'id': 'message-70',
                'type': 'showMessage',
                'inputs': {'message': 'جيد جداً'},
              },
            ],
          },
        ],
      },
      'children': [],
    });
    final result = compiler.compile(
      [astBlock.toLegacyJson()],
      validScreenIds: {1},
    );
    expect(result.isValid, isTrue, reason: result.diagnostics.join(' | '));
    expect(result.code, contains('else if (score >= 70)'));
    expect(result.code, contains('جيد جداً'));
  });

}
