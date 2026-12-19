/// Serializable, bounded visual event-flow model used by the Visual Builder.
typedef VisualFlowNavigate = void Function(int pageId);

class VisualFlowCondition {
  const VisualFlowCondition({required this.operator, this.variable, this.expected, this.conditions = const []});
  final String operator;
  final String? variable;
  final Object? expected;
  final List<VisualFlowCondition> conditions;
  static const leafOperators = <String>{'equals','notEquals','greaterThan','lessThan','isTrue','isFalse'};
  static const groupOperators = <String>{'and','or','not'};
  Map<String,Object?> toJson()=>{'operator':operator,if(variable!=null)'variable':variable,if(expected!=null)'expected':expected,if(conditions.isNotEmpty)'conditions':conditions.map((e)=>e.toJson()).toList()};
  factory VisualFlowCondition.fromJson(Map<String,dynamic> json) {
    final op=json['operator']?.toString()??'';
    if(!leafOperators.contains(op)&&!groupOperators.contains(op)) throw FormatException('Unsupported condition operator: $op');
    final raw=json['conditions'];
    if(raw!=null&&raw is! List) throw const FormatException('Invalid condition children');
    final children=(raw as List? ?? const []).map((e){if(e is! Map)throw const FormatException('Invalid condition child');return VisualFlowCondition.fromJson(Map<String,dynamic>.from(e));}).toList();
    if(groupOperators.contains(op)&&(children.isEmpty||(op=='not'&&children.length!=1)))throw const FormatException('Invalid logical condition arity');
    if(leafOperators.contains(op)&&(json['variable']?.toString().trim().isNotEmpty!=true))throw const FormatException('Condition variable is required');
    return VisualFlowCondition(operator:op,variable:json['variable']?.toString(),expected:json['expected'],conditions:children);
  }
}

class VisualFlowStep {
  const VisualFlowStep({
    required this.type,
    this.variable,
    this.value,
    this.operator = 'equals',
    this.expected,
    this.condition,
    this.thenSteps = const [],
    this.elseSteps = const [],
    this.times = 1,
    this.targetPageId,
  });

  final String type;
  final String? variable;
  final Object? value;
  final String operator;
  final Object? expected;
  final VisualFlowCondition? condition;
  final List<VisualFlowStep> thenSteps;
  final List<VisualFlowStep> elseSteps;
  final int times;
  final int? targetPageId;

  static const supportedTypes = <String>{
    'set', 'toggle', 'if', 'repeat', 'navigate',
  };
  static const supportedOperators = <String>{
    'equals', 'notEquals', 'greaterThan', 'lessThan', 'isTrue', 'isFalse',
  };

  Map<String, Object?> toJson() => {
    'type': type,
    if (variable != null) 'variable': variable,
    if (value != null) 'value': value,
    'operator': operator,
    if (expected != null) 'expected': expected,
    if (condition != null) 'condition': condition!.toJson(),
    if (thenSteps.isNotEmpty) 'then': thenSteps.map((step) => step.toJson()).toList(),
    if (elseSteps.isNotEmpty) 'else': elseSteps.map((step) => step.toJson()).toList(),
    if (type == 'repeat') 'times': times,
    if (targetPageId != null) 'targetPageId': targetPageId,
  };

  factory VisualFlowStep.fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString() ?? '';
    if (!supportedTypes.contains(type)) {
      throw FormatException('Unsupported visual flow step: $type');
    }
    final operator = json['operator']?.toString() ?? 'equals';
    if (type == 'if' && json['condition'] == null && !supportedOperators.contains(operator)) {
      throw FormatException('Unsupported visual flow operator: $operator');
    }
    VisualFlowCondition? condition;
    if(json['condition']!=null){
      if(json['condition'] is! Map) throw const FormatException('Invalid condition');
      condition=VisualFlowCondition.fromJson(Map<String,dynamic>.from(json['condition'] as Map));
    }
    List<VisualFlowStep> readSteps(String key) {
      final raw = json[key];
      if (raw == null) return const [];
      if (raw is! List) throw FormatException('Invalid $key branch');
      return raw.map((item) {
        if (item is! Map) throw FormatException('Invalid $key step');
        return VisualFlowStep.fromJson(Map<String, dynamic>.from(item));
      }).toList();
    }
    final times = (json['times'] as num?)?.toInt() ?? 1;
    if (type == 'repeat' && (times < 1 || times > 100)) {
      throw FormatException('Repeat count must be between 1 and 100');
    }
    final target = (json['targetPageId'] as num?)?.toInt();
    if (type == 'navigate' && (target == null || target < 1)) {
      throw const FormatException('Navigation requires a valid page id');
    }
    if ((type == 'set' || type == 'toggle') &&
        (json['variable']?.toString().trim().isEmpty ?? true)) {
      throw const FormatException('Variable name is required');
    }
    if (type == 'if' && condition == null &&
        (json['variable']?.toString().trim().isEmpty ?? true)) {
      throw const FormatException('Condition variable is required');
    }
    return VisualFlowStep(
      type: type,
      variable: json['variable']?.toString(),
      value: json['value'],
      operator: operator,
      expected: json['expected'],
      condition: condition,
      thenSteps: readSteps('then'),
      elseSteps: readSteps('else'),
      times: times,
      targetPageId: target,
    );
  }
}

