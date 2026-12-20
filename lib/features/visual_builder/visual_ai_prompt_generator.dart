import 'dart:convert';

enum VisualAiGenerationMode { offline, cloud }

class VisualAiGenerationResult {
  const VisualAiGenerationResult({required this.title, required this.nodes, required this.variables, required this.mockEndpoints, required this.mode, required this.intent});
  final String title;
  final List<Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> variables;
  final List<Map<String, dynamic>> mockEndpoints;
  final VisualAiGenerationMode mode;
  final String intent;
  Map<String, dynamic> toJson() => {'schemaVersion': 1, 'title': title, 'mode': mode.name, 'intent': intent, 'nodes': nodes, 'variables': variables, 'mockEndpoints': mockEndpoints};
}

abstract class VisualAiCloudProvider {
  /// Implementations own transport and secret storage; keys are never embedded
  /// in this package or persisted by the Visual Designer.
  Future<Map<String, dynamic>> generateAst(String prompt, {String? apiKey});
}

class VisualAiPromptToAstEngine {
  const VisualAiPromptToAstEngine();

  Future<VisualAiGenerationResult> generateWithCloud(
    String prompt, VisualAiCloudProvider provider, {String? apiKey}
  ) async {
    final response = await provider.generateAst(prompt, apiKey: apiKey);
    final rawNodes = response['nodes'];
    if (rawNodes is! List || rawNodes.isEmpty) {
      throw const FormatException('استجابة Cloud AI لا تحتوي شجرة عناصر صالحة.');
    }
    final ids = <int>{};
    const allowed = {'column','row','container','card','listView','drawer','padding','center','expanded','heading','text','button','image','input','icon','divider','spacer','nav'};
    List<Map<String, dynamic>> validate(List raw) => raw.map((item) {
      if (item is! Map) throw const FormatException('عنصر AST غير صالح.');
      final node = Map<String, dynamic>.from(item);
      final id = (node['id'] as num?)?.toInt();
      final type = node['type']?.toString() ?? '';
      if (id == null || !ids.add(id) || !allowed.contains(type)) {
        throw const FormatException('معرّف أو نوع عنصر AST غير صالح.');
      }
      node['properties'] = Map<String, dynamic>.from((node['properties'] as Map?) ?? const {});
      node['events'] = Map<String, dynamic>.from((node['events'] as Map?) ?? const {});
      node['children'] = validate((node['children'] as List?) ?? const []);
      return node;
    }).toList();
    final nodes = validate(rawNodes);
    final endpoints = (response['mockEndpoints'] as List? ?? const [])
        .whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final variables = (response['variables'] as List? ?? const [])
        .whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return VisualAiGenerationResult(
      title: response['title']?.toString() ?? 'شاشة مولّدة',
      nodes: nodes, variables: variables, mockEndpoints: endpoints,
      mode: VisualAiGenerationMode.cloud, intent: 'cloud',
    );
  }

