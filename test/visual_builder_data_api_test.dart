import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/features/visual_builder/visual_api_binding.dart';
import 'package:bisho_ide/features/visual_builder/visual_api_client.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_builder_screen.dart';
import 'package:bisho_ide/features/visual_builder/visual_variable_store.dart';

void main() {
  group('VisualApiBinding', () {
    test('validates methods, URLs, target variables and JSON bodies', () {
      const valid = VisualApiBinding(
        name: 'loadProfile',
        method: 'GET',
        url: 'https://api.example.com/profile',
        responsePath: r'$.data.user.name',
        targetVariable: 'profileName',
      );
      expect(valid.validate(variableNames: {'profileName'}), isNull);
      expect(
        const VisualApiBinding(
          name: 'not valid', method: 'TRACE', url: 'file:///etc/passwd',
          responsePath: '', targetVariable: 'missing',
        ).validate(variableNames: {'profileName'}),
        isNotNull,
      );
      expect(
        const VisualApiBinding(
          name: 'createItem', method: 'POST', url: 'https://api.example.com',
          body: '{broken', responsePath: r'$.id', targetVariable: 'id',
        ).validate(variableNames: {'id'}),
        contains('JSON'),
      );
      expect(
        const VisualApiBinding(
          name: 'getItems', method: 'GET', url: 'https://api.example.com',
          body: '{"q":1}', responsePath: r'$', targetVariable: 'items',
        ).validate(variableNames: {'items'}),
        contains('GET'),
      );
    });

    test('reads nested JSON keys and array indices', () {
      final source = {
        'data': {
          'items': [
            {'title': 'الأول'},
            {'title': 'الثاني'},
          ],
        },
      };
      expect(VisualApiBinding.readJsonPath(source, r'$.data.items[1].title'), 'الثاني');
      expect(VisualApiBinding.readJsonPath(source, r'$.data.missing'), isNull);
      expect(VisualApiBinding.readJsonPath(source, r'$'), source);
    });

    test('round trips bindings and ignores malformed duplicate saved entries', () {
      const binding = VisualApiBinding(
        name: 'loadProfile', method: 'GET',
        url: 'https://api.example.com/profile',
        headers: {'Authorization': 'Bearer demo'},
        responsePath: r'$.data.user', targetVariable: 'profile',
      );
      final restored = VisualApiBinding.decodeList([
        binding.toJson(),
        binding.toJson(),
        'invalid',
        {'name': 'broken', 'headers': 3},
      ]);
      expect(restored, hasLength(1));
      expect(restored.single.toJson(), binding.toJson());
    });
  });

  group('VisualApiClient', () {
    late HttpServer server;
    late String endpoint;
    late String receivedMethod;
    late String receivedBody;
    late String receivedHeader;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      endpoint = 'http://127.0.0.1:${server.port}';
      receivedMethod = '';
      receivedBody = '';
      receivedHeader = '';
      server.listen((request) async {
        receivedMethod = request.method;
        receivedHeader = request.headers.value('x-client-tag') ?? '';
        receivedBody = await request.transform(utf8.decoder).join();
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/error') {
          request.response.statusCode = HttpStatus.badRequest;
          request.response.write(jsonEncode({'error': 'invalid'}));
        } else {
          request.response.write(jsonEncode({
            'data': {
              'user': {'name': 'سارة', 'active': true},
              'items': [{'count': 12}],
            },
          }));
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('executes GET and extracts Arabic string response', () async {
      final result = await const VisualApiClient().execute(
        VisualApiBinding(
          name: binding.name, method: binding.method,
          url: '$endpoint/profile', responsePath: binding.responsePath,
          targetVariable: binding.targetVariable,
        ),
        targetType: VisualVariableType.string,
        variableNames: {'name'},
      );
      expect(receivedMethod, 'GET');
      expect(result, 'سارة');
    });

    test('executes POST with JSON body and headers and converts integer', () async {
      final result = await const VisualApiClient().execute(
        VisualApiBinding(
          name: 'createItem', method: 'POST', url: '$endpoint/items',
          headers: const {'X-Client-Tag': 'bisho-test'},
          body: jsonEncode({'title': 'اختبار'}),
          responsePath: r'$.data.items[0].count', targetVariable: 'count',
        ),
        targetType: VisualVariableType.integer,
        variableNames: {'count'},
      );
      expect(receivedMethod, 'POST');
      expect(receivedHeader, 'bisho-test');
      expect(jsonDecode(receivedBody), {'title': 'اختبار'});
      expect(result, 12);
    });

    test('converts boolean response values', () async {
      final result = await const VisualApiClient().execute(
        VisualApiBinding(
          name: 'loadActive', method: 'GET', url: '$endpoint/profile',
          responsePath: r'$.data.user.active', targetVariable: 'active',
        ),
        targetType: VisualVariableType.boolean,
        variableNames: {'active'},
      );
      expect(result, isTrue);
    });

    test('reports non-success HTTP responses and missing paths', () async {
      await expectLater(
        const VisualApiClient().execute(
          VisualApiBinding(
            name: 'badRequest', method: 'GET', url: '$endpoint/error',
            responsePath: r'$.data', targetVariable: 'result',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'result'},
        ),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        const VisualApiClient().execute(
          VisualApiBinding(
            name: 'missingPath', method: 'GET', url: '$endpoint/profile',
            responsePath: r'$.data.unknown', targetVariable: 'result',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'result'},
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects unknown or incompatible target variables before network access', () async {
      await expectLater(
        const VisualApiClient().execute(
          VisualApiBinding(
            name: 'missingTarget', method: 'GET', url: '$endpoint/profile',
            responsePath: r'$.data.user.name', targetVariable: 'missing',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'existing'},
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  test('Flutter API source generator emits typed handlers and safe bounds', () {
    const binding = VisualApiBinding(
      name: 'loadProfile', method: 'GET',
      url: 'https://api.example.com/profile',
      headers: {'X-App': 'Bisho'},
      responsePath: r'$.data.user.name',
      targetVariable: 'profileName',
    );
    final source = VisualApiClient.generateDartSource(
      [binding],
      {'profileName': VisualVariableType.string},
    );
    expect(source, contains('Future<void> runVisualApi'));
    expect(source, contains('HttpClient'));
    expect(source, contains('X-App'));
    expect(source, contains(r'$.data.user.name'));
    expect(source, contains('1048576'));
    expect(source, contains("state['profileName']"));
  });

  testWidgets('designer saves and restores API bindings with the project', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('إدارة متغيرات التطبيق'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('visual_variable_name')), 'profileName');
    await tester.tap(find.byKey(const ValueKey('visual_variable_create')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('visual_api_bindings_open')));
    await tester.pumpAndSettle();
    expect(find.text('ربط البيانات وواجهات API'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('visual_api_name')), 'loadProfile');
    await tester.enterText(find.byKey(const ValueKey('visual_api_url')), 'https://api.example.com/profile');
    await tester.enterText(find.byKey(const ValueKey('visual_api_response_path')), r'$.data.user.name');
    await tester.tap(find.byKey(const ValueKey('visual_api_binding_save')));
    await tester.pumpAndSettle();
    expect(find.text('إغلاق'), findsOneWidget);
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('حفظ التصميم'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: VisualAppBuilderScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('استعادة التصميم المحفوظ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('visual_api_bindings_open')));
    await tester.pumpAndSettle();
    expect(find.text('loadProfile · GET'), findsOneWidget);
    expect(find.textContaining('https://api.example.com/profile'), findsOneWidget);
    await tester.tap(find.text('إغلاق'));
    await tester.pumpAndSettle();
  });
}
