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
      fileName: 'main.py',
    );

    expect(received?.method, 'executeRuntime');
    expect((received?.arguments as Map)['runtimeId'], 'node');
  });
}
