/// Serializable, bounded event-flow model for Visual Builder.
///
/// Actions are deliberately data-only so the same program can be interpreted by
/// the preview and translated by the Flutter exporter.
enum VisualLogicOperator { equal, notEqual, greater, greaterOrEqual, less, lessOrEqual, isTrue, isFalse }

class VisualLogicValue {
  const VisualLogicValue.literal(this.value) : variable = null;
  const VisualLogicValue.variable(this.variable) : value = null;

  final Object? value;
  final String? variable;

  factory VisualLogicValue.fromJson(Object? source) {
    if (source is! Map) return VisualLogicValue.literal(source);
    if (source['variable'] is String) {
      return VisualLogicValue.variable(source['variable'] as String);
    }
    return VisualLogicValue.literal(source['value']);
  }

  VisualLogicValue renameVariable(String oldName, String newName) =>
      variable == oldName ? VisualLogicValue.variable(newName) : this;

  bool references(String name) => variable == name;

  Map<String, Object?> toJson() => variable == null
      ? <String, Object?>{'value': value}
      : <String, Object?>{'variable': variable};
}

class VisualLogicCondition {
  const VisualLogicCondition({
    required this.left,
    required this.operator,
    this.right = const VisualLogicValue.literal(true),
  });

  final VisualLogicValue left;
  final VisualLogicOperator operator;
  final VisualLogicValue right;

  factory VisualLogicCondition.fromJson(Map source) => VisualLogicCondition(
        left: VisualLogicValue.fromJson(source['left']),
        operator: VisualLogicOperator.values.firstWhere(
          (item) => item.name == source['operator'],
          orElse: () => VisualLogicOperator.equal,
        ),
        right: VisualLogicValue.fromJson(source['right']),
      );

  VisualLogicCondition renameVariable(String oldName, String newName) =>
      VisualLogicCondition(left: left.renameVariable(oldName, newName), operator: operator, right: right.renameVariable(oldName, newName));

  bool references(String name) => left.references(name) || right.references(name);

  Map<String, Object?> toJson() => {
        'left': left.toJson(),
        'operator': operator.name,
        'right': right.toJson(),
      };
}

class VisualLogicAction {
  const VisualLogicAction(this.type, {this.variable, this.value, this.targetPageId, this.condition, this.thenActions = const [], this.elseActions = const [], this.actions = const [], this.count = 1});

  final String type;
  final String? variable;
  final VisualLogicValue? value;
  final int? targetPageId;
  final VisualLogicCondition? condition;
  final List<VisualLogicAction> thenActions;
  final List<VisualLogicAction> elseActions;
  final List<VisualLogicAction> actions;
  final int count;

  factory VisualLogicAction.fromJson(Map source) => VisualLogicAction(
        source['type']?.toString() ?? '',
        variable: source['variable']?.toString(),
        value: source.containsKey('value') ? VisualLogicValue.fromJson(source['value']) : null,
        targetPageId: (source['targetPageId'] as num?)?.toInt(),
        condition: source['condition'] is Map
            ? VisualLogicCondition.fromJson(source['condition'] as Map)
            : null,
        thenActions: _actions(source['then']),
        elseActions: _actions(source['else']),
        actions: _actions(source['actions']),
        count: (source['count'] as num?)?.toInt() ?? 1,
      );

  static List<VisualLogicAction> _actions(Object? source) => source is List
      ? source.whereType<Map>().map(VisualLogicAction.fromJson).toList()
      : const [];

  VisualLogicAction copyWith({
    List<VisualLogicAction>? thenActions,
    List<VisualLogicAction>? elseActions,
    List<VisualLogicAction>? actions,
  }) => VisualLogicAction(
        type,
        variable: variable,
        value: value,
        targetPageId: targetPageId,
        condition: condition,
        thenActions: thenActions ?? this.thenActions,
        elseActions: elseActions ?? this.elseActions,
        actions: actions ?? this.actions,
        count: count,
      );

