import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_data_binding_runtime.dart';

VisualMockEndpoint endpoint({int delayMs = 8}) => VisualMockEndpoint(
  id: 'users', name: 'Users', method: 'GET', path: '/users',
  delayMs: delayMs, successStatus: 200,
  successJson: '{"user":{"name":"سارة","age":27},"products":[{"name":"قلم","price":5},{"name":"دفتر","price":12}]}',
  errorStatus: 500, errorMessage: 'تعذر تحميل البيانات',
);

void main() {
  group('Mock API simulator', () {
    test('emits Loading then Success 200 with custom JSON after configured delay', () async {
      final states = <VisualMockApiState>[];
      final result = await VisualMockApiSimulator().execute(
        endpoint(delayMs: 12), succeed: true,
        onLoading: (loading) => states.add(loading.state),
      );
      states.add(result.state);
      expect(states, [VisualMockApiState.loading, VisualMockApiState.success]);
      expect(result.statusCode, 200);
      expect((result.data as Map)['user']['name'], 'سارة');
      expect(result.durationMs, greaterThanOrEqualTo(8));
    });

    test('emits Loading then configured 400/500 error without a network request', () async {
      final states = <VisualMockApiState>[];
      final result = await VisualMockApiSimulator().execute(
        endpoint(delayMs: 0), succeed: false,
        onLoading: (loading) => states.add(loading.state),
      );
      states.add(result.state);
      expect(states, [VisualMockApiState.loading, VisualMockApiState.error]);
      expect(result.statusCode, 500);
      expect(result.errorMessage, 'تعذر تحميل البيانات');
      expect(result.data, isNull);
    });

    test('supports the configurable HTTP 400 error state', () async {
      final custom = VisualMockEndpoint.fromJson({
        ...endpoint(delayMs: 0).toJson(),
        'errorStatus': 400,
        'errorMessage': 'Bad request payload',
      });
      final result = await VisualMockApiSimulator().execute(custom, succeed: false);
      expect(result.state, VisualMockApiState.error);
      expect(result.statusCode, 400);
      expect(result.errorMessage, 'Bad request payload');
    });

    test('validates JSON and rejects remote endpoint URLs', () {
      expect(() => VisualMockEndpoint.fromJson({
        ...endpoint().toJson(), 'successJson': '{invalid',
      }), throwsFormatException);
      expect(() => VisualMockEndpoint.fromJson({
        ...endpoint().toJson(), 'path': 'https://example.com/users',
      }), throwsFormatException);
    });
  });

  group('Visual data binding', () {
    final resolver = const VisualDataBindingResolver();
    final data = {
      'user': {'name': 'سارة', 'age': 27},
      'products': [
        {'name': 'قلم', 'price': 5},
        {'name': 'دفتر', 'price': 12},
      ],
    };

    test('resolves nested paths and interpolates text placeholders', () {
      expect(resolver.resolvePath(data, '{{user.name}}'), 'سارة');
      expect(resolver.interpolate('أهلاً {{user.name}}، عمرك {{user.age}}', data), 'أهلاً سارة، عمرك 27');
      expect(resolver.resolvePath(data, 'products[1].price'), 12);
    });

    test('expands a JSON collection for repeated List item templates', () {
      final items = resolver.expandList(data, '{{products}}');
      expect(items, hasLength(2));
      expect(resolver.interpolate('{{item.name}} - {{item.price}}', data, scope: {'item': items.first}), 'قلم - 5');
      expect(resolver.interpolate('{{item.name}}', data, scope: {'item': items.last}), 'دفتر');
    });
  });

  group('Async AST integration', () {
    test('routes Loading and Success through async success branch and binds response variable', () async {
      final states = <VisualMockApiState>[];
      final execution = await VisualMockApiAstExecutor().execute([
        {
          'type': 'await',
          'inputs': {'endpointId': 'users', 'resultVariable': 'apiResponse', 'errorVariable': 'apiError'},
          'loadingBlocks': [
            {'type': 'showMessage', 'inputs': {'message': 'جار التحميل'}},
          ],
          'successChildren': [
            {'type': 'setVariable', 'inputs': {'name': 'loadedName', 'expression': 'سارة'}},
            {'type': 'showMessage', 'inputs': {'message': 'تم تحميل المستخدم'}},
          ],
          'errorChildren': [
            {'type': 'showMessage', 'inputs': {'message': 'فشل الطلب'}},
          ],
        },
      ], endpoints: {'users': endpoint(delayMs: 0)}, onState: (_, result) => states.add(result.state));

      expect(states, [VisualMockApiState.loading, VisualMockApiState.success]);
      expect(execution.states, states);
      expect(execution.runtimeResult.variables['apiResponse'], isA<Map>());
      expect((execution.runtimeResult.variables['apiResponse'] as Map)['user']['name'], 'سارة');
      expect(execution.runtimeResult.variables['loadedName'], 'سارة');
      expect(execution.runtimeResult.messages, ['جار التحميل', 'تم تحميل المستخدم']);
    });

    test('routes mock Error 400/500 through async error branch', () async {
      final execution = await VisualMockApiAstExecutor().execute([
        {
          'type': 'await',
          'inputs': {'endpointId': 'users', 'mockState': 'error', 'resultVariable': 'response', 'errorVariable': 'apiError'},
          'loadingBlocks': [{'type': 'showMessage', 'inputs': {'message': 'جار التحميل'}}],
          'successChildren': [{'type': 'showMessage', 'inputs': {'message': 'unexpected success'}}],
          'errorChildren': [{'type': 'showMessage', 'inputs': {'message': 'تم تنفيذ فرع الخطأ'}}],
        },
      ], endpoints: {'users': endpoint(delayMs: 0)});

      expect(execution.states, [VisualMockApiState.loading, VisualMockApiState.error]);
      expect(execution.apiResults['users']?.statusCode, 500);
      expect(execution.runtimeResult.variables['apiError'], 'تعذر تحميل البيانات');
      expect(execution.runtimeResult.variables.containsKey('response'), isFalse);
      expect(execution.runtimeResult.messages, ['جار التحميل', 'تم تنفيذ فرع الخطأ']);
    });

    test('missing endpoint safely routes to error branch', () async {
      final execution = await VisualMockApiAstExecutor().execute([
        {
          'type': 'await',
          'inputs': {'endpointId': 'missing', 'errorVariable': 'error'},
          'errorChildren': [{'type': 'showMessage', 'inputs': {'message': 'endpoint missing'}}],
        },
      ], endpoints: {});
      expect(execution.apiResults['missing']?.statusCode, 404);
      expect(execution.runtimeResult.messages, ['endpoint missing']);
    });
  });
}
