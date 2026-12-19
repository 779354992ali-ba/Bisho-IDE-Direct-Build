/// Serializable, bounded visual event-flow model used by the Visual Builder.
import 'dart:async';

typedef VisualFlowNavigate = void Function(int pageId);
typedef VisualFlowAsyncAction = Future<void> Function(VisualFlowStep step);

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
    this.start = 0,
    this.end = 0,
    this.increment = 1,
    this.source,
    this.itemVariable,
    this.durationMs = 0,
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
  final int start, end, increment;
  final String? source, itemVariable;
  final int durationMs;

  static const supportedTypes = <String>{
    'set', 'toggle', 'if', 'repeat', 'navigate', 'let', 'for', 'while', 'forEach', 'wait', 'asyncAction',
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
    if (type == 'for') 'start': start,
    if (type == 'for') 'end': end,
    if (type == 'for') 'increment': increment,
    if (source != null) 'source': source,
    if (itemVariable != null) 'itemVariable': itemVariable,
    if (type == 'wait') 'durationMs': durationMs,
  };

  factory VisualFlowStep.fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString() ?? '';
    if (!supportedTypes.contains(type)) {
      throw FormatException('Unsupported visual flow step: $type');
    }
    final operator = json['operator']?.toString() ?? 'equals';
    if ((type == 'if' || type == 'while') && json['condition'] == null && !supportedOperators.contains(operator)) {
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
    final increment = (json['increment'] as num?)?.toInt() ?? 1;
    if (type == 'for' && increment == 0) throw const FormatException('For increment cannot be zero');
    if (type == 'forEach' && ((json['source']?.toString().trim().isEmpty ?? true) || (json['itemVariable']?.toString().trim().isEmpty ?? true))) throw const FormatException('ForEach requires a list source and item variable');
    final durationMs=(json['durationMs'] as num?)?.toInt()??0;
    if(type=='wait'&&(durationMs<0||durationMs>30000))throw const FormatException('Wait duration must be between 0 and 30000 ms');
    if(type=='asyncAction'&&(json['value']?.toString().trim().isEmpty??true))throw const FormatException('Async action name is required');
    if (type == 'navigate' && (target == null || target < 1)) {
      throw const FormatException('Navigation requires a valid page id');
    }
    if ((type == 'set' || type == 'toggle' || type == 'let') &&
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
      start: (json['start'] as num?)?.toInt() ?? 0,
      end: (json['end'] as num?)?.toInt() ?? 0,
      increment: increment,
      source: json['source']?.toString(),
      itemVariable: json['itemVariable']?.toString(),
      durationMs: durationMs,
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
    final locals = <String, Object?>{};

    bool evaluate(VisualFlowCondition condition) {
      if(condition.operator=='and'){
        for(final child in condition.conditions){if(!evaluate(child))return false;}return true;
      }
      if(condition.operator=='or'){
        for(final child in condition.conditions){if(evaluate(child))return true;}return false;
      }
      if(condition.operator=='not')return !evaluate(condition.conditions.single);
      final key=condition.variable!;
      if(!locals.containsKey(key)&&!state.containsKey(key)){errors.add('Unknown variable: $key');return false;}
      final actual=locals.containsKey(key)?locals[key]:state[key],expected=condition.expected;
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

    bool matches(VisualFlowStep step) {
      if(step.condition!=null)return evaluate(step.condition!);
      final key = step.variable!;
      if (!locals.containsKey(key) && !state.containsKey(key)) {
        errors.add('Unknown variable: $key');
        return false;
      }
      final actual = locals.containsKey(key) ? locals[key] : state[key];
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
          case 'let':
            final key = step.variable!;
            final target = step.type == 'let' || locals.containsKey(key) ? locals : state;
            if (step.type == 'let' && target.containsKey(key)) { errors.add('Local variable already exists: $key'); break; }
            if (step.type == 'set' && !target.containsKey(key)) { errors.add('Unknown variable: $key'); break; }
            final current = target[key];
            if (step.type == 'let' || (current is bool && step.value is bool) || (current is int && step.value is int) || (current is String && step.value is String)) { target[key] = step.value; } else { errors.add('Value type does not match variable: $key'); }
            break;
          case 'toggle':
            final key = step.variable!;
            final target = locals.containsKey(key) ? locals : state;
            if (target[key] is bool) {
              target[key] = !(target[key] as bool);
            } else {
              errors.add('Toggle requires a boolean variable: $key');
            }
            break;
          case 'if':
            run(matches(step)
                ? step.thenSteps : step.elseSteps, depth + 1);
            break;
          case 'repeat':
            for (var i = 0; i < step.times.clamp(1, 100) && !truncated; i++) { run(step.thenSteps, depth + 1); }
            break;
          case 'for':
            final key=step.variable ?? 'index', had=locals.containsKey(key), previous=locals[key];
            var value=step.start, iterations=0;
            while((step.increment>0?value<step.end:value>step.end)&&iterations<100&&!truncated){
              locals[key]=value;run(step.thenSteps,depth+1);value+=step.increment;iterations++;
            }
            if(had)locals[key]=previous;else locals.remove(key);
            if(iterations==100)errors.add('For loop reached iteration limit');
            break;
          case 'while':
            var iterations=0;
            while(iterations<100&&!truncated&&evaluate(step.condition ?? VisualFlowCondition(operator:step.operator,variable:step.variable,expected:step.expected))){
              run(step.thenSteps,depth+1);iterations++;
            }
            if(iterations==100)errors.add('While loop reached iteration limit');
            break;
          case 'forEach':
            final rawSource=state[step.source];
            final source=rawSource is List?rawSource:rawSource is String?rawSource.split(',').map((e)=>e.trim()).toList():null;
            if(source==null){errors.add('ForEach source must be a list or comma-separated string: ${step.source}');break;}
            final key=step.itemVariable!,had=locals.containsKey(key),previous=locals[key];
            for(final item in source.take(100)){if(truncated)break;locals[key]=item;run(step.thenSteps,depth+1);}
            if(had)locals[key]=previous;else locals.remove(key);
            if(source.length>100)errors.add('ForEach reached iteration limit');
            break;
          case 'wait': errors.add('wait requires executeAsync'); break;
          case 'asyncAction': errors.add('asyncAction requires executeAsync'); break;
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
  Future<VisualFlowResult> executeAsync(
    List<VisualFlowStep> steps, Map<String,Object?> state,
    {VisualFlowNavigate? onNavigate, VisualFlowAsyncAction? onAsyncAction, int maxExecutedSteps=500}
  ) async {
    var executed=0, truncated=false;
    final errors=<String>[], locals=<String,Object?>{};
    bool evaluate(VisualFlowCondition c){
      if(c.operator=='and')return c.conditions.every(evaluate);
      if(c.operator=='or')return c.conditions.any(evaluate);
      if(c.operator=='not')return !evaluate(c.conditions.single);
      final key=c.variable!;
      if(!locals.containsKey(key)&&!state.containsKey(key)){errors.add('Unknown variable: $key');return false;}
      final actual=locals.containsKey(key)?locals[key]:state[key], expected=c.expected;
      switch(c.operator){
        case 'equals':return actual==expected;
        case 'notEquals':return actual!=expected;
        case 'greaterThan':if(actual is num&&expected is num)return actual>expected;errors.add('greaterThan requires numeric values');return false;
        case 'lessThan':if(actual is num&&expected is num)return actual<expected;errors.add('lessThan requires numeric values');return false;
        case 'isTrue':return actual==true;
        case 'isFalse':return actual==false;
        default:errors.add('Unsupported condition operator');return false;
      }
    }
    Future<void> run(List<VisualFlowStep> batch,int depth) async {
      if(depth>12){errors.add('Maximum visual flow nesting depth exceeded');return;}
      for(final step in batch){
        if(executed>=maxExecutedSteps){truncated=true;return;} executed++;
        switch(step.type){
          case 'set':case 'let':
            final key=step.variable!, target=step.type=='let'||locals.containsKey(step.variable)?locals:state;
            if(step.type=='let'&&target.containsKey(key)){errors.add('Local variable already exists: $key');}
            else if(step.type=='set'&&!target.containsKey(key)){errors.add('Unknown variable: $key');}
            else if(step.type=='let'||(target[key] is bool&&step.value is bool)||(target[key] is int&&step.value is int)||(target[key] is String&&step.value is String)){target[key]=step.value;}
            else{errors.add('Value type does not match variable: $key');}
            break;
          case 'toggle':
            final key=step.variable!, target=locals.containsKey(step.variable)?locals:state;
            if(target[key] is bool)target[key]=!(target[key] as bool);else errors.add('Toggle requires a boolean variable: $key');
            break;
          case 'if':
            final condition=step.condition??VisualFlowCondition(operator:step.operator,variable:step.variable,expected:step.expected);
            await run(evaluate(condition)?step.thenSteps:step.elseSteps,depth+1);
            break;
          case 'repeat':
            for(var i=0;i<step.times.clamp(1,100)&&!truncated;i++)await run(step.thenSteps,depth+1);
            break;
          case 'for':
            final key=step.variable??'index', had=locals.containsKey(key), previous=locals[key];
            var value=step.start, count=0;
            while((step.increment>0?value<step.end:value>step.end)&&count<100&&!truncated){locals[key]=value;await run(step.thenSteps,depth+1);value+=step.increment;count++;}
            if(had)locals[key]=previous;else locals.remove(key);
            if(count==100)errors.add('For loop reached iteration limit');
            break;
          case 'while':
            final condition=step.condition??VisualFlowCondition(operator:step.operator,variable:step.variable,expected:step.expected);
            var count=0;while(count<100&&!truncated&&evaluate(condition)){await run(step.thenSteps,depth+1);count++;}
            if(count==100)errors.add('While loop reached iteration limit');
            break;
          case 'forEach':
            final rawSource=state[step.source];
            final source=rawSource is List?rawSource:rawSource is String?rawSource.split(',').map((e)=>e.trim()).toList():null;
            if(source==null){errors.add('ForEach source must be a list or comma-separated string: ${step.source}');break;}
            final key=step.itemVariable!,had=locals.containsKey(key),previous=locals[key];
            for(final item in source.take(100)){if(truncated)break;locals[key]=item;await run(step.thenSteps,depth+1);}
            if(had)locals[key]=previous;else locals.remove(key);
            if(source.length>100)errors.add('ForEach reached iteration limit');
            break;
          case 'wait':await Future<void>.delayed(Duration(milliseconds:step.durationMs));break;
          case 'asyncAction':
            if(onAsyncAction==null){errors.add('No async handler registered for ${step.value}');}
            else{try{await onAsyncAction(step);}catch(error){errors.add('Async action failed: $error');}}
            break;
          case 'navigate':onNavigate?.call(step.targetPageId!);break;
          default:errors.add('Unsupported async flow step: ${step.type}');
        }
        if(truncated)return;
      }
    }
    await run(steps,0);
    return VisualFlowResult(executedSteps:executed,truncated:truncated,errors:List.unmodifiable(errors));
  }
}
