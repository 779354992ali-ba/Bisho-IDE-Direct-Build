import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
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
    test('executes GET and extracts Arabic string response', () async {
      var receivedMethod = '';
      final client = http_testing.MockClient((request) async {
        receivedMethod = request.method;
        return http.Response(
          jsonEncode({'data': {'user': {'name': 'سارة'}}}),
          HttpStatus.ok,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);
      final result = await VisualApiClient(client: client).execute(
        VisualApiBinding(
          name: 'loadName', method: 'GET', url: 'https://api.example.com/profile',
          responsePath: r'$.data.user.name', targetVariable: 'name',
        ),
        targetType: VisualVariableType.string,
        variableNames: {'name'},
      );
      expect(receivedMethod, 'GET');
      expect(result, 'سارة');
    });

    test('executes POST with JSON body and headers and converts integer', () async {
      var receivedMethod = '';
      var receivedHeader = '';
      var receivedBody = '';
      final client = http_testing.MockClient((request) async {
        receivedMethod = request.method;
        receivedHeader = request.headers['X-Client-Tag'] ?? '';
        receivedBody = request.body;
        return http.Response(
          jsonEncode({'data': {'items': [{'count': 12}]}}),
          HttpStatus.ok,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);
      final result = await VisualApiClient(client: client).execute(
        VisualApiBinding(
          name: 'createItem', method: 'POST', url: 'https://api.example.com/items',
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
      final client = http_testing.MockClient((request) async => http.Response(
        jsonEncode({'data': {'user': {'active': true}}}),
        HttpStatus.ok,
        headers: {'content-type': 'application/json'},
      ));
      addTearDown(client.close);
      final result = await VisualApiClient(client: client).execute(
        const VisualApiBinding(
          name: 'loadActive', method: 'GET', url: 'https://api.example.com/profile',
          responsePath: r'$.data.user.active', targetVariable: 'active',
        ),
        targetType: VisualVariableType.boolean,
        variableNames: {'active'},
      );
      expect(result, isTrue);
    });

    test('reports non-success HTTP responses and missing paths', () async {
      final client = http_testing.MockClient((request) async {
        if (request.url.path == '/error') {
          return http.Response('{"error":"invalid"}', HttpStatus.badRequest);
        }
        return http.Response('{"data":{}}', HttpStatus.ok);
      });
      addTearDown(client.close);
      await expectLater(
        VisualApiClient(client: client).execute(
          const VisualApiBinding(
            name: 'badRequest', method: 'GET', url: 'https://api.example.com/error',
            responsePath: r'$.data', targetVariable: 'result',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'result'},
        ),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        VisualApiClient(client: client).execute(
          const VisualApiBinding(
            name: 'missingPath', method: 'GET', url: 'https://api.example.com/profile',
            responsePath: r'$.data.unknown', targetVariable: 'result',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'result'},
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects unknown target variables before making a request', () async {
      var requestCount = 0;
      final client = http_testing.MockClient((request) async {
        requestCount++;
        return http.Response('{}', HttpStatus.ok);
      });
      addTearDown(client.close);
      await expectLater(
        VisualApiClient(client: client).execute(
          const VisualApiBinding(
            name: 'missingTarget', method: 'GET', url: 'https://api.example.com/profile',
            responsePath: r'$.data.user.name', targetVariable: 'missing',
          ),
          targetType: VisualVariableType.string,
          variableNames: {'existing'},
        ),
        throwsA(isA<FormatException>()),
      );
      expect(requestCount, 0);
    });
  });


  test('all non-Flutter export targets receive native REST clients', () {
    const binding = VisualApiBinding(
      name: 'loadProfile',
      method: 'POST',
      url: 'https://api.example.com/profile',
      headers: {'X-App': 'Bisho'},
      body: '{"active":true}',
      responsePath: r'$.data.users[0].active',
      targetVariable: 'isActive',
    );
    final types = {'isActive': VisualVariableType.boolean};

    final javascript = VisualApiClient.generateJavaScriptSource([binding], types);
    expect(javascript, contains('export async function runVisualApi'));
    expect(javascript, contains('AbortController'));
    expect(javascript, contains('X-App'));
    expect(javascript, contains('isActive'));
    expect(javascript, contains('1048576'));

    final swift = VisualApiClient.generateSwiftSource([binding], types);
    expect(swift, contains('URLSession.shared.data(for: request)'));
    expect(swift, contains('VisualApiClient'));
    expect(swift, contains('isActive'));
    expect(swift, contains('CFBooleanGetTypeID'));

    final kotlin = VisualApiClient.generateKotlinSource([binding], types);
    expect(kotlin, contains('HttpURLConnection'));
    expect(kotlin, contains('withContext(Dispatchers.IO)'));
    expect(kotlin, contains('isActive'));
    expect(kotlin, contains('1_048_576'));
    expect(kotlin, contains('X-App'));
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
    expect(source, contains('http.Client'));
    expect(source, contains('X-App'));
    expect(source, contains(r'$.data.user.name'));
    expect(source, contains('1048576'));
    expect(source, contains('state["profileName"]'));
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
    expect(find.text('ربط البيانات وواجهات API'), findsNothing);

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
