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
  showLocalNotification, scheduleNotification, shareText, shareFile,
  vibrate, callPhone, launchAction, copyToClipboard,
  firestoreWrite, firestoreRead, returnValue,
  forLoop, whileLoop, forEachLoop, breakLoop, continueLoop, awaitResult, tryCatch,
}

VisualAstBlockType _parseVisualAstBlockType(Object? rawType) {
  final name = rawType?.toString() ?? '';
  const legacyAliases = <String, VisualAstBlockType>{
    'for': VisualAstBlockType.forLoop,
    'while': VisualAstBlockType.whileLoop,
    'forEach': VisualAstBlockType.forEachLoop,
    'break': VisualAstBlockType.breakLoop,
    'continue': VisualAstBlockType.continueLoop,
    'await': VisualAstBlockType.awaitResult,
  };
  final alias = legacyAliases[name];
  if (alias != null) return alias;
  for (final type in VisualAstBlockType.values) {
    if (type.name == name) return type;
  }
  throw FormatException('Unknown visual event block type: $name');
}

/// A single ordered Else If branch. Branch IDs are unique within a document.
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

  factory VisualAstBranch.fromJson(Map<String, Object?> json) =>
      VisualAstBranch(
        id: json['id'] as String,
        condition: json['condition'] as String? ?? '',
        children: (json['children'] as List? ?? const [])
            .map((item) => VisualAstBlock.fromJson(
                  Map<String, Object?>.from(item as Map),
                ))
            .toList(),
      );
}

class VisualAstBlock {
  VisualAstBlock({
    required this.id,
    required this.type,
    this.value,
    Map<String, Object?> inputs = const {},
    List<VisualAstBlock> children = const [],
    List<VisualAstBranch> elseIfBranches = const [],
    List<VisualAstBlock> elseChildren = const [],
    List<VisualAstBlock> successChildren = const [],
    List<VisualAstBlock> errorChildren = const [],
    List<VisualAstBlock> catchChildren = const [],
    this.next,
  })  : successChildren = List.unmodifiable(successChildren),
        errorChildren = List.unmodifiable(errorChildren),
        catchChildren = List.unmodifiable(catchChildren),
        elseIfBranches = List.unmodifiable(elseIfBranches),
        elseChildren = List.unmodifiable(elseChildren),
        inputs = Map.unmodifiable(inputs),
        children = List.unmodifiable(children);

