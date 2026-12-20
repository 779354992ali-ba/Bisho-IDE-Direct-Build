/// Versioned, serializable AST for the visual app builder.
///
/// The AST is deliberately independent from Flutter widgets so projects can be
/// saved, migrated, validated and generated without coupling persistence to UI.
enum VisualAstNodeType {
  scaffold, appBar, text, button, textField, image, icon, card, container,
  row, column, stack, listView, gridView, divider, spacer, switchControl,
  checkbox, slider, dropdown, custom,
}

enum VisualAstBlockType {
  event, setVariable, getVariable, literal, ifElse, condition, compare,
  logical, loop, callFunction, setText, setColor, navigate, httpRequest,
  saveLocal, readLocal, showMessage, showDialog, openUrl, pickFile,
  pickImage, playAudio, hiveSave, hiveRead, firebaseSignIn,
  firestoreWrite, firestoreRead, returnValue,
  whileLoop, forEachLoop, breakLoop, continueLoop,
}

class VisualAstBranch {
  VisualAstBranch({
    required this.id,
    required this.condition,
    List<VisualAstBlock> children = const [],
  }) : children = List.unmodifiable(children);

  final String id;
  final String condition;
  final List<VisualAstBlock> children;

  Map<String, Object?> toJson() => {
        'id': id,
        'condition': condition,
        'children': children.map((block) => block.toJson()).toList(),
      };

  factory VisualAstBranch.fromJson(
    Map<String, Object?> json, {
    String? fallbackId,
  }) {
    final rawCondition = json['condition'];
    final condition = rawCondition is Map
        ? ((rawCondition['inputs'] as Map?)?['expression']?.toString() ?? '')
        : rawCondition?.toString() ?? '';
    final conditionBlock = rawCondition is Map
        ? Map<String, Object?>.from(rawCondition)
        : null;
    final branchId = json['id']?.toString().trim().isNotEmpty == true
        ? json['id'].toString()
        : conditionBlock?['id']?.toString() ?? fallbackId ?? '';
    return VisualAstBranch(
      id: branchId,
      condition: condition,
      children: (json['children'] as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
    );
  }
}

class VisualAstBlock {
  VisualAstBlock({
    required this.id,
    required this.type,
    this.value,
    Map<String, Object?> inputs = const {},
    List<VisualAstBlock> children = const [],
    List<VisualAstBranch> elseIfBranches = const [],
    this.next,
  })  : inputs = Map.unmodifiable(inputs),
        children = List.unmodifiable(children),
        elseIfBranches = List.unmodifiable(elseIfBranches);

  final String id;
  final VisualAstBlockType type;
  final Object? value;
  final Map<String, Object?> inputs;
  final List<VisualAstBlock> children;
  final List<VisualAstBranch> elseIfBranches;
  final VisualAstBlock? next;

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        if (value != null) 'value': value,
        'inputs': inputs,
        'children': children.map((block) => block.toJson()).toList(),
        if (elseIfBranches.isNotEmpty)
          'elseIfBranches': elseIfBranches.map((branch) => branch.toJson()).toList(),
        if (next != null) 'next': next!.toJson(),
      };

  factory VisualAstBlock.fromJson(Map<String, Object?> json) {
    final rawChildren = json['children'];
    final rawNext = json['next'];
    final inputs = Map<String, Object?>.from(
      (json['inputs'] as Map?) ?? const <String, Object?>{},
    );
    // Accept both the versioned AST shape and the legacy event-block shape.
    final rawBranches = json['elseIfBranches'] ?? inputs['elseIfBranches'];
    final branches = rawBranches is List
        ? rawBranches.asMap().entries.map((entry) =>
            VisualAstBranch.fromJson(
              Map<String, Object?>.from(entry.value as Map),
              fallbackId: '${json['id']}-else-if-${entry.key}',
            )).toList()
        : <VisualAstBranch>[];
    inputs.remove('elseIfBranches');
    return VisualAstBlock(
      id: json['id'] as String,
      type: switch (json['type'] as String) {
        'while' => VisualAstBlockType.whileLoop,
        'forEach' => VisualAstBlockType.forEachLoop,
        'break' => VisualAstBlockType.breakLoop,
        'continue' => VisualAstBlockType.continueLoop,
        final typeName => VisualAstBlockType.values.byName(typeName),
      },
      value: json['value'],
      inputs: inputs,
      children: (rawChildren as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      elseIfBranches: branches,
      next: rawNext == null
          ? null
          : VisualAstBlock.fromJson(
              Map<String, Object?>.from(rawNext as Map),
            ),
    );
  }

  /// Converts this block back to the legacy event JSON consumed by the editor
  /// and Dart compiler while keeping the AST's normalized branch representation.
  Map<String, Object?> toLegacyJson() {
    final legacyInputs = Map<String, Object?>.from(inputs);
    if (elseIfBranches.isNotEmpty) {
      legacyInputs['elseIfBranches'] = elseIfBranches.map((branch) => {
        'id': branch.id,
        // Keep the editor's top-level condition block and the compiler's
        // normalized inputs expression in sync.
        'condition': {
          'id': branch.id,
          'type': 'condition',
          'inputs': {'expression': branch.condition},
        },
        'inputs': {'expression': branch.condition},
        'children': branch.children.map((child) => child.toLegacyJson()).toList(),
      }).toList();
    }
    return {
      'id': id,
      'type': switch (type) {
        VisualAstBlockType.whileLoop => 'while',
        VisualAstBlockType.forEachLoop => 'forEach',
        VisualAstBlockType.breakLoop => 'break',
        VisualAstBlockType.continueLoop => 'continue',
        _ => type.name,
      },
      if (value != null) 'value': value,
      'inputs': legacyInputs,
      'children': children.map((child) => child.toLegacyJson()).toList(),
      if (next != null) 'next': next!.toLegacyJson(),
    };
  }
}

class VisualAstEvent {
  VisualAstEvent({
    required this.id,
    required this.name,
    required this.trigger,
    List<VisualAstBlock> blocks = const [],
  }) : blocks = List.unmodifiable(blocks);

