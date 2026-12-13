import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/core/services/language_server_package_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.bisho.ide/language_runtimes');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('serializes verification against another package operation', () async {
    final response = Completer<Object?>();
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
      calls++;
      expect(call.method, 'manageLanguageServerPack');
      expect(call.arguments, <String, Object?>{
        'packageId': 'pyright',
        'action': 'verify',
      });
      return response.future;
    });

    final service = LanguageServerPackageService();
    final first = service.manage('pyright', 'verify');
    await Future<void>.delayed(Duration.zero);

    await expectLater(
      service.manage('gopls', 'verify'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      service.manage('gopls', 'install'),
      throwsA(isA<StateError>()),
    );
    expect(calls, 1);

    response.complete(<String, Object?>{'success': true});
    await expectLater(first, completes);
    expect(calls, 1);
  });

  test('removes an installed optional package without fetching a catalog', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls++;
      expect(call.method, 'manageLanguageServerPack');
      expect(call.arguments, <String, Object?>{
        'packageId': 'pyright',
        'action': 'remove',
      });
      return <String, Object?>{
        'success': true,
        'packageId': 'pyright',
        'removed': true,
      };
    });

    final service = LanguageServerPackageService();
    final result = await service.manage('pyright', 'remove');
    expect(result['removed'], isTrue);
    expect(calls, 1);
  });

  test('rejects unsupported package ids and actions before platform calls',
      () async {
    final service = LanguageServerPackageService();
    await expectLater(
      service.manage('unknown-server', 'verify'),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      service.manage('pyright', 'purge'),
      throwsA(isA<ArgumentError>()),
    );
  });
}
