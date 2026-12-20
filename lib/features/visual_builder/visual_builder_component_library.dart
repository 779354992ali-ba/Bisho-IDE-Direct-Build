import 'dart:convert';

class VisualComponentInstance {
  const VisualComponentInstance({required this.nodes, required this.nextNodeId, required this.variables});
  final List<Map<String, dynamic>> nodes;
  final int nextNodeId;
  final List<Map<String, dynamic>> variables;
}

/// Versioned JSON component storage, validation, ID remapping and six editable templates.
class VisualBuilderComponentLibrary {
  VisualBuilderComponentLibrary._();
  static const format = 'bisho-visual-component';
  static const schemaVersion = 1;
  static const storageKey = 'bisho_visual_builder_components_v2';
  static const legacyStorageKey = 'bisho_visual_builder_widgets';

  static String encodeComponent({required String name, required List<Map<String, dynamic>> nodes,
    List<Map<String, dynamic>> variables = const [], String description = ''}) {
    if (name.trim().isEmpty || nodes.isEmpty) throw const FormatException('Component name and nodes are required.');
    final value = <String, dynamic>{
      'format': format, 'schemaVersion': schemaVersion, 'id': 'component-' + name.hashCode.toString(),
      'name': name.trim(), 'description': description, 'nodes': nodes,
      'variables': _referencedVariables(nodes, variables),
    };
    validateComponent(value);
    return const JsonEncoder.withIndent('  ').convert(value);
  }

  static Map<String, dynamic> decodeComponent(String encoded) {
    final raw = jsonDecode(encoded);
    if (raw is! Map) throw const FormatException('Component JSON must be an object.');
    final value = Map<String, dynamic>.from(raw);
    if (value['format'] == null && value['nodes'] is List) {
      value['format'] = format;
      value['schemaVersion'] = schemaVersion;
      value['id'] ??= 'legacy-component';
      value['description'] ??= '';
      value['variables'] ??= <dynamic>[];
    }
    validateComponent(value);
    return value;
  }

  static void validateComponent(Map<String, dynamic> value) {
    if (value['format'] != format || value['schemaVersion'] != schemaVersion) {
      throw const FormatException('Unsupported visual component format or schema.');
    }
    if ((value['name']?.toString() ?? '').trim().isEmpty) throw const FormatException('Component name is required.');
    final roots = value['nodes'];
    if (roots is! List || roots.isEmpty || roots.length > 500) throw const FormatException('Component must contain 1–500 root nodes.');
    final ids = <int>{};
    var count = 0;
    void visit(Object? raw, int depth) {
      if (depth > 64 || raw is! Map || ++count > 2000) throw const FormatException('Invalid component tree or nesting limit exceeded.');
      final id = (raw['id'] as num?)?.toInt();
      if (id == null || id <= 0 || !ids.add(id)) throw const FormatException('Component node IDs must be positive and unique.');
      final children = raw['children'];
      if (children != null && children is! List) throw const FormatException('Component children must be a list.');
      for (final child in (children as List? ?? const [])) { visit(child, depth + 1); }
    }
    for (final node in roots) { visit(node, 0); }
    if (value['variables'] != null && value['variables'] is! List) throw const FormatException('Component variables must be a list.');
  }

  static List<Map<String, dynamic>> readStored(String? currentJson, {String? legacyJson}) {
    final source = (currentJson?.trim().isNotEmpty ?? false) ? currentJson : legacyJson;
    if (source == null || source.trim().isEmpty) return <Map<String, dynamic>>[];
    final raw = jsonDecode(source);
    if (raw is! List) throw const FormatException('Component library JSON must be a list.');
    return raw.map((entry) {
      if (entry is String) return decodeComponent(entry);
      if (entry is Map) return decodeComponent(jsonEncode(entry));
      throw const FormatException('Invalid component library entry.');
    }).toList();
  }