  VisualLogicAction? withValidTargets(Set<int> pageIds) {
    if (type == 'navigate' && (targetPageId == null || !pageIds.contains(targetPageId))) {
      return null;
    }
    return copyWith(
      thenActions: thenActions.map((a) => a.withValidTargets(pageIds)).whereType<VisualLogicAction>().toList(),
      elseActions: elseActions.map((a) => a.withValidTargets(pageIds)).whereType<VisualLogicAction>().toList(),
      actions: actions.map((a) => a.withValidTargets(pageIds)).whereType<VisualLogicAction>().toList(),
    );
  }

  VisualLogicAction renameVariable(String oldName, String newName) => VisualLogicAction(
        type,
        variable: variable == oldName ? newName : variable,
        value: value?.renameVariable(oldName, newName),
        targetPageId: targetPageId,
        condition: condition?.renameVariable(oldName, newName),
        thenActions: thenActions.map((a) => a.renameVariable(oldName, newName)).toList(),
        elseActions: elseActions.map((a) => a.renameVariable(oldName, newName)).toList(),
        actions: actions.map((a) => a.renameVariable(oldName, newName)).toList(),
        count: count,
      );

  bool directlyReferences(String name) =>
      variable == name || value?.references(name) == true || condition?.references(name) == true;

  bool references(String name) =>
      directlyReferences(name) ||
      thenActions.any((a) => a.references(name)) ||
      elseActions.any((a) => a.references(name)) ||
      actions.any((a) => a.references(name));

  VisualLogicAction withoutVariable(String name) => VisualLogicAction(
        type,
        variable: variable,
        value: value,
        targetPageId: targetPageId,
        condition: condition,
        thenActions: thenActions.where((a) => !a.directlyReferences(name)).map((a) => a.withoutVariable(name)).toList(),
        elseActions: elseActions.where((a) => !a.directlyReferences(name)).map((a) => a.withoutVariable(name)).toList(),
        actions: actions.where((a) => !a.directlyReferences(name)).map((a) => a.withoutVariable(name)).toList(),
        count: count,
      );

  Map<String, Object?> toJson() => {
        'type': type,
        if (variable != null) 'variable': variable,
        if (value != null) 'value': value!.toJson(),
        if (targetPageId != null) 'targetPageId': targetPageId,
        if (condition != null) 'condition': condition!.toJson(),
        if (thenActions.isNotEmpty) 'then': thenActions.map((a) => a.toJson()).toList(),
        if (elseActions.isNotEmpty) 'else': elseActions.map((a) => a.toJson()).toList(),
        if (actions.isNotEmpty) 'actions': actions.map((a) => a.toJson()).toList(),
        if (type == 'repeat') 'count': count,
      };
}

class VisualLogicProgram {
  const VisualLogicProgram({this.actions = const []});
  final List<VisualLogicAction> actions;

  factory VisualLogicProgram.fromJson(Object? source) => VisualLogicProgram(
        actions: VisualLogicAction._actions(source is Map ? source['actions'] : source),
      );

  VisualLogicProgram renameVariable(String oldName, String newName) =>
      VisualLogicProgram(actions: actions.map((a) => a.renameVariable(oldName, newName)).toList());

  VisualLogicProgram withValidTargets(Set<int> pageIds) => VisualLogicProgram(
        actions: actions.map((a) => a.withValidTargets(pageIds)).whereType<VisualLogicAction>().toList(),
      );

  VisualLogicProgram withoutVariable(String name) => VisualLogicProgram(
        actions: actions.where((a) => !a.directlyReferences(name)).map((a) => a.withoutVariable(name)).toList(),
      );

  Map<String, Object?> toJson() => {
        'actions': actions.map((action) => action.toJson()).toList(),
      };
}

class VisualLogicResult {
  const VisualLogicResult({required this.variables, this.targetPageId, required this.steps});
  final Map<String, Object?> variables;
  final int? targetPageId;
  final int steps;
}

