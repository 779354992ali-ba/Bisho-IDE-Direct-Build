/// Sandboxed interpreter for persisted Visual Designer event JSON.
/// No Dart source evaluation, arbitrary method calls, file access or network I/O.
class VisualPreviewResult {
  const VisualPreviewResult({required this.variables,required this.messages,required this.textUpdates,required this.colorUpdates,required this.navigationTarget,required this.steps});
  final Map<String,Object?> variables;
  final List<String> messages;
  final Map<int,String> textUpdates;
  final Map<int,int> colorUpdates;
  final int? navigationTarget;
  final int steps;
}

class VisualPreviewRuntime {
  VisualPreviewRuntime({this.maxSteps=1000,this.maxLoopIterations=100});
  final int maxSteps;
  final int maxLoopIterations;
  int _steps=0;
  int? _navigationTarget;
  final Map<String,Object?> _variables=<String,Object?>{};
  final List<String> _messages=<String>[];
  final Map<int,String> _textUpdates=<int,String>{};
  final Map<int,int> _colorUpdates=<int,int>{};

  VisualPreviewResult execute(List<Map<String,dynamic>> blocks,{Map<String,Object?> initialVariables=const {}}){
    _steps=0;_navigationTarget=null;_variables..clear()..addAll(initialVariables);
    _messages.clear();_textUpdates.clear();_colorUpdates.clear();
    _visit(blocks,0);
    return VisualPreviewResult(variables:Map.unmodifiable(_variables),messages:List.unmodifiable(_messages),textUpdates:Map.unmodifiable(_textUpdates),colorUpdates:Map.unmodifiable(_colorUpdates),navigationTarget:_navigationTarget,steps:_steps);
  }

  Future<VisualPreviewResult> executeAsync(List<Map<String,dynamic>> blocks,{Map<String,Object?> initialVariables=const {},Future<Object?> Function(String,Map<String,dynamic>,Map<String,Object?>)? onExternalOperation}) async{
    _steps=0;_navigationTarget=null;_variables..clear()..addAll(initialVariables);
    _messages.clear();_textUpdates.clear();_colorUpdates.clear();
    await _visitAsync(blocks,0,onExternalOperation);
    return VisualPreviewResult(variables:Map.unmodifiable(_variables),messages:List.unmodifiable(_messages),textUpdates:Map.unmodifiable(_textUpdates),colorUpdates:Map.unmodifiable(_colorUpdates),navigationTarget:_navigationTarget,steps:_steps);
  }