  static String writeStored(List<Map<String, dynamic>> values) {
    for (final value in values) { validateComponent(value); }
    return const JsonEncoder.withIndent('  ').convert(values);
  }

  static VisualComponentInstance instantiate(Map<String, dynamic> component,
      {required int firstNodeId, required int blockIdSeed}) {
    validateComponent(component);
    final idMap = <String, int>{};
    var nextNode = firstNodeId;
    void collect(Object? raw) {
      if (raw is! Map) return;
      idMap[raw['id'].toString()] = nextNode++;
      for (final child in (raw['children'] as List? ?? const [])) { collect(child); }
    }
    for (final node in component['nodes'] as List) { collect(node); }
    final vars = (component['variables'] as List? ?? const []).whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e)).toList();
    final variableMap = <String, String>{};
    for (final item in vars) {
      final name = item['name']?.toString() ?? '';
      if (name.isNotEmpty) variableMap[name] = name + '_component_' + firstNodeId.toString();
    }
    var nextBlock = blockIdSeed;
    String rewrite(String value) {
      var result = value;
      for (final entry in variableMap.entries) {
        result = result.replaceAll(RegExp('\\b' + RegExp.escape(entry.key) + '\\b'), entry.value);
      }
      return result;
    }
    Map<String, dynamic> cloneBlock(Map raw) {
      final block = Map<String, dynamic>.from(raw);
      if (block['id'] != null) block['id'] = 'component-block-' + (nextBlock++).toString();
      final inputsRaw = block['inputs'];
      if (inputsRaw is Map) {
        final inputs = Map<String, dynamic>.from(inputsRaw);
        final type = block['type']?.toString();
        if ((type == 'setVariable' || type == 'getVariable') && inputs['name'] != null) {
          final old = inputs['name'].toString();
          inputs['name'] = variableMap[old] ?? (old + '_component_' + firstNodeId.toString());
        }
        if (inputs['targetNodeId'] != null) {
          inputs['targetNodeId'] = idMap[inputs['targetNodeId'].toString()] ?? inputs['targetNodeId'];
        }
        for (final key in ['expression', 'condition', 'initializer', 'update', 'iterable']) {
          if (inputs[key] is String) inputs[key] = rewrite(inputs[key] as String);
          if (inputs[key] is Map) inputs[key] = cloneBlock(inputs[key] as Map);
        }
        for (final key in ['elseBlocks', 'successBlocks', 'errorBlocks', 'catchBlocks']) {
          if (inputs[key] is List) inputs[key] = (inputs[key] as List).whereType<Map>().map(cloneBlock).toList();
        }
        block['inputs'] = inputs;
      }
      for (final key in ['children', 'elseChildren', 'successChildren', 'errorChildren', 'catchChildren',
        'elseBlocks', 'successBlocks', 'errorBlocks', 'catchBlocks']) {
        if (block[key] is List) block[key] = (block[key] as List).whereType<Map>().map(cloneBlock).toList();
      }
      for (final key in ['elseIf', 'elseIfBranches']) {
        if (block[key] is List) {
          block[key] = (block[key] as List).whereType<Map>().map((rawBranch) {
            final branch = Map<String, dynamic>.from(rawBranch);
            branch['id'] = 'component-branch-' + (nextBlock++).toString();
            if (branch['condition'] is Map) branch['condition'] = cloneBlock(branch['condition'] as Map);
            if (branch['condition'] is String) branch['condition'] = rewrite(branch['condition'] as String);
            if (branch['children'] is List) branch['children'] = (branch['children'] as List).whereType<Map>().map(cloneBlock).toList();
            return branch;
          }).toList();
        }
      }
      if (block['next'] is Map) block['next'] = cloneBlock(block['next'] as Map);
      return block;
    }
    Map<String, dynamic> cloneNode(Map raw) {
      final node = Map<String, dynamic>.from(raw);
      node['id'] = idMap[raw['id'].toString()]!;
      final props = Map<String, dynamic>.from((node['properties'] as Map?) ?? const {});
      for (final key in ['textVariable', 'visibilityVariable']) {
        final old = props[key]?.toString();
        if (old != null && old.isNotEmpty) props[key] = variableMap[old] ?? (old + '_component_' + firstNodeId.toString());
      }
      props['actionTargetPageId'] = null;
      node['properties'] = props;
      final events = Map<String, dynamic>.from((node['events'] as Map?) ?? const {});
      for (final entry in events.entries.toList()) {
        if (entry.key.startsWith('__visualBlocks_')) {
          final decoded = jsonDecode(entry.value.toString());
          if (decoded is List) events[entry.key] = jsonEncode(decoded.whereType<Map>().map(cloneBlock).toList());
        } else {
          events[entry.key] = rewrite(entry.value.toString());
        }
      }
      node['events'] = events;
      node['children'] = (node['children'] as List? ?? const []).whereType<Map>().map(cloneNode).toList();
      return node;
    }
    final nodes = (component['nodes'] as List).whereType<Map>().map(cloneNode).toList();
    final renamedVariables = vars.map((item) => <String, dynamic>{
      ...item,
      'name': variableMap[item['name']?.toString()] ?? item['name'],
    }).toList();
    return VisualComponentInstance(nodes: nodes, nextNodeId: nextNode, variables: renamedVariables);
  }

  static List<Map<String, dynamic>> _referencedVariables(List<Map<String, dynamic>> nodes, List<Map<String, dynamic>> variables) {
    final names = <String>{};
    void scan(Object? raw) {
      if (raw is List) { for (final item in raw) { scan(item); } }
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        final props = map['properties'];
        if (props is Map) for (final key in ['textVariable', 'visibilityVariable']) {
          final name = props[key]?.toString(); if (name != null && name.isNotEmpty) names.add(name);
        }
        final inputs = map['inputs'];
        if (inputs is Map && (map['type'] == 'setVariable' || map['type'] == 'getVariable')) {
          final name = inputs['name']?.toString(); if (name != null && name.isNotEmpty) names.add(name);
        }
        final events = map['events'];
        if (events is Map) for (final value in events.values) {
          if (value is String) { try { scan(jsonDecode(value)); } catch (_) {} }
        }
        for (final value in map.values) { scan(value); }
      }
    }
    scan(nodes);
    return variables.where((v) => names.contains(v['name']?.toString())).map((v) => Map<String, dynamic>.from(v)).toList();
  }

  static Map<String, dynamic> _node(int id, String type, String text, {
    List<Map<String, dynamic>> children = const [], Map<String, String> events = const {},
    Map<String, dynamic> properties = const {}}) => {
      'schemaVersion': 1, 'id': id, 'type': type,
      'properties': {
        'text': text, 'color': 0xFF1F2937, 'background': 0xFFFFFFFF, 'size': 16,
        'padding': 12, 'radius': 14, 'height': 0, 'width': 0, 'spacing': 8,
        'marginHorizontal': 0, 'alignment': 'stretch', 'fontFamily': 'Cairo',
        'textVariable': null, 'visibilityVariable': null, 'assetImage': null,
        'iconName': 'star', 'actionTargetPageId': null, ...properties,
      },
      'events': events, 'children': children,
    };

  static Map<String, String> _action(int id, String message, {String? variable, Object? value}) {
    final blocks = <Map<String, dynamic>>[];
    if (variable != null) blocks.add({'id': 'template-' + id.toString() + '-set', 'type': 'setVariable',
      'inputs': {'name': variable, 'expression': value}, 'children': <dynamic>[]});
    blocks.add({'id': 'template-' + id.toString() + '-message', 'type': 'showMessage',
      'inputs': {'message': message}, 'children': <dynamic>[]});
    return {'__visualBlocks_onPressed': jsonEncode(blocks)};
  }

  static Map<String, dynamic>? template(String key) {
    for (final item in templates) {
      if (item['key'] == key) return Map<String, dynamic>.from(item);
    }
    return null;
  }

  static List<Map<String, dynamic>> get templates => [
    {'key': 'login', 'title': 'تسجيل الدخول', 'description': 'دخول مع حقول وأحداث تحقق تجريبية.', 'nodes': [
      _node(1, 'column', '', children: [
        _node(2, 'heading', 'مرحباً بعودتك', properties: {'size': 28, 'color': 0xFF1D4ED8}),
        _node(3, 'text', 'سجّل الدخول للمتابعة إلى حسابك.'),
        _node(4, 'input', 'البريد الإلكتروني', properties: {'height': 58}),
        _node(5, 'input', 'كلمة المرور', properties: {'height': 58}),
        _node(6, 'button', 'تسجيل الدخول', events: _action(6, 'تم التحقق التجريبي من بيانات الدخول.', variable: 'loginStatus', value: true)),
        _node(7, 'text', 'نسيت كلمة المرور؟'),
        _node(8, 'container', '', properties: {'height': 72}, children: [
          _node(9, 'column', '', children: [
            _node(10, 'expanded', '', children: [_node(11, 'text', 'إنشاء حساب جديد')]),
          ]),
        ]),
      ])]},
    {'key': 'profile', 'title': 'الملف الشخصي', 'description': 'بطاقة مستخدم وأحداث حفظ قابلة للتعديل.', 'nodes': [
      _node(20, 'column', '', children: [
        _node(21, 'heading', 'ملفي الشخصي', properties: {'size': 26}),
        _node(22, 'container', '', properties: {'height': 180, 'background': 0xFFEFF6FF}, children: [
          _node(23, 'expanded', '', children: [
            _node(24, 'icon', 'person', properties: {'iconName': 'person', 'size': 38}),
            _node(25, 'heading', 'مستخدم Bisho', properties: {'size': 20}),
            _node(26, 'text', 'مطور تطبيقات · عضو منذ 2026'),
          ])]),
        _node(27, 'text', 'البريد الإلكتروني: user@example.com'),
        _node(28, 'button', 'حفظ التعديلات', events: _action(28, 'تم حفظ الملف الشخصي محلياً في المعاينة.', variable: 'profileSaved', value: true)),
      ])]},
    {'key': 'products', 'title': 'قائمة المنتجات', 'description': 'بطاقات منتجات مرنة وأحداث إضافة للسلة.', 'nodes': [
      _node(40, 'column', '', children: [
        _node(41, 'heading', 'اكتشف المنتجات', properties: {'size': 25}),
        _node(42, 'text', 'منتجات مختارة وعروض مميزة.'),
        _node(43, 'container', '', properties: {'height': 154, 'background': 0xFFF8FAFC}, children: [
          _node(44, 'expanded', '', children: [
            _node(45, 'heading', 'سماعات لاسلكية', properties: {'size': 18}),
            _node(46, 'text', 'صوت نقي وبطارية تدوم طويلاً'),
            _node(47, 'button', 'إضافة إلى السلة', events: _action(47, 'تمت إضافة السماعات إلى السلة.', variable: 'cartLastAdded', value: 'سماعات لاسلكية')),
          ])]),
        _node(48, 'container', '', properties: {'height': 154, 'background': 0xFFF8FAFC}, children: [
          _node(49, 'expanded', '', children: [
            _node(50, 'heading', 'ساعة ذكية', properties: {'size': 18}),
            _node(51, 'text', 'متابعة النشاط والإشعارات'),
            _node(52, 'button', 'إضافة إلى السلة', events: _action(52, 'تمت إضافة الساعة الذكية إلى السلة.', variable: 'cartLastAdded', value: 'ساعة ذكية')),
          ])]),
      ])]},
    {'key': 'settings', 'title': 'الإعدادات', 'description': 'تفضيلات الحساب والتطبيق بأحداث تبديل.', 'nodes': [
      _node(60, 'column', '', children: [
        _node(61, 'heading', 'الإعدادات', properties: {'size': 26}),
        _node(62, 'text', 'إدارة تفضيلات التطبيق والحساب.'),
        _node(63, 'container', '', properties: {'height': 92}, children: [
          _node(64, 'column', '', children: [
            _node(65, 'expanded', '', children: [_node(66, 'text', 'الوضع الداكن')]),
            _node(67, 'button', 'تفعيل', events: _action(67, 'تم تفعيل الوضع الداكن في المعاينة.', variable: 'darkMode', value: true)),
          ]),
        ]),
        _node(68, 'container', '', properties: {'height': 92}, children: [
          _node(69, 'column', '', children: [
            _node(70, 'expanded', '', children: [_node(71, 'text', 'الإشعارات')]),
            _node(72, 'button', 'تفعيل', events: _action(72, 'تم تفعيل الإشعارات في المعاينة.', variable: 'notificationsEnabled', value: true)),
          ]),
        ]),
        _node(71, 'button', 'حفظ الإعدادات', events: _action(71, 'تم حفظ تفضيلاتك.', variable: 'settingsSaved', value: true)),
      ])]},
    {'key': 'onboarding', 'title': 'الترحيب والتعريف', 'description': 'شاشة ترحيب مرنة بخطوات متابعة.', 'nodes': [
      _node(80, 'column', '', children: [
        _node(81, 'container', '', properties: {'height': 230, 'background': 0xFFEFF6FF}, children: [
          _node(82, 'expanded', '', children: [
            _node(83, 'icon', 'rocket_launch', properties: {'iconName': 'rocket_launch', 'size': 46}),
            _node(84, 'heading', 'أهلاً بك في رحلتك', properties: {'size': 25}),
            _node(85, 'text', 'حوّل أفكارك إلى تطبيقات بسهولة.'),
          ])]),
        _node(86, 'container', '', properties: {'height': 124}, children: [
          _node(87, 'column', '', children: [
            _node(88, 'expanded', '', children: [_node(89, 'button', 'تخطي', events: _action(89, 'تم تخطي خطوات التعريف.'))]),
            _node(90, 'expanded', '', children: [_node(91, 'button', 'التالي', events: _action(91, 'تم الانتقال إلى الخطوة التالية.', variable: 'onboardingStep', value: 2))]),
          ]),
        ]),
      ])]},
    {'key': 'stats', 'title': 'لوحة الإحصائيات', 'description': 'مؤشرات أداء وبطاقات أرقام مرنة.', 'nodes': [
      _node(100, 'column', '', children: [
        _node(101, 'heading', 'نظرة عامة', properties: {'size': 26}),
        _node(102, 'text', 'ملخص الأداء خلال الفترة الحالية.'),
        _node(103, 'container', '', properties: {'height': 152, 'background': 0xFFF1F5F9}, children: [
          _node(104, 'column', '', children: [
            _node(105, 'expanded', '', children: [_node(106, 'heading', 'المستخدمون')]),
            _node(107, 'heading', '1,284', properties: {'size': 22, 'color': 0xFF2563EB}),
            _node(108, 'divider', ''),
          ]),
        ]),
        _node(109, 'container', '', properties: {'height': 152, 'background': 0xFFF1F5F9}, children: [
          _node(110, 'column', '', children: [
            _node(111, 'expanded', '', children: [_node(112, 'heading', 'الطلبات')]),
            _node(113, 'heading', '348', properties: {'size': 22, 'color': 0xFF2563EB}),
          ]),
        ]),
        _node(114, 'button', 'تحديث المؤشرات', events: _action(114, 'تم تحديث بيانات الإحصائيات التجريبية.', variable: 'statsRefreshed', value: true)),
      ])]},
  ];
}
