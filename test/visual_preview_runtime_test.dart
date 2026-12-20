import 'package:flutter_test/flutter_test.dart';
import 'package:bisho_ide/features/visual_builder/visual_preview_runtime.dart';

void main(){
  test('executes nested if/else, loops and updates observable variables',(){
    final result=VisualPreviewRuntime().execute([
      {'type':'setVariable','inputs':{'name':'count','expression':'0'}},
      {'type':'loop','inputs':{'count':3,'index':'i'},'children':[
        {'type':'setVariable','inputs':{'name':'count','expression':'count + 1'}}
      ]},
      {'type':'ifElse','inputs':{'condition':'count >= 3'},'children':[
        {'type':'showMessage','inputs':{'message':'ready'}}
      ],'elseChildren':[{'type':'showMessage','inputs':{'message':'wait'}}]}
    ]);
    expect(result.variables['count'],3);
    expect(result.variables['i'],2);
    expect(result.messages,['ready']);
  });
  test('supports nested compare and logical expression nodes',(){
    final result=VisualPreviewRuntime().execute([
      {'type':'setVariable','inputs':{'name':'score','expression':8}},
      {'type':'ifElse','inputs':{'condition':{'type':'logical','inputs':{
        'operator':'&&','left':{'type':'compare','inputs':{'left':{'type':'getVariable','inputs':{'name':'score'}},'operator':'>','right':5}},
        'right':{'type':'compare','inputs':{'left':{'type':'literal','inputs':{'value':8}},'operator':'==','right':8}}
      }}},'children':[{'type':'setVariable','inputs':{'name':'passed','expression':true}}]}
    ]);
    expect(result.variables['passed'],true);
  });
  test('applies text, color, message and navigation effects',(){
    final result=VisualPreviewRuntime().execute([
      {'type':'setText','inputs':{'targetNodeId':12,'text':'Updated'}},
      {'type':'setColor','inputs':{'targetNodeId':12,'color':'#FF0000'}},
      {'type':'navigate','inputs':{'screenId':3}},
      {'type':'showMessage','inputs':{'message':'Done'}}
    ]);
    expect(result.textUpdates[12],'Updated');
    expect(result.colorUpdates[12],0xFFFF0000);
    expect(result.navigationTarget,3);
    expect(result.messages,['Done']);
  });
  test('rejects arbitrary code and unsafe network actions',(){
    expect(()=>VisualPreviewRuntime().execute([
      {'type':'callFunction','inputs':{'name':'arbitraryDart'}}
    ]),throwsUnsupportedError);
    final literal=VisualPreviewRuntime().execute([
      {'type':'setVariable','inputs':{'name':'x','expression':'File.readAsString()'}}
    ]);
    expect(literal.variables['x'],'File.readAsString()');
  });
  test('enforces a bounded execution budget',(){
    expect(()=>VisualPreviewRuntime(maxSteps:2).execute([
      {'type':'loop','inputs':{'count':10},'children':[{'type':'showMessage','inputs':{'message':'x'}}]}
    ]),throwsStateError);
  });
}