class VisualFlowResult {
  const VisualFlowResult({
    required this.executedSteps,
    required this.truncated,
    required this.errors,
  });
  final int executedSteps;
  final bool truncated;
  final List<String> errors;
}

class VisualFlowEngine {
  const VisualFlowEngine();

  VisualFlowResult execute(
    List<VisualFlowStep> steps,
    Map<String, Object?> state, {
    VisualFlowNavigate? onNavigate,
    int maxExecutedSteps = 500,
  }) {
    var executed = 0;
    var truncated = false;
    final errors = <String>[];

    bool evaluate(VisualFlowCondition condition) {
      if(condition.operator=='and'){
        for(final child in condition.conditions){if(!evaluate(child))return false;}return true;
      }
      if(condition.operator=='or'){
        for(final child in condition.conditions){if(evaluate(child))return true;}return false;
      }
      if(condition.operator=='not')return !evaluate(condition.conditions.single);
      final key=condition.variable!;
      if(!state.containsKey(key)){errors.add('Unknown variable: $key');return false;}
      final actual=state[key],expected=condition.expected;
      switch(condition.operator){
        case 'equals':return actual==expected;
        case 'notEquals':return actual!=expected;
        case 'greaterThan':if(actual is num&&expected is num)return actual>expected;errors.add('greaterThan requires numeric values');return false;
        case 'lessThan':if(actual is num&&expected is num)return actual<expected;errors.add('lessThan requires numeric values');return false;
        case 'isTrue':return actual==true;
        case 'isFalse':return actual==false;
        default:errors.add('Unsupported condition operator');return false;
      }
    }

    bool matches(Object? actual, VisualFlowStep step) {
      if(step.condition!=null)return evaluate(step.condition!);
      final key = step.variable!;
      if (!state.containsKey(key)) {
        errors.add('Unknown variable: $key');
        return false;
      }
      final expected = step.expected;
      switch (step.operator) {
        case 'equals': return actual == expected;
        case 'notEquals': return actual != expected;
        case 'greaterThan':
          if (actual is num && expected is num) return actual > expected;
          errors.add('greaterThan requires numeric values');
          return false;
        case 'lessThan':
          if (actual is num && expected is num) return actual < expected;
          errors.add('lessThan requires numeric values');
          return false;
        case 'isTrue': return actual == true;
        case 'isFalse': return actual == false;
        default:
          errors.add('Unsupported condition operator');
          return false;
      }
    }

    void run(List<VisualFlowStep> batch, int depth) {
      if (depth > 12) {
        errors.add('Maximum visual flow nesting depth exceeded');
        return;
      }
      for (final step in batch) {
        if (executed >= maxExecutedSteps) {
          truncated = true;
          return;
        }
        executed++;
        switch (step.type) {
          case 'set':
            final key = step.variable!;
            if (!state.containsKey(key)) {
              errors.add('Unknown variable: $key');
            } else {
              final current = state[key];
              final next = step.value;
              if ((current is bool && next is bool) ||
                  (current is int && next is int) ||
                  (current is String && next is String)) {
                state[key] = next;
              } else {
                errors.add('Value type does not match variable: $key');
              }
            }
            break;
          case 'toggle':
            final key = step.variable!;
            if (state[key] is bool) {
              state[key] = !(state[key] as bool);
            } else {
              errors.add('Toggle requires a boolean variable: $key');
            }
            break;
          case 'if':
            run(matches(state[step.variable], step)
                ? step.thenSteps : step.elseSteps, depth + 1);
            break;
          case 'repeat':
            for (var i = 0; i < step.times.clamp(1, 100) && !truncated; i++) {
              run(step.thenSteps, depth + 1);
            }
            break;
          case 'navigate':
            onNavigate?.call(step.targetPageId!);
            break;
        }
        if (truncated) return;
      }
    }

    run(steps, 0);
    return VisualFlowResult(
      executedSteps: executed,
      truncated: truncated,
      errors: List.unmodifiable(errors),
    );
  }
}
