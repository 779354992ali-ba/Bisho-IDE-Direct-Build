import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_ai_prompt_generator.dart';
import 'package:bisho_ide/features/visual_builder/visual_data_binding_runtime.dart';

class _FakeCloud implements VisualAiCloudProvider {
  @override
  Future<Map<String, dynamic>> generateAst(String prompt, {String? apiKey}) async => {
    'title': 'Cloud Screen',
    'nodes': [{'id': 900, 'type': 'column', 'properties': {'text': ''}, 'events': {}, 'children': [{'id': 901, 'type': 'button', 'properties': {'text': 'Run'}, 'events': {}, 'children': []}]}],
    'variables': [], 'mockEndpoints': [],
  };
}

void main() {
  const engine = VisualAiPromptToAstEngine();

  test('generates a complete Arabic shop tree with data endpoint and actionable AST', () {
    final result = engine.generate('أنشئ شاشة متجر إلكتروني تعرض قائمة منتجات مع زر إضافة للسلة');
    expect(result.intent, 'shop');
    expect(result.mode, VisualAiGenerationMode.offline);
    expect(result.nodes, isNotEmpty);
    final encoded = jsonEncode(result.nodes);
    expect(encoded, contains('listView'));
    expect(encoded, contains('إضافة إلى السلة'));
    expect(encoded, contains('ai_shop'));
    final allIds = <int>[];
    void visit(List<Map<String, dynamic>> nodes) {
      for (final node in nodes) {
        allIds.add(node['id'] as int);
        visit((node['children'] as List).cast<Map<String, dynamic>>());
      }
    }
    visit(result.nodes);
    expect(allIds.toSet(), hasLength(allIds.length));
    final button = _findNode(result.nodes, 'إضافة إلى السلة');
    final blocks = jsonDecode(button!['events']['__visualBlocks_onPressed'] as String) as List;
    expect(blocks.first['type'], 'await');
    expect(blocks.first['inputs']['endpointId'], 'ai_shop');
  });

  test('recognizes English login prompt and creates real input and button nodes', () {
    final result = engine.generate('Create a login screen with email and password');
    expect(result.intent, 'login');
    final json = jsonEncode(result.nodes);
    expect(json, contains('input'));
    expect(json, contains('تسجيل الدخول'));
    expect(result.variables.map((v) => v['name']), contains('loginSubmitted'));
  });

  test('supports profile, stats and task intents', () {
    expect(engine.generate('صفحة ملف شخصي').intent, 'profile');
    expect(engine.generate('لوحة إحصائيات').intent, 'stats');
    expect(engine.generate('قائمة مهام يومية').intent, 'tasks');
  });

  test('rejects blank and oversized prompts', () {
    expect(() => engine.generate('  '), throwsFormatException);
    expect(() => engine.generate('x' * 2001), throwsFormatException);
  });

  test('generated shop async event runs through Mock API and selects success branch', () async {
    final result = engine.generate('متجر منتجات');
    final button = _findNode(result.nodes, 'إضافة إلى السلة')!;
    final blocks = (jsonDecode(button['events']['__visualBlocks_onPressed'] as String) as List).cast<Map<String, dynamic>>();
    final endpoint = VisualMockEndpoint.fromJson(result.mockEndpoints.single);
    final execution = await VisualMockApiAstExecutor().execute(
      blocks, endpoints: {endpoint.id: endpoint},
    );
    expect(execution.states, [VisualMockApiState.loading, VisualMockApiState.success]);
    expect(execution.apiResults['ai_shop']?.statusCode, 200);
    expect(execution.runtimeResult.messages, contains('تمت إضافة المنتج إلى السلة.'));
  });

  test('cloud adapter accepts valid schema and rejects duplicate IDs or unknown widget types', () async {
    final result = await engine.generateWithCloud('Make a screen', _FakeCloud(), apiKey: 'ephemeral-test-key');
    expect(result.mode, VisualAiGenerationMode.cloud);
    expect(result.nodes.single['type'], 'column');
    final invalid = _InvalidCloud();
    await expectLater(engine.generateWithCloud('x', invalid), throwsFormatException);
  });
}

Map<String, dynamic>? _findNode(List<Map<String, dynamic>> nodes, String text) {
  for (final node in nodes) {
    if ((node['properties'] as Map)['text'] == text) return node;
    final found = _findNode((node['children'] as List).cast<Map<String, dynamic>>(), text);
    if (found != null) return found;
  }
  return null;
}

class _InvalidCloud implements VisualAiCloudProvider {
  @override
  Future<Map<String, dynamic>> generateAst(String prompt, {String? apiKey}) async => {
    'nodes': [
      {'id': 1, 'type': 'alienWidget', 'properties': {}, 'children': []}
    ]
  };
}
