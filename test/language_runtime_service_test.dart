import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_runtime_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.bisho.ide/language_runtimes');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('Python execution uses the canonical Python native method', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{
        'success': true,
        'exitCode': 0,
        'output': '42\n',
        'runtime': 'python',
      };
    });

    final result = await LanguageRuntimeService().executePython('print(42)');

    expect(received?.method, 'executePython');
    expect(received?.arguments, {
      'runtimeId': 'python',
      'source': 'print(42)',
      'fileName': 'main.py',
    });
    expect(result['success'], true);
    expect(result['output'], '42\n');
  });


  test('Python execution preserves the selected project filename', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{'success': true, 'exitCode': 0, 'output': 'ok'};
    });

    await LanguageRuntimeService().executePython(
      'print("ok")',
      fileName: 'worker.py',
    );

    expect((received?.arguments as Map)['fileName'], 'worker.py');
  });


  test('Python project execution forwards the complete file map', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{
        'success': true,
        'exitCode': 0,
        'output': 'multi-file ok',
      };
    });

    await LanguageRuntimeService().executePythonProject(
      files: {
        'main.py': 'from helper import value\nprint(value)',
        'helper.py': 'value = 42',
      },
      entryFile: 'main.py',
    );

    expect(received?.method, 'executePythonProject');
    expect((received?.arguments as Map)['entryFile'], 'main.py');
    expect((received?.arguments as Map)['files'], {
      'main.py': 'from helper import value\nprint(value)',
      'helper.py': 'value = 42',
    });
  });


  test('Python project web preview forwards the complete file map', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{
        'success': true,
        'url': 'http://127.0.0.1:5000/',
      };
    });

    await LanguageRuntimeService().startPythonProjectWebApp(
      files: {
        'app.py': 'from flask import Flask\napp = Flask(__name__)',
        'templates/index.html': '<h1>ok</h1>',
      },
      entryFile: 'app.py',
    );

    expect(received?.method, 'startPythonProjectWebApp');
    expect((received?.arguments as Map)['entryFile'], 'app.py');
    expect((received?.arguments as Map)['files'], {
      'app.py': 'from flask import Flask\napp = Flask(__name__)',
      'templates/index.html': '<h1>ok</h1>',
    });
  });

  test('Python project execution rejects traversal paths before native calls', () async {
    await expectLater(
      LanguageRuntimeService().executePythonProject(
        files: {'../outside.py': 'print(1)'},
        entryFile: '../outside.py',
      ),
      throwsA(isA<LanguageRuntimeException>()),
    );
  });


  test('Python project execution rejects projects over the file-count limit', () async {
    final files = <String, String>{
      for (var i = 0; i < 65; i++) 'file_$i.py': 'value = $i',
    };
    await expectLater(
      LanguageRuntimeService().executePythonProject(
        files: files,
        entryFile: 'file_0.py',
      ),
      throwsA(isA<LanguageRuntimeException>()),
    );
  });

  test('Python project execution rejects projects over the size limit', () async {
    await expectLater(
      LanguageRuntimeService().executePythonProject(
        files: {'main.py': List<String>.filled(2 * 1024 * 1024 + 1, 'x').join()},
        entryFile: 'main.py',
      ),
      throwsA(isA<LanguageRuntimeException>()),
    );
  });

  test('Dart execution is accepted and routed to the native runtime host', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{'success': true, 'exitCode': 0, 'output': '42\\n'};
    });

    await LanguageRuntimeService().executeRuntime(
      runtimeId: 'dart',
      source: "void main() { print(6 * 7); }",
      fileName: 'main.dart',
    );

    expect(received?.method, 'executePython');
    expect((received?.arguments as Map)['runtimeId'], 'dart');
    expect((received?.arguments as Map)['fileName'], 'main.dart');
  });

  test('other languages are routed through the canonical Python native method', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      received = call;
      return <String, Object?>{'success': true, 'exitCode': 0, 'output': 'ok'};
    });

    await LanguageRuntimeService().executeRuntime(
      runtimeId: 'node',
      source: 'print("ok")',
      fileName: 'main.js',
    );

    expect(received?.method, 'executePython');
    expect((received?.arguments as Map)['runtimeId'], 'node');
  });
}