class VisualLogicException implements Exception {
  const VisualLogicException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VisualLogicEngine {
  const VisualLogicEngine({this.maxSteps = 256, this.maxRepeatCount = 100, this.maxDepth = 12});

  final int maxSteps;
  final int maxRepeatCount;
  final int maxDepth;

  VisualLogicResult execute(
    VisualLogicProgram program, {
    required Map<String, Object?> variables,
  }) {
    final state = Map<String, Object?>.from(variables);
    var steps = 0;
    int? targetPageId;

    Object? resolve(VisualLogicValue? value) {
      if (value == null) return null;
      final key = value.variable;
      if (key == null) return value.value;
      if (!state.containsKey(key)) {
        throw VisualLogicException('Unknown variable: $key');
      }
      return state[key];
    }

    bool test(VisualLogicCondition? condition) {
      if (condition == null) throw const VisualLogicException('Missing condition');
      final left = resolve(condition.left);
      final right = resolve(condition.right);
      switch (condition.operator) {
        case VisualLogicOperator.equal: return left == right;
        case VisualLogicOperator.notEqual: return left != right;
        case VisualLogicOperator.isTrue:
        case VisualLogicOperator.isFalse:
          if (left is! bool) throw const VisualLogicException('Boolean condition requires a boolean value');
          return condition.operator == VisualLogicOperator.isTrue ? left : !left;
        case VisualLogicOperator.greater:
        case VisualLogicOperator.greaterOrEqual:
        case VisualLogicOperator.less:
        case VisualLogicOperator.lessOrEqual:
          if (left is! num || right is! num) {
            throw const VisualLogicException('Numeric comparison requires two numbers');
          }
          switch (condition.operator) {
            case VisualLogicOperator.greater: return left > right;
            case VisualLogicOperator.greaterOrEqual: return left >= right;
            case VisualLogicOperator.less: return left < right;
            case VisualLogicOperator.lessOrEqual: return left <= right;
            default: return false;
          }
      }
    }

    void run(List<VisualLogicAction> actions, int depth) {
      if (depth > maxDepth) throw const VisualLogicException('Maximum nesting depth exceeded');
      for (final action in actions) {
        steps++;
        if (steps > maxSteps) throw const VisualLogicException('Execution step limit exceeded');
        switch (action.type) {
          case 'set':
            final name = action.variable;
            if (name == null || !state.containsKey(name)) {
              throw VisualLogicException('Unknown variable: ${name ?? ''}');
            }
            final next = resolve(action.value);
            final current = state[name];
            if (current == null || next == null || current.runtimeType != next.runtimeType) {
              throw VisualLogicException('Value type mismatch for $name');
            }
            state[name] = next;
            break;
          case 'if':
            run(test(action.condition) ? action.thenActions : action.elseActions, depth + 1);
            break;
          case 'repeat':
            if (action.count < 0 || action.count > maxRepeatCount) {
              throw VisualLogicException('Repeat count must be between 0 and $maxRepeatCount');
            }
            for (var i = 0; i < action.count; i++) {
              run(action.actions, depth + 1);
            }
            break;
          case 'increment':
            final name = action.variable;
            final current = name == null ? null : state[name];
            final amount = resolve(action.value);
            if (name == null || current is! num || amount is! num) {
              throw VisualLogicException('Increment requires a numeric variable and amount');
            }
            state[name] = current + amount;
            break;
          case 'navigate':
            if (action.targetPageId == null || action.targetPageId! <= 0) {
              throw const VisualLogicException('Invalid navigation target');
            }
            targetPageId = action.targetPageId;
            break;
          default:
            throw VisualLogicException('Unsupported action: ${action.type}');
        }
      }
    }

    run(program.actions, 0);
    return VisualLogicResult(variables: state, targetPageId: targetPageId, steps: steps);
  }
}