  VisualAiGenerationResult generate(String prompt, {int firstId = 1}) {
    final value = prompt.trim();
    if (value.isEmpty) throw const FormatException('اكتب وصف الشاشة أولاً.');
    if (value.length > 2000) throw const FormatException('وصف الشاشة طويل جداً (الحد 2000 حرف).');
    final normalized = value.toLowerCase();
    final intent = _intent(normalized);
    final title = _title(intent);
    var id = firstId;
    Map<String, dynamic> node(String type, String text, {List<Map<String, dynamic>> children = const [], Map<String, String> events = const {}, Map<String, dynamic> properties = const {}}) => {
      'schemaVersion': 1, 'id': id++, 'type': type,
      'properties': {'text': text, 'color': 0xFF1F2937, 'background': 0xFFFFFFFF, 'size': type == 'heading' ? 25 : 15, 'padding': 10, 'radius': 14, 'height': 0, 'width': 0, 'spacing': 8, 'marginHorizontal': 0, 'alignment': 'stretch', 'fontFamily': 'Cairo', ...properties},
      'events': events, 'children': children,
    };
    final children = <Map<String, dynamic>>[
      node('heading', title, properties: {'size': 25, 'color': 0xFF0F172A}),
      node('text', _subtitle(intent), properties: {'color': 0xFF64748B}),
    ];
    if (intent == 'login') {
      children.addAll([
        node('input', 'البريد الإلكتروني', properties: {'textVariable': 'email'}),
        node('input', 'كلمة المرور', properties: {'textVariable': 'password'}),
        node('button', 'تسجيل الدخول', events: {'__visualBlocks_onPressed': _event('loginSubmitted', true, 'تم تسجيل الدخول تجريبياً.')}),
        node('text', 'نسيت كلمة المرور؟'),
      ]);
    } else if (intent == 'shop') {
      children.add(node('listView', 'products', properties: {'textVariable': 'products'}, children: [
        node('card', '', children: [
          node('heading', '{{item.name}}', properties: {'textVariable': 'item.name'}),
          node('text', '{{item.price}}', properties: {'textVariable': 'item.price'}),
          node('button', 'إضافة إلى السلة', events: {'__visualBlocks_onPressed': _event('cartCount', 1, 'تمت إضافة المنتج إلى السلة.', endpointId: 'ai_shop')}),
        ]),
      ]));
      children.add(node('button', 'عرض السلة', events: {'__visualBlocks_onPressed': _event('cartOpened', true, 'تم فتح السلة.')}));
    } else if (intent == 'profile') {
      children.addAll([
        node('icon', 'person', properties: {'iconName': 'person', 'size': 42}),
        node('heading', '{{user.name}}', properties: {'textVariable': 'user.name'}),
        node('text', '{{user.email}}', properties: {'textVariable': 'user.email'}),
        node('button', 'حفظ التعديلات', events: {'__visualBlocks_onPressed': _event('profileSaved', true, 'تم حفظ الملف الشخصي.', endpointId: 'ai_profile')}),
      ]);
    } else if (intent == 'stats') {
      children.addAll([
        node('card', 'إجمالي المستخدمين', children: [node('heading', '{{stats.users}}', properties: {'textVariable': 'stats.users'})]),
        node('card', 'الطلبات', children: [node('heading', '{{stats.orders}}', properties: {'textVariable': 'stats.orders'})]),
        node('button', 'تحديث الإحصائيات', events: {'__visualBlocks_onPressed': _event('statsRefreshed', true, 'تم تحديث المؤشرات.', endpointId: 'ai_stats')}),
      ]);
    } else if (intent == 'tasks') {
      children.add(node('listView', '', children: [
        node('row', '', children: [node('text', 'مراجعة المهام اليومية'), node('button', 'تم', events: {'__visualBlocks_onPressed': _event('taskCompleted', true, 'تم تحديث حالة المهمة.')})]),
        node('row', '', children: [node('text', 'إعداد خطة العمل'), node('button', 'تم', events: {'__visualBlocks_onPressed': _event('taskCompleted', true, 'تم تحديث حالة المهمة.')})]),
      ]));
      children.add(node('button', 'إضافة مهمة', events: {'__visualBlocks_onPressed': _event('taskAdded', true, 'تمت إضافة مهمة جديدة.')}));
    } else {
      children.addAll([
        node('text', value, properties: {'color': 0xFF475569}),
        node('button', 'متابعة', events: {'__visualBlocks_onPressed': _event('continued', true, 'تم تنفيذ الإجراء.')}),
      ]);
    }
    final endpointData = switch (intent) {
      'shop' => {'products': [{'name': 'سماعات لاسلكية', 'price': '25 ر.س'}, {'name': 'ساعة ذكية', 'price': '40 ر.س'}]},
      'profile' => {'user': {'name': 'مستخدم Bisho', 'email': 'user@example.com'}},
      'stats' => {'stats': {'users': 1284, 'orders': 348}},
      _ => {'ok': true},
    };
    final endpoint = {'id': 'ai_$intent', 'name': 'بيانات $title', 'method': 'GET', 'path': '/mock/$intent', 'delayMs': 150, 'successStatus': 200, 'successJson': jsonEncode(endpointData), 'errorStatus': 500, 'errorMessage': 'تعذر تحميل البيانات'};
    final variables = switch (intent) {
      'login' => [{'name': 'loginSubmitted', 'type': 'bool', 'value': 'false'}, {'name': 'email', 'type': 'String', 'value': ''}, {'name': 'password', 'type': 'String', 'value': ''}],
      'shop' => [{'name': 'cartCount', 'type': 'int', 'value': '0'}],
      'profile' => [{'name': 'profileSaved', 'type': 'bool', 'value': 'false'}],
      'stats' => [{'name': 'statsRefreshed', 'type': 'bool', 'value': 'false'}],
      'tasks' => [{'name': 'taskCompleted', 'type': 'bool', 'value': 'false'}, {'name': 'taskAdded', 'type': 'bool', 'value': 'false'}],
      _ => [{'name': 'continued', 'type': 'bool', 'value': 'false'}],
    };
    return VisualAiGenerationResult(title: title, nodes: [node('column', '', children: children, properties: {'spacing': 12, 'padding': 16})], variables: variables, mockEndpoints: [endpoint], mode: VisualAiGenerationMode.offline, intent: intent);
  }
  String _intent(String text) {
    if (_has(text, ['login','sign in','تسجيل الدخول','دخول','كلمة المرور'])) return 'login';
    if (_has(text, ['shop','store','product','cart','متجر','منتج','السلة','التسوق'])) return 'shop';
    if (_has(text, ['profile','account','ملف شخصي','الملف الشخصي','حسابي'])) return 'profile';
    if (_has(text, ['stat','analytics','dashboard','إحصائيات','احصائيات','لوحة التحكم'])) return 'stats';
    if (_has(text, ['task','todo','مهام','مهمة','قائمة مهام'])) return 'tasks';
    return 'custom';
  }
  bool _has(String text, List<String> words) => words.any(text.contains);
  String _title(String intent) => switch (intent) {
    'login' => 'تسجيل الدخول', 'shop' => 'متجر المنتجات', 'profile' => 'الملف الشخصي',
    'stats' => 'لوحة الإحصائيات', 'tasks' => 'قائمة المهام', _ => 'شاشة جديدة',
  };
  String _subtitle(String intent) => switch (intent) {
    'login' => 'أدخل بياناتك للوصول إلى حسابك.', 'shop' => 'اكتشف المنتجات وأضف ما يعجبك إلى السلة.',
    'profile' => 'معلومات حسابك وإعداداته.', 'stats' => 'نظرة سريعة على مؤشرات الأداء.',
    'tasks' => 'نظّم أعمالك وتابع إنجازك.', _ => 'واجهة مولّدة من وصفك النصي.',
  };
  String _event(String variable, Object value, String message, {String? endpointId}) => jsonEncode([
    if (endpointId != null) {
      'id': 'ai-await-$endpointId', 'type': 'await',
      'inputs': {'endpointId': endpointId, 'resultVariable': 'aiResponse', 'errorVariable': 'aiError', 'expression': 'Future<void>.value()'},
      'loadingBlocks': [{'id': 'ai-loading', 'type': 'showMessage', 'inputs': {'message': 'جار تحميل البيانات...'}}],
      'successChildren': [{'id': 'ai-set', 'type': 'setVariable', 'inputs': {'name': variable, 'expression': {'type': 'literal', 'inputs': {'value': value}}}}, {'id': 'ai-success', 'type': 'showMessage', 'inputs': {'message': message}}],
      'successBlocks': [{'id': 'ai-set-export', 'type': 'setVariable', 'inputs': {'name': variable, 'expression': {'type': 'literal', 'inputs': {'value': value}}}}, {'id': 'ai-success-export', 'type': 'showMessage', 'inputs': {'message': message}}],
      'errorChildren': [{'id': 'ai-error', 'type': 'showMessage', 'inputs': {'message': 'تعذر تحميل البيانات.'}}],
      'errorBlocks': [{'id': 'ai-error-export', 'type': 'showMessage', 'inputs': {'message': 'تعذر تحميل البيانات.'}}],
    } else {
      'id': 'ai-action', 'type': 'setVariable',
      'inputs': {'name': variable, 'expression': {'type': 'literal', 'inputs': {'value': value}}},
      'next': {'id': 'ai-message', 'type': 'showMessage', 'inputs': {'message': message}},
    },
  ]);
}