  final String id;
  final String name;
  final String trigger;
  final List<VisualAstBlock> blocks;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'trigger': trigger,
        'blocks': blocks.map((block) => block.toJson()).toList(),
      };

  factory VisualAstEvent.fromJson(Map<String, Object?> json) =>
      VisualAstEvent(
        id: json['id'] as String,
        name: json['name'] as String,
        trigger: json['trigger'] as String,
        blocks: (json['blocks'] as List? ?? const [])
            .map((item) => VisualAstBlock.fromJson(
                  Map<String, Object?>.from(item as Map),
                ))
            .toList(),
      );
}

class VisualAstNode {
  VisualAstNode({
    required this.id,
    required this.type,
    Map<String, Object?> properties = const {},
    List<VisualAstNode> children = const [],
    List<VisualAstEvent> events = const [],
  })  : properties = Map.unmodifiable(properties),
        children = List.unmodifiable(children),
        events = List.unmodifiable(events);

  final String id;
  final VisualAstNodeType type;
  final Map<String, Object?> properties;
  final List<VisualAstNode> children;
  final List<VisualAstEvent> events;

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        'properties': properties,
        'children': children.map((node) => node.toJson()).toList(),
        'events': events.map((event) => event.toJson()).toList(),
      };

  factory VisualAstNode.fromJson(Map<String, Object?> json) =>
      VisualAstNode(
        id: json['id'] as String,
        type: VisualAstNodeType.values.byName(json['type'] as String),
        properties: Map<String, Object?>.from(
          (json['properties'] as Map?) ?? const <String, Object?>{},
        ),
        children: (json['children'] as List? ?? const [])
            .map((item) => VisualAstNode.fromJson(
                  Map<String, Object?>.from(item as Map),
                ))
            .toList(),
        events: (json['events'] as List? ?? const [])
            .map((item) => VisualAstEvent.fromJson(
                  Map<String, Object?>.from(item as Map),
                ))
            .toList(),
      );
}

class VisualAstScreen {
  VisualAstScreen({
    required this.id,
    required this.name,
    List<VisualAstNode> nodes = const [],
    this.initial = false,
  }) : nodes = List.unmodifiable(nodes);

  final String id;
  final String name;
  final List<VisualAstNode> nodes;
  final bool initial;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'initial': initial,
        'nodes': nodes.map((node) => node.toJson()).toList(),
      };

  factory VisualAstScreen.fromJson(Map<String, Object?> json) =>
      VisualAstScreen(
        id: json['id'] as String,
        name: json['name'] as String,
        initial: json['initial'] == true,
        nodes: (json['nodes'] as List? ?? const [])
            .map((item) => VisualAstNode.fromJson(
                  Map<String, Object?>.from(item as Map),
                ))
            .toList(),
      );
}

class VisualAstComponent {
  VisualAstComponent({
    required this.id,
    required this.name,
    required this.root,
    this.description = '',
    this.version = 1,
  });

  final String id;
  final String name;
  final String description;
  final int version;
  final VisualAstNode root;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'version': version,
        'root': root.toJson(),
      };

  factory VisualAstComponent.fromJson(Map<String, Object?> json) =>
      VisualAstComponent(
        id: json['id'] as String,
        name: json['name'] as String,
        description: json['description'] as String? ?? '',
        version: json['version'] as int? ?? 1,
        root: VisualAstNode.fromJson(
          Map<String, Object?>.from(json['root'] as Map),
        ),
      );
}