  void _tick(int depth){if(depth>64)throw StateError('Visual event nesting exceeds 64 levels.');if(++_steps>maxSteps)throw StateError('Visual preview stopped after $maxSteps safe steps.');}
  List<Map<String,dynamic>> _list(Object? raw)=>raw is List?raw.whereType<Map>().map((v)=>Map<String,dynamic>.from(v)).toList():<Map<String,dynamic>>[];
  Map<String,dynamic> _inputs(Map<String,dynamic> block)=>Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
  num? _number(Object? value)=>value is num?value:num.tryParse(value?.toString()??'');
  Object? _jsonPath(Object? source, String path) {
    var current = source;
    var normalized = path.trim();
    if (normalized.startsWith(r'$.')) normalized = normalized.substring(2);
    if (normalized.length == 1 && normalized.codeUnitAt(0) == 36) return current;
    final segments = normalized
        .replaceAllMapped(RegExp(r'\[(\d+)\]'), (match) => '.' + match.group(1)!)
        .split('.')
        .where((part) => part.isNotEmpty);
    for (final segment in segments) {
      if (current is Map) {
        current = current[segment];
      } else if (current is List) {
        final index = int.tryParse(segment);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
      if (current == null) return null;
    }
    return current;
  }

  Object? _resolve(Object? raw){
    if(raw is! String)return raw;
    final value=raw.trim();
    if(value=='true')return true;
    if(value=='false')return false;
    if(value=='null')return null;
    final number=num.tryParse(value);if(number!=null)return number;
    if(_variables.containsKey(value))return _variables[value];
    if(value.length>=2&&((value.startsWith("'")&&value.endsWith("'"))||(value.startsWith('"')&&value.endsWith('"'))))return value.substring(1,value.length-1);
    final arithmetic=RegExp(r'^([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)\s*([+*/-])\s*([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)$').firstMatch(value);
    if(arithmetic!=null){
      final a=_number(_resolve(arithmetic.group(1))),b=_number(_resolve(arithmetic.group(3)));
      if(a!=null&&b!=null){switch(arithmetic.group(2)){case '+':return a+b;case '-':return a-b;case '*':return a*b;case '/':if(b!=0)return a/b;throw StateError('Division by zero in preview.');}}
    }
    return raw;
  }

  Object? _value(Object? raw){
    if(raw is! Map)return _resolve(raw);
    final map=Map<String,dynamic>.from(raw),inputs=Map<String,dynamic>.from((map['inputs'] as Map?)??const {});
    switch(map['type']?.toString()){
      case 'literal':return inputs.containsKey('value')?inputs['value']:map['value'];
      case 'getVariable':return _variables[inputs['name']?.toString()]??inputs['default'];
      case 'compare':
        final left=_value(inputs['left']),right=_value(inputs['right']),op=inputs['operator']?.toString()??'==';
        final a=_number(left),b=_number(right);
        switch(op){case '==':return left==right||'$left'=='$right';case '!=':return !(left==right||'$left'=='$right');case '>':return a!=null&&b!=null&&a>b;case '<':return a!=null&&b!=null&&a<b;case '>=':return a!=null&&b!=null&&a>=b;case '<=':return a!=null&&b!=null&&a<=b;}
        return false;
      case 'logical':
        final left=_value(inputs['left'])==true,right=_value(inputs['right'])==true;
        return inputs['operator']=='||'?left||right:left&&right;
      default:
        if(inputs.containsKey('value'))return _value(inputs['value']);
        if(inputs.containsKey('expression'))return _value(inputs['expression']);
        return map['value'];
    }
  }

  bool _condition(Object? raw){
    if(raw is Map)return _value(raw)==true;
    if(raw is bool)return raw;
    final text=raw?.toString().trim()??'';
    final match=RegExp(r'^([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)\s*(==|!=|>=|<=|>|<)\s*([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)$').firstMatch(text);
    if(match!=null){
      final left=_resolve(match.group(1)),right=_resolve(match.group(3)),op=match.group(2),a=_number(left),b=_number(right);
      switch(op){case '==':return left==right||'$left'=='$right';case '!=':return !(left==right||'$left'=='$right');case '>':return a!=null&&b!=null&&a>b;case '<':return a!=null&&b!=null&&a<b;case '>=':return a!=null&&b!=null&&a>=b;case '<=':return a!=null&&b!=null&&a<=b;}
    }
    return _resolve(text)==true;
  }

  void _assign(String source){
    final match=RegExp(r'^\s*(?:var\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*(\+=|-=|\*=|/=|=|\+\+|--)\s*(-?\d+(?:\.\d+)?|[A-Za-z_][A-Za-z0-9_]*|true|false|null)?\s*;?\s*$').firstMatch(source);
    if(match==null)throw FormatException('Unsupported safe assignment: $source');
    final name=match.group(1)!,op=match.group(2)!,rhs=_resolve(match.group(3)??'1'),current=_number(_variables[name])??0,amount=_number(rhs)??0;
    switch(op){case '=':_variables[name]=rhs;break;case '++':_variables[name]=current+1;break;case '--':_variables[name]=current-1;break;case '+=':_variables[name]=current+amount;break;case '-=':_variables[name]=current-amount;break;case '*=':_variables[name]=current*amount;break;case '/=':if(amount==0)throw StateError('Division by zero in preview.');_variables[name]=current/amount;break;}
  }

  void _visit(List<Map<String,dynamic>> blocks,int depth){
    for(final block in blocks){
      _tick(depth);
      final type=block['type']?.toString()??'',inputs=_inputs(block);
      switch(type){
        case 'event':_visit(_list(block['children']),depth+1);break;
        case 'literal':case 'condition':case 'compare':case 'logical':case 'getVariable':break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'';if(name.isEmpty)throw const FormatException('setVariable requires a name.');
          final raw=inputs.containsKey('expression')?inputs['expression']:inputs['value'];_variables[name]=_value(raw);break;
        case 'extractJsonField':
          final sourceName=inputs['sourceVariable']?.toString()??'apiResponse';
          final sourceKey=inputs['sourceStateKey']?.toString()??'';
          final source=sourceKey.isNotEmpty?_variables[sourceKey]:_variables[sourceName];
          final extracted=_jsonPath(source,inputs['path']?.toString()??'');
          final variable=inputs['variable']?.toString()??'';
          final stateKey=inputs['stateKey']?.toString()??'';
          if(variable.isNotEmpty)_variables[variable]=extracted;
          if(stateKey.isNotEmpty){_variables[stateKey]=extracted;_variables['__bisho_shared_'+stateKey]=extracted;}
          break;

        case 'ifElse':
          if(_condition(inputs['condition']??inputs['expression']??block['value'])){_visit(_list(block['children']),depth+1);}
          else{
            var matched=false;
            for(final branch in _list(block['elseIfBranches']??block['elseIf'])){if(_condition(branch['condition'])){_visit(_list(branch['children']),depth+1);matched=true;break;}}
            if(!matched)_visit(_list(block['elseChildren']??block['elseBlocks']),depth+1);
          }break;
        case 'loop':
          final count=(_number(inputs['count'])??0).toInt().clamp(0,maxLoopIterations);
          for(var i=0;i<count;i++){_variables[inputs['index']?.toString()??'index']=i;try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forLoop':case 'for':
          final init=inputs['initializer']?.toString()??'',condition=inputs['condition']?.toString()??'',update=inputs['update']?.toString()??'';
          if(init.isNotEmpty)_assign(init);
          for(var i=0;i<maxLoopIterations&&_condition(condition);i++){_tick(depth);try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{}on _PreviewBreak{break;}if(update.isNotEmpty)_assign(update);}break;
        case 'whileLoop':case 'while':
          for(var i=0;i<maxLoopIterations&&_condition(inputs['condition']);i++){_tick(depth);try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forEachLoop':case 'forEach':
          final iterable=_resolve(inputs['iterable']?.toString()??'');
          if(iterable is List){for(final item in iterable.take(maxLoopIterations)){_variables[inputs['item']?.toString()??'item']=item;try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}}break;
        case 'breakLoop':throw _PreviewBreak();
        case 'continueLoop':throw _PreviewContinue();
        case 'awaitResult':case 'await':
          if(!inputs.containsKey('mockResult'))throw UnsupportedError('Async/network actions are not executed in safe preview; supply mockResult to preview success.');
          final resultName=inputs['resultVariable']?.toString();if(resultName!=null&&resultName.isNotEmpty)_variables[resultName]=inputs['mockResult'];
          _messages.add('تم استخدام نتيجة تجريبية لطلب غير متصل.');_visit(_list(block['successChildren']??block['successBlocks']),depth+1);break;
        case 'tryCatch':
          try{_visit(_list(block['children']),depth+1);}catch(error){_variables[inputs['errorVariable']?.toString()??'error']=error.toString();_visit(_list(block['catchChildren']??block['catchBlocks']),depth+1);}break;
        case 'showMessage':case 'showDialog':_messages.add(inputs['message']?.toString()??inputs['title']?.toString()??'');break;
        case 'setText':
          final id=_number(inputs['targetNodeId'])?.toInt();if(id!=null)_textUpdates[id]=inputs['text']?.toString()??'';break;
        case 'setColor':
          final id=_number(inputs['targetNodeId'])?.toInt(),raw=(inputs['color']?.toString()??'').replaceFirst('#','');
          if(id!=null&&RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(raw)){final color=int.parse(raw,radix:16);_colorUpdates[id]=raw.length==6?0xFF000000|color:color;}break;
        case 'navigate':
          final id=_number(inputs['screenId']??inputs['targetPageId'])?.toInt();if(id!=null)_navigationTarget=id;break;
        case 'returnValue':return;
        case 'callFunction':case 'httpRequest':case 'saveLocal':case 'readLocal':case 'openUrl':case 'pickFile':case 'pickImage':case 'playAudio':case 'hiveSave':case 'hiveRead':case 'firebaseSignIn':case 'firestoreWrite':case 'firestoreRead':
          throw UnsupportedError('The $type action is unavailable in offline safe preview.');
        default:throw UnsupportedError('Unknown visual event block: $type');
      }
      if(block['next'] is Map)_visit([Map<String,dynamic>.from(block['next'] as Map)],depth+1);
    }
  }
  Future<void> _visitAsync(List<Map<String,dynamic>> blocks,int depth,Future<Object?> Function(String,Map<String,dynamic>,Map<String,Object?>)? onExternalOperation) async{
    for(final block in blocks){
      _tick(depth);
      final type=block['type']?.toString()??'',inputs=_inputs(block);
      switch(type){
        case 'event':await _visitAsync(_list(block['children']),depth+1,onExternalOperation);break;
        case 'literal':case 'condition':case 'compare':case 'logical':case 'getVariable':break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'';if(name.isEmpty)throw const FormatException('setVariable requires a name.');
          final raw=inputs.containsKey('expression')?inputs['expression']:inputs['value'];_variables[name]=_value(raw);break;

        case 'extractJsonField':
          final sourceName=inputs['sourceVariable']?.toString()??'apiResponse';
          final sourceKey=inputs['sourceStateKey']?.toString()??'';
          final source=sourceKey.isNotEmpty?_variables[sourceKey]:_variables[sourceName];
          final extracted=_jsonPath(source,inputs['path']?.toString()??'');
          final variable=inputs['variable']?.toString()??'';
          final stateKey=inputs['stateKey']?.toString()??'';
          if(variable.isNotEmpty)_variables[variable]=extracted;
          if(stateKey.isNotEmpty){_variables[stateKey]=extracted;_variables['__bisho_shared_'+stateKey]=extracted;}
          break;
        case 'ifElse':
          if(_condition(inputs['condition']??inputs['expression']??block['value'])){await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}
          else{
            var matched=false;
            for(final branch in _list(block['elseIfBranches']??block['elseIf'])){if(_condition(branch['condition'])){await _visitAsync(_list(branch['children']),depth+1,onExternalOperation);matched=true;break;}}
            if(!matched)await _visitAsync(_list(block['elseChildren']??block['elseBlocks']),depth+1,onExternalOperation);
          }break;
        case 'loop':
          final count=(_number(inputs['count'])??0).toInt().clamp(0,maxLoopIterations);
          for(var i=0;i<count;i++){_variables[inputs['index']?.toString()??'index']=i;try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forLoop':case 'for':
          final init=inputs['initializer']?.toString()??'',condition=inputs['condition']?.toString()??'',update=inputs['update']?.toString()??'';
          if(init.isNotEmpty)_assign(init);
          for(var i=0;i<maxLoopIterations&&_condition(condition);i++){_tick(depth);try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{}on _PreviewBreak{break;}if(update.isNotEmpty)_assign(update);}break;
        case 'whileLoop':case 'while':
          for(var i=0;i<maxLoopIterations&&_condition(inputs['condition']);i++){_tick(depth);try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forEachLoop':case 'forEach':
          final iterable=_resolve(inputs['iterable']?.toString()??'');
          if(iterable is List){for(final item in iterable.take(maxLoopIterations)){_variables[inputs['item']?.toString()??'item']=item;try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}}break;
        case 'breakLoop':throw _PreviewBreak();
        case 'continueLoop':throw _PreviewContinue();
        case 'awaitResult':case 'await':
          if(!inputs.containsKey('mockResult'))throw UnsupportedError('Async/network actions are not executed in safe preview; supply mockResult to preview success.');
          final resultName=inputs['resultVariable']?.toString();if(resultName!=null&&resultName.isNotEmpty)_variables[resultName]=inputs['mockResult'];
          _messages.add('تم استخدام نتيجة تجريبية لطلب غير متصل.');await _visitAsync(_list(block['successChildren']??block['successBlocks']),depth+1,onExternalOperation);break;
        case 'tryCatch':
          try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}catch(error){_variables[inputs['errorVariable']?.toString()??'error']=error.toString();await _visitAsync(_list(block['catchChildren']??block['catchBlocks']),depth+1,onExternalOperation);}break;
        case 'showMessage':case 'showDialog':_messages.add(inputs['message']?.toString()??inputs['title']?.toString()??'');break;
        case 'setText':
          final id=_number(inputs['targetNodeId'])?.toInt();if(id!=null)_textUpdates[id]=inputs['text']?.toString()??'';break;
        case 'setColor':
          final id=_number(inputs['targetNodeId'])?.toInt(),raw=(inputs['color']?.toString()??'').replaceFirst('#','');
          if(id!=null&&RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(raw)){final color=int.parse(raw,radix:16);_colorUpdates[id]=raw.length==6?0xFF000000|color:color;}break;
        case 'navigate':
          final id=_number(inputs['screenId']??inputs['targetPageId'])?.toInt();if(id!=null)_navigationTarget=id;break;
        case 'dbInsert':case 'dbQuery':case 'dbUpdate':case 'dbDelete':
        case 'saveLocal':case 'readLocal':case 'callApi':case 'pickFile':case 'pickImage':
          if(onExternalOperation==null)throw UnsupportedError('The $type action is unavailable in this preview.');
          final result=await onExternalOperation(type,inputs,_variables);
          final resultName=type=='callApi'?(inputs['responseVariable']?.toString()??'apiResponse'):(inputs['variable']?.toString()??(type=='saveLocal'?'':'savedValue'));
          if(resultName.isNotEmpty&&type!='saveLocal')_variables[resultName]=result;
          break;
        case 'returnValue':return;
        case 'callFunction':case 'httpRequest':case 'openUrl':case 'pickFile':case 'pickImage':case 'playAudio':case 'hiveSave':case 'hiveRead':case 'firebaseSignIn':case 'firestoreWrite':case 'firestoreRead':
          throw UnsupportedError('The $type action is unavailable in offline safe preview.');
        default:throw UnsupportedError('Unknown visual event block: $type');
      }
      if(block['next'] is Map)await _visitAsync([Map<String,dynamic>.from(block['next'] as Map)],depth+1,onExternalOperation);
    }
  }
}
class _PreviewBreak implements Exception {}
class _PreviewContinue implements Exception {}
) return current;
    final segments = normalized
        .replaceAllMapped(RegExp(r'\[(\d+)\]'), (match) => '.' + match.group(1)!)
        .split('.')
        .where((part) => part.isNotEmpty);
    for (final segment in segments) {
      if (current is Map) {
        current = current[segment];
      } else if (current is List) {
        final index = int.tryParse(segment);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
      if (current == null) return null;
    }
    return current;
  }


  Object? _resolve(Object? raw){
    if(raw is! String)return raw;
    final value=raw.trim();
    if(value=='true')return true;
    if(value=='false')return false;
    if(value=='null')return null;
    final number=num.tryParse(value);if(number!=null)return number;
    if(_variables.containsKey(value))return _variables[value];
    if(value.length>=2&&((value.startsWith("'")&&value.endsWith("'"))||(value.startsWith('"')&&value.endsWith('"'))))return value.substring(1,value.length-1);
    final arithmetic=RegExp(r'^([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)\s*([+*/-])\s*([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)$').firstMatch(value);
    if(arithmetic!=null){
      final a=_number(_resolve(arithmetic.group(1))),b=_number(_resolve(arithmetic.group(3)));
      if(a!=null&&b!=null){switch(arithmetic.group(2)){case '+':return a+b;case '-':return a-b;case '*':return a*b;case '/':if(b!=0)return a/b;throw StateError('Division by zero in preview.');}}
    }
    return raw;
  }

  Object? _value(Object? raw){
    if(raw is! Map)return _resolve(raw);
    final map=Map<String,dynamic>.from(raw),inputs=Map<String,dynamic>.from((map['inputs'] as Map?)??const {});
    switch(map['type']?.toString()){
      case 'literal':return inputs.containsKey('value')?inputs['value']:map['value'];
      case 'getVariable':return _variables[inputs['name']?.toString()]??inputs['default'];
      case 'compare':
        final left=_value(inputs['left']),right=_value(inputs['right']),op=inputs['operator']?.toString()??'==';
        final a=_number(left),b=_number(right);
        switch(op){case '==':return left==right||'$left'=='$right';case '!=':return !(left==right||'$left'=='$right');case '>':return a!=null&&b!=null&&a>b;case '<':return a!=null&&b!=null&&a<b;case '>=':return a!=null&&b!=null&&a>=b;case '<=':return a!=null&&b!=null&&a<=b;}
        return false;
      case 'logical':
        final left=_value(inputs['left'])==true,right=_value(inputs['right'])==true;
        return inputs['operator']=='||'?left||right:left&&right;
      default:
        if(inputs.containsKey('value'))return _value(inputs['value']);
        if(inputs.containsKey('expression'))return _value(inputs['expression']);
        return map['value'];
    }
  }

  bool _condition(Object? raw){
    if(raw is Map)return _value(raw)==true;
    if(raw is bool)return raw;
    final text=raw?.toString().trim()??'';
    final match=RegExp(r'^([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)\s*(==|!=|>=|<=|>|<)\s*([A-Za-z_][A-Za-z0-9_]*|-?\d+(?:\.\d+)?)$').firstMatch(text);
    if(match!=null){
      final left=_resolve(match.group(1)),right=_resolve(match.group(3)),op=match.group(2),a=_number(left),b=_number(right);
      switch(op){case '==':return left==right||'$left'=='$right';case '!=':return !(left==right||'$left'=='$right');case '>':return a!=null&&b!=null&&a>b;case '<':return a!=null&&b!=null&&a<b;case '>=':return a!=null&&b!=null&&a>=b;case '<=':return a!=null&&b!=null&&a<=b;}
    }
    return _resolve(text)==true;
  }

  void _assign(String source){
    final match=RegExp(r'^\s*(?:var\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*(\+=|-=|\*=|/=|=|\+\+|--)\s*(-?\d+(?:\.\d+)?|[A-Za-z_][A-Za-z0-9_]*|true|false|null)?\s*;?\s*$').firstMatch(source);
    if(match==null)throw FormatException('Unsupported safe assignment: $source');
    final name=match.group(1)!,op=match.group(2)!,rhs=_resolve(match.group(3)??'1'),current=_number(_variables[name])??0,amount=_number(rhs)??0;
    switch(op){case '=':_variables[name]=rhs;break;case '++':_variables[name]=current+1;break;case '--':_variables[name]=current-1;break;case '+=':_variables[name]=current+amount;break;case '-=':_variables[name]=current-amount;break;case '*=':_variables[name]=current*amount;break;case '/=':if(amount==0)throw StateError('Division by zero in preview.');_variables[name]=current/amount;break;}
  }

  void _visit(List<Map<String,dynamic>> blocks,int depth){
    for(final block in blocks){
      _tick(depth);
      final type=block['type']?.toString()??'',inputs=_inputs(block);
      switch(type){
        case 'event':_visit(_list(block['children']),depth+1);break;
        case 'literal':case 'condition':case 'compare':case 'logical':case 'getVariable':break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'';if(name.isEmpty)throw const FormatException('setVariable requires a name.');
          final raw=inputs.containsKey('expression')?inputs['expression']:inputs['value'];_variables[name]=_value(raw);break;

        case 'extractJsonField':
          final sourceName=inputs['sourceVariable']?.toString()??'apiResponse';
          final sourceKey=inputs['sourceStateKey']?.toString()??'';
          final source=sourceKey.isNotEmpty?_variables[sourceKey]:_variables[sourceName];
          final extracted=_jsonPath(source,inputs['path']?.toString()??'');
          final variable=inputs['variable']?.toString()??'';
          final stateKey=inputs['stateKey']?.toString()??'';
          if(variable.isNotEmpty)_variables[variable]=extracted;
          if(stateKey.isNotEmpty){_variables[stateKey]=extracted;_variables['__bisho_shared_'+stateKey]=extracted;}
          break;
        case 'ifElse':
          if(_condition(inputs['condition']??inputs['expression']??block['value'])){_visit(_list(block['children']),depth+1);}
          else{
            var matched=false;
            for(final branch in _list(block['elseIfBranches']??block['elseIf'])){if(_condition(branch['condition'])){_visit(_list(branch['children']),depth+1);matched=true;break;}}
            if(!matched)_visit(_list(block['elseChildren']??block['elseBlocks']),depth+1);
          }break;
        case 'loop':
          final count=(_number(inputs['count'])??0).toInt().clamp(0,maxLoopIterations);
          for(var i=0;i<count;i++){_variables[inputs['index']?.toString()??'index']=i;try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forLoop':case 'for':
          final init=inputs['initializer']?.toString()??'',condition=inputs['condition']?.toString()??'',update=inputs['update']?.toString()??'';
          if(init.isNotEmpty)_assign(init);
          for(var i=0;i<maxLoopIterations&&_condition(condition);i++){_tick(depth);try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{}on _PreviewBreak{break;}if(update.isNotEmpty)_assign(update);}break;
        case 'whileLoop':case 'while':
          for(var i=0;i<maxLoopIterations&&_condition(inputs['condition']);i++){_tick(depth);try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forEachLoop':case 'forEach':
          final iterable=_resolve(inputs['iterable']?.toString()??'');
          if(iterable is List){for(final item in iterable.take(maxLoopIterations)){_variables[inputs['item']?.toString()??'item']=item;try{_visit(_list(block['children']),depth+1);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}}break;
        case 'breakLoop':throw _PreviewBreak();
        case 'continueLoop':throw _PreviewContinue();
        case 'awaitResult':case 'await':
          if(!inputs.containsKey('mockResult'))throw UnsupportedError('Async/network actions are not executed in safe preview; supply mockResult to preview success.');
          final resultName=inputs['resultVariable']?.toString();if(resultName!=null&&resultName.isNotEmpty)_variables[resultName]=inputs['mockResult'];
          _messages.add('تم استخدام نتيجة تجريبية لطلب غير متصل.');_visit(_list(block['successChildren']??block['successBlocks']),depth+1);break;
        case 'tryCatch':
          try{_visit(_list(block['children']),depth+1);}catch(error){_variables[inputs['errorVariable']?.toString()??'error']=error.toString();_visit(_list(block['catchChildren']??block['catchBlocks']),depth+1);}break;
        case 'showMessage':case 'showDialog':_messages.add(inputs['message']?.toString()??inputs['title']?.toString()??'');break;
        case 'setText':
          final id=_number(inputs['targetNodeId'])?.toInt();if(id!=null)_textUpdates[id]=inputs['text']?.toString()??'';break;
        case 'setColor':
          final id=_number(inputs['targetNodeId'])?.toInt(),raw=(inputs['color']?.toString()??'').replaceFirst('#','');
          if(id!=null&&RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(raw)){final color=int.parse(raw,radix:16);_colorUpdates[id]=raw.length==6?0xFF000000|color:color;}break;
        case 'navigate':
          final id=_number(inputs['screenId']??inputs['targetPageId'])?.toInt();if(id!=null)_navigationTarget=id;break;
        case 'returnValue':return;
        case 'callFunction':case 'httpRequest':case 'saveLocal':case 'readLocal':case 'openUrl':case 'playAudio':case 'hiveSave':case 'hiveRead':case 'firebaseSignIn':case 'firestoreWrite':case 'firestoreRead':
          throw UnsupportedError('The $type action is unavailable in offline safe preview.');
        default:throw UnsupportedError('Unknown visual event block: $type');
      }
      if(block['next'] is Map)_visit([Map<String,dynamic>.from(block['next'] as Map)],depth+1);
    }
  }
  Future<void> _visitAsync(List<Map<String,dynamic>> blocks,int depth,Future<Object?> Function(String,Map<String,dynamic>,Map<String,Object?>)? onExternalOperation) async{
    for(final block in blocks){
      _tick(depth);
      final type=block['type']?.toString()??'',inputs=_inputs(block);
      switch(type){
        case 'event':await _visitAsync(_list(block['children']),depth+1,onExternalOperation);break;
        case 'literal':case 'condition':case 'compare':case 'logical':case 'getVariable':break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'';if(name.isEmpty)throw const FormatException('setVariable requires a name.');
          final raw=inputs.containsKey('expression')?inputs['expression']:inputs['value'];_variables[name]=_value(raw);break;

        case 'extractJsonField':
          final sourceName=inputs['sourceVariable']?.toString()??'apiResponse';
          final sourceKey=inputs['sourceStateKey']?.toString()??'';
          final source=sourceKey.isNotEmpty?_variables[sourceKey]:_variables[sourceName];
          final extracted=_jsonPath(source,inputs['path']?.toString()??'');
          final variable=inputs['variable']?.toString()??'';
          final stateKey=inputs['stateKey']?.toString()??'';
          if(variable.isNotEmpty)_variables[variable]=extracted;
          if(stateKey.isNotEmpty){_variables[stateKey]=extracted;_variables['__bisho_shared_'+stateKey]=extracted;}
          break;
        case 'ifElse':
          if(_condition(inputs['condition']??inputs['expression']??block['value'])){await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}
          else{
            var matched=false;
            for(final branch in _list(block['elseIfBranches']??block['elseIf'])){if(_condition(branch['condition'])){await _visitAsync(_list(branch['children']),depth+1,onExternalOperation);matched=true;break;}}
            if(!matched)await _visitAsync(_list(block['elseChildren']??block['elseBlocks']),depth+1,onExternalOperation);
          }break;
        case 'loop':
          final count=(_number(inputs['count'])??0).toInt().clamp(0,maxLoopIterations);
          for(var i=0;i<count;i++){_variables[inputs['index']?.toString()??'index']=i;try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forLoop':case 'for':
          final init=inputs['initializer']?.toString()??'',condition=inputs['condition']?.toString()??'',update=inputs['update']?.toString()??'';
          if(init.isNotEmpty)_assign(init);
          for(var i=0;i<maxLoopIterations&&_condition(condition);i++){_tick(depth);try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{}on _PreviewBreak{break;}if(update.isNotEmpty)_assign(update);}break;
        case 'whileLoop':case 'while':
          for(var i=0;i<maxLoopIterations&&_condition(inputs['condition']);i++){_tick(depth);try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}break;
        case 'forEachLoop':case 'forEach':
          final iterable=_resolve(inputs['iterable']?.toString()??'');
          if(iterable is List){for(final item in iterable.take(maxLoopIterations)){_variables[inputs['item']?.toString()??'item']=item;try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}on _PreviewContinue{continue;}on _PreviewBreak{break;}}}break;
        case 'breakLoop':throw _PreviewBreak();
        case 'continueLoop':throw _PreviewContinue();
        case 'awaitResult':case 'await':
          if(!inputs.containsKey('mockResult'))throw UnsupportedError('Async/network actions are not executed in safe preview; supply mockResult to preview success.');
          final resultName=inputs['resultVariable']?.toString();if(resultName!=null&&resultName.isNotEmpty)_variables[resultName]=inputs['mockResult'];
          _messages.add('تم استخدام نتيجة تجريبية لطلب غير متصل.');await _visitAsync(_list(block['successChildren']??block['successBlocks']),depth+1,onExternalOperation);break;
        case 'tryCatch':
          try{await _visitAsync(_list(block['children']),depth+1,onExternalOperation);}catch(error){_variables[inputs['errorVariable']?.toString()??'error']=error.toString();await _visitAsync(_list(block['catchChildren']??block['catchBlocks']),depth+1,onExternalOperation);}break;
        case 'showMessage':case 'showDialog':_messages.add(inputs['message']?.toString()??inputs['title']?.toString()??'');break;
        case 'setText':
          final id=_number(inputs['targetNodeId'])?.toInt();if(id!=null)_textUpdates[id]=inputs['text']?.toString()??'';break;
        case 'setColor':
          final id=_number(inputs['targetNodeId'])?.toInt(),raw=(inputs['color']?.toString()??'').replaceFirst('#','');
          if(id!=null&&RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(raw)){final color=int.parse(raw,radix:16);_colorUpdates[id]=raw.length==6?0xFF000000|color:color;}break;
        case 'navigate':
          final id=_number(inputs['screenId']??inputs['targetPageId'])?.toInt();if(id!=null)_navigationTarget=id;break;
        case 'dbInsert':case 'dbQuery':case 'dbUpdate':case 'dbDelete':
        case 'saveLocal':case 'readLocal':case 'callApi':case 'pickFile':case 'pickImage':
          if(onExternalOperation==null)throw UnsupportedError('The $type action is unavailable in this preview.');
          final result=await onExternalOperation(type,inputs,_variables);
          final resultName=type=='callApi'?(inputs['responseVariable']?.toString()??'apiResponse'):(inputs['variable']?.toString()??(type=='saveLocal'?'':'savedValue'));
          if(resultName.isNotEmpty&&type!='saveLocal')_variables[resultName]=result;
          break;
        case 'returnValue':return;
        case 'callFunction':case 'httpRequest':case 'openUrl':case 'playAudio':case 'hiveSave':case 'hiveRead':case 'firebaseSignIn':case 'firestoreWrite':case 'firestoreRead':
          throw UnsupportedError('The $type action is unavailable in offline safe preview.');
        default:throw UnsupportedError('Unknown visual event block: $type');
      }
      if(block['next'] is Map)await _visitAsync([Map<String,dynamic>.from(block['next'] as Map)],depth+1,onExternalOperation);
    }
  }
}
class _PreviewBreak implements Exception {}
class _PreviewContinue implements Exception {}