  final String id;
  final VisualAstBlockType type;
  final Object? value;
  final Map<String, Object?> inputs;
  final List<VisualAstBlock> children;
  final List<VisualAstBranch> elseIfBranches;
  final List<VisualAstBlock> elseChildren;
  final List<VisualAstBlock> successChildren;
  final List<VisualAstBlock> errorChildren;
  final List<VisualAstBlock> catchChildren;
  final VisualAstBlock? next;

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        if (value != null) 'value': value,
        'inputs': inputs,
        'children': children.map((block) => block.toJson()).toList(),
        'elseIfBranches': elseIfBranches.map((branch) => branch.toJson()).toList(),
        'elseChildren': elseChildren.map((block) => block.toJson()).toList(),
        'successChildren': successChildren.map((block) => block.toJson()).toList(),
        'errorChildren': errorChildren.map((block) => block.toJson()).toList(),
        'catchChildren': catchChildren.map((block) => block.toJson()).toList(),
        if (next != null) 'next': next!.toJson(),
      };

  factory VisualAstBlock.fromJson(Map<String, Object?> json) {
    final rawChildren = json['children'];
    final rawNext = json['next'];
    return VisualAstBlock(
      id: json['id'] as String,
      type: _parseVisualAstBlockType(json['type']),
      value: json['value'],
      inputs: Map<String, Object?>.from(
        (json['inputs'] as Map?) ?? const <String, Object?>{},
      ),
      children: (rawChildren as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      elseIfBranches: (json['elseIfBranches'] as List? ?? const [])
          .map((item) => VisualAstBranch.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      elseChildren: (json['elseChildren'] as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      successChildren: (json['successChildren'] as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      errorChildren: (json['errorChildren'] as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      catchChildren: (json['catchChildren'] as List? ?? const [])
          .map((item) => VisualAstBlock.fromJson(
                Map<String, Object?>.from(item as Map),
              ))
          .toList(),
      next: rawNext == null
          ? null
          : VisualAstBlock.fromJson(
              Map<String, Object?>.from(rawNext as Map),
            ),
    );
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
    final visualControlIds = <String>{};
    final blockIds = <String>{};
    final branchIds = <String>{};
    final eventIds = <String>{};
    var initialCount = 0;

    void visitBlock(VisualAstBlock block, String path,
        [int depth = 0, int loopDepth = 0]) {
      if (depth > 64) {
        errors.add('$path: maximum visual block nesting depth (64) exceeded.');
        return;
      }
      final blockIdIsUnique = visualControlIds.add(block.id);
      blockIds.add(block.id);
      if (block.id.trim().isEmpty || !blockIdIsUnique) {
        final message = branchIds.contains(block.id)
            ? 'empty or duplicate block/branch id'
            : 'empty or duplicate block id';
        errors.add('$path: $message "${block.id}".');
      }
      final isLoop = block.type == VisualAstBlockType.loop ||
          block.type == VisualAstBlockType.forLoop ||
          block.type == VisualAstBlockType.whileLoop ||
          block.type == VisualAstBlockType.forEachLoop;
      if ((block.type == VisualAstBlockType.breakLoop ||
              block.type == VisualAstBlockType.continueLoop) &&
          loopDepth == 0) {
        errors.add('$path: break/continue must be inside a loop.');
      }
      if (block.type == VisualAstBlockType.forLoop) {
        for (final key in ['initializer', 'condition', 'update']) {
          if ((block.inputs[key]?.toString() ?? '').trim().isEmpty) {
            errors.add('$path: for-loop $key is required.');
          }
        }
      } else if (block.type == VisualAstBlockType.whileLoop &&
          (block.inputs['condition']?.toString() ?? '').trim().isEmpty) {
        errors.add('$path: while-loop condition is required.');
      } else if (block.type == VisualAstBlockType.forEachLoop) {
        if ((block.inputs['iterable']?.toString() ?? '').trim().isEmpty ||
            (block.inputs['item']?.toString() ?? '').trim().isEmpty) {
          errors.add('$path: for-each iterable and item are required.');
        }
      } else if (block.type == VisualAstBlockType.awaitResult &&
          (block.inputs['expression']?.toString() ?? '').trim().isEmpty) {
        errors.add('$path: await expression is required.');
      } else if (block.type == VisualAstBlockType.tryCatch &&
          (block.inputs['errorVariable']?.toString() ?? '').trim().isEmpty) {
        errors.add('$path: try/catch error variable is required.');
      }
      if (block.type != VisualAstBlockType.ifElse &&
          (block.elseIfBranches.isNotEmpty || block.elseChildren.isNotEmpty)) {
        errors.add('$path: Else If/Else branches are only valid on ifElse blocks.');
      }
      if (block.type != VisualAstBlockType.awaitResult &&
          (block.successChildren.isNotEmpty || block.errorChildren.isNotEmpty)) {
        errors.add('$path: success/error branches are only valid on await blocks.');
      }
      if (block.type != VisualAstBlockType.tryCatch &&
          block.catchChildren.isNotEmpty) {
        errors.add('$path: catch branch is only valid on tryCatch blocks.');
      }
      for (var i = 0; i < block.children.length; i++) {
        visitBlock(block.children[i], '$path.children[$i]', depth + 1,
            loopDepth + (isLoop ? 1 : 0));
      }
      for (var i = 0; i < block.elseIfBranches.length; i++) {
        final branch = block.elseIfBranches[i];
        final branchPath = '$path.elseIfBranches[$i]';
        final duplicateBlockId = blockIds.contains(branch.id);
        final branchIdIsUnique = visualControlIds.add(branch.id);
        branchIds.add(branch.id);
        if (branch.id.trim().isEmpty || !branchIdIsUnique) {
          final message = duplicateBlockId
              ? 'empty or duplicate block/branch id'
              : 'empty or duplicate branch id';
          errors.add('$branchPath: $message "${branch.id}".');
        }
        if (branch.condition.trim().isEmpty) {
          errors.add('$branchPath: condition is required.');
        }
        for (var j = 0; j < branch.children.length; j++) {
          visitBlock(branch.children[j], '$branchPath.children[$j]', depth + 1, loopDepth);
        }
      }
      for (var i = 0; i < block.elseChildren.length; i++) {
        visitBlock(block.elseChildren[i], '$path.elseChildren[$i]', depth + 1, loopDepth);
      }
      for (var i = 0; i < block.successChildren.length; i++) {
        visitBlock(block.successChildren[i], '$path.successChildren[$i]', depth + 1, loopDepth);
      }
      for (var i = 0; i < block.errorChildren.length; i++) {
        visitBlock(block.errorChildren[i], '$path.errorChildren[$i]', depth + 1, loopDepth);
      }
      for (var i = 0; i < block.catchChildren.length; i++) {
        visitBlock(block.catchChildren[i], '$path.catchChildren[$i]', depth + 1, loopDepth);
      }
      if (block.next != null) {
        visitBlock(block.next!, '$path.next', depth + 1, loopDepth);
      }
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