class VisualBuilderAst {
  VisualBuilderAst({
    required this.id,
    required this.name,
    required this.target,
    List<VisualAstScreen> screens = const [],
    List<VisualAstComponent> components = const [],
    this.schemaVersion = currentSchemaVersion,
  })  : screens = List.unmodifiable(screens),
        components = List.unmodifiable(components);

  static const int currentSchemaVersion = 1;
  final String id;
  final String name;
  final String target;
  final int schemaVersion;
  final List<VisualAstScreen> screens;
  final List<VisualAstComponent> components;

  Map<String, Object?> toJson() => {
        'format': 'bisho-visual-builder',
        'schemaVersion': schemaVersion,
        'id': id,
        'name': name,
        'target': target,
        'screens': screens.map((screen) => screen.toJson()).toList(),
        'components': components.map((component) => component.toJson()).toList(),
      };

  factory VisualBuilderAst.fromJson(Map<String, Object?> json) {
    if (json['format'] != 'bisho-visual-builder') {
      throw const FormatException('Unknown visual builder document format.');
    }
    final version = json['schemaVersion'];
    if (version is! int || version < 1 || version > currentSchemaVersion) {
      throw FormatException('Unsupported visual builder schema version: $version');
    }
    return VisualBuilderAst(
      id: json['id'] as String,
      name: json['name'] as String,
      target: json['target'] as String,
      schemaVersion: version,
      screens: (json['screens'] as List? ?? const [])
          .map((item) => VisualAstScreen.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      components: (json['components'] as List? ?? const [])
          .map((item) => VisualAstComponent.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
    );
  }

  List<String> validate() {
    final errors = <String>[];
    if (id.trim().isEmpty) errors.add('Project id is required.');
    if (name.trim().isEmpty) errors.add('Project name is required.');
    if (screens.isEmpty) errors.add('At least one screen is required.');
    final screenIds = <String>{};
    final nodeIds = <String>{};
    final blockIds = <String>{};
    final branchIds = <String>{};
    final eventIds = <String>{};
    var initialCount = 0;

    void visitBlock(VisualAstBlock block, String path) {
      if (block.id.trim().isEmpty || !blockIds.add(block.id)) {
        errors.add('$path: empty or duplicate block id "${block.id}".');
      }
      for (var i = 0; i < block.children.length; i++) {
        visitBlock(block.children[i], '$path.children[$i]');
      }
      for (var i = 0; i < block.elseIfBranches.length; i++) {
        final branch = block.elseIfBranches[i];
        if (branch.id.trim().isEmpty || !branchIds.add(branch.id)) {
          errors.add('$path.elseIfBranches[$i]: empty or duplicate branch id "${branch.id}".');
        }
        if (branch.condition.trim().isEmpty) {
          errors.add('$path.elseIfBranches[$i]: condition is required.');
        }
        for (var j = 0; j < branch.children.length; j++) {
          visitBlock(branch.children[j], '$path.elseIfBranches[$i].children[$j]');
        }
      }
      if (block.next != null) visitBlock(block.next!, '$path.next');
    }

    void visitNode(VisualAstNode node, String path) {
      if (node.id.trim().isEmpty || !nodeIds.add(node.id)) {
        errors.add('$path: empty or duplicate node id "${node.id}".');
      }
      for (var i = 0; i < node.children.length; i++) {
        visitNode(node.children[i], '$path.children[$i]');
      }
      for (final event in node.events) {
        if (event.id.trim().isEmpty || !eventIds.add(event.id)) {
          errors.add('$path: empty or duplicate event id "${event.id}".');
        }
        for (var i = 0; i < event.blocks.length; i++) {
          visitBlock(event.blocks[i], '$path.events[${event.name}][$i]');
        }
      }
    }

    for (var i = 0; i < screens.length; i++) {
      final screen = screens[i];
      if (screen.id.trim().isEmpty || !screenIds.add(screen.id)) {
        errors.add('screens[$i]: empty or duplicate screen id "${screen.id}".');
      }
      if (screen.name.trim().isEmpty) {
        errors.add('screens[$i]: screen name is required.');
      }
      if (screen.initial) initialCount++;
      for (var j = 0; j < screen.nodes.length; j++) {
        visitNode(screen.nodes[j], 'screens[$i].nodes[$j]');
      }
    }
    if (initialCount != 1) {
      errors.add('Exactly one initial screen is required.');
    }
    final componentIds = <String>{};
    for (var i = 0; i < components.length; i++) {
      final component = components[i];
      if (component.id.trim().isEmpty || !componentIds.add(component.id)) {
        errors.add('components[$i]: empty or duplicate component id.');
      }
      if (component.version < 1) {
        errors.add('components[$i]: version must be positive.');
      }
      visitNode(component.root, 'components[$i].root');
    }
    return List.unmodifiable(errors);
  }
}
