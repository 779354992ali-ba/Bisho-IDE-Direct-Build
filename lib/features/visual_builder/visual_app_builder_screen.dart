import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';
import 'catalog/visual_component_catalog.dart';
import 'catalog/visual_template_catalog.dart';
import 'visual_variable_store.dart';
import 'visual_event_flow.dart';

class VisualBuilderExport {
  const VisualBuilderExport({required this.fileName, required this.language, required this.source, this.files=const {}, this.binaryFiles=const {}});
  final String fileName;
  final String language;
  final String source;
  final Map<String,String> files;
  final Map<String,Uint8List> binaryFiles;
}

class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.width=0,this.spacing=6,this.alignment='stretch',this.fontFamily='Cairo',this.checked=false,this.value=0.5,this.textBinding,this.visibilityBinding,this.actionVariable,this.actionValue='',this.eventFlow=const [] });
  final int id;
  final String kind;
  String text;
  int color, background;
  double size, padding, radius, height, width, spacing;
  String alignment;
  String fontFamily;
  bool checked;
  double value;
  String? textBinding, visibilityBinding, actionVariable;
  String actionValue;
  List<VisualFlowStep> eventFlow;
  int? actionTargetPageId;
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,width:width,spacing:spacing,alignment:alignment,fontFamily:fontFamily,checked:checked,value:value,textBinding:textBinding,visibilityBinding:visibilityBinding,actionVariable:actionVariable,actionValue:actionValue,eventFlow:List<VisualFlowStep>.from(eventFlow))..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{'id':id,'kind':kind,'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'width':width,'spacing':spacing,'alignment':alignment,'fontFamily':fontFamily,'checked':checked,'value':value,'actionTargetPageId':actionTargetPageId,'textBinding':textBinding,'visibilityBinding':visibilityBinding,'actionVariable':actionVariable,'actionValue':actionValue,'eventFlow':eventFlow.map((step)=>step.toJson()).toList()};
  factory _Node.fromJson(Map<String,dynamic> value)=>_Node(
    (value['id'] as num?)?.toInt()??0,
    value['kind']?.toString()??'text',
    value['text']?.toString()??'',
    color:(value['color'] as num?)?.toInt()??0xFF1F2937,
    background:(value['background'] as num?)?.toInt()??0xFF2563EB,
    size:(value['size'] as num?)?.toDouble()??16,
    padding:(value['padding'] as num?)?.toDouble()??12,
    radius:(value['radius'] as num?)?.toDouble()??12,
    height:(value['height'] as num?)?.toDouble()??0,
    width:(value['width'] as num?)?.toDouble()??0,
    spacing:(value['spacing'] as num?)?.toDouble()??6,
    alignment:value['alignment']?.toString()??'stretch',
    fontFamily:value['fontFamily']?.toString()??'Cairo',
    checked:value['checked'] as bool? ?? false,
    value:(value['value'] as num?)?.toDouble() ?? 0.5,
    textBinding:value['textBinding']?.toString(),
    visibilityBinding:value['visibilityBinding']?.toString(),
    actionVariable:value['actionVariable']?.toString(),
    actionValue:value['actionValue']?.toString()??'',
  )..actionTargetPageId=(value['actionTargetPageId'] as num?)?.toInt()
    ..eventFlow=((value['eventFlow'] as List<dynamic>?)??const []).whereType<Map>().map((step)=>VisualFlowStep.fromJson(Map<String,dynamic>.from(step))).toList();
}

class _BuilderPage {
  _BuilderPage(this.id,this.title,this.nodes);
  final int id;
  String title;
  List<_Node> nodes;
  Map<String,dynamic> toJson()=>{'id':id,'title':title,'nodes':nodes.map((n)=>n.toJson()).toList()};
}

class _BuilderSnapshot {
  _BuilderSnapshot({
    required this.pages,
    required this.activePageId,
    required this.nextPageId,
    required this.nextId,
    required this.selectedId,
    required this.selectedIds,
    required this.variables,
  });
  final List<Map<String,Object>> variables;
  final List<_BuilderPage> pages;
  final int activePageId, nextPageId, nextId;
  final int? selectedId;
  final Set<int> selectedIds;
}

class VisualAppBuilderScreen extends StatefulWidget {
  const VisualAppBuilderScreen({super.key, this.initialTemplateKey, this.initialTarget=0, this.onExport, this.exportOnInit=false});
  final String? initialTemplateKey;
  final int initialTarget;
  final ValueChanged<VisualBuilderExport>? onExport;
  final bool exportOnInit;
  @override State<VisualAppBuilderScreen> createState()=>_VisualAppBuilderScreenState();
}

class _VisualAppBuilderScreenState extends State<VisualAppBuilderScreen> {
  static const bg=Color(0xFF0B1220), panel=Color(0xFF172235), cyan=Color(0xFF38BDF8), violet=Color(0xFF8B5CF6);
  final nodes=< _Node >[];
  final pages=< _BuilderPage>[];
  int nextPageId=1, activePageId=1;
  final undoStack=<_BuilderSnapshot>[], redoStack=<_BuilderSnapshot>[];
  int nextId=1, target=0, devicePreset=1;
  int? selectedId;
  final Set<int> selectedIds=<int>{};
  final VisualVariableStore variables=VisualVariableStore();
  int? _editingNodeId;
  int _propertyFieldRevision=0;
  bool _isRecognizingImage=false;
  bool showGrid=true;
  bool showMeasurements=true;
  bool interactivePreview=false;
  final Map<int,String> _previewInputValues=<int,String>{};
  final Map<int,String> _previewDropdownValues=<int,String>{};
  final Map<int,GlobalKey> _previewMeasurementKeys=<int,GlobalKey>{};
  final Map<int,Size> _measuredNodeSizes=<int,Size>{};
  String screenTitle='شاشتي الجديدة';
  _Node? get selected { for (final n in nodes) { if (n.id == selectedId) return n; } return null; }
  String _resolvedText(_Node node)=>node.textBinding==null?node.text:(variables.textValue(node.textBinding!)??node.text);
  bool _nodeVisible(_Node node)=>node.visibilityBinding==null||variables.booleanValue(node.visibilityBinding!)!=false;
  Future<void> _runNodeAction(_Node node) async {
    if(node.eventFlow.isNotEmpty){
      _snapshot();
      final state=<String,Object?>{for(final variable in variables.values)variable.name:variable.value};
      int? destination;
      final result=await const VisualFlowEngine().executeAsync(
        node.eventFlow,
        state,
        onNavigate:(pageId)=>destination=pageId,
      );
      for(final entry in state.entries){variables.setValue(entry.key,entry.value);}
      if(destination!=null)_openPage(destination!);
      if(result.errors.isNotEmpty&&mounted){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر تنفيذ بعض الإجراءات: ${result.errors.join('، ')}')));
      }else if(result.truncated&&mounted){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم إيقاف تدفق الحدث عند بلوغ حد التنفيذ الآمن.')));
      }
    }else{
      final name=node.actionVariable;
      if(name!=null){
        final variable=variables[name];
        if(variable!=null){
          final next=switch(variable.type){
            VisualVariableType.string=>node.actionValue,
            VisualVariableType.integer=>int.tryParse(node.actionValue.trim()),
            VisualVariableType.boolean=>node.actionValue.trim().toLowerCase()=='toggle'?!(variable.value as bool):node.actionValue.trim().toLowerCase()=='true'?true:node.actionValue.trim().toLowerCase()=='false'?false:null,
          };
          if(next!=null){_snapshot();variables.setValue(name,next);}
        }
      }
      if(node.actionTargetPageId!=null)_openPage(node.actionTargetPageId!);
    }
    if(mounted)setState((){});
  }
  void _removeVariable(String name){
    _snapshot();
    variables.remove(name);
    void clearBinding(_Node node){
      if(node.textBinding==name)node.textBinding=null;
      if(node.visibilityBinding==name)node.visibilityBinding=null;
      if(node.actionVariable==name){node.actionVariable=null;node.actionValue='';}
      node.eventFlow=_removeFlowVariable(node.eventFlow,name);
    }
    for(final page in pages){for(final node in page.nodes){clearBinding(node);}}
    for(final node in nodes){clearBinding(node);}
    setState((){});
  }
  VisualFlowCondition _renameFlowCondition(VisualFlowCondition condition,String oldName,String newName)=>VisualFlowCondition(
    operator:condition.operator,
    variable:condition.variable==oldName?newName:condition.variable,
    expected:condition.expected,
    conditions:condition.conditions.map((item)=>_renameFlowCondition(item,oldName,newName)).toList(),
  );

  bool _flowConditionUsesVariable(VisualFlowCondition? condition,String name){
    if(condition==null)return false;
    return condition.variable==name||condition.conditions.any((item)=>_flowConditionUsesVariable(item,name));
  }

  List<VisualFlowStep> _renameFlowVariable(List<VisualFlowStep> steps,String oldName,String newName)=>steps.map((step)=>VisualFlowStep(
    type:step.type,
    variable:step.variable==oldName?newName:step.variable,
    value:step.value,
    operator:step.operator,
    expected:step.expected,
    condition:step.condition==null?null:_renameFlowCondition(step.condition!,oldName,newName),
    thenSteps:_renameFlowVariable(step.thenSteps,oldName,newName),
    elseSteps:_renameFlowVariable(step.elseSteps,oldName,newName),
    times:step.times,
    targetPageId:step.targetPageId,
    start:step.start,end:step.end,increment:step.increment,
    source:step.source==oldName?newName:step.source,itemVariable:step.itemVariable==oldName?newName:step.itemVariable,durationMs:step.durationMs,
  )).toList();

  List<VisualFlowStep> _removeFlowVariable(List<VisualFlowStep> steps,String name)=>steps.where((step)=>step.variable!=name&&step.source!=name&&step.itemVariable!=name&&!_flowConditionUsesVariable(step.condition,name)).map((step)=>VisualFlowStep(
    type:step.type,
    variable:step.variable,
    value:step.value,
    operator:step.operator,
    expected:step.expected,
    condition:step.condition,
    thenSteps:_removeFlowVariable(step.thenSteps,name),
    elseSteps:_removeFlowVariable(step.elseSteps,name),
    times:step.times,
    targetPageId:step.targetPageId,
    start:step.start,end:step.end,increment:step.increment,source:step.source,itemVariable:step.itemVariable,durationMs:step.durationMs,
  )).toList();

  Future<void> _renameVariable(VisualVariable variable,StateSetter setDialogState) async {
    final nextName=await _requestText(title:'إعادة تسمية المتغير',initialValue:variable.name,label:'اسم المتغير الجديد',confirmLabel:'حفظ');
    if(!mounted||nextName==null)return;
    _snapshot();
    if(!variables.rename(variable.name,nextName)){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('الاسم الجديد غير صالح أو مستخدم بالفعل.')));
      return;
    }
    void updateBinding(_Node node){
      if(node.textBinding==variable.name)node.textBinding=nextName.trim();
      if(node.visibilityBinding==variable.name)node.visibilityBinding=nextName.trim();
      if(node.actionVariable==variable.name)node.actionVariable=nextName.trim();
      node.eventFlow=_renameFlowVariable(node.eventFlow,variable.name,nextName.trim());
    }
    for(final page in pages){for(final node in page.nodes){updateBinding(node);}}
    for(final node in nodes){updateBinding(node);}
    setState((){});
    setDialogState((){});
  }
  Future<void> _manageVariables() async {
    final nameController=TextEditingController();
    var type=VisualVariableType.string;
    await showDialog<void>(context:context,builder:(_)=>StatefulBuilder(builder:(dialogContext,setDialogState)=>AlertDialog(
      title:const Text('متغيرات التطبيق'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextField(key:const ValueKey('visual_variable_name'),controller:nameController,decoration:const InputDecoration(labelText:'اسم المتغير',hintText:'userName')),
        DropdownButton<VisualVariableType>(key:const ValueKey('visual_variable_type'),isExpanded:true,value:type,items:const [DropdownMenuItem(value:VisualVariableType.string,child:Text('String · نص')),DropdownMenuItem(value:VisualVariableType.integer,child:Text('int · عدد صحيح')),DropdownMenuItem(value:VisualVariableType.boolean,child:Text('bool · منطقي'))],onChanged:(next)=>setDialogState(()=>type=next??type)),
        FilledButton.icon(key:const ValueKey('visual_variable_create'),onPressed:(){_snapshot();if(variables.add(nameController.text,type)){nameController.clear();setDialogState((){});}else{ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));}},icon:const Icon(Icons.add),label:const Text('إضافة متغير')),
        const Divider(),
        if(variables.values.isEmpty)const Text('لا توجد متغيرات بعد.'),
        for(final variable in variables.values)Padding(padding:const EdgeInsets.only(top:8),child:Row(children:[Expanded(child:TextFormField(key:ValueKey('visual-variable-${variable.name}'),initialValue:variable.value.toString(),decoration:InputDecoration(labelText:'${variable.name} · ${variable.type.name}',isDense:true),onFieldSubmitted:(raw){_snapshot();if(variables.setValue(variable.name,raw)){setState((){});setDialogState((){});}else{ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));}})),IconButton(tooltip:'إعادة تسمية ${variable.name}',onPressed:()=>_renameVariable(variable,setDialogState),icon:const Icon(Icons.edit_outlined)),IconButton(tooltip:'حذف المتغير ${variable.name}',onPressed:(){_removeVariable(variable.name);setDialogState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent))])),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
    )));
    if(mounted)setState((){});
    // The dialog route may still be completing its reverse transition when
    // showDialog resolves. Keep the controller alive until the field is detached.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 300), nameController.dispose);
    });
  }
  Widget _variableSelector(String label,String? current,Iterable<VisualVariable> candidates,ValueChanged<String?> onChanged,{Key? key}){
    final available=candidates.toList();
    final selectedValue=available.any((variable)=>variable.name==current)?current:null;
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:const TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String?>(key:key,isExpanded:true,value:selectedValue,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem<String?>(value:null,child:Text('بدون ربط')),for(final variable in available)DropdownMenuItem<String?>(value:variable.name,child:Text('${variable.name} · ${variable.type.name}'))],onChanged:onChanged)]);
  }
  Widget _bindingControls(_Node node){
    final strings=variables.values.where((item)=>item.type==VisualVariableType.string);
    final booleans=variables.values.where((item)=>item.type==VisualVariableType.boolean);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Divider(color:Colors.white12),
      const Text('ربط البيانات والحالة',style:TextStyle(color:cyan,fontSize:11,fontWeight:FontWeight.w800)),
      _variableSelector('مصدر النص',node.textBinding,strings,(value){_snapshot();setState(()=>node.textBinding=value);},key:const ValueKey('visual_binding_text')),
      _variableSelector('إظهار العنصر عندما تكون القيمة true',node.visibilityBinding,booleans,(value){_snapshot();setState(()=>node.visibilityBinding=value);},key:const ValueKey('visual_binding_visibility')),
      if(node.kind=='button'||node.kind=='outlined_button')...[
        _variableSelector('المتغير الذي يتغير عند الضغط',node.actionVariable,variables.values,(value){_snapshot();setState(()=>node.actionVariable=value);},key:const ValueKey('visual_binding_action')),
        if(node.actionVariable!=null)TextFormField(key:const ValueKey('visual_binding_action_value'),initialValue:node.actionValue,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'القيمة الجديدة · اكتب toggle لعكس bool'),onTap:()=>_snapshot(),onChanged:(value)=>node.actionValue=value),
      ],
      if(node.kind=='checkbox'||node.kind=='switch')_variableSelector('ربط حالة التبديل بمتغير bool',node.actionVariable,booleans,(value){_snapshot();setState(()=>node.actionVariable=value);},key:const ValueKey('visual_binding_action')),
      if(node.kind=='button'||node.kind=='outlined_button')Padding(padding:const EdgeInsets.only(top:10),child:OutlinedButton.icon(key:const ValueKey('visual_event_flow_editor'),onPressed:()=>_editEventFlow(node),icon:const Icon(Icons.account_tree_outlined),label:Text('محرر تدفق الأحداث · ${node.eventFlow.length} إجراءات'))),
    ]);
  }

  Future<List<VisualFlowStep>?> _showFlowListEditor(List<VisualFlowStep> initial,{String title='تدفق الحدث'}) async {
    final working=List<VisualFlowStep>.from(initial);
    return showDialog<List<VisualFlowStep>>(
      context:context,
      builder:(dialogContext)=>StatefulBuilder(builder:(context,setDialogState)=>AlertDialog(
        title:Text(title),
        content:SizedBox(width:420,child:ConstrainedBox(constraints:const BoxConstraints(maxHeight:420),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Expanded(child:working.isEmpty?const Center(child:Text('لا توجد إجراءات. أضف إجراءً لبناء التدفق.')):ReorderableListView(
            onReorder:(oldIndex,newIndex){if(newIndex>oldIndex)newIndex--;setDialogState((){final item=working.removeAt(oldIndex);working.insert(newIndex.clamp(0,working.length).toInt(),item);});},
            children:[for(var i=0;i<working.length;i++)Card(key:ValueKey('visual_flow_step_$i'),child:ListTile(
              dense:true,
              leading:CircleAvatar(radius:13,child:Text('${i+1}')),
              title:Text(_flowStepLabel(working[i])),
              subtitle:working[i].type=='if'?Text('فرع true: ${working[i].thenSteps.length} · فرع false: ${working[i].elseSteps.length}'):working[i].type=='repeat'?Text('التكرار: ${working[i].times}'):working[i].type=='for'||working[i].type=='while'?Text('جسم الحلقة: ${working[i].thenSteps.length} إجراءات'):null,
              trailing:PopupMenuButton<String>(onSelected:(choice)async{
                if(choice=='delete'){setDialogState(()=>working.removeAt(i));return;}
                final step=working[i];
                final branch=await _showFlowListEditor(choice=='then'?step.thenSteps:step.elseSteps,title:choice=='then'?'فرع true':'فرع false');
                if(branch!=null&&context.mounted){setDialogState(()=>working[i]=VisualFlowStep(type:step.type,variable:step.variable,value:step.value,operator:step.operator,expected:step.expected,condition:step.condition,thenSteps:choice=='then'?branch:step.thenSteps,elseSteps:choice=='else'?branch:step.elseSteps,times:step.times,targetPageId:step.targetPageId,start:step.start,end:step.end,increment:step.increment,source:step.source,itemVariable:step.itemVariable,durationMs:step.durationMs));}
              },itemBuilder:(_)=>[if(working[i].type=='if')const PopupMenuItem(value:'then',child:Text('تحرير فرع true')),if(working[i].type=='if')const PopupMenuItem(value:'else',child:Text('تحرير فرع false')),if(working[i].type=='repeat'||working[i].type=='for'||working[i].type=='while')const PopupMenuItem(value:'then',child:Text('تحرير جسم التكرار')),const PopupMenuItem(value:'delete',child:Text('حذف الإجراء'))]),
            )),],
          )),
          const SizedBox(height:8),
          Align(alignment:AlignmentDirectional.centerStart,child:FilledButton.icon(onPressed:()async{final step=await _showAddFlowStep();if(step!=null&&context.mounted)setDialogState(()=>working.add(step));},icon:const Icon(Icons.add),label:const Text('إضافة إجراء'))),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(dialogContext,List<VisualFlowStep>.from(working)),child:const Text('حفظ التدفق'))],
      )),
    );
  }

  String _flowStepLabel(VisualFlowStep step)=>switch(step.type){
    'set'=>'تعيين ${step.variable} = ${step.value}',
    'toggle'=>'عكس قيمة ${step.variable}',
    'if'=>'إذا ${step.variable} ${step.operator} ${step.expected??''}',
    'repeat'=>'تكرار ${step.times} مرة',
    'for'=>'حلقة For: ${step.start} إلى ${step.end}',
    'while'=>'حلقة While: ${step.variable}',
    'let'=>'متغير محلي: ${step.variable}',
    'wait'=>'انتظار ${step.durationMs} مللي ثانية',
    'forEach'=>'لكل عنصر في ${step.source}',
    'navigate'=>'الانتقال إلى الشاشة ${step.targetPageId}',
    _=>'إجراء غير معروف',
  };

  Future<VisualFlowStep?> _showAddFlowStep() async {
    var type='set';
    var variable=variables.values.isEmpty?null:variables.values.first.name;
    var operator='equals';
    var conditionMode='single';
    var secondVariable=variables.values.length>1?variables.values[1].name:variable;
    var secondOperator='equals';
    var secondExpectedText='';
    var pageId=pages.isEmpty?1:pages.first.id;
    var valueText='';
    var expectedText='';
    var countText='2';
    var localName='index';
    var startText='0';
    var endText='5';
    var incrementText='1';
    var waitText='250';
    final result=await showDialog<VisualFlowStep>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(context,setDialogState)=>AlertDialog(
      title:const Text('إضافة إجراء إلى الحدث'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        DropdownButtonFormField<String>(value:type,decoration:const InputDecoration(labelText:'نوع الإجراء'),items:const [DropdownMenuItem(value:'set',child:Text('تعيين متغير')),DropdownMenuItem(value:'toggle',child:Text('عكس متغير منطقي')),DropdownMenuItem(value:'if',child:Text('شرط if / else')),DropdownMenuItem(value:'repeat',child:Text('حلقة تكرار')),DropdownMenuItem(value:'for',child:Text('حلقة For')),DropdownMenuItem(value:'while',child:Text('حلقة While')),DropdownMenuItem(value:'let',child:Text('متغير محلي')),DropdownMenuItem(value:'forEach',child:Text('لكل عنصر ForEach')),DropdownMenuItem(value:'wait',child:Text('انتظار غير متزامن')),DropdownMenuItem(value:'navigate',child:Text('الانتقال إلى شاشة'))],onChanged:(value)=>setDialogState((){type=value??type;final options=variables.values.where((item)=>type!='toggle'||item.type==VisualVariableType.boolean).toList();variable=options.isEmpty?null:options.first.name;})),
        if(type!='navigate'&&type!='repeat'&&type!='for'&&type!='let'&&variables.values.isNotEmpty)DropdownButtonFormField<String>(value:variable,decoration:InputDecoration(labelText:type=='if'?'متغير الشرط':type=='forEach'?'مصدر القائمة النصية':'المتغير'),items:[for(final item in variables.values.where((item)=>type!='toggle'||item.type==VisualVariableType.boolean))DropdownMenuItem(value:item.name,child:Text('${item.name} · ${item.type.name}'))],onChanged:(value)=>setDialogState(()=>variable=value)),
        if(type=='set')TextFormField(key:const ValueKey('visual_flow_step_value'),initialValue:valueText,onChanged:(value)=>valueText=value,decoration:const InputDecoration(labelText:'القيمة الجديدة')),
        if(type=='if'||type=='while')...[
          DropdownButtonFormField<String>(value:conditionMode,decoration:const InputDecoration(labelText:'تركيب الشرط المنطقي'),items:const [DropdownMenuItem(value:'single',child:Text('شرط واحد')),DropdownMenuItem(value:'and',child:Text('AND · كل الشروط صحيحة')),DropdownMenuItem(value:'or',child:Text('OR · يكفي شرط واحد')),DropdownMenuItem(value:'not',child:Text('NOT · عكس الشرط'))],onChanged:(value)=>setDialogState(()=>conditionMode=value??conditionMode)),
          DropdownButtonFormField<String>(value:operator,decoration:const InputDecoration(labelText:'المقارنة'),items:const [DropdownMenuItem(value:'equals',child:Text('يساوي')),DropdownMenuItem(value:'notEquals',child:Text('لا يساوي')),DropdownMenuItem(value:'greaterThan',child:Text('أكبر من')),DropdownMenuItem(value:'lessThan',child:Text('أصغر من')),DropdownMenuItem(value:'isTrue',child:Text('true')),DropdownMenuItem(value:'isFalse',child:Text('false'))],onChanged:(value)=>setDialogState(()=>operator=value??operator)),
          if(operator!='isTrue'&&operator!='isFalse')TextFormField(initialValue:expectedText,onChanged:(value)=>expectedText=value,decoration:const InputDecoration(labelText:'القيمة للمقارنة')),
          if(conditionMode!='single')...[
            DropdownButtonFormField<String>(value:secondVariable,decoration:const InputDecoration(labelText:'متغير الشرط الثاني'),items:[for(final item in variables.values)DropdownMenuItem(value:item.name,child:Text(item.name))],onChanged:(value)=>setDialogState(()=>secondVariable=value)),
            if(conditionMode!='not')DropdownButtonFormField<String>(value:secondOperator,decoration:const InputDecoration(labelText:'مقارنة الشرط الثاني'),items:const [DropdownMenuItem(value:'equals',child:Text('يساوي')),DropdownMenuItem(value:'notEquals',child:Text('لا يساوي')),DropdownMenuItem(value:'greaterThan',child:Text('أكبر من')),DropdownMenuItem(value:'lessThan',child:Text('أصغر من')),DropdownMenuItem(value:'isTrue',child:Text('true')),DropdownMenuItem(value:'isFalse',child:Text('false'))],onChanged:(value)=>setDialogState(()=>secondOperator=value??secondOperator)),
            if(conditionMode!='not'&&secondOperator!='isTrue'&&secondOperator!='isFalse')TextFormField(initialValue:secondExpectedText,onChanged:(value)=>secondExpectedText=value,decoration:const InputDecoration(labelText:'قيمة الشرط الثاني')),
          ],
        ],
        if(type=='for'||type=='forEach')...[
          TextFormField(initialValue:localName,onChanged:(value)=>localName=value,decoration:const InputDecoration(labelText:'اسم متغير العداد المحلي')),
          TextFormField(initialValue:startText,onChanged:(value)=>startText=value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'بداية الحلقة')),
          TextFormField(initialValue:endText,onChanged:(value)=>endText=value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'نهاية الحلقة (غير شاملة)')),
          TextFormField(initialValue:incrementText,onChanged:(value)=>incrementText=value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'خطوة الزيادة أو النقصان')),
        ],
        if(type=='let')...[
          TextFormField(initialValue:localName,onChanged:(value)=>localName=value,decoration:const InputDecoration(labelText:'اسم المتغير المحلي')),
          TextFormField(initialValue:valueText,onChanged:(value)=>valueText=value,decoration:const InputDecoration(labelText:'قيمة المتغير المحلي')),
        ],
        if(type=='wait')TextFormField(initialValue:waitText,onChanged:(value)=>waitText=value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'مدة الانتظار بالمللي ثانية (0–30000)')),
        if(type=='repeat')TextFormField(initialValue:countText,onChanged:(value)=>countText=value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'عدد مرات التكرار (1–100)')),
        if(type=='navigate')DropdownButtonFormField<int>(value:pageId,decoration:const InputDecoration(labelText:'الشاشة المستهدفة'),items:[for(final page in pages)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(value)=>setDialogState(()=>pageId=value??pageId)),
        if((type=='set'||type=='toggle'||type=='if'||type=='while')&&variables.length==0)const Text('أنشئ متغيراً أولاً من زر إدارة المتغيرات.'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),FilledButton(onPressed:(){
        if((type=='set'||type=='toggle'||type=='if'||type=='while')&&variable==null)return;
        final selectedVariable=variable;
        final selectedType=selectedVariable==null?null:variables[selectedVariable]?.type;
        Object? parseValue(String raw){final trimmed=raw.trim();if(selectedType==VisualVariableType.string)return raw;if(selectedType==VisualVariableType.integer)return int.tryParse(trimmed);if(selectedType==VisualVariableType.boolean){if(trimmed.toLowerCase()=='true')return true;if(trimmed.toLowerCase()=='false')return false;return null;}if(trimmed=='true')return true;if(trimmed=='false')return false;return num.tryParse(trimmed)??raw;}
        try{
          if(type=='forEach'&&selectedType!=VisualVariableType.string){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('مصدر ForEach يجب أن يكون متغيراً نصياً يحتوي عناصر مفصولة بفواصل.')));return;}
          if(type=='toggle'&&selectedType!=VisualVariableType.boolean){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اختر متغيراً من النوع boolean.')));return;}
          if((type=='if'||type=='while')&&(operator=='greaterThan'||operator=='lessThan')&&selectedType!=VisualVariableType.integer){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('المقارنة العددية تتطلب متغيراً من النوع integer.')));return;}
          final parsedValue=type=='set'?parseValue(valueText):null;
          final parsedExpected=(type=='if'||type=='while')&&operator!='isTrue'&&operator!='isFalse'?parseValue(expectedText):null;
          if(type=='set'&&parsedValue==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل قيمة صحيحة للمتغير المحدد.')));return;}
          if((type=='if'||type=='while')&&operator!='isTrue'&&operator!='isFalse'&&parsedExpected==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل قيمة صالحة للمقارنة.')));return;}
          Map<String,Object?> leaf(String name,String op,String raw){
            final v=variables[name];
            Object? expected;
            if(op!='isTrue'&&op!='isFalse'){
              if(v?.type==VisualVariableType.integer)expected=int.tryParse(raw.trim());
              else if(v?.type==VisualVariableType.boolean)expected=raw.trim().toLowerCase()=='true'?true:raw.trim().toLowerCase()=='false'?false:null;
              else expected=raw;
              if(expected==null)throw const FormatException('قيمة الشرط المركب غير صالحة.');
            }
            return {'operator':op,'variable':name,if(op!='isTrue'&&op!='isFalse')'expected':expected};
          }
          final compound=conditionMode=='single'?null:{
            'operator':conditionMode,
            'conditions':conditionMode=='not'
              ?[leaf(selectedVariable!,operator,expectedText)]
              :[leaf(selectedVariable!,operator,expectedText),leaf(secondVariable??selectedVariable!,secondOperator,secondExpectedText)]
          };
          final step=VisualFlowStep.fromJson({
            'type':type,
            if(variable!=null)'variable':variable,
            if(type=='set')'value':parsedValue,
            if(type=='if'||type=='while')'operator':operator,
            if((type=='if'||type=='while')&&compound!=null)'condition':compound,
            if((type=='if'||type=='while')&&operator!='isTrue'&&operator!='isFalse')'expected':parsedExpected,
            if(type=='repeat')'times':int.tryParse(countText)??-1,
            if(type=='for')'start':int.tryParse(startText)??0,
            if(type=='for')'end':int.tryParse(endText)??0,
            if(type=='for')'increment':int.tryParse(incrementText)??0,
            if(type=='for')'variable':localName,
            if(type=='let')'variable':localName,
            if(type=='let')'value':parseValue(valueText),
            if(type=='forEach')'source':variable,
            if(type=='forEach')'itemVariable':localName,
            if(type=='wait')'durationMs':int.tryParse(waitText)??-1,
            if(type=='navigate')'targetPageId':pageId,
          });
          Navigator.pop(dialogContext,step);
        }catch(error){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error.toString())));}
      },child:const Text('إضافة'))],
    )));
    return result;
  }

  Future<void> _editEventFlow(_Node node) async {
    final flow=await _showFlowListEditor(node.eventFlow,title:'محرر تدفق أحداث: ${node.text}');
    if(!mounted||flow==null)return;
    _snapshot();
    setState(()=>node.eventFlow=flow);
  }

  @override void initState(){
    super.initState();
    target=widget.initialTarget.clamp(0,5);
    nodes.addAll([_addModel('heading','مرحباً بك 👋',size:25),_addModel('text','ابدأ ببناء تطبيقك بطريقة مرئية وسهلة.',color:0xFF64748B,size:14),_addModel('button','ابدأ الآن',color:0xFFFFFFFF)]);
    selectedId=nodes.first.id;
    pages.add(_BuilderPage(nextPageId++,screenTitle,nodes.map((n)=>n.copy()).toList()));
    final template=widget.initialTemplateKey;
    if(template!=null){_applyTemplate(template);undoStack.clear();redoStack.clear();}
    if(widget.exportOnInit){WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_export();});}
  }
  void _syncActivePage(){final i=pages.indexWhere((p)=>p.id==activePageId);if(i>=0){pages[i].title=screenTitle;pages[i].nodes=nodes.map((n)=>n.copy()).toList();}}
  void _sanitizePageLinks(){final ids=pages.map((page)=>page.id).toSet();for(final page in pages){for(final node in page.nodes){if(node.actionTargetPageId!=null&&!ids.contains(node.actionTargetPageId))node.actionTargetPageId=null;}}}
  List<_BuilderPage> _exportPages(){_syncActivePage();_sanitizePageLinks();return pages;}
  void _openPage(int id){if(id==activePageId)return;_syncActivePage();final i=pages.indexWhere((p)=>p.id==id);if(i<0)return;final p=pages[i];setState((){activePageId=id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();});}
  Future<String?> _requestText({
    required String title,
    required String initialValue,
    required String label,
    required String confirmLabel,
    String? hint,
  }) async {
    var value=initialValue;
    return showDialog<String>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:Text(title),
        content:TextFormField(
          initialValue:initialValue,
          autofocus:true,
          onChanged:(nextValue)=>value=nextValue,
          decoration:InputDecoration(labelText:label,hintText:hint),
        ),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,value.trim()),child:Text(confirmLabel)),
        ],
      ),
    );
  }

  Future<void> _createPage() async {final title=await _requestText(title:'إنشاء شاشة جديدة',initialValue:'شاشة ${pages.length+1}',label:'اسم الشاشة',confirmLabel:'إنشاء');if(!mounted||title==null||title.isEmpty)return;_snapshot();_syncActivePage();final p=_BuilderPage(nextPageId++,title,[]);setState((){pages.add(p);activePageId=p.id;screenTitle=p.title;nodes.clear();selectedId=null;selectedIds.clear();});}
  void _deletePage(){if(pages.length<=1){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('يجب الإبقاء على شاشة واحدة على الأقل.')));return;}_snapshot();_syncActivePage();final removedId=activePageId;final i=pages.indexWhere((p)=>p.id==removedId);for(final page in pages){for(final node in page.nodes){if(node.actionTargetPageId==removedId)node.actionTargetPageId=null;}}setState((){pages.removeAt(i);final p=pages[i.clamp(0,pages.length-1).toInt()];activePageId=p.id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();});}
  _Node _addModel(String kind,String text,{int color=0xFF1F2937,double size=16})=>_Node(nextId++,kind,text,color:color,size:size);
  List<_BuilderPage> _copyPages()=>pages.map((page)=>_BuilderPage(page.id,page.title,page.nodes.map((node)=>node.copy()).toList())).toList();
  _BuilderSnapshot _captureSnapshot(){
    _syncActivePage();
    return _BuilderSnapshot(
      pages:_copyPages(),
      activePageId:activePageId,
      nextPageId:nextPageId,
      nextId:nextId,
      selectedId:selectedId,
      selectedIds:Set<int>.from(selectedIds),
      variables:variables.toJson(),
    );
  }
  void _snapshot(){
    undoStack.add(_captureSnapshot());
    if(undoStack.length>50)undoStack.removeAt(0);
    redoStack.clear();
  }
  void _restore(_BuilderSnapshot snapshot)=>setState((){
    _propertyFieldRevision++;
    pages..clear()..addAll(snapshot.pages.map((page)=>_BuilderPage(page.id,page.title,page.nodes.map((node)=>node.copy()).toList())));
    activePageId=snapshot.activePageId;
    nextPageId=snapshot.nextPageId;
    nextId=snapshot.nextId;
    final active=pages.firstWhere((page)=>page.id==activePageId,orElse:()=>pages.first);
    activePageId=active.id;
    screenTitle=active.title;
    nodes..clear()..addAll(active.nodes.map((node)=>node.copy()));
    selectedId=snapshot.selectedId!=null&&nodes.any((node)=>node.id==snapshot.selectedId)?snapshot.selectedId:(nodes.isEmpty?null:nodes.first.id);
    selectedIds..clear()..addAll(snapshot.selectedIds.where((id)=>nodes.any((node)=>node.id==id)));
    variables.replaceFromJson(snapshot.variables);
  });
  void _undo(){
    if(undoStack.isEmpty)return;
    redoStack.add(_captureSnapshot());
    _restore(undoStack.removeLast());
  }
  void _redo(){
    if(redoStack.isEmpty)return;
    undoStack.add(_captureSnapshot());
    _restore(redoStack.removeLast());
  }
  void _add(String kind){
    _snapshot();
    final definition=VisualComponentCatalog.byKind(kind);
    final n=_addModel(kind,definition?.defaultText??'عنصر جديد');
    if(kind=='spacer')n.height=18;
    setState(() { nodes.add(n); selectedId=n.id; });
  }
  void _delete(){if(selected==null)return;_snapshot();setState(() { if(selectedIds.isNotEmpty){nodes.removeWhere((n)=>selectedIds.contains(n.id));selectedIds.clear();}else{nodes.removeWhere((n)=>n.id==selectedId);} selectedId=nodes.isEmpty?null:nodes.last.id; });}
  void _move(int delta){final i=nodes.indexWhere((n)=>n.id==selectedId);if(i<0||i+delta<0||i+delta>=nodes.length)return;_snapshot();setState(() { final n=nodes.removeAt(i); nodes.insert(i+delta,n); });}
  String get language=>const ['Dart','HTML','JavaScript','Vue','Swift','Kotlin'][target.clamp(0,5).toInt()];
  String get fileName=>const ['lib/main.dart','index.html','src/App.jsx','src/App.vue','Sources/VisualApp/VisualScreen.swift','app/src/main/java/com/example/visualapp/VisualScreen.kt'][target.clamp(0,5).toInt()];
  String _hex(int c)=>'#'+(c&0xFFFFFF).toRadixString(16).padLeft(6,'0');
  String _esc(String s)=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;');
  String _dEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll("'", "\\'").replaceAll(r'$', r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n');
  String _swiftEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');
  String _kotlinEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');
  IconData _iconData(String name)=>switch(name.toLowerCase()){
    'home'=>Icons.home_rounded,
    'search'=>Icons.search_rounded,
    'person'||'user'=>Icons.person_rounded,
    'heart'=>Icons.favorite_rounded,
    'cart'=>Icons.shopping_cart_rounded,
    'settings'=>Icons.settings_rounded,
    'mail'=>Icons.mail_outline_rounded,
    'check'=>Icons.check_circle_rounded,
    _=>Icons.star_rounded,
  };
  String _iconGlyph(String name)=>switch(name.toLowerCase()){
    'home'=>'⌂','search'=>'⌕','person'||'user'=>'●','heart'=>'♥',
    'cart'=>'🛒','settings'=>'⚙','mail'=>'✉','check'=>'✓',_=>'★',
  };
  String _flutterIconName(String name)=>switch(name.toLowerCase()){
    'home'=>'home_rounded','search'=>'search_rounded','person'||'user'=>'person_rounded',
    'heart'=>'favorite_rounded','cart'=>'shopping_cart_rounded','settings'=>'settings_rounded',
    'mail'=>'mail_outline_rounded','check'=>'check_circle_rounded',_=>'star_rounded',
  };
  String _swiftIconName(String name)=>switch(name.toLowerCase()){
    'home'=>'house.fill','search'=>'magnifyingglass','person'||'user'=>'person.fill',
    'heart'=>'heart.fill','cart'=>'cart.fill','settings'=>'gearshape.fill',
    'mail'=>'envelope','check'=>'checkmark.circle.fill',_=>'star.fill',
  };


  String _flutterNode(_Node n){
    final t=_dEsc(n.text), textValue=n.textBinding!=null&&variables.contains(n.textBinding!)?"visualState['${n.textBinding}'].toString()":"'$t'", c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=_dEsc(n.fontFamily);
    final navItems=n.text.split('|').asMap().entries.map((entry){
      final page=entry.key<pages.length?pages[entry.key]:null;
      final action=page==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${page.id}()))';
      return "TextButton(onPressed: $action, child: Text('${_dEsc(entry.value)}'))";
    }).join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text($textValue, style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text($textValue, style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'button':final mutation=_flutterMutation(n);final navigation=n.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()));';return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: () async { ${mutation.isEmpty?'':'setState(() { '+mutation+' });'} $navigation }, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text($textValue, style: TextStyle(fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(color: Color($b), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r)), child: Padding(padding: EdgeInsets.all($p), child: Text($textValue, style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: $textValue))),";
      case 'icon':return "      Icon(Icons.${_flutterIconName(n.text)}, color: Color($c), size: $sz),";
      case 'outlined_button':final outlinedMutation=_flutterMutation(n);final outlinedNavigation=n.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()));';return "      Padding(padding: EdgeInsets.all($p), child: OutlinedButton(onPressed: () async { ${outlinedMutation.isEmpty?'':'setState(() { '+outlinedMutation+' });'} $outlinedNavigation }, style: OutlinedButton.styleFrom(foregroundColor: Color($c), side: BorderSide(color: Color($b)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text($textValue))),";
      case 'text_area':return "      Padding(padding: EdgeInsets.all($p), child: TextField(maxLines: 4, decoration: InputDecoration(hintText: $textValue, border: OutlineInputBorder(borderRadius: BorderRadius.circular($r))))),";
      case 'search':return "      Padding(padding: EdgeInsets.all($p), child: SearchBar(hintText: $textValue, leading: const Icon(Icons.search))),";
      case 'checkbox':final checkboxName=n.actionVariable;final checkboxBound= checkboxName!=null&&variables.booleanValue(checkboxName)!=null;final checkboxValue=checkboxBound?"visualState['$checkboxName'] as bool":n.checked.toString();final checkboxChange=checkboxBound?"(next) { setState(() { visualState['$checkboxName'] = next ?? false; }); }":'null';return "      CheckboxListTile(value: $checkboxValue, onChanged: $checkboxChange, title: Text($textValue), contentPadding: EdgeInsets.zero),";
      case 'switch':final switchName=n.actionVariable;final switchBound= switchName!=null&&variables.booleanValue(switchName)!=null;final switchValue=switchBound?"visualState['$switchName'] as bool":n.checked.toString();final switchChange=switchBound?"(next) { setState(() { visualState['$switchName'] = next; }); }":'null';return "      SwitchListTile(value: $switchValue, onChanged: $switchChange, title: Text($textValue), contentPadding: EdgeInsets.zero),";
      case 'slider':return "      Slider(value: ${n.value.clamp(0.0,1.0).toDouble()}, onChanged: null),";
      case 'dropdown':
        final options=n.text.split('|').map(_dEsc).toList();
        final first=options.isEmpty?'':options.first;
        final entries=options.map((option)=>"DropdownMenuItem<String>(value:'$option',child:Text('$option'))").join(',');
        return "      DropdownButton<String>(value:'$first', items:[$entries], onChanged:null),";
      case 'avatar':return "      CircleAvatar(radius: ${n.size}, backgroundImage: NetworkImage('$t')),";
      case 'progress':return "      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text($textValue), LinearProgressIndicator(value: ${n.value.clamp(0.0,1.0).toDouble()}, color: Color($b))]),";
      case 'badge':return "      Chip(label: Text($textValue), backgroundColor: Color($b), labelStyle: TextStyle(color: Color($c))),";
      case 'list_tile':return "      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.label_outline, color: Color($c)), title: Text($textValue)),";
      case 'spacer':return "      SizedBox(height: ${n.height==0?18:n.height}),";
      case 'divider':return "      Divider(color: Color($c)),";
      case 'nav':return '      Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterFlowValue(Object? value)=>value is String?"'${_dEsc(value)}'":value?.toString()??'null';
  String _flutterConditionExpression(VisualFlowCondition condition,{Set<String> localVariables=const {}}){
    if(condition.operator=='and')return condition.conditions.map((item)=>_flutterConditionExpression(item,localVariables:localVariables)).join(' && ');
    if(condition.operator=='or')return condition.conditions.map((item)=>_flutterConditionExpression(item,localVariables:localVariables)).join(' || ');
    if(condition.operator=='not')return '!('+_flutterConditionExpression(condition.conditions.single,localVariables:localVariables)+')';
    final left=localVariables.contains(condition.variable)?condition.variable!:"visualState['${condition.variable}']";
    return switch(condition.operator){
      'equals'=>"$left == ${_flutterFlowValue(condition.expected)}",
      'notEquals'=>"$left != ${_flutterFlowValue(condition.expected)}",
      'greaterThan'=>"$left > ${_flutterFlowValue(condition.expected)}",
      'lessThan'=>"$left < ${_flutterFlowValue(condition.expected)}",
      'isTrue'=>"$left == true",
      'isFalse'=>"$left == false",
      _=>'false',
    };
  }
  String _flutterFlowCondition(VisualFlowStep step,{Set<String> localVariables=const {}}){
    if(step.condition!=null)return _flutterConditionExpression(step.condition!,localVariables:localVariables);
    if(localVariables.contains(step.variable))return _flutterConditionExpression(VisualFlowCondition(operator:step.operator,variable:step.variable,expected:step.expected),localVariables:localVariables);
    final left="visualState['${step.variable}']";
    return switch(step.operator){
      'equals'=>"$left == ${_flutterFlowValue(step.expected)}",
      'notEquals'=>"$left != ${_flutterFlowValue(step.expected)}",
      'greaterThan'=>"$left > ${_flutterFlowValue(step.expected)}",
      'lessThan'=>"$left < ${_flutterFlowValue(step.expected)}",
      'isTrue'=>"$left == true",
      'isFalse'=>"$left == false",
      _=>'false',
    };
  }
  String _flutterFlowStatements(List<VisualFlowStep> steps){
    var loopId=0;
    String compile(List<VisualFlowStep> batch,{Set<String> localVariables=const {}}){
      final output=StringBuffer();
      final scope=<String>{...localVariables};
      for(final step in batch){
        switch(step.type){
          case 'set':
            if(scope.contains(step.variable)){output.writeln("${step.variable} = ${_flutterFlowValue(step.value)};");break;}
            final variable=variables[step.variable!];
            if(variable==null)break;
            final valid=(variable.type==VisualVariableType.string&&step.value is String)||(variable.type==VisualVariableType.integer&&step.value is int)||(variable.type==VisualVariableType.boolean&&step.value is bool);
            if(valid)output.writeln("visualState['${step.variable}'] = ${_flutterFlowValue(step.value)};");
            break;
          case 'toggle':
            if(scope.contains(step.variable))output.writeln("${step.variable} = !${step.variable};");
            else if(variables[step.variable!]?.type==VisualVariableType.boolean)output.writeln("visualState['${step.variable}'] = !(visualState['${step.variable}'] as bool);");
            break;
          case 'if':
            output.writeln('if (${_flutterFlowCondition(step,localVariables:scope)}) {');
            output.write(compile(step.thenSteps,localVariables:scope));
            output.writeln('} else {');
            output.write(compile(step.elseSteps,localVariables:scope));
            output.writeln('}');
            break;
          case 'repeat':
            final id=loopId++;
            output.writeln('for (var visualFlowIndex$id = 0; visualFlowIndex$id < ${step.times.clamp(1,100)}; visualFlowIndex$id++) {');
            output.write(compile(step.thenSteps,localVariables:scope));
            output.writeln('}');
            break;
          case 'let':
            if(step.variable!=null){output.writeln('dynamic ${step.variable} = ${_flutterFlowValue(step.value)};');scope.add(step.variable!);}
            break;
          case 'for':
            if(step.variable!=null){
              final name=step.variable!;
              final comparison=step.increment>0?'<':'>';
              output.writeln('for (var $name = ${step.start}; $name $comparison ${step.end}; $name += ${step.increment}) {');
              final loopScope=<String>{...scope,name};
              output.write(compile(step.thenSteps,localVariables:loopScope));
              output.writeln('}');
            }
            break;
          case 'while':
            output.writeln('while (${_flutterFlowCondition(step,localVariables:scope)}) {');
            output.write(compile(step.thenSteps,localVariables:scope));
            output.writeln('}');
            break;
          case 'wait':
            output.writeln('await Future<void>.delayed(Duration(milliseconds: ${step.durationMs}));');
            break;
          case 'forEach':
            if(step.source!=null&&step.itemVariable!=null){
              output.writeln("for (final ${step.itemVariable} in visualState['${step.source}'].toString().split(',')) {");
              final loopScope=<String>{...scope,step.itemVariable!};
              output.write(compile(step.thenSteps,localVariables:loopScope));
              output.writeln('}');
            }
            break;
          case 'navigate':
            if(pages.any((page)=>page.id==step.targetPageId))output.writeln('Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${step.targetPageId}()));');
            break;
        }
      }
      return output.toString();
    }
    return compile(steps);
  }

  String _flutterMutation(_Node node){
    if(node.eventFlow.isNotEmpty)return _flutterFlowStatements(node.eventFlow);
    final name=node.actionVariable;
    if(name==null)return '';
    final variable=variables[name];
    if(variable==null)return '';
    final value=switch(variable.type){
      VisualVariableType.string=>"'${_dEsc(node.actionValue)}'",
      VisualVariableType.integer=>int.tryParse(node.actionValue.trim())?.toString()??'',
      VisualVariableType.boolean=>node.actionValue.trim().toLowerCase()=='toggle'?"!(visualState['$name'] as bool)":node.actionValue.trim().toLowerCase()=='true'?'true':node.actionValue.trim().toLowerCase()=='false'?'false':'',
    };
    return value.isEmpty?'':"visualState['$name'] = $value;";
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  String _flutterCode(){
    final all=_exportPages();
    final hasState=variables.length>0||all.any((page)=>page.nodes.any((node)=>node.eventFlow.isNotEmpty));
    final initialState=variables.values.map((variable){
      final value=switch(variable.type){
        VisualVariableType.string=>"'${_dEsc(variable.value.toString())}'",
        VisualVariableType.integer=>variable.value.toString(),
        VisualVariableType.boolean=>variable.value.toString(),
      };
      return "'${variable.name}': $value";
    }).join(',');
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final content="Padding(padding: EdgeInsets.symmetric(vertical: ${n.spacing}), child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, child: ${_flutterNode(n)})))";
        final visible=n.visibilityBinding!=null&&variables.booleanValue(n.visibilityBinding!)!=null?"Visibility(visible: visualState['${n.visibilityBinding}'] == true, child: $content)":content;
        return '      $visible,';
      }).join('\n');
      final title=_dEsc(page.title);
      if(hasState){
        return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
      }
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
${hasState?'final Map<String, dynamic> visualState = <String, dynamic>{$initialState};':''}
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB), fontFamily: 'Cairo'),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), gap=n.spacing.toString();
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final align=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:flex;justify-content:$align;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' onclick="showScreen(${page.id})"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;align-items:center;padding:8px;background:#F8FAFC;border-top:1px solid #E2E8F0">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${sz}px;color:$c;padding:${p}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${sz}px;color:$c;padding:${p}px;line-height:1.6;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:$b;color:$c;border:0;border-radius:${r}px;padding:${p}px 20px;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?170:n.height}px;object-fit:cover;border-radius:${r}px">';
    }else if(n.kind=='card'){
      element='<article style="$common;padding:${p}px;border-radius:${r}px;background:$b;color:$c;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:transparent;color:$c;border:1px solid $b;border-radius:${r}px;padding:${p}px 20px">$t</button>';
    }else if(n.kind=='text_area'){
      element='<textarea placeholder="$t" rows="4" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$c"><input type="checkbox"$checked style="accent-color:$b">${t}</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$b">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$b"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$b;color:$c;border-radius:999px;padding:5px 12px;font-size:${sz}px">$t</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${p}px;border-bottom:1px solid #E2E8F0;color:$c"><span>●</span><span>$t</span></div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${sz}px;color:$c">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $c">';
    }else{
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_webNode(node,exportPages:all)).join('\n');
      return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';
    }).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>@font-face{font-family:Cairo;src:url('./fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:Cairo,system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}img{display:block}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n,{List<_BuilderPage>? exportPages}){
    final text=jsonEncode(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",margin:"${n.spacing}px 0"';
    final common='boxSizing:"border-box",maxWidth:"100%",width:"$width",padding:${n.padding},borderRadius:${n.radius},fontFamily:${jsonEncode('${n.fontFamily}, Noto Sans Arabic, Noto Naskh Arabic, Tahoma, Arial, sans-serif')}';
    String child;
    switch(n.kind){
      case 'nav':
        final labels=jsonEncode(n.text.split('|'));
        final ids=jsonEncode((exportPages??pages).map((page)=>page.id).toList());
        child='<nav style={{display:"flex",justifyContent:"space-around",width:"100%",background:"#F8FAFC"}}>{${labels}.map((label,index)=><button key={index} onClick={() => index < ${ids}.length && setActiveScreen(${ids}[index])} style={{border:0,background:"transparent",padding:8}}>{label}</button>)}</nav>';
        break;
      case 'heading':
        child='<h1 style={{${common},fontSize:${n.size},color:"$color",fontWeight:800,margin:0}}>{${text}}</h1>';
        break;
      case 'text':
        child='<p style={{${common},fontSize:${n.size},lineHeight:1.6,color:"$color",margin:0}}>{${text}}</p>';
        break;
      case 'button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},fontSize:${n.size},background:"$background",color:"$color",border:0,cursor:"pointer"}}>{${text}}</button>';
        break;
      case 'image':
        child='<img src={${text}} alt="" style={{${common},display:"block",height:${n.height==0?170:n.height},objectFit:"cover"}} />';
        break;
      case 'card':
        child='<article style={{${common},fontSize:${n.size},background:"$background",color:"$color"}}>{${text}}</article>';
        break;
      case 'input':
        child='<input placeholder={${text}} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'outlined_button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},background:"transparent",color:"$color",border:"1px solid $background",borderRadius:${n.radius},padding:${n.padding}}}>{${text}}</button>';
        break;
      case 'text_area':
        child='<textarea placeholder={${text}} rows={4} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'search':
        child='<input type="search" placeholder={${text}} style={{${common},border:"1px solid #CBD5E1",borderRadius:999}} />';
        break;
      case 'checkbox':
      case 'switch':
        child='<label style={{${common},display:"flex",alignItems:"center",gap:10,color:"$color"}}><input type="checkbox" defaultChecked={${n.checked}} />{${text}}</label>';
        break;
      case 'slider':
        child='<input type="range" min="0" max="100" defaultValue={${(n.value*100).round()}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'dropdown':
        final options=jsonEncode(n.text.split('|'));
        child='<select style={{${common},padding:12,border:"1px solid #CBD5E1"}}>{${options}.map((option,index)=><option key={index}>{option}</option>)}</select>';
        break;
      case 'avatar':
        child='<img src={${text}} alt="" style={{width:${n.size*2},height:${n.size*2},borderRadius:"50%",objectFit:"cover"}} />';
        break;
      case 'progress':
        child='<progress max="1" value={${n.value.clamp(0.0,1.0)}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'badge':
        child='<span style={{${common},display:"inline-block",background:"$background",color:"$color",borderRadius:999,padding:"5px 12px"}}>{${text}}</span>';
        break;
      case 'list_tile':
        child='<div style={{${common},display:"flex",alignItems:"center",gap:12,padding:${n.padding},borderBottom:"1px solid #E2E8F0",color:"$color"}}>● {${text}}</div>';
        break;
      case 'icon':
        child='<span style={{${common},fontSize:${n.size},color:"$color"}}>{${jsonEncode(_iconGlyph(n.text))}}</span>';
        break;
      case 'divider':
        child='<hr style={{${common},border:0,borderTop:"1px solid $color"}} />';
        break;
      default:
        child='<div style={{${common},height:${n.height==0?18:n.height}}} />';
    }
    return '<div style={{${wrapper}}}>$child</div>';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_reactNode(node,exportPages:all)).join('\n      ');
      return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>{${jsonEncode(page.title)}}</h2>\n      $body\n      </section>';
    }).join('\n      ');
    return '''import React from "react";
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:"100vh",margin:"0 auto",padding:24,background:"#fff",fontFamily:"Cairo, system-ui"}}><style>{`@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}`}</style>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final gap=n.spacing.toString(), padding=n.padding.toString(), radius=n.radius.toString();
    final wrapper='display:flex;justify-content:$justify;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' @click="activeScreen = ${page.id}"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;background:#F8FAFC">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${n.size}px;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${n.size}px;line-height:1.6;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action style="$common;background:$background;color:$color;border:0;border-radius:${radius}px;padding:${padding}px 20px;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${radius}px">';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px">';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $color">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action type="button" style="$common;background:transparent;color:$color;border:1px solid $background;border-radius:${radius}px;padding:${padding}px">${t}</button>';
    }else if(n.kind=='text_area'){
      element='<textarea rows="4" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$color"><input type="checkbox"$checked>$t</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$background">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$background"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$background;color:$color;border-radius:999px;padding:5px 12px">${t}</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${padding}px;border-bottom:1px solid #E2E8F0;color:$color">● $t</div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${n.size}px;color:$color">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='spacer'){
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }else{
      element='<article style="$common;padding:${padding}px;border-radius:${radius}px;background:$background;color:$color;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map((node)=>_vueNode(node,exportPages:all)).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style>
@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:Cairo,system-ui}
button,input{font:inherit}img{display:block}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=page.nodes.where((n)=>const {'input','text_area','search'}.contains(n.kind)).map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        final t=_swiftEsc(n.text), color=_hex(n.color), bg=_hex(n.background);
        final font=_swiftEsc(n.fontFamily);
        String element;
        switch(n.kind){
          case 'heading':
            element='Text("$t").font(.custom("$font", size: ${n.size})).fontWeight(.bold).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text':
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'button':
            element=n.actionTargetPageId==null?'Button("$t") {}.buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))':'NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}()).buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            break;
          case 'image':
            if(n.text.startsWith('data:image/')){
              final encoded=n.text.split(',').last;
              element='if let data = Data(base64Encoded: "$encoded"), let image = visualImage(from: data) { image.resizable().scaledToFill().frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius})) } else { ProgressView() }';
            }else{
              element='AsyncImage(url: URL(string: "$t")) { phase in if let image = phase.image { image.resizable().scaledToFill() } else { ProgressView() } }.frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            }
            break;
          case 'input':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            element='Button("$t") { ${action} }.buttonStyle(.bordered).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text_area':
            element='TextEditor(text: \$input${n.id}).frame(minHeight: 90).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "$bg")))';
            break;
          case 'search':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'checkbox':
          case 'switch':
            element='Toggle("$t", isOn: .constant(${n.checked}))';
            break;
          case 'slider':
            element='Slider(value: .constant(${n.value.clamp(0.0,1.0)}), in: 0...1)';
            break;
          case 'dropdown':
            final options=n.text.split('|').map(_swiftEsc).toList();
            final first=options.isEmpty?'':options.first;
            element='Menu("$first") { ${options.map((option)=>'Button("$option") {}').join(' ')} }';
            break;
          case 'avatar':
            element='AsyncImage(url: URL(string: "$t")) { image in image.resizable().scaledToFill() } placeholder: { ProgressView() }.frame(width: ${n.size*2}, height: ${n.size*2}).clipShape(Circle())';
            break;
          case 'progress':
            element='ProgressView(value: ${n.value.clamp(0.0,1.0)}).tint(Color(hex: "$bg"))';
            break;
          case 'badge':
            element='Text("$t").font(.custom("$font", size: ${n.size})).padding(.horizontal, 12).padding(.vertical, 5).background(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(Capsule())';
            break;
          case 'list_tile':
            element='Label("$t", systemImage: "tag").foregroundColor(Color(hex: "$color"))';
            break;
          case 'divider':
            element='Rectangle().fill(Color(hex: "$color")).frame(height: 1)';
            break;
          case 'nav':
            final labels=n.text.split('|');
            final links=labels.asMap().entries.map((entry){
              final target=entry.key<all.length?all[entry.key]:null;
              return target==null?'Text("${_swiftEsc(entry.value)}")':'NavigationLink("${_swiftEsc(entry.value)}", destination: VisualScreen${target.id}())';
            }).join(' , ');
            element='HStack(spacing: 12) { $links }.frame(maxWidth: .infinity).padding(8).background(Color(hex: "#F8FAFC"))';
            break;
          case 'icon':
            element='Image(systemName: "${_swiftIconName(n.text)}").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'spacer':
            element='Color.clear.frame(height: ${n.height==0?18:n.height})';
            break;
          default:
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color")).padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
        final alignment=n.alignment=='start'?'.leading':n.alignment=='end'?'.trailing':n.alignment=='center'?'.center':'.leading';
        final width=n.width>0?'.frame(width: ${n.width}, alignment: $alignment)':n.alignment=='stretch'?'.frame(maxWidth: .infinity, alignment: $alignment)':' .fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: $alignment)';
        return '            Group { $element }.padding(.vertical, ${n.spacing}).padding(${n.padding})$width';
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
$inputState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
$body
            }
            .padding()
            .frame(maxWidth: 768)
        }
        .frame(maxWidth: .infinity)
        .environment(\\.layoutDirection, .rightToLeft)
        .navigationTitle("${_swiftEsc(page.title)}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
import CoreText
func registerVisualBuilderFont() {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    if let url = bundle.url(forResource: "Cairo", withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
#if os(macOS)
import AppKit
private func visualImage(from data: Data) -> Image? {
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
}
#elseif canImport(UIKit)
import UIKit
private func visualImage(from data: Data) -> Image? {
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
}
#endif
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
#if os(macOS)
@main
struct VisualApp: App {
    init() { registerVisualBuilderFont() }
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
#endif
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final inputs=all.expand((page)=>page.nodes).where((n)=>const {'input','text_area','search'}.contains(n.kind))
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final common='Modifier${width}.padding(${n.padding}.dp)';
        switch(n.kind){
          case 'heading':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'text':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Button(onClick = { $action }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = ButtonDefaults.buttonColors(containerColor = Color($background), contentColor = Color($color))) { Text("$text", fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
          case 'image':
            final image=n.text.startsWith('data:image/')
              ? 'Image(bitmap = BitmapFactory.decodeByteArray(Base64.decode("${n.text.split(',').last}", Base64.DEFAULT), 0, Base64.decode("${n.text.split(',').last}", Base64.DEFAULT).size).asImageBitmap(), contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)'
              : 'AsyncImage(model = "$text", contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { $image }';
          case 'input':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, modifier = $common) }';
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedButton(onClick = { ${action} }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp)) { Text("$text") } }';
          case 'text_area':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, minLines = 3, maxLines = 5, modifier = $common)';
          case 'search':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, placeholder = { Text("$text") }, leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) }, singleLine = true, modifier = $common)';
          case 'checkbox':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(checked = ${n.checked}, onCheckedChange = null); Text("$text") }';
          case 'switch':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Text("$text", modifier = Modifier.weight(1f)); Switch(checked = ${n.checked}, onCheckedChange = null) }';
          case 'slider':
            return '            Slider(value = ${n.value.clamp(0.0,1.0)}f, onValueChange = { })';
          case 'dropdown':
            final options=n.text.split('|').map(_kotlinEsc).toList();
            final menuItems=options.map((option)=>'DropdownMenuItem(text = { Text("$option") }, onClick = { expanded = false })').join('; ');
            return '            Box { var expanded by remember { mutableStateOf(false) }; TextButton(onClick = { expanded = true }) { Text("$text ▾") }; DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) { $menuItems } }';
          case 'avatar':
            return '            AsyncImage(model = "$text", contentDescription = null, modifier = Modifier.size(${n.size*2}.dp).clip(CircleShape), contentScale = ContentScale.Crop)';
          case 'progress':
            return '            LinearProgressIndicator(progress = { ${n.value.clamp(0.0,1.0)}f }, modifier = Modifier.fillMaxWidth())';
          case 'badge':
            return '            AssistChip(onClick = { }, label = { Text("$text") })';
          case 'list_tile':
            return '            ListItem(headlineContent = { Text("$text") }, leadingContent = { Icon(Icons.Default.Label, contentDescription = null) })';
          case 'divider':
            return '            HorizontalDivider(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), color = Color($color))';
          case 'nav':
            final labels=n.text.split('|');
            final buttons=labels.asMap().entries.map((entry){
              final page=entry.key<all.length?all[entry.key]:null;
              final action=page==null?'':'activeScreen = ${page.id}';
              return 'Button(onClick = { $action }) { Text("${_kotlinEsc(entry.value)}") }';
            }).join('; ');
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = Arrangement.SpaceEvenly) { $buttons }';
          case 'icon':
            return '            Text("${_kotlinEsc(_iconGlyph(n.text))}", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color)))';
          case 'spacer':
            return '            Spacer(modifier = Modifier.height(${n.height==0?18:n.height}.dp).padding(vertical = ${n.spacing}.dp))';
          default:
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Card(modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($background))) { Text("$text", modifier = Modifier.padding(${n.padding}.dp), color = Color($color), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
        }
      }).join('\n');
      return '                ${page.id} -> {\n                    Text("${_kotlinEsc(page.title)}", style = MaterialTheme.typography.titleLarge)\n$body\n                }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.Image
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Label
import androidx.compose.material.icons.filled.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
$inputs
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
      Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
            }
        }
      }
    }
}
''';
  }
  String _generate()=>switch(target){0=>_flutterCode(),1=>_htmlCode(),2=>_reactCode(),3=>_vueCode(),4=>_swiftCode(),_=>_composeCode()};
  Map<String,String> _projectFiles(){
    final source=_generate();
    switch(target){
      case 0:return {
        'pubspec.yaml': '''name: visual_app
description: Generated by Bisho IDE Visual Builder
publish_to: none
version: 1.0.0+1
environment:
  sdk: ">=3.3.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
  fonts:
    - family: Cairo
      fonts:
        - asset: assets/fonts/Cairo.ttf
  assets:
    - assets/fonts/Cairo.ttf
''',
        'README.md': '''# Flutter visual app

Run `flutter pub get`, then `flutter run`. For a browser build, run `flutter build web`. Main entry: `lib/main.dart`; web bootstrap: `web/index.html`. The Cairo Arabic font is bundled locally in `assets/fonts/`.
''',
        'web/index.html': '''<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta http-equiv="X-UA-Compatible" content="IE=Edge">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="Generated with Bisho IDE Visual Builder">
  <meta name="theme-color" content="#2563EB">
  <title>Visual App</title>
  <link rel="manifest" href="manifest.json">
</head>
<body>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
''',
        'web/manifest.json': jsonEncode({
          'name': 'Bisho Visual App',
          'short_name': 'Visual App',
          'start_url': '.',
          'display': 'standalone',
          'background_color': '#FFFFFF',
          'theme_color': '#2563EB',
          'description': 'Generated with Bisho IDE Visual Builder',
        }),
        'lib/main.dart':source,
      };
      case 1:return {
        'README.md':'# HTML visual app\n\nOpen `index.html` in a modern browser. The generated page is responsive, uses right-to-left layout, and loads the bundled Cairo Arabic font from `fonts/`.\n',
        'index.html':source,
      };
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title><style>@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}body{font-family:Cairo,system-ui}</style></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
        'README.md':'# React visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
        'README.md':'# Vue 3 visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp", resources: [.process("Resources")])])
''',
        'README.md':'''# SwiftUI visual app

Open `Package.swift` on macOS to run the generated SwiftUI app. Cairo is bundled in `Sources/VisualApp/Resources/Cairo.ttf` and registered at launch. For iOS, add `VisualScreen.swift` and the `Resources/Cairo.ttf` font to your Xcode App target, then call `registerVisualBuilderFont()` from the app initializer and use the first generated VisualScreen<ID> view as the root view.
''',
        'Sources/VisualApp/VisualScreen.swift':source,
      };
      default:return {
        'settings.gradle.kts':'''pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "BishoVisualApp"
include(":app")
''',
        'build.gradle.kts':'''plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}
''',
        'gradle.properties':'''android.useAndroidX=true
kotlin.code.style=official
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
''',
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("io.coil-kt:coil-compose:2.7.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
        'README.md':'# Jetpack Compose visual app\n\nOpen this folder in Android Studio and allow Gradle sync to finish. Run the `app` configuration on an Android device or emulator. Build a debug APK with `./gradlew assembleDebug`. Cairo is bundled as `app/src/main/res/font/cairo.ttf`.\n',
        'app/src/main/java/com/example/visualapp/MainActivity.kt':'''package com.example.visualapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { VisualScreen() } }
    }
}
''',
        'app/src/main/java/com/example/visualapp/VisualScreen.kt':source,
      };
    }
  }
  List<String> _designIssues() {
    _syncActivePage();
    final issues=<String>[];
    final pageIds=pages.map((page)=>page.id).toList();
    if(pageIds.toSet().length!=pageIds.length) {
      issues.add('توجد معرفات مكررة للشاشات؛ أعد إنشاء الشاشات المتأثرة.');
    }
    final names=<String>{};
    for(final page in pages) {
      final title=page.title.trim();
      if(title.isEmpty) {
        issues.add('هناك شاشة بلا اسم.');
      } else if(!names.add(title.toLowerCase())) {
        issues.add('اسم الشاشة "${title}" مكرر؛ استخدم أسماء مختلفة لتسهيل التنقل.');
      }
      if(page.nodes.isEmpty) {
        issues.add('الشاشة "${title}" فارغة؛ أضف إليها عناصر قبل التصدير.');
      }
    }
    final validPageIds=pageIds.toSet();
    final nodeIds=<int>{};
    for(final page in pages) {
      for(final node in page.nodes) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(VisualComponentCatalog.byKind(node.kind)==null) {
          issues.add('العنصر "${node.text}" يستخدم نوعاً غير مدعوم.');
        }
        if(const {'heading','text','button','card','input'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد عنصر بلا محتوى في "${page.title}".');
        }
        if((node.kind=='image'||node.kind=='avatar')&&node.text.trim().isEmpty) {
          issues.add('توجد صورة بلا رابط أو بيانات في "${page.title}".');
        }
        if(node.actionTargetPageId!=null&&!validPageIds.contains(node.actionTargetPageId)) {
          issues.add('يوجد زر في "${page.title}" يشير إلى شاشة غير موجودة.');
        }
        if(!node.value.isFinite||node.value<0||node.value>1) {
          issues.add('قيمة المكوّن "${node.text}" يجب أن تكون بين 0 و1.');
        }
        if(node.kind=='dropdown'&&node.text.split('|').where((option)=>option.trim().isNotEmpty).isEmpty) {
          issues.add('قائمة الاختيار في "${page.title}" تحتاج خياراً واحداً على الأقل.');
        }
        if(const {'heading','text','button','outlined_button','card','input','text_area','search','checkbox','switch','slider','dropdown','badge','list_tile'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد مكوّن بلا محتوى في "${page.title}".');
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
      }
    }
    return issues;
  }

  Future<void> _showDesignReport() async {
    final issues=_designIssues();
    if(!mounted)return;
    await showDialog<void>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:Row(children:[
          Icon(issues.isEmpty?Icons.verified_rounded:Icons.rule_rounded,color:issues.isEmpty?Colors.green:Colors.orange),
          const SizedBox(width:9),
          Expanded(child:Text(issues.isEmpty?'فحص التصميم: سليم':'فحص التصميم: ${issues.length} ملاحظات')),
        ]),
        content:SizedBox(
          width:420,
          child:issues.isEmpty
            ?const Text('لم نعثر على مشكلات بنيوية. يمكنك متابعة توليد المشروع. تذكّر مراجعة الصور والنصوص داخل المعاينة.')
            :SingleChildScrollView(child:Column(
              mainAxisSize:MainAxisSize.min,
              crossAxisAlignment:CrossAxisAlignment.start,
              children:issues.map((issue)=>Padding(
                padding:const EdgeInsets.only(bottom:10),
                child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  const Icon(Icons.warning_amber_rounded,color:Colors.orange,size:18),
                  const SizedBox(width:8),
                  Expanded(child:Text(issue,style:const TextStyle(fontSize:13))),
                ]),
              )).toList(),
            )),
        ),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      ),
    );
  }

  String get _exportedFontPath=>switch(target){
    0=>'assets/fonts/Cairo.ttf',
    1=>'fonts/Cairo.ttf',
    2||3=>'public/fonts/Cairo.ttf',
    4=>'Sources/VisualApp/Resources/Cairo.ttf',
    _=>'app/src/main/res/font/cairo.ttf',
  };
  List<String> _exportArtifactIssues(Map<String,String> files,Map<String,Uint8List> binaryFiles) {
    final issues=<String>[];
    final requiredFiles=switch(target){
      0=>const ['pubspec.yaml','lib/main.dart','web/index.html','web/manifest.json'],
      1=>const ['index.html'],
      2=>const ['package.json','index.html','src/main.jsx','src/App.jsx','vite.config.js'],
      3=>const ['package.json','index.html','src/main.js','src/App.vue','vite.config.js'],
      4=>const ['Package.swift','Sources/VisualApp/VisualScreen.swift'],
      _=>const ['settings.gradle.kts','build.gradle.kts','app/build.gradle.kts','app/src/main/AndroidManifest.xml','app/src/main/java/com/example/visualapp/MainActivity.kt','app/src/main/java/com/example/visualapp/VisualScreen.kt'],
    };
    for(final path in [...files.keys,...binaryFiles.keys]){
      final parts=path.split('/');
      if(path.trim().isEmpty||path.startsWith('/')||parts.any((part)=>part.isEmpty||part=='.'||part=='..')){
        issues.add('مسار ملف غير آمن أو غير صالح: $path');
      }
      if(files.containsKey(path)&&binaryFiles.containsKey(path)){
        issues.add('يوجد تعارض بين ملف نصي وثنائي: $path');
      }
    }
    for(final path in requiredFiles){
      if(!files.containsKey(path)||files[path]!.trim().isEmpty){
        issues.add('ملف أساسي مفقود أو فارغ: $path');
      }
    }
    if(!files.containsKey(fileName)||files[fileName]!.trim().isEmpty){
      issues.add('ملف نقطة الدخول غير موجود: $fileName');
    }
    final font=binaryFiles[_exportedFontPath];
    if(font==null||font.length<4){
      issues.add('ملف خط Cairo غير موجود أو تالف.');
    }else{
      final signature=font.sublist(0,4);
      final validFont=signature[0]==0&&signature[1]==1&&signature[2]==0&&signature[3]==0||
        String.fromCharCodes(signature)=='OTTO'||
        String.fromCharCodes(signature)=='true';
      if(!validFont)issues.add('ترويسة ملف خط Cairo غير صالحة.');
    }
    if(!binaryFiles.containsKey('LICENSES/Cairo-OFL.txt')||binaryFiles['LICENSES/Cairo-OFL.txt']!.isEmpty){
      issues.add('ملف ترخيص خط Cairo مفقود.');
    }
    return issues;
  }

  Future<void> _export() async {
    try{
      final designIssues=_designIssues();
      if(designIssues.isNotEmpty){
        await _showDesignReport();
        return;
      }
      final fontData=await DefaultAssetBundle.of(context).load('assets/fonts/Cairo.ttf');
      final licenseData=await DefaultAssetBundle.of(context).load('assets/fonts/OFL.txt');
      final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
      final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
      final files=_projectFiles();
      final binaryFiles=<String,Uint8List>{
        _exportedFontPath:fontBytes,
        'LICENSES/Cairo-OFL.txt':licenseBytes,
      };
      final issues=_exportArtifactIssues(files,binaryFiles);
      if(issues.isNotEmpty){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('أوقف التصدير: ${issues.join(' • ')}')));
        return;
      }
      final result=VisualBuilderExport(
        fileName:fileName,
        language:language,
        source:files[fileName]!,
        files:Map<String,String>.unmodifiable(files),
        binaryFiles:Map<String,Uint8List>.unmodifiable(binaryFiles),
      );
      final callback=widget.onExport;
      if(callback!=null){callback(result);return;}
      if(mounted)Navigator.of(context).pop(result);
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر توليد المشروع بأمان: $error')));
    }
  }

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:Material(color:Colors.transparent,child:child));
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    final template=VisualTemplateCatalog.byKey(key);
    if(template==null)return;
    _snapshot();
    setState((){
      nodes
        ..clear()
        ..addAll(template.elements.map((element)=>_addModel(element.kind,element.text)));
      selectedId=nodes.isEmpty?null:nodes.first.id;
      selectedIds.clear();
      screenTitle=template.screenTitle;
    });
    _syncActivePage();
  }

  void _applyMultiScreenTemplate(String key){
    _snapshot();
    _syncActivePage();
    final homeId=nextPageId++, catalogId=nextPageId++, profileId=nextPageId++;
    List<_Node> make(List<(String,String)> specs)=>specs.map((e)=>_addModel(e.$1,e.$2)).toList();
    late final _BuilderPage home, catalog, profile;
    if(key=='app_store'){
      final homeNodes=make([('heading','متجري'),('text','اكتشف منتجات مختارة بعناية'),('image','https://picsum.photos/640/280'),('button','تصفح المنتجات'),('button','حسابي')]);
      homeNodes[3].actionTargetPageId=catalogId;homeNodes[4].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','المنتجات'),('card','منتج مميز · 49 ر.س'),('card','منتج جديد · 79 ر.س'),('button','العودة للرئيسية')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','حسابي'),('text','بيانات العميل والطلبات والعناوين'),('button','العودة للتسوق')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'الرئيسية',homeNodes);catalog=_BuilderPage(catalogId,'المنتجات',catalogNodes);profile=_BuilderPage(profileId,'حسابي',profileNodes);
    }else{
      final homeNodes=make([('heading','لوحة التحكم'),('card','ملخص الأداء'),('button','التقارير'),('button','الإعدادات')]);homeNodes[2].actionTargetPageId=catalogId;homeNodes[3].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','التقارير'),('card','المبيعات هذا الشهر'),('card','الطلبات المكتملة'),('button','العودة للوحة التحكم')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','الإعدادات'),('text','إعدادات الحساب والتطبيق'),('button','العودة للوحة التحكم')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'لوحة التحكم',homeNodes);catalog=_BuilderPage(catalogId,'التقارير',catalogNodes);profile=_BuilderPage(profileId,'الإعدادات',profileNodes);
    }
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>[for(final template in VisualTemplateCatalog.definitions) PopupMenuItem(value:template.key,child:Text(template.title)),const PopupMenuDivider(),const PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),const PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'إدارة متغيرات التطبيق',onPressed:_manageVariables,icon:const Icon(Icons.data_object,color:cyan)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    IconButton(tooltip:'حفظ الشاشة كقالب',onPressed:_saveAsTemplate,icon:const Icon(Icons.bookmark_add_outlined,color:cyan)),
    IconButton(tooltip:'إدراج قالب محفوظ',onPressed:_loadSavedTemplate,icon:const Icon(Icons.bookmarks_outlined,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    final categories=VisualComponentCatalog.categories;
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            for(final category in categories)
              Padding(
                padding:const EdgeInsetsDirectional.only(end:12),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Padding(padding:const EdgeInsets.only(bottom:5),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                  Row(children:[
                    for(final item in VisualComponentCatalog.inCategory(category))
                      Padding(padding:const EdgeInsetsDirectional.only(end:7),child:_paletteItem(item.kind,item.icon,item.label)),
                  ]),
                ]),
              ),
          ]),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('مكتبة المكونات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView(
        children:[
          for(final category in categories)
            Padding(
              padding:const EdgeInsets.only(bottom:12),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Padding(padding:const EdgeInsets.only(bottom:6),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                Wrap(spacing:6,runSpacing:6,children:[
                  for(final item in VisualComponentCatalog.inCategory(category))
                    _paletteItem(item.kind,item.icon,item.label),
                ]),
              ]),
            ),
        ],
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
    ]));
  }
  GlobalKey _measurementKeyFor(int id)=>_previewMeasurementKeys.putIfAbsent(id,()=>GlobalKey());

  void _measureNode(_Node node){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      final render=_previewMeasurementKeys[node.id]?.currentContext?.findRenderObject();
      if(render is! RenderBox||!render.hasSize)return;
      final size=render.size;
      if(_measuredNodeSizes[node.id]==size)return;
      setState(()=>_measuredNodeSizes[node.id]=size);
    });
  }

  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    _measureNode(n);
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>nodes.where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}});
  }

  void _distributeSelectedVertically(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.01))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}});
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
    });
  }

  void _moveSelectedGroupLayer({required bool forward}){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    final reordered=List<_Node>.from(nodes);
    var changed=false;
    if(forward){
      for(var i=reordered.length-2;i>=0;i--){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i+1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i+1,item);
          changed=true;
        }
      }
    }else{
      for(var i=1;i<reordered.length;i++){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i-1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i-1,item);
          changed=true;
        }
      }
    }
    if(!changed)return;
    _snapshot();
    setState((){
      nodes..clear()..addAll(reordered);
    });
  }

  void _duplicateSelected(){
    final chosen=nodes.where((node)=>selectedIds.contains(node.id)).toList();
    final source=chosen.isEmpty?nodes.where((node)=>node.id==selectedId).toList():chosen;
    if(source.isEmpty)return;
    final lastIndex=nodes.indexWhere((node)=>node.id==source.last.id);
    _snapshot();
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,checked:node.checked,value:node.value,eventFlow:List<VisualFlowStep>.from(node.eventFlow))..actionTargetPageId=node.actionTargetPageId;
      return copy;
    }).toList();
    setState((){
      nodes.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
    });
  }

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
    _measureNode(n);
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_resolvedText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(_resolvedText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextFormField(key:ValueKey('visual_preview_input_${n.id}'),enabled:interactivePreview,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'outlined_button':child=OutlinedButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,child:Text(_resolvedText(n)));break;
      case 'text_area':child=TextFormField(key:ValueKey('visual_preview_text_area_${n.id}'),enabled:interactivePreview,maxLines:4,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'search':child=TextField(enabled:interactivePreview,controller:TextEditingController(text:_previewInputValues[n.id]??'')..selection=TextSelection.collapsed(offset:(_previewInputValues[n.id]??'').length),onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),prefixIcon:const Icon(Icons.search),border:OutlineInputBorder(borderRadius:BorderRadius.circular(30))));break;
      case 'checkbox':final checkboxVariable=n.actionVariable;final checkboxValue=checkboxVariable==null?null:variables.booleanValue(checkboxVariable);child=Material(color:Colors.transparent,child:CheckboxListTile(key:ValueKey('visual_preview_checkbox_${n.id}'),value:checkboxValue??n.checked,onChanged:!interactivePreview?null:(value){if(checkboxVariable!=null){_snapshot();variables.setValue(checkboxVariable,value??false);}setState(()=>n.checked=value??false);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'switch':final switchVariable=n.actionVariable;final switchValue=switchVariable==null?null:variables.booleanValue(switchVariable);child=Material(color:Colors.transparent,child:SwitchListTile(key:ValueKey('visual_preview_switch_${n.id}'),value:switchValue??n.checked,onChanged:!interactivePreview?null:(value){if(switchVariable!=null){_snapshot();variables.setValue(switchVariable,value);}setState(()=>n.checked=value);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'slider':child=Slider(key:ValueKey('visual_preview_slider_${n.id}'),value:n.value.clamp(0.0,1.0).toDouble(),onChanged:interactivePreview?(value)=>setState(()=>n.value=value):null);break;
      case 'dropdown':final options=n.text.split('|').where((option)=>option.trim().isNotEmpty).toList();final selectedOption=_previewDropdownValues[n.id]??(options.isEmpty?null:options.first);child=DropdownButton<String>(key:ValueKey('visual_preview_dropdown_${n.id}'),value:options.contains(selectedOption)?selectedOption:null,items:options.map((option)=>DropdownMenuItem(value:option,child:Text(option))).toList(),onChanged:interactivePreview?(value){if(value!=null)setState(()=>_previewDropdownValues[n.id]=value);}:null);break;
      case 'avatar':child=CircleAvatar(radius:n.size,backgroundImage:NetworkImage(n.text),onBackgroundImageError:(_,__){} );break;
      case 'progress':child=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_resolvedText(n),style:TextStyle(color:c,fontSize:11)),LinearProgressIndicator(value:n.value,color:Color(n.background))]);break;
      case 'badge':child=Chip(label:Text(_resolvedText(n)),backgroundColor:Color(n.background),labelStyle:TextStyle(color:c));break;
      case 'list_tile':child=Material(color:Colors.transparent,child:ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.label_outline,color:c),title:Text(_resolvedText(n))));break;
      case 'icon':child=Icon(_iconData(n.text),color:c,size:n.size);break;
      case 'spacer':child=SizedBox(height:n.height==0?18:n.height);break;
      case 'divider':child=Divider(color:c);break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return Visibility(visible:_nodeVisible(n),maintainState:true,child:GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:interactivePreview?null:()=>_toggleGroupNode(n),onTap:interactivePreview?null:()=>_selectNode(n),child:Container(key:_measurementKeyFor(n.id),margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:n.kind=='list_tile'?null:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )]))));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),IconButton(key:const ValueKey('visual_builder_toggle_interactive_preview'),tooltip:interactivePreview?'إيقاف المعاينة التفاعلية':'تشغيل المعاينة التفاعلية',onPressed:()=>setState(()=>interactivePreview=!interactivePreview),icon:Icon(interactivePreview?Icons.touch_app:Icons.touch_app_outlined,color:interactivePreview?Colors.greenAccent:Colors.white54,size:18)),IconButton(tooltip:'إظهار القياسات',onPressed:()=>setState(()=>showMeasurements=!showMeasurements),icon:Icon(Icons.straighten,color:showMeasurements?cyan:Colors.white38,size:18)),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    if(showMeasurements)Padding(padding:const EdgeInsetsDirectional.only(start:12,end:12,bottom:5),child:Align(alignment:AlignmentDirectional.centerStart,child:Text(selected==null?'حدد عنصراً لعرض قياساته':'المقاس الفعلي: ${_measuredNodeSizes[selected!.id]?.width.round()??'—'} × ${_measuredNodeSizes[selected!.id]?.height.round()??'—'} px  ·  العرض المحدد: ${selected!.width<=0?'تلقائي':'${selected!.width.round()} px'}  ·  الهامش: ${selected!.spacing.round()} px  ·  الحشو: ${selected!.padding.round()} px',key:const ValueKey('visual_builder_measurement_readout'),style:const TextStyle(color:cyan,fontSize:9,fontWeight:FontWeight.w700)))),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(13,12,13,20),
        buildDefaultDragHandles:false,
        onReorder:(oldIndex,newIndex){
          if(newIndex>oldIndex)newIndex--;
          if(oldIndex==newIndex)return;
          _snapshot();
          setState((){
            final moving=nodes.removeAt(oldIndex);
            nodes.insert(newIndex.clamp(0,nodes.length).toInt(),moving);
          });
        },
        children:[
          for(var index=0;index<nodes.length;index++)
            KeyedSubtree(
              key:ValueKey('visual_builder_node_${nodes[index].id}'),
              child:_previewNode(nodes[index],index:index),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _groupTools(){
    if(selectedIds.length<2)return const SizedBox.shrink();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('أدوات المجموعة · ${selectedIds.length} عناصر',style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
      const SizedBox(height:5),
      Wrap(spacing:5,runSpacing:5,children:[
        for(final option in const [('بداية','start'),('توسيط','center'),('نهاية','end')])
          OutlinedButton(onPressed:()=>_alignSelected(option.$2),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5)),child:Text(option.$1,style:const TextStyle(fontSize:10))),
        OutlinedButton.icon(onPressed:_distributeSelectedVertically,icon:const Icon(Icons.vertical_distribute,size:14),label:const Text('توزيع عمودي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:InputDecoration(labelText:n.kind=='dropdown'?'الخيارات (افصل بينها |)':(n.kind=='image'||n.kind=='avatar')?'رابط الصورة':n.kind=='icon'?'اسم الأيقونة (home/search/heart/cart/settings/mail/check/star)':'النص أو العنوان',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),_bindingControls(n),const SizedBox(height:8),if(n.kind=='checkbox'||n.kind=='switch')CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('الحالة',style:TextStyle(color:Colors.white70,fontSize:10)),value:n.checked,onChanged:(v){_snapshot();setState(()=>n.checked=v??false);}),if(n.kind=='slider'||n.kind=='progress')_slider('القيمة',n.value*100,0,100,(v)=>setState(()=>n.value=v/100)),_slider(n.kind=='avatar'?'قطر الصورة':'حجم الخط',n.size,10,120,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),if(n.kind=='spacer')_slider('ارتفاع المسافة',n.height==0?18:n.height,0,400,(v)=>setState(()=>n.height=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button'||n.kind=='outlined_button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
  ]));}
  Future<void> _pickImage() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final file=result.files.first;
    final bytes=file.bytes;
    if(bytes==null||bytes.isEmpty)return;
    if(bytes.length>3*1024*1024){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حجم الصورة أكبر من 3 ميغابايت. اختر صورة أصغر لتجنب استهلاك الذاكرة.')));
      return;
    }
    final convert=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('استخراج النصوص OCR'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _extractTextWithOcr(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _extractTextWithOcr(Uint8List bytes) async {
    if(_isRecognizingImage)return;
    setState(()=>_isRecognizingImage=true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content:Text('جاري استخراج النصوص العربية باستخدام Tesseract OCR...')),
    );
    String? temporaryPath;
    try {
      final temporaryDirectory=await getTemporaryDirectory();
      temporaryPath='${temporaryDirectory.path}/bisho_visual_ocr_${DateTime.now().microsecondsSinceEpoch}.png';
      await File(temporaryPath).writeAsBytes(bytes,flush:true);
      final recognized=await TesseractOcr.extractText(
        temporaryPath,
        config:OCRConfig(
          language:'ara',
          engine:OCREngine.tesseract,
          options:{
            'preserve_interword_spaces':'1',
            'tessedit_pageseg_mode':'6',
          },
        ),
      );
      if(!mounted)return;
      final normalized=recognized.replaceAll('\r\n','\n').replaceAll('\r','\n').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('\n').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','النص المستخرج من الصورة',size:22));
        for(final line in lines){
          nodes.add(_addModel('text',line,color:0xFF334155,size:15));
        }
        selectedId=nodes.length>1?nodes[1].id:nodes.first.id;
        selectedIds.clear();
        screenTitle='نص مستخرج بتقنية OCR';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('اكتمل OCR الحقيقي: تم استخراج ${lines.length} سطراً عربياً. يمكنك تعديل النصوص الآن.')),
      );
    } catch(error) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('تعذر تشغيل OCR: ${error.toString().replaceFirst('Exception: ','')}')),
        );
      }
    } finally {
      if(temporaryPath!=null){
        try{await File(temporaryPath).delete();}catch(_){}
      }
      if(mounted)setState(()=>_isRecognizingImage=false);
    }
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ التصميم محلياً على الجهاز.')));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      final saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
      final savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        variables.replaceFromJson(data['variables']);
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>p.nodes).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        selectedId=nodes.isEmpty?null:nodes.first.id;
        selectedIds.clear();
        
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final name=await _requestText(
      title:'حفظ كمكوّن قابل لإعادة الاستخدام',
      initialValue:'',
      label:'اسم المكوّن',
      hint:'بطاقة المنتج',
      confirmLabel:'حفظ',
    );
    if(!mounted||name==null||name.isEmpty)return;
    final chosen=selectedIds.isEmpty?nodes.where((n)=>n.id==selectedId).toList():nodes.where((n)=>selectedIds.contains(n.id)).toList();
    if(chosen.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أو أكثر بالضغط المطوّل أولاً.')));return;}
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList(),'variables':variables.toJson()});
    await prefs.setString('bisho_visual_builder_widgets',jsonEncode(all));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ "$name" كمكوّن.')));
  }

  Future<void> _loadCustomWidget() async {
    final prefs=await SharedPreferences.getInstance();
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    if(all.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم تحفظ أي مكوّن بعد. اضغط مطولاً لتحديد مجموعة ثم احفظها.')));return;}
    final choice=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('المكونات المحفوظة'),
      children:all.map((entry)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    final savedVariables=VisualVariableStore()..replaceFromJson(choice['variables']);
    _snapshot();
    setState((){
      for(final variable in savedVariables.values){if(!variables.contains(variable.name))variables.add(variable.name,variable.type,initialValue:variable.value);}
      for(final old in saved){
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,checked:n.checked,value:n.value,textBinding:n.textBinding,visibilityBinding:n.visibilityBinding,actionVariable:n.actionVariable,actionValue:n.actionValue)..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
  }

  Future<void> _saveAsTemplate() async {
    final name=await _requestText(
      title:'حفظ الشاشة كقالب',
      initialValue:screenTitle,
      label:'اسم القالب',
      hint:'صفحة تفاصيل المنتج',
      confirmLabel:'حفظ القالب',
    );
    if(!mounted||name==null||name.trim().isEmpty)return;
    _syncActivePage();
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    saved.removeWhere((entry)=>(entry as Map)['name']?.toString()==name.trim());
    saved.add({
      'name':name.trim(),
      'screenTitle':screenTitle,
      'nodes':nodes.map((node)=>node.toJson()).toList(),
      'variables':variables.toJson(),
    });
    await prefs.setString('bisho_visual_builder_saved_templates',jsonEncode(saved));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ القالب "$name".')));
  }

  Future<void> _loadSavedTemplate() async {
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    if(saved.isEmpty){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد قوالب محفوظة بعد.')));
      return;
    }
    final choice=await showDialog<Map<String,dynamic>>(
      context:context,
      builder:(dialogContext)=>SimpleDialog(
        title:const Text('القوالب المحفوظة'),
        children:saved.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.pop(dialogContext,Map<String,dynamic>.from(entry)),
          child:Text((entry as Map)['name']?.toString()??'قالب محفوظ'),
        )).toList(),
      ),
    );
    if(!mounted||choice==null)return;
    final restored=(choice['nodes'] as List<dynamic>)
      .map((entry)=>_Node.fromJson(Map<String,dynamic>.from(entry)))
      .where((node)=>VisualComponentCatalog.byKind(node.kind)!=null)
      .toList();
    if(restored.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القالب لا يحتوي مكونات صالحة.')));
      return;
    }
    _snapshot();
    setState((){
      variables.replaceFromJson(choice['variables']);
      nodes
        ..clear()
        ..addAll(restored.map((node)=>_Node(
          nextId++,node.kind,node.text,
          color:node.color,background:node.background,size:node.size,
          padding:node.padding,radius:node.radius,height:node.height,
          width:node.width,spacing:node.spacing,alignment:node.alignment,
          fontFamily:node.fontFamily,checked:node.checked,value:node.value,
          textBinding:node.textBinding,visibilityBinding:node.visibilityBinding,actionVariable:node.actionVariable,actionValue:node.actionValue,
        )));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle=choice['screenTitle']?.toString()??choice['name']?.toString()??'قالب محفوظ';
    });
    _syncActivePage();
  }

  void _applyPalette(String key){
    final pair=switch(key){
      'violet'=>(0xFF6D28D9,0xFFF5F3FF),
      'emerald'=>(0xFF047857,0xFFECFDF5),
      'sunset'=>(0xFFEA580C,0xFFFFF7ED),
      _=>(0xFF0369A1,0xFFF0F9FF),
    };
    _snapshot();
    setState((){
      for(final n in nodes){
        if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'||n.kind=='icon'||n.kind=='divider'){n.color=pair.$1;}
      }
    });
  }

  Future<void> _openSketchImporter() async {
    final result=await showDialog<List<List<Offset>>>(context:context,builder:(dialogContext){
      final strokes=<List<Offset>>[];
      var current=<Offset>[];
      return StatefulBuilder(builder:(ctx,setDialogState)=>AlertDialog(
        title:const Text('ارسم تخطيط الشاشة'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('ارسم خطوطاً ومستطيلات تقريبية. سيحوّلها المصمم إلى عناصر قابلة للتعديل.',style:TextStyle(fontSize:12)),
          const SizedBox(height:10),
          SizedBox(width:300,height:300,child:GestureDetector(
            onPanStart:(d)=>setDialogState((){current=[d.localPosition];}),
            onPanUpdate:(d)=>setDialogState((){current.add(d.localPosition);}),
            onPanEnd:(_)=>setDialogState((){if(current.isNotEmpty)strokes.add(List<Offset>.from(current));current=<Offset>[];}),
            child:CustomPaint(painter:_SketchPainter(strokes,current),child:Container(color:Colors.white,width:300,height:300)),
          )),
        ]),
        actions:[
          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],
      ));
    });
    if(!mounted||result==null||result.isEmpty)return;
    final ordered=result.where((stroke)=>stroke.length>1).toList()
      ..sort((a,b)=>a.map((p)=>p.dy).reduce((x,y)=>x<y?x:y).compareTo(b.map((p)=>p.dy).reduce((x,y)=>x<y?x:y)));
    _snapshot();
    setState((){
      nodes.clear();
      for(final stroke in ordered){
        final xs=stroke.map((p)=>p.dx),ys=stroke.map((p)=>p.dy);
        final width=xs.reduce((a,b)=>a>b?a:b)-xs.reduce((a,b)=>a<b?a:b);
        final height=ys.reduce((a,b)=>a>b?a:b)-ys.reduce((a,b)=>a<b?a:b);
        final kind=width>105&&height>24?'card':width>100?'heading':'button';
        final label=kind=='card'?'بطاقة من الرسم':kind=='heading'?'عنوان من الرسم':'زر من الرسم';
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));
      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';
    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:const Color(0xFF111827),foregroundColor:Colors.white,title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),actions:[IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan))]),body:SafeArea(child:Padding(padding:const EdgeInsets.all(9),child:LayoutBuilder(builder:(context,c){final wide=c.maxWidth>=760;return Column(children:[_top(),const SizedBox(height:9),Expanded(child:wide?Row(children:[SizedBox(width:166,child:_palette()),const SizedBox(width:9),Expanded(child:_canvas()),const SizedBox(width:9),SizedBox(width:230,child:_properties())]):Column(children:[SizedBox(height:c.maxHeight<560?48:58,child:_palette(horizontal:true)),const SizedBox(height:6),Expanded(child:_canvas()),if(c.maxHeight>=390)...[const SizedBox(height:6),SizedBox(height:c.maxHeight<560?125:205,child:_properties())]]))]);})))));
}

class _GridPainter extends CustomPainter{
  @override void paint(Canvas canvas,Size size){final p=Paint()..color=const Color(0x0F64748B)..strokeWidth=.6;for(double x=0;x<size.width;x+=18){canvas.drawLine(Offset(x,0),Offset(x,size.height),p);}for(double y=0;y<size.height;y+=18){canvas.drawLine(Offset(0,y),Offset(size.width,y),p);}}
  @override bool shouldRepaint(covariant CustomPainter oldDelegate)=>false;
}

class _SketchPainter extends CustomPainter {
  const _SketchPainter(this.strokes,this.current);
  final List<List<Offset>> strokes;
  final List<Offset> current;
  @override void paint(Canvas canvas,Size size){
    final paint=Paint()..color=const Color(0xFF1E293B)..strokeWidth=3..strokeCap=StrokeCap.round..style=PaintingStyle.stroke;
    for(final stroke in [...strokes,current]){
      if(stroke.length<2)continue;
      final path=Path()..moveTo(stroke.first.dx,stroke.first.dy);
      for(final point in stroke.skip(1)){path.lineTo(point.dx,point.dy);}
      canvas.drawPath(path,paint);
    }
  }
  @override bool shouldRepaint(covariant _SketchPainter oldDelegate)=>true;
}
).hasMatch(step.variable!))output.writeln('dynamic ${step.variable} = ${_flutterFlowValue(step.value)};');
            break;
          case 'for':
            if(step.variable!=null&&RegExp(r'^[A-Za-z_][A-Za-z0-9_]*
        }
      }
      return output.toString();
    }
    return compile(steps);
  }

  String _flutterMutation(_Node node){
    if(node.eventFlow.isNotEmpty)return _flutterFlowStatements(node.eventFlow);
    final name=node.actionVariable;
    if(name==null)return '';
    final variable=variables[name];
    if(variable==null)return '';
    final value=switch(variable.type){
      VisualVariableType.string=>"'${_dEsc(node.actionValue)}'",
      VisualVariableType.integer=>int.tryParse(node.actionValue.trim())?.toString()??'',
      VisualVariableType.boolean=>node.actionValue.trim().toLowerCase()=='toggle'?"!(visualState['$name'] as bool)":node.actionValue.trim().toLowerCase()=='true'?'true':node.actionValue.trim().toLowerCase()=='false'?'false':'',
    };
    return value.isEmpty?'':"visualState['$name'] = $value;";
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  String _flutterCode(){
    final all=_exportPages();
    final hasState=variables.length>0||all.any((page)=>page.nodes.any((node)=>node.eventFlow.isNotEmpty));
    final initialState=variables.values.map((variable){
      final value=switch(variable.type){
        VisualVariableType.string=>"'${_dEsc(variable.value.toString())}'",
        VisualVariableType.integer=>variable.value.toString(),
        VisualVariableType.boolean=>variable.value.toString(),
      };
      return "'${variable.name}': $value";
    }).join(',');
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final content="Padding(padding: EdgeInsets.symmetric(vertical: ${n.spacing}), child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, child: ${_flutterNode(n)})))";
        final visible=n.visibilityBinding!=null&&variables.booleanValue(n.visibilityBinding!)!=null?"Visibility(visible: visualState['${n.visibilityBinding}'] == true, child: $content)":content;
        return '      $visible,';
      }).join('\n');
      final title=_dEsc(page.title);
      if(hasState){
        return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
      }
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
${hasState?'final Map<String, dynamic> visualState = <String, dynamic>{$initialState};':''}
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB), fontFamily: 'Cairo'),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), gap=n.spacing.toString();
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final align=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:flex;justify-content:$align;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' onclick="showScreen(${page.id})"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;align-items:center;padding:8px;background:#F8FAFC;border-top:1px solid #E2E8F0">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${sz}px;color:$c;padding:${p}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${sz}px;color:$c;padding:${p}px;line-height:1.6;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:$b;color:$c;border:0;border-radius:${r}px;padding:${p}px 20px;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?170:n.height}px;object-fit:cover;border-radius:${r}px">';
    }else if(n.kind=='card'){
      element='<article style="$common;padding:${p}px;border-radius:${r}px;background:$b;color:$c;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:transparent;color:$c;border:1px solid $b;border-radius:${r}px;padding:${p}px 20px">$t</button>';
    }else if(n.kind=='text_area'){
      element='<textarea placeholder="$t" rows="4" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$c"><input type="checkbox"$checked style="accent-color:$b">${t}</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$b">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$b"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$b;color:$c;border-radius:999px;padding:5px 12px;font-size:${sz}px">$t</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${p}px;border-bottom:1px solid #E2E8F0;color:$c"><span>●</span><span>$t</span></div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${sz}px;color:$c">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $c">';
    }else{
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_webNode(node,exportPages:all)).join('\n');
      return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';
    }).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>@font-face{font-family:Cairo;src:url('./fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:Cairo,system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}img{display:block}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n,{List<_BuilderPage>? exportPages}){
    final text=jsonEncode(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",margin:"${n.spacing}px 0"';
    final common='boxSizing:"border-box",maxWidth:"100%",width:"$width",padding:${n.padding},borderRadius:${n.radius},fontFamily:${jsonEncode('${n.fontFamily}, Noto Sans Arabic, Noto Naskh Arabic, Tahoma, Arial, sans-serif')}';
    String child;
    switch(n.kind){
      case 'nav':
        final labels=jsonEncode(n.text.split('|'));
        final ids=jsonEncode((exportPages??pages).map((page)=>page.id).toList());
        child='<nav style={{display:"flex",justifyContent:"space-around",width:"100%",background:"#F8FAFC"}}>{${labels}.map((label,index)=><button key={index} onClick={() => index < ${ids}.length && setActiveScreen(${ids}[index])} style={{border:0,background:"transparent",padding:8}}>{label}</button>)}</nav>';
        break;
      case 'heading':
        child='<h1 style={{${common},fontSize:${n.size},color:"$color",fontWeight:800,margin:0}}>{${text}}</h1>';
        break;
      case 'text':
        child='<p style={{${common},fontSize:${n.size},lineHeight:1.6,color:"$color",margin:0}}>{${text}}</p>';
        break;
      case 'button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},fontSize:${n.size},background:"$background",color:"$color",border:0,cursor:"pointer"}}>{${text}}</button>';
        break;
      case 'image':
        child='<img src={${text}} alt="" style={{${common},display:"block",height:${n.height==0?170:n.height},objectFit:"cover"}} />';
        break;
      case 'card':
        child='<article style={{${common},fontSize:${n.size},background:"$background",color:"$color"}}>{${text}}</article>';
        break;
      case 'input':
        child='<input placeholder={${text}} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'outlined_button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},background:"transparent",color:"$color",border:"1px solid $background",borderRadius:${n.radius},padding:${n.padding}}}>{${text}}</button>';
        break;
      case 'text_area':
        child='<textarea placeholder={${text}} rows={4} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'search':
        child='<input type="search" placeholder={${text}} style={{${common},border:"1px solid #CBD5E1",borderRadius:999}} />';
        break;
      case 'checkbox':
      case 'switch':
        child='<label style={{${common},display:"flex",alignItems:"center",gap:10,color:"$color"}}><input type="checkbox" defaultChecked={${n.checked}} />{${text}}</label>';
        break;
      case 'slider':
        child='<input type="range" min="0" max="100" defaultValue={${(n.value*100).round()}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'dropdown':
        final options=jsonEncode(n.text.split('|'));
        child='<select style={{${common},padding:12,border:"1px solid #CBD5E1"}}>{${options}.map((option,index)=><option key={index}>{option}</option>)}</select>';
        break;
      case 'avatar':
        child='<img src={${text}} alt="" style={{width:${n.size*2},height:${n.size*2},borderRadius:"50%",objectFit:"cover"}} />';
        break;
      case 'progress':
        child='<progress max="1" value={${n.value.clamp(0.0,1.0)}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'badge':
        child='<span style={{${common},display:"inline-block",background:"$background",color:"$color",borderRadius:999,padding:"5px 12px"}}>{${text}}</span>';
        break;
      case 'list_tile':
        child='<div style={{${common},display:"flex",alignItems:"center",gap:12,padding:${n.padding},borderBottom:"1px solid #E2E8F0",color:"$color"}}>● {${text}}</div>';
        break;
      case 'icon':
        child='<span style={{${common},fontSize:${n.size},color:"$color"}}>{${jsonEncode(_iconGlyph(n.text))}}</span>';
        break;
      case 'divider':
        child='<hr style={{${common},border:0,borderTop:"1px solid $color"}} />';
        break;
      default:
        child='<div style={{${common},height:${n.height==0?18:n.height}}} />';
    }
    return '<div style={{${wrapper}}}>$child</div>';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_reactNode(node,exportPages:all)).join('\n      ');
      return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>{${jsonEncode(page.title)}}</h2>\n      $body\n      </section>';
    }).join('\n      ');
    return '''import React from "react";
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:"100vh",margin:"0 auto",padding:24,background:"#fff",fontFamily:"Cairo, system-ui"}}><style>{`@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}`}</style>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final gap=n.spacing.toString(), padding=n.padding.toString(), radius=n.radius.toString();
    final wrapper='display:flex;justify-content:$justify;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' @click="activeScreen = ${page.id}"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;background:#F8FAFC">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${n.size}px;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${n.size}px;line-height:1.6;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action style="$common;background:$background;color:$color;border:0;border-radius:${radius}px;padding:${padding}px 20px;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${radius}px">';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px">';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $color">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action type="button" style="$common;background:transparent;color:$color;border:1px solid $background;border-radius:${radius}px;padding:${padding}px">${t}</button>';
    }else if(n.kind=='text_area'){
      element='<textarea rows="4" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$color"><input type="checkbox"$checked>$t</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$background">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$background"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$background;color:$color;border-radius:999px;padding:5px 12px">${t}</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${padding}px;border-bottom:1px solid #E2E8F0;color:$color">● $t</div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${n.size}px;color:$color">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='spacer'){
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }else{
      element='<article style="$common;padding:${padding}px;border-radius:${radius}px;background:$background;color:$color;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map((node)=>_vueNode(node,exportPages:all)).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style>
@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:Cairo,system-ui}
button,input{font:inherit}img{display:block}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=page.nodes.where((n)=>const {'input','text_area','search'}.contains(n.kind)).map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        final t=_swiftEsc(n.text), color=_hex(n.color), bg=_hex(n.background);
        final font=_swiftEsc(n.fontFamily);
        String element;
        switch(n.kind){
          case 'heading':
            element='Text("$t").font(.custom("$font", size: ${n.size})).fontWeight(.bold).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text':
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'button':
            element=n.actionTargetPageId==null?'Button("$t") {}.buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))':'NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}()).buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            break;
          case 'image':
            if(n.text.startsWith('data:image/')){
              final encoded=n.text.split(',').last;
              element='if let data = Data(base64Encoded: "$encoded"), let image = visualImage(from: data) { image.resizable().scaledToFill().frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius})) } else { ProgressView() }';
            }else{
              element='AsyncImage(url: URL(string: "$t")) { phase in if let image = phase.image { image.resizable().scaledToFill() } else { ProgressView() } }.frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            }
            break;
          case 'input':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            element='Button("$t") { ${action} }.buttonStyle(.bordered).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text_area':
            element='TextEditor(text: \$input${n.id}).frame(minHeight: 90).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "$bg")))';
            break;
          case 'search':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'checkbox':
          case 'switch':
            element='Toggle("$t", isOn: .constant(${n.checked}))';
            break;
          case 'slider':
            element='Slider(value: .constant(${n.value.clamp(0.0,1.0)}), in: 0...1)';
            break;
          case 'dropdown':
            final options=n.text.split('|').map(_swiftEsc).toList();
            final first=options.isEmpty?'':options.first;
            element='Menu("$first") { ${options.map((option)=>'Button("$option") {}').join(' ')} }';
            break;
          case 'avatar':
            element='AsyncImage(url: URL(string: "$t")) { image in image.resizable().scaledToFill() } placeholder: { ProgressView() }.frame(width: ${n.size*2}, height: ${n.size*2}).clipShape(Circle())';
            break;
          case 'progress':
            element='ProgressView(value: ${n.value.clamp(0.0,1.0)}).tint(Color(hex: "$bg"))';
            break;
          case 'badge':
            element='Text("$t").font(.custom("$font", size: ${n.size})).padding(.horizontal, 12).padding(.vertical, 5).background(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(Capsule())';
            break;
          case 'list_tile':
            element='Label("$t", systemImage: "tag").foregroundColor(Color(hex: "$color"))';
            break;
          case 'divider':
            element='Rectangle().fill(Color(hex: "$color")).frame(height: 1)';
            break;
          case 'nav':
            final labels=n.text.split('|');
            final links=labels.asMap().entries.map((entry){
              final target=entry.key<all.length?all[entry.key]:null;
              return target==null?'Text("${_swiftEsc(entry.value)}")':'NavigationLink("${_swiftEsc(entry.value)}", destination: VisualScreen${target.id}())';
            }).join(' , ');
            element='HStack(spacing: 12) { $links }.frame(maxWidth: .infinity).padding(8).background(Color(hex: "#F8FAFC"))';
            break;
          case 'icon':
            element='Image(systemName: "${_swiftIconName(n.text)}").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'spacer':
            element='Color.clear.frame(height: ${n.height==0?18:n.height})';
            break;
          default:
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color")).padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
        final alignment=n.alignment=='start'?'.leading':n.alignment=='end'?'.trailing':n.alignment=='center'?'.center':'.leading';
        final width=n.width>0?'.frame(width: ${n.width}, alignment: $alignment)':n.alignment=='stretch'?'.frame(maxWidth: .infinity, alignment: $alignment)':' .fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: $alignment)';
        return '            Group { $element }.padding(.vertical, ${n.spacing}).padding(${n.padding})$width';
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
$inputState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
$body
            }
            .padding()
            .frame(maxWidth: 768)
        }
        .frame(maxWidth: .infinity)
        .environment(\\.layoutDirection, .rightToLeft)
        .navigationTitle("${_swiftEsc(page.title)}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
import CoreText
func registerVisualBuilderFont() {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    if let url = bundle.url(forResource: "Cairo", withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
#if os(macOS)
import AppKit
private func visualImage(from data: Data) -> Image? {
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
}
#elseif canImport(UIKit)
import UIKit
private func visualImage(from data: Data) -> Image? {
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
}
#endif
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
#if os(macOS)
@main
struct VisualApp: App {
    init() { registerVisualBuilderFont() }
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
#endif
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final inputs=all.expand((page)=>page.nodes).where((n)=>const {'input','text_area','search'}.contains(n.kind))
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final common='Modifier${width}.padding(${n.padding}.dp)';
        switch(n.kind){
          case 'heading':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'text':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Button(onClick = { $action }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = ButtonDefaults.buttonColors(containerColor = Color($background), contentColor = Color($color))) { Text("$text", fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
          case 'image':
            final image=n.text.startsWith('data:image/')
              ? 'Image(bitmap = BitmapFactory.decodeByteArray(Base64.decode("${n.text.split(',').last}", Base64.DEFAULT), 0, Base64.decode("${n.text.split(',').last}", Base64.DEFAULT).size).asImageBitmap(), contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)'
              : 'AsyncImage(model = "$text", contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { $image }';
          case 'input':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, modifier = $common) }';
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedButton(onClick = { ${action} }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp)) { Text("$text") } }';
          case 'text_area':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, minLines = 3, maxLines = 5, modifier = $common)';
          case 'search':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, placeholder = { Text("$text") }, leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) }, singleLine = true, modifier = $common)';
          case 'checkbox':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(checked = ${n.checked}, onCheckedChange = null); Text("$text") }';
          case 'switch':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Text("$text", modifier = Modifier.weight(1f)); Switch(checked = ${n.checked}, onCheckedChange = null) }';
          case 'slider':
            return '            Slider(value = ${n.value.clamp(0.0,1.0)}f, onValueChange = { })';
          case 'dropdown':
            final options=n.text.split('|').map(_kotlinEsc).toList();
            final menuItems=options.map((option)=>'DropdownMenuItem(text = { Text("$option") }, onClick = { expanded = false })').join('; ');
            return '            Box { var expanded by remember { mutableStateOf(false) }; TextButton(onClick = { expanded = true }) { Text("$text ▾") }; DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) { $menuItems } }';
          case 'avatar':
            return '            AsyncImage(model = "$text", contentDescription = null, modifier = Modifier.size(${n.size*2}.dp).clip(CircleShape), contentScale = ContentScale.Crop)';
          case 'progress':
            return '            LinearProgressIndicator(progress = { ${n.value.clamp(0.0,1.0)}f }, modifier = Modifier.fillMaxWidth())';
          case 'badge':
            return '            AssistChip(onClick = { }, label = { Text("$text") })';
          case 'list_tile':
            return '            ListItem(headlineContent = { Text("$text") }, leadingContent = { Icon(Icons.Default.Label, contentDescription = null) })';
          case 'divider':
            return '            HorizontalDivider(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), color = Color($color))';
          case 'nav':
            final labels=n.text.split('|');
            final buttons=labels.asMap().entries.map((entry){
              final page=entry.key<all.length?all[entry.key]:null;
              final action=page==null?'':'activeScreen = ${page.id}';
              return 'Button(onClick = { $action }) { Text("${_kotlinEsc(entry.value)}") }';
            }).join('; ');
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = Arrangement.SpaceEvenly) { $buttons }';
          case 'icon':
            return '            Text("${_kotlinEsc(_iconGlyph(n.text))}", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color)))';
          case 'spacer':
            return '            Spacer(modifier = Modifier.height(${n.height==0?18:n.height}.dp).padding(vertical = ${n.spacing}.dp))';
          default:
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Card(modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($background))) { Text("$text", modifier = Modifier.padding(${n.padding}.dp), color = Color($color), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
        }
      }).join('\n');
      return '                ${page.id} -> {\n                    Text("${_kotlinEsc(page.title)}", style = MaterialTheme.typography.titleLarge)\n$body\n                }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.Image
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Label
import androidx.compose.material.icons.filled.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
$inputs
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
      Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
            }
        }
      }
    }
}
''';
  }
  String _generate()=>switch(target){0=>_flutterCode(),1=>_htmlCode(),2=>_reactCode(),3=>_vueCode(),4=>_swiftCode(),_=>_composeCode()};
  Map<String,String> _projectFiles(){
    final source=_generate();
    switch(target){
      case 0:return {
        'pubspec.yaml': '''name: visual_app
description: Generated by Bisho IDE Visual Builder
publish_to: none
version: 1.0.0+1
environment:
  sdk: ">=3.3.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
  fonts:
    - family: Cairo
      fonts:
        - asset: assets/fonts/Cairo.ttf
  assets:
    - assets/fonts/Cairo.ttf
''',
        'README.md': '''# Flutter visual app

Run `flutter pub get`, then `flutter run`. For a browser build, run `flutter build web`. Main entry: `lib/main.dart`; web bootstrap: `web/index.html`. The Cairo Arabic font is bundled locally in `assets/fonts/`.
''',
        'web/index.html': '''<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta http-equiv="X-UA-Compatible" content="IE=Edge">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="Generated with Bisho IDE Visual Builder">
  <meta name="theme-color" content="#2563EB">
  <title>Visual App</title>
  <link rel="manifest" href="manifest.json">
</head>
<body>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
''',
        'web/manifest.json': jsonEncode({
          'name': 'Bisho Visual App',
          'short_name': 'Visual App',
          'start_url': '.',
          'display': 'standalone',
          'background_color': '#FFFFFF',
          'theme_color': '#2563EB',
          'description': 'Generated with Bisho IDE Visual Builder',
        }),
        'lib/main.dart':source,
      };
      case 1:return {
        'README.md':'# HTML visual app\n\nOpen `index.html` in a modern browser. The generated page is responsive, uses right-to-left layout, and loads the bundled Cairo Arabic font from `fonts/`.\n',
        'index.html':source,
      };
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title><style>@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}body{font-family:Cairo,system-ui}</style></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
        'README.md':'# React visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
        'README.md':'# Vue 3 visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp", resources: [.process("Resources")])])
''',
        'README.md':'''# SwiftUI visual app

Open `Package.swift` on macOS to run the generated SwiftUI app. Cairo is bundled in `Sources/VisualApp/Resources/Cairo.ttf` and registered at launch. For iOS, add `VisualScreen.swift` and the `Resources/Cairo.ttf` font to your Xcode App target, then call `registerVisualBuilderFont()` from the app initializer and use the first generated VisualScreen<ID> view as the root view.
''',
        'Sources/VisualApp/VisualScreen.swift':source,
      };
      default:return {
        'settings.gradle.kts':'''pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "BishoVisualApp"
include(":app")
''',
        'build.gradle.kts':'''plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}
''',
        'gradle.properties':'''android.useAndroidX=true
kotlin.code.style=official
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
''',
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("io.coil-kt:coil-compose:2.7.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
        'README.md':'# Jetpack Compose visual app\n\nOpen this folder in Android Studio and allow Gradle sync to finish. Run the `app` configuration on an Android device or emulator. Build a debug APK with `./gradlew assembleDebug`. Cairo is bundled as `app/src/main/res/font/cairo.ttf`.\n',
        'app/src/main/java/com/example/visualapp/MainActivity.kt':'''package com.example.visualapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { VisualScreen() } }
    }
}
''',
        'app/src/main/java/com/example/visualapp/VisualScreen.kt':source,
      };
    }
  }
  List<String> _designIssues() {
    _syncActivePage();
    final issues=<String>[];
    final pageIds=pages.map((page)=>page.id).toList();
    if(pageIds.toSet().length!=pageIds.length) {
      issues.add('توجد معرفات مكررة للشاشات؛ أعد إنشاء الشاشات المتأثرة.');
    }
    final names=<String>{};
    for(final page in pages) {
      final title=page.title.trim();
      if(title.isEmpty) {
        issues.add('هناك شاشة بلا اسم.');
      } else if(!names.add(title.toLowerCase())) {
        issues.add('اسم الشاشة "${title}" مكرر؛ استخدم أسماء مختلفة لتسهيل التنقل.');
      }
      if(page.nodes.isEmpty) {
        issues.add('الشاشة "${title}" فارغة؛ أضف إليها عناصر قبل التصدير.');
      }
    }
    final validPageIds=pageIds.toSet();
    final nodeIds=<int>{};
    for(final page in pages) {
      for(final node in page.nodes) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(VisualComponentCatalog.byKind(node.kind)==null) {
          issues.add('العنصر "${node.text}" يستخدم نوعاً غير مدعوم.');
        }
        if(const {'heading','text','button','card','input'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد عنصر بلا محتوى في "${page.title}".');
        }
        if((node.kind=='image'||node.kind=='avatar')&&node.text.trim().isEmpty) {
          issues.add('توجد صورة بلا رابط أو بيانات في "${page.title}".');
        }
        if(node.actionTargetPageId!=null&&!validPageIds.contains(node.actionTargetPageId)) {
          issues.add('يوجد زر في "${page.title}" يشير إلى شاشة غير موجودة.');
        }
        if(!node.value.isFinite||node.value<0||node.value>1) {
          issues.add('قيمة المكوّن "${node.text}" يجب أن تكون بين 0 و1.');
        }
        if(node.kind=='dropdown'&&node.text.split('|').where((option)=>option.trim().isNotEmpty).isEmpty) {
          issues.add('قائمة الاختيار في "${page.title}" تحتاج خياراً واحداً على الأقل.');
        }
        if(const {'heading','text','button','outlined_button','card','input','text_area','search','checkbox','switch','slider','dropdown','badge','list_tile'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد مكوّن بلا محتوى في "${page.title}".');
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
      }
    }
    return issues;
  }

  Future<void> _showDesignReport() async {
    final issues=_designIssues();
    if(!mounted)return;
    await showDialog<void>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:Row(children:[
          Icon(issues.isEmpty?Icons.verified_rounded:Icons.rule_rounded,color:issues.isEmpty?Colors.green:Colors.orange),
          const SizedBox(width:9),
          Expanded(child:Text(issues.isEmpty?'فحص التصميم: سليم':'فحص التصميم: ${issues.length} ملاحظات')),
        ]),
        content:SizedBox(
          width:420,
          child:issues.isEmpty
            ?const Text('لم نعثر على مشكلات بنيوية. يمكنك متابعة توليد المشروع. تذكّر مراجعة الصور والنصوص داخل المعاينة.')
            :SingleChildScrollView(child:Column(
              mainAxisSize:MainAxisSize.min,
              crossAxisAlignment:CrossAxisAlignment.start,
              children:issues.map((issue)=>Padding(
                padding:const EdgeInsets.only(bottom:10),
                child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  const Icon(Icons.warning_amber_rounded,color:Colors.orange,size:18),
                  const SizedBox(width:8),
                  Expanded(child:Text(issue,style:const TextStyle(fontSize:13))),
                ]),
              )).toList(),
            )),
        ),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      ),
    );
  }

  String get _exportedFontPath=>switch(target){
    0=>'assets/fonts/Cairo.ttf',
    1=>'fonts/Cairo.ttf',
    2||3=>'public/fonts/Cairo.ttf',
    4=>'Sources/VisualApp/Resources/Cairo.ttf',
    _=>'app/src/main/res/font/cairo.ttf',
  };
  List<String> _exportArtifactIssues(Map<String,String> files,Map<String,Uint8List> binaryFiles) {
    final issues=<String>[];
    final requiredFiles=switch(target){
      0=>const ['pubspec.yaml','lib/main.dart','web/index.html','web/manifest.json'],
      1=>const ['index.html'],
      2=>const ['package.json','index.html','src/main.jsx','src/App.jsx','vite.config.js'],
      3=>const ['package.json','index.html','src/main.js','src/App.vue','vite.config.js'],
      4=>const ['Package.swift','Sources/VisualApp/VisualScreen.swift'],
      _=>const ['settings.gradle.kts','build.gradle.kts','app/build.gradle.kts','app/src/main/AndroidManifest.xml','app/src/main/java/com/example/visualapp/MainActivity.kt','app/src/main/java/com/example/visualapp/VisualScreen.kt'],
    };
    for(final path in [...files.keys,...binaryFiles.keys]){
      final parts=path.split('/');
      if(path.trim().isEmpty||path.startsWith('/')||parts.any((part)=>part.isEmpty||part=='.'||part=='..')){
        issues.add('مسار ملف غير آمن أو غير صالح: $path');
      }
      if(files.containsKey(path)&&binaryFiles.containsKey(path)){
        issues.add('يوجد تعارض بين ملف نصي وثنائي: $path');
      }
    }
    for(final path in requiredFiles){
      if(!files.containsKey(path)||files[path]!.trim().isEmpty){
        issues.add('ملف أساسي مفقود أو فارغ: $path');
      }
    }
    if(!files.containsKey(fileName)||files[fileName]!.trim().isEmpty){
      issues.add('ملف نقطة الدخول غير موجود: $fileName');
    }
    final font=binaryFiles[_exportedFontPath];
    if(font==null||font.length<4){
      issues.add('ملف خط Cairo غير موجود أو تالف.');
    }else{
      final signature=font.sublist(0,4);
      final validFont=signature[0]==0&&signature[1]==1&&signature[2]==0&&signature[3]==0||
        String.fromCharCodes(signature)=='OTTO'||
        String.fromCharCodes(signature)=='true';
      if(!validFont)issues.add('ترويسة ملف خط Cairo غير صالحة.');
    }
    if(!binaryFiles.containsKey('LICENSES/Cairo-OFL.txt')||binaryFiles['LICENSES/Cairo-OFL.txt']!.isEmpty){
      issues.add('ملف ترخيص خط Cairo مفقود.');
    }
    return issues;
  }

  Future<void> _export() async {
    try{
      final designIssues=_designIssues();
      if(designIssues.isNotEmpty){
        await _showDesignReport();
        return;
      }
      final fontData=await DefaultAssetBundle.of(context).load('assets/fonts/Cairo.ttf');
      final licenseData=await DefaultAssetBundle.of(context).load('assets/fonts/OFL.txt');
      final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
      final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
      final files=_projectFiles();
      final binaryFiles=<String,Uint8List>{
        _exportedFontPath:fontBytes,
        'LICENSES/Cairo-OFL.txt':licenseBytes,
      };
      final issues=_exportArtifactIssues(files,binaryFiles);
      if(issues.isNotEmpty){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('أوقف التصدير: ${issues.join(' • ')}')));
        return;
      }
      final result=VisualBuilderExport(
        fileName:fileName,
        language:language,
        source:files[fileName]!,
        files:Map<String,String>.unmodifiable(files),
        binaryFiles:Map<String,Uint8List>.unmodifiable(binaryFiles),
      );
      final callback=widget.onExport;
      if(callback!=null){callback(result);return;}
      if(mounted)Navigator.of(context).pop(result);
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر توليد المشروع بأمان: $error')));
    }
  }

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:Material(color:Colors.transparent,child:child));
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    final template=VisualTemplateCatalog.byKey(key);
    if(template==null)return;
    _snapshot();
    setState((){
      nodes
        ..clear()
        ..addAll(template.elements.map((element)=>_addModel(element.kind,element.text)));
      selectedId=nodes.isEmpty?null:nodes.first.id;
      selectedIds.clear();
      screenTitle=template.screenTitle;
    });
    _syncActivePage();
  }

  void _applyMultiScreenTemplate(String key){
    _snapshot();
    _syncActivePage();
    final homeId=nextPageId++, catalogId=nextPageId++, profileId=nextPageId++;
    List<_Node> make(List<(String,String)> specs)=>specs.map((e)=>_addModel(e.$1,e.$2)).toList();
    late final _BuilderPage home, catalog, profile;
    if(key=='app_store'){
      final homeNodes=make([('heading','متجري'),('text','اكتشف منتجات مختارة بعناية'),('image','https://picsum.photos/640/280'),('button','تصفح المنتجات'),('button','حسابي')]);
      homeNodes[3].actionTargetPageId=catalogId;homeNodes[4].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','المنتجات'),('card','منتج مميز · 49 ر.س'),('card','منتج جديد · 79 ر.س'),('button','العودة للرئيسية')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','حسابي'),('text','بيانات العميل والطلبات والعناوين'),('button','العودة للتسوق')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'الرئيسية',homeNodes);catalog=_BuilderPage(catalogId,'المنتجات',catalogNodes);profile=_BuilderPage(profileId,'حسابي',profileNodes);
    }else{
      final homeNodes=make([('heading','لوحة التحكم'),('card','ملخص الأداء'),('button','التقارير'),('button','الإعدادات')]);homeNodes[2].actionTargetPageId=catalogId;homeNodes[3].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','التقارير'),('card','المبيعات هذا الشهر'),('card','الطلبات المكتملة'),('button','العودة للوحة التحكم')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','الإعدادات'),('text','إعدادات الحساب والتطبيق'),('button','العودة للوحة التحكم')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'لوحة التحكم',homeNodes);catalog=_BuilderPage(catalogId,'التقارير',catalogNodes);profile=_BuilderPage(profileId,'الإعدادات',profileNodes);
    }
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>[for(final template in VisualTemplateCatalog.definitions) PopupMenuItem(value:template.key,child:Text(template.title)),const PopupMenuDivider(),const PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),const PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'إدارة متغيرات التطبيق',onPressed:_manageVariables,icon:const Icon(Icons.data_object,color:cyan)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    IconButton(tooltip:'حفظ الشاشة كقالب',onPressed:_saveAsTemplate,icon:const Icon(Icons.bookmark_add_outlined,color:cyan)),
    IconButton(tooltip:'إدراج قالب محفوظ',onPressed:_loadSavedTemplate,icon:const Icon(Icons.bookmarks_outlined,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    final categories=VisualComponentCatalog.categories;
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            for(final category in categories)
              Padding(
                padding:const EdgeInsetsDirectional.only(end:12),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Padding(padding:const EdgeInsets.only(bottom:5),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                  Row(children:[
                    for(final item in VisualComponentCatalog.inCategory(category))
                      Padding(padding:const EdgeInsetsDirectional.only(end:7),child:_paletteItem(item.kind,item.icon,item.label)),
                  ]),
                ]),
              ),
          ]),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('مكتبة المكونات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView(
        children:[
          for(final category in categories)
            Padding(
              padding:const EdgeInsets.only(bottom:12),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Padding(padding:const EdgeInsets.only(bottom:6),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                Wrap(spacing:6,runSpacing:6,children:[
                  for(final item in VisualComponentCatalog.inCategory(category))
                    _paletteItem(item.kind,item.icon,item.label),
                ]),
              ]),
            ),
        ],
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
    ]));
  }
  GlobalKey _measurementKeyFor(int id)=>_previewMeasurementKeys.putIfAbsent(id,()=>GlobalKey());

  void _measureNode(_Node node){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      final render=_previewMeasurementKeys[node.id]?.currentContext?.findRenderObject();
      if(render is! RenderBox||!render.hasSize)return;
      final size=render.size;
      if(_measuredNodeSizes[node.id]==size)return;
      setState(()=>_measuredNodeSizes[node.id]=size);
    });
  }

  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    _measureNode(n);
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>nodes.where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}});
  }

  void _distributeSelectedVertically(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.01))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}});
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
    });
  }

  void _moveSelectedGroupLayer({required bool forward}){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    final reordered=List<_Node>.from(nodes);
    var changed=false;
    if(forward){
      for(var i=reordered.length-2;i>=0;i--){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i+1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i+1,item);
          changed=true;
        }
      }
    }else{
      for(var i=1;i<reordered.length;i++){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i-1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i-1,item);
          changed=true;
        }
      }
    }
    if(!changed)return;
    _snapshot();
    setState((){
      nodes..clear()..addAll(reordered);
    });
  }

  void _duplicateSelected(){
    final chosen=nodes.where((node)=>selectedIds.contains(node.id)).toList();
    final source=chosen.isEmpty?nodes.where((node)=>node.id==selectedId).toList():chosen;
    if(source.isEmpty)return;
    final lastIndex=nodes.indexWhere((node)=>node.id==source.last.id);
    _snapshot();
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,checked:node.checked,value:node.value,eventFlow:List<VisualFlowStep>.from(node.eventFlow))..actionTargetPageId=node.actionTargetPageId;
      return copy;
    }).toList();
    setState((){
      nodes.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
    });
  }

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
    _measureNode(n);
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_resolvedText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(_resolvedText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextFormField(key:ValueKey('visual_preview_input_${n.id}'),enabled:interactivePreview,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'outlined_button':child=OutlinedButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,child:Text(_resolvedText(n)));break;
      case 'text_area':child=TextFormField(key:ValueKey('visual_preview_text_area_${n.id}'),enabled:interactivePreview,maxLines:4,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'search':child=TextField(enabled:interactivePreview,controller:TextEditingController(text:_previewInputValues[n.id]??'')..selection=TextSelection.collapsed(offset:(_previewInputValues[n.id]??'').length),onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),prefixIcon:const Icon(Icons.search),border:OutlineInputBorder(borderRadius:BorderRadius.circular(30))));break;
      case 'checkbox':final checkboxVariable=n.actionVariable;final checkboxValue=checkboxVariable==null?null:variables.booleanValue(checkboxVariable);child=Material(color:Colors.transparent,child:CheckboxListTile(key:ValueKey('visual_preview_checkbox_${n.id}'),value:checkboxValue??n.checked,onChanged:!interactivePreview?null:(value){if(checkboxVariable!=null){_snapshot();variables.setValue(checkboxVariable,value??false);}setState(()=>n.checked=value??false);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'switch':final switchVariable=n.actionVariable;final switchValue=switchVariable==null?null:variables.booleanValue(switchVariable);child=Material(color:Colors.transparent,child:SwitchListTile(key:ValueKey('visual_preview_switch_${n.id}'),value:switchValue??n.checked,onChanged:!interactivePreview?null:(value){if(switchVariable!=null){_snapshot();variables.setValue(switchVariable,value);}setState(()=>n.checked=value);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'slider':child=Slider(key:ValueKey('visual_preview_slider_${n.id}'),value:n.value.clamp(0.0,1.0).toDouble(),onChanged:interactivePreview?(value)=>setState(()=>n.value=value):null);break;
      case 'dropdown':final options=n.text.split('|').where((option)=>option.trim().isNotEmpty).toList();final selectedOption=_previewDropdownValues[n.id]??(options.isEmpty?null:options.first);child=DropdownButton<String>(key:ValueKey('visual_preview_dropdown_${n.id}'),value:options.contains(selectedOption)?selectedOption:null,items:options.map((option)=>DropdownMenuItem(value:option,child:Text(option))).toList(),onChanged:interactivePreview?(value){if(value!=null)setState(()=>_previewDropdownValues[n.id]=value);}:null);break;
      case 'avatar':child=CircleAvatar(radius:n.size,backgroundImage:NetworkImage(n.text),onBackgroundImageError:(_,__){} );break;
      case 'progress':child=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_resolvedText(n),style:TextStyle(color:c,fontSize:11)),LinearProgressIndicator(value:n.value,color:Color(n.background))]);break;
      case 'badge':child=Chip(label:Text(_resolvedText(n)),backgroundColor:Color(n.background),labelStyle:TextStyle(color:c));break;
      case 'list_tile':child=Material(color:Colors.transparent,child:ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.label_outline,color:c),title:Text(_resolvedText(n))));break;
      case 'icon':child=Icon(_iconData(n.text),color:c,size:n.size);break;
      case 'spacer':child=SizedBox(height:n.height==0?18:n.height);break;
      case 'divider':child=Divider(color:c);break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return Visibility(visible:_nodeVisible(n),maintainState:true,child:GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:interactivePreview?null:()=>_toggleGroupNode(n),onTap:interactivePreview?null:()=>_selectNode(n),child:Container(key:_measurementKeyFor(n.id),margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:n.kind=='list_tile'?null:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )]))));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),IconButton(key:const ValueKey('visual_builder_toggle_interactive_preview'),tooltip:interactivePreview?'إيقاف المعاينة التفاعلية':'تشغيل المعاينة التفاعلية',onPressed:()=>setState(()=>interactivePreview=!interactivePreview),icon:Icon(interactivePreview?Icons.touch_app:Icons.touch_app_outlined,color:interactivePreview?Colors.greenAccent:Colors.white54,size:18)),IconButton(tooltip:'إظهار القياسات',onPressed:()=>setState(()=>showMeasurements=!showMeasurements),icon:Icon(Icons.straighten,color:showMeasurements?cyan:Colors.white38,size:18)),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    if(showMeasurements)Padding(padding:const EdgeInsetsDirectional.only(start:12,end:12,bottom:5),child:Align(alignment:AlignmentDirectional.centerStart,child:Text(selected==null?'حدد عنصراً لعرض قياساته':'المقاس الفعلي: ${_measuredNodeSizes[selected!.id]?.width.round()??'—'} × ${_measuredNodeSizes[selected!.id]?.height.round()??'—'} px  ·  العرض المحدد: ${selected!.width<=0?'تلقائي':'${selected!.width.round()} px'}  ·  الهامش: ${selected!.spacing.round()} px  ·  الحشو: ${selected!.padding.round()} px',key:const ValueKey('visual_builder_measurement_readout'),style:const TextStyle(color:cyan,fontSize:9,fontWeight:FontWeight.w700)))),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(13,12,13,20),
        buildDefaultDragHandles:false,
        onReorder:(oldIndex,newIndex){
          if(newIndex>oldIndex)newIndex--;
          if(oldIndex==newIndex)return;
          _snapshot();
          setState((){
            final moving=nodes.removeAt(oldIndex);
            nodes.insert(newIndex.clamp(0,nodes.length).toInt(),moving);
          });
        },
        children:[
          for(var index=0;index<nodes.length;index++)
            KeyedSubtree(
              key:ValueKey('visual_builder_node_${nodes[index].id}'),
              child:_previewNode(nodes[index],index:index),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _groupTools(){
    if(selectedIds.length<2)return const SizedBox.shrink();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('أدوات المجموعة · ${selectedIds.length} عناصر',style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
      const SizedBox(height:5),
      Wrap(spacing:5,runSpacing:5,children:[
        for(final option in const [('بداية','start'),('توسيط','center'),('نهاية','end')])
          OutlinedButton(onPressed:()=>_alignSelected(option.$2),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5)),child:Text(option.$1,style:const TextStyle(fontSize:10))),
        OutlinedButton.icon(onPressed:_distributeSelectedVertically,icon:const Icon(Icons.vertical_distribute,size:14),label:const Text('توزيع عمودي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:InputDecoration(labelText:n.kind=='dropdown'?'الخيارات (افصل بينها |)':(n.kind=='image'||n.kind=='avatar')?'رابط الصورة':n.kind=='icon'?'اسم الأيقونة (home/search/heart/cart/settings/mail/check/star)':'النص أو العنوان',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),_bindingControls(n),const SizedBox(height:8),if(n.kind=='checkbox'||n.kind=='switch')CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('الحالة',style:TextStyle(color:Colors.white70,fontSize:10)),value:n.checked,onChanged:(v){_snapshot();setState(()=>n.checked=v??false);}),if(n.kind=='slider'||n.kind=='progress')_slider('القيمة',n.value*100,0,100,(v)=>setState(()=>n.value=v/100)),_slider(n.kind=='avatar'?'قطر الصورة':'حجم الخط',n.size,10,120,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),if(n.kind=='spacer')_slider('ارتفاع المسافة',n.height==0?18:n.height,0,400,(v)=>setState(()=>n.height=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button'||n.kind=='outlined_button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
  ]));}
  Future<void> _pickImage() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final file=result.files.first;
    final bytes=file.bytes;
    if(bytes==null||bytes.isEmpty)return;
    if(bytes.length>3*1024*1024){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حجم الصورة أكبر من 3 ميغابايت. اختر صورة أصغر لتجنب استهلاك الذاكرة.')));
      return;
    }
    final convert=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('استخراج النصوص OCR'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _extractTextWithOcr(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _extractTextWithOcr(Uint8List bytes) async {
    if(_isRecognizingImage)return;
    setState(()=>_isRecognizingImage=true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content:Text('جاري استخراج النصوص العربية باستخدام Tesseract OCR...')),
    );
    String? temporaryPath;
    try {
      final temporaryDirectory=await getTemporaryDirectory();
      temporaryPath='${temporaryDirectory.path}/bisho_visual_ocr_${DateTime.now().microsecondsSinceEpoch}.png';
      await File(temporaryPath).writeAsBytes(bytes,flush:true);
      final recognized=await TesseractOcr.extractText(
        temporaryPath,
        config:OCRConfig(
          language:'ara',
          engine:OCREngine.tesseract,
          options:{
            'preserve_interword_spaces':'1',
            'tessedit_pageseg_mode':'6',
          },
        ),
      );
      if(!mounted)return;
      final normalized=recognized.replaceAll('\r\n','\n').replaceAll('\r','\n').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('\n').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','النص المستخرج من الصورة',size:22));
        for(final line in lines){
          nodes.add(_addModel('text',line,color:0xFF334155,size:15));
        }
        selectedId=nodes.length>1?nodes[1].id:nodes.first.id;
        selectedIds.clear();
        screenTitle='نص مستخرج بتقنية OCR';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('اكتمل OCR الحقيقي: تم استخراج ${lines.length} سطراً عربياً. يمكنك تعديل النصوص الآن.')),
      );
    } catch(error) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('تعذر تشغيل OCR: ${error.toString().replaceFirst('Exception: ','')}')),
        );
      }
    } finally {
      if(temporaryPath!=null){
        try{await File(temporaryPath).delete();}catch(_){}
      }
      if(mounted)setState(()=>_isRecognizingImage=false);
    }
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ التصميم محلياً على الجهاز.')));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      final saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
      final savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        variables.replaceFromJson(data['variables']);
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>p.nodes).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        selectedId=nodes.isEmpty?null:nodes.first.id;
        selectedIds.clear();
        
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final name=await _requestText(
      title:'حفظ كمكوّن قابل لإعادة الاستخدام',
      initialValue:'',
      label:'اسم المكوّن',
      hint:'بطاقة المنتج',
      confirmLabel:'حفظ',
    );
    if(!mounted||name==null||name.isEmpty)return;
    final chosen=selectedIds.isEmpty?nodes.where((n)=>n.id==selectedId).toList():nodes.where((n)=>selectedIds.contains(n.id)).toList();
    if(chosen.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أو أكثر بالضغط المطوّل أولاً.')));return;}
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList(),'variables':variables.toJson()});
    await prefs.setString('bisho_visual_builder_widgets',jsonEncode(all));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ "$name" كمكوّن.')));
  }

  Future<void> _loadCustomWidget() async {
    final prefs=await SharedPreferences.getInstance();
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    if(all.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم تحفظ أي مكوّن بعد. اضغط مطولاً لتحديد مجموعة ثم احفظها.')));return;}
    final choice=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('المكونات المحفوظة'),
      children:all.map((entry)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    final savedVariables=VisualVariableStore()..replaceFromJson(choice['variables']);
    _snapshot();
    setState((){
      for(final variable in savedVariables.values){if(!variables.contains(variable.name))variables.add(variable.name,variable.type,initialValue:variable.value);}
      for(final old in saved){
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,checked:n.checked,value:n.value,textBinding:n.textBinding,visibilityBinding:n.visibilityBinding,actionVariable:n.actionVariable,actionValue:n.actionValue)..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
  }

  Future<void> _saveAsTemplate() async {
    final name=await _requestText(
      title:'حفظ الشاشة كقالب',
      initialValue:screenTitle,
      label:'اسم القالب',
      hint:'صفحة تفاصيل المنتج',
      confirmLabel:'حفظ القالب',
    );
    if(!mounted||name==null||name.trim().isEmpty)return;
    _syncActivePage();
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    saved.removeWhere((entry)=>(entry as Map)['name']?.toString()==name.trim());
    saved.add({
      'name':name.trim(),
      'screenTitle':screenTitle,
      'nodes':nodes.map((node)=>node.toJson()).toList(),
      'variables':variables.toJson(),
    });
    await prefs.setString('bisho_visual_builder_saved_templates',jsonEncode(saved));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ القالب "$name".')));
  }

  Future<void> _loadSavedTemplate() async {
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    if(saved.isEmpty){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد قوالب محفوظة بعد.')));
      return;
    }
    final choice=await showDialog<Map<String,dynamic>>(
      context:context,
      builder:(dialogContext)=>SimpleDialog(
        title:const Text('القوالب المحفوظة'),
        children:saved.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.pop(dialogContext,Map<String,dynamic>.from(entry)),
          child:Text((entry as Map)['name']?.toString()??'قالب محفوظ'),
        )).toList(),
      ),
    );
    if(!mounted||choice==null)return;
    final restored=(choice['nodes'] as List<dynamic>)
      .map((entry)=>_Node.fromJson(Map<String,dynamic>.from(entry)))
      .where((node)=>VisualComponentCatalog.byKind(node.kind)!=null)
      .toList();
    if(restored.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القالب لا يحتوي مكونات صالحة.')));
      return;
    }
    _snapshot();
    setState((){
      variables.replaceFromJson(choice['variables']);
      nodes
        ..clear()
        ..addAll(restored.map((node)=>_Node(
          nextId++,node.kind,node.text,
          color:node.color,background:node.background,size:node.size,
          padding:node.padding,radius:node.radius,height:node.height,
          width:node.width,spacing:node.spacing,alignment:node.alignment,
          fontFamily:node.fontFamily,checked:node.checked,value:node.value,
          textBinding:node.textBinding,visibilityBinding:node.visibilityBinding,actionVariable:node.actionVariable,actionValue:node.actionValue,
        )));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle=choice['screenTitle']?.toString()??choice['name']?.toString()??'قالب محفوظ';
    });
    _syncActivePage();
  }

  void _applyPalette(String key){
    final pair=switch(key){
      'violet'=>(0xFF6D28D9,0xFFF5F3FF),
      'emerald'=>(0xFF047857,0xFFECFDF5),
      'sunset'=>(0xFFEA580C,0xFFFFF7ED),
      _=>(0xFF0369A1,0xFFF0F9FF),
    };
    _snapshot();
    setState((){
      for(final n in nodes){
        if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'||n.kind=='icon'||n.kind=='divider'){n.color=pair.$1;}
      }
    });
  }

  Future<void> _openSketchImporter() async {
    final result=await showDialog<List<List<Offset>>>(context:context,builder:(dialogContext){
      final strokes=<List<Offset>>[];
      var current=<Offset>[];
      return StatefulBuilder(builder:(ctx,setDialogState)=>AlertDialog(
        title:const Text('ارسم تخطيط الشاشة'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('ارسم خطوطاً ومستطيلات تقريبية. سيحوّلها المصمم إلى عناصر قابلة للتعديل.',style:TextStyle(fontSize:12)),
          const SizedBox(height:10),
          SizedBox(width:300,height:300,child:GestureDetector(
            onPanStart:(d)=>setDialogState((){current=[d.localPosition];}),
            onPanUpdate:(d)=>setDialogState((){current.add(d.localPosition);}),
            onPanEnd:(_)=>setDialogState((){if(current.isNotEmpty)strokes.add(List<Offset>.from(current));current=<Offset>[];}),
            child:CustomPaint(painter:_SketchPainter(strokes,current),child:Container(color:Colors.white,width:300,height:300)),
          )),
        ]),
        actions:[
          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],
      ));
    });
    if(!mounted||result==null||result.isEmpty)return;
    final ordered=result.where((stroke)=>stroke.length>1).toList()
      ..sort((a,b)=>a.map((p)=>p.dy).reduce((x,y)=>x<y?x:y).compareTo(b.map((p)=>p.dy).reduce((x,y)=>x<y?x:y)));
    _snapshot();
    setState((){
      nodes.clear();
      for(final stroke in ordered){
        final xs=stroke.map((p)=>p.dx),ys=stroke.map((p)=>p.dy);
        final width=xs.reduce((a,b)=>a>b?a:b)-xs.reduce((a,b)=>a<b?a:b);
        final height=ys.reduce((a,b)=>a>b?a:b)-ys.reduce((a,b)=>a<b?a:b);
        final kind=width>105&&height>24?'card':width>100?'heading':'button';
        final label=kind=='card'?'بطاقة من الرسم':kind=='heading'?'عنوان من الرسم':'زر من الرسم';
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));
      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';
    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:const Color(0xFF111827),foregroundColor:Colors.white,title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),actions:[IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan))]),body:SafeArea(child:Padding(padding:const EdgeInsets.all(9),child:LayoutBuilder(builder:(context,c){final wide=c.maxWidth>=760;return Column(children:[_top(),const SizedBox(height:9),Expanded(child:wide?Row(children:[SizedBox(width:166,child:_palette()),const SizedBox(width:9),Expanded(child:_canvas()),const SizedBox(width:9),SizedBox(width:230,child:_properties())]):Column(children:[SizedBox(height:c.maxHeight<560?48:58,child:_palette(horizontal:true)),const SizedBox(height:6),Expanded(child:_canvas()),if(c.maxHeight>=390)...[const SizedBox(height:6),SizedBox(height:c.maxHeight<560?125:205,child:_properties())]]))]);})))));
}

class _GridPainter extends CustomPainter{
  @override void paint(Canvas canvas,Size size){final p=Paint()..color=const Color(0x0F64748B)..strokeWidth=.6;for(double x=0;x<size.width;x+=18){canvas.drawLine(Offset(x,0),Offset(x,size.height),p);}for(double y=0;y<size.height;y+=18){canvas.drawLine(Offset(0,y),Offset(size.width,y),p);}}
  @override bool shouldRepaint(covariant CustomPainter oldDelegate)=>false;
}

class _SketchPainter extends CustomPainter {
  const _SketchPainter(this.strokes,this.current);
  final List<List<Offset>> strokes;
  final List<Offset> current;
  @override void paint(Canvas canvas,Size size){
    final paint=Paint()..color=const Color(0xFF1E293B)..strokeWidth=3..strokeCap=StrokeCap.round..style=PaintingStyle.stroke;
    for(final stroke in [...strokes,current]){
      if(stroke.length<2)continue;
      final path=Path()..moveTo(stroke.first.dx,stroke.first.dy);
      for(final point in stroke.skip(1)){path.lineTo(point.dx,point.dy);}
      canvas.drawPath(path,paint);
    }
  }
  @override bool shouldRepaint(covariant _SketchPainter oldDelegate)=>true;
}
).hasMatch(step.variable!)){
              final name=step.variable!;
              output.writeln('for (var $name = ${step.start}; ${step.increment>0?name+" < "+step.end.toString():name+" > "+step.end.toString()}; $name += ${step.increment}) {');
              output.write(compile(step.thenSteps));
              output.writeln('}');
            }
            break;
          case 'while':
            output.writeln('while (${_flutterFlowCondition(step)}) {');
            output.write(compile(step.thenSteps));
            output.writeln('}');
            break;
          case 'forEach':
            if(step.source!=null&&step.itemVariable!=null&&RegExp(r'^[A-Za-z_][A-Za-z0-9_]*
        }
      }
      return output.toString();
    }
    return compile(steps);
  }

  String _flutterMutation(_Node node){
    if(node.eventFlow.isNotEmpty)return _flutterFlowStatements(node.eventFlow);
    final name=node.actionVariable;
    if(name==null)return '';
    final variable=variables[name];
    if(variable==null)return '';
    final value=switch(variable.type){
      VisualVariableType.string=>"'${_dEsc(node.actionValue)}'",
      VisualVariableType.integer=>int.tryParse(node.actionValue.trim())?.toString()??'',
      VisualVariableType.boolean=>node.actionValue.trim().toLowerCase()=='toggle'?"!(visualState['$name'] as bool)":node.actionValue.trim().toLowerCase()=='true'?'true':node.actionValue.trim().toLowerCase()=='false'?'false':'',
    };
    return value.isEmpty?'':"visualState['$name'] = $value;";
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  String _flutterCode(){
    final all=_exportPages();
    final hasState=variables.length>0||all.any((page)=>page.nodes.any((node)=>node.eventFlow.isNotEmpty));
    final initialState=variables.values.map((variable){
      final value=switch(variable.type){
        VisualVariableType.string=>"'${_dEsc(variable.value.toString())}'",
        VisualVariableType.integer=>variable.value.toString(),
        VisualVariableType.boolean=>variable.value.toString(),
      };
      return "'${variable.name}': $value";
    }).join(',');
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final content="Padding(padding: EdgeInsets.symmetric(vertical: ${n.spacing}), child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, child: ${_flutterNode(n)})))";
        final visible=n.visibilityBinding!=null&&variables.booleanValue(n.visibilityBinding!)!=null?"Visibility(visible: visualState['${n.visibilityBinding}'] == true, child: $content)":content;
        return '      $visible,';
      }).join('\n');
      final title=_dEsc(page.title);
      if(hasState){
        return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
      }
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
${hasState?'final Map<String, dynamic> visualState = <String, dynamic>{$initialState};':''}
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB), fontFamily: 'Cairo'),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), gap=n.spacing.toString();
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final align=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:flex;justify-content:$align;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' onclick="showScreen(${page.id})"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;align-items:center;padding:8px;background:#F8FAFC;border-top:1px solid #E2E8F0">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${sz}px;color:$c;padding:${p}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${sz}px;color:$c;padding:${p}px;line-height:1.6;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:$b;color:$c;border:0;border-radius:${r}px;padding:${p}px 20px;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?170:n.height}px;object-fit:cover;border-radius:${r}px">';
    }else if(n.kind=='card'){
      element='<article style="$common;padding:${p}px;border-radius:${r}px;background:$b;color:$c;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:transparent;color:$c;border:1px solid $b;border-radius:${r}px;padding:${p}px 20px">$t</button>';
    }else if(n.kind=='text_area'){
      element='<textarea placeholder="$t" rows="4" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$c"><input type="checkbox"$checked style="accent-color:$b">${t}</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$b">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$b"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$b;color:$c;border-radius:999px;padding:5px 12px;font-size:${sz}px">$t</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${p}px;border-bottom:1px solid #E2E8F0;color:$c"><span>●</span><span>$t</span></div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${sz}px;color:$c">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $c">';
    }else{
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_webNode(node,exportPages:all)).join('\n');
      return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';
    }).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>@font-face{font-family:Cairo;src:url('./fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:Cairo,system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}img{display:block}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n,{List<_BuilderPage>? exportPages}){
    final text=jsonEncode(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",margin:"${n.spacing}px 0"';
    final common='boxSizing:"border-box",maxWidth:"100%",width:"$width",padding:${n.padding},borderRadius:${n.radius},fontFamily:${jsonEncode('${n.fontFamily}, Noto Sans Arabic, Noto Naskh Arabic, Tahoma, Arial, sans-serif')}';
    String child;
    switch(n.kind){
      case 'nav':
        final labels=jsonEncode(n.text.split('|'));
        final ids=jsonEncode((exportPages??pages).map((page)=>page.id).toList());
        child='<nav style={{display:"flex",justifyContent:"space-around",width:"100%",background:"#F8FAFC"}}>{${labels}.map((label,index)=><button key={index} onClick={() => index < ${ids}.length && setActiveScreen(${ids}[index])} style={{border:0,background:"transparent",padding:8}}>{label}</button>)}</nav>';
        break;
      case 'heading':
        child='<h1 style={{${common},fontSize:${n.size},color:"$color",fontWeight:800,margin:0}}>{${text}}</h1>';
        break;
      case 'text':
        child='<p style={{${common},fontSize:${n.size},lineHeight:1.6,color:"$color",margin:0}}>{${text}}</p>';
        break;
      case 'button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},fontSize:${n.size},background:"$background",color:"$color",border:0,cursor:"pointer"}}>{${text}}</button>';
        break;
      case 'image':
        child='<img src={${text}} alt="" style={{${common},display:"block",height:${n.height==0?170:n.height},objectFit:"cover"}} />';
        break;
      case 'card':
        child='<article style={{${common},fontSize:${n.size},background:"$background",color:"$color"}}>{${text}}</article>';
        break;
      case 'input':
        child='<input placeholder={${text}} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'outlined_button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},background:"transparent",color:"$color",border:"1px solid $background",borderRadius:${n.radius},padding:${n.padding}}}>{${text}}</button>';
        break;
      case 'text_area':
        child='<textarea placeholder={${text}} rows={4} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'search':
        child='<input type="search" placeholder={${text}} style={{${common},border:"1px solid #CBD5E1",borderRadius:999}} />';
        break;
      case 'checkbox':
      case 'switch':
        child='<label style={{${common},display:"flex",alignItems:"center",gap:10,color:"$color"}}><input type="checkbox" defaultChecked={${n.checked}} />{${text}}</label>';
        break;
      case 'slider':
        child='<input type="range" min="0" max="100" defaultValue={${(n.value*100).round()}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'dropdown':
        final options=jsonEncode(n.text.split('|'));
        child='<select style={{${common},padding:12,border:"1px solid #CBD5E1"}}>{${options}.map((option,index)=><option key={index}>{option}</option>)}</select>';
        break;
      case 'avatar':
        child='<img src={${text}} alt="" style={{width:${n.size*2},height:${n.size*2},borderRadius:"50%",objectFit:"cover"}} />';
        break;
      case 'progress':
        child='<progress max="1" value={${n.value.clamp(0.0,1.0)}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'badge':
        child='<span style={{${common},display:"inline-block",background:"$background",color:"$color",borderRadius:999,padding:"5px 12px"}}>{${text}}</span>';
        break;
      case 'list_tile':
        child='<div style={{${common},display:"flex",alignItems:"center",gap:12,padding:${n.padding},borderBottom:"1px solid #E2E8F0",color:"$color"}}>● {${text}}</div>';
        break;
      case 'icon':
        child='<span style={{${common},fontSize:${n.size},color:"$color"}}>{${jsonEncode(_iconGlyph(n.text))}}</span>';
        break;
      case 'divider':
        child='<hr style={{${common},border:0,borderTop:"1px solid $color"}} />';
        break;
      default:
        child='<div style={{${common},height:${n.height==0?18:n.height}}} />';
    }
    return '<div style={{${wrapper}}}>$child</div>';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_reactNode(node,exportPages:all)).join('\n      ');
      return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>{${jsonEncode(page.title)}}</h2>\n      $body\n      </section>';
    }).join('\n      ');
    return '''import React from "react";
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:"100vh",margin:"0 auto",padding:24,background:"#fff",fontFamily:"Cairo, system-ui"}}><style>{`@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}`}</style>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final gap=n.spacing.toString(), padding=n.padding.toString(), radius=n.radius.toString();
    final wrapper='display:flex;justify-content:$justify;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' @click="activeScreen = ${page.id}"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;background:#F8FAFC">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${n.size}px;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${n.size}px;line-height:1.6;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action style="$common;background:$background;color:$color;border:0;border-radius:${radius}px;padding:${padding}px 20px;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${radius}px">';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px">';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $color">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action type="button" style="$common;background:transparent;color:$color;border:1px solid $background;border-radius:${radius}px;padding:${padding}px">${t}</button>';
    }else if(n.kind=='text_area'){
      element='<textarea rows="4" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$color"><input type="checkbox"$checked>$t</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$background">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$background"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$background;color:$color;border-radius:999px;padding:5px 12px">${t}</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${padding}px;border-bottom:1px solid #E2E8F0;color:$color">● $t</div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${n.size}px;color:$color">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='spacer'){
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }else{
      element='<article style="$common;padding:${padding}px;border-radius:${radius}px;background:$background;color:$color;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map((node)=>_vueNode(node,exportPages:all)).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style>
@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:Cairo,system-ui}
button,input{font:inherit}img{display:block}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=page.nodes.where((n)=>const {'input','text_area','search'}.contains(n.kind)).map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        final t=_swiftEsc(n.text), color=_hex(n.color), bg=_hex(n.background);
        final font=_swiftEsc(n.fontFamily);
        String element;
        switch(n.kind){
          case 'heading':
            element='Text("$t").font(.custom("$font", size: ${n.size})).fontWeight(.bold).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text':
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'button':
            element=n.actionTargetPageId==null?'Button("$t") {}.buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))':'NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}()).buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            break;
          case 'image':
            if(n.text.startsWith('data:image/')){
              final encoded=n.text.split(',').last;
              element='if let data = Data(base64Encoded: "$encoded"), let image = visualImage(from: data) { image.resizable().scaledToFill().frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius})) } else { ProgressView() }';
            }else{
              element='AsyncImage(url: URL(string: "$t")) { phase in if let image = phase.image { image.resizable().scaledToFill() } else { ProgressView() } }.frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            }
            break;
          case 'input':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            element='Button("$t") { ${action} }.buttonStyle(.bordered).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text_area':
            element='TextEditor(text: \$input${n.id}).frame(minHeight: 90).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "$bg")))';
            break;
          case 'search':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'checkbox':
          case 'switch':
            element='Toggle("$t", isOn: .constant(${n.checked}))';
            break;
          case 'slider':
            element='Slider(value: .constant(${n.value.clamp(0.0,1.0)}), in: 0...1)';
            break;
          case 'dropdown':
            final options=n.text.split('|').map(_swiftEsc).toList();
            final first=options.isEmpty?'':options.first;
            element='Menu("$first") { ${options.map((option)=>'Button("$option") {}').join(' ')} }';
            break;
          case 'avatar':
            element='AsyncImage(url: URL(string: "$t")) { image in image.resizable().scaledToFill() } placeholder: { ProgressView() }.frame(width: ${n.size*2}, height: ${n.size*2}).clipShape(Circle())';
            break;
          case 'progress':
            element='ProgressView(value: ${n.value.clamp(0.0,1.0)}).tint(Color(hex: "$bg"))';
            break;
          case 'badge':
            element='Text("$t").font(.custom("$font", size: ${n.size})).padding(.horizontal, 12).padding(.vertical, 5).background(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(Capsule())';
            break;
          case 'list_tile':
            element='Label("$t", systemImage: "tag").foregroundColor(Color(hex: "$color"))';
            break;
          case 'divider':
            element='Rectangle().fill(Color(hex: "$color")).frame(height: 1)';
            break;
          case 'nav':
            final labels=n.text.split('|');
            final links=labels.asMap().entries.map((entry){
              final target=entry.key<all.length?all[entry.key]:null;
              return target==null?'Text("${_swiftEsc(entry.value)}")':'NavigationLink("${_swiftEsc(entry.value)}", destination: VisualScreen${target.id}())';
            }).join(' , ');
            element='HStack(spacing: 12) { $links }.frame(maxWidth: .infinity).padding(8).background(Color(hex: "#F8FAFC"))';
            break;
          case 'icon':
            element='Image(systemName: "${_swiftIconName(n.text)}").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'spacer':
            element='Color.clear.frame(height: ${n.height==0?18:n.height})';
            break;
          default:
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color")).padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
        final alignment=n.alignment=='start'?'.leading':n.alignment=='end'?'.trailing':n.alignment=='center'?'.center':'.leading';
        final width=n.width>0?'.frame(width: ${n.width}, alignment: $alignment)':n.alignment=='stretch'?'.frame(maxWidth: .infinity, alignment: $alignment)':' .fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: $alignment)';
        return '            Group { $element }.padding(.vertical, ${n.spacing}).padding(${n.padding})$width';
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
$inputState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
$body
            }
            .padding()
            .frame(maxWidth: 768)
        }
        .frame(maxWidth: .infinity)
        .environment(\\.layoutDirection, .rightToLeft)
        .navigationTitle("${_swiftEsc(page.title)}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
import CoreText
func registerVisualBuilderFont() {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    if let url = bundle.url(forResource: "Cairo", withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
#if os(macOS)
import AppKit
private func visualImage(from data: Data) -> Image? {
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
}
#elseif canImport(UIKit)
import UIKit
private func visualImage(from data: Data) -> Image? {
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
}
#endif
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
#if os(macOS)
@main
struct VisualApp: App {
    init() { registerVisualBuilderFont() }
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
#endif
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final inputs=all.expand((page)=>page.nodes).where((n)=>const {'input','text_area','search'}.contains(n.kind))
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final common='Modifier${width}.padding(${n.padding}.dp)';
        switch(n.kind){
          case 'heading':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'text':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Button(onClick = { $action }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = ButtonDefaults.buttonColors(containerColor = Color($background), contentColor = Color($color))) { Text("$text", fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
          case 'image':
            final image=n.text.startsWith('data:image/')
              ? 'Image(bitmap = BitmapFactory.decodeByteArray(Base64.decode("${n.text.split(',').last}", Base64.DEFAULT), 0, Base64.decode("${n.text.split(',').last}", Base64.DEFAULT).size).asImageBitmap(), contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)'
              : 'AsyncImage(model = "$text", contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { $image }';
          case 'input':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, modifier = $common) }';
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedButton(onClick = { ${action} }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp)) { Text("$text") } }';
          case 'text_area':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, minLines = 3, maxLines = 5, modifier = $common)';
          case 'search':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, placeholder = { Text("$text") }, leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) }, singleLine = true, modifier = $common)';
          case 'checkbox':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(checked = ${n.checked}, onCheckedChange = null); Text("$text") }';
          case 'switch':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Text("$text", modifier = Modifier.weight(1f)); Switch(checked = ${n.checked}, onCheckedChange = null) }';
          case 'slider':
            return '            Slider(value = ${n.value.clamp(0.0,1.0)}f, onValueChange = { })';
          case 'dropdown':
            final options=n.text.split('|').map(_kotlinEsc).toList();
            final menuItems=options.map((option)=>'DropdownMenuItem(text = { Text("$option") }, onClick = { expanded = false })').join('; ');
            return '            Box { var expanded by remember { mutableStateOf(false) }; TextButton(onClick = { expanded = true }) { Text("$text ▾") }; DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) { $menuItems } }';
          case 'avatar':
            return '            AsyncImage(model = "$text", contentDescription = null, modifier = Modifier.size(${n.size*2}.dp).clip(CircleShape), contentScale = ContentScale.Crop)';
          case 'progress':
            return '            LinearProgressIndicator(progress = { ${n.value.clamp(0.0,1.0)}f }, modifier = Modifier.fillMaxWidth())';
          case 'badge':
            return '            AssistChip(onClick = { }, label = { Text("$text") })';
          case 'list_tile':
            return '            ListItem(headlineContent = { Text("$text") }, leadingContent = { Icon(Icons.Default.Label, contentDescription = null) })';
          case 'divider':
            return '            HorizontalDivider(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), color = Color($color))';
          case 'nav':
            final labels=n.text.split('|');
            final buttons=labels.asMap().entries.map((entry){
              final page=entry.key<all.length?all[entry.key]:null;
              final action=page==null?'':'activeScreen = ${page.id}';
              return 'Button(onClick = { $action }) { Text("${_kotlinEsc(entry.value)}") }';
            }).join('; ');
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = Arrangement.SpaceEvenly) { $buttons }';
          case 'icon':
            return '            Text("${_kotlinEsc(_iconGlyph(n.text))}", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color)))';
          case 'spacer':
            return '            Spacer(modifier = Modifier.height(${n.height==0?18:n.height}.dp).padding(vertical = ${n.spacing}.dp))';
          default:
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Card(modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($background))) { Text("$text", modifier = Modifier.padding(${n.padding}.dp), color = Color($color), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
        }
      }).join('\n');
      return '                ${page.id} -> {\n                    Text("${_kotlinEsc(page.title)}", style = MaterialTheme.typography.titleLarge)\n$body\n                }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.Image
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Label
import androidx.compose.material.icons.filled.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
$inputs
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
      Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
            }
        }
      }
    }
}
''';
  }
  String _generate()=>switch(target){0=>_flutterCode(),1=>_htmlCode(),2=>_reactCode(),3=>_vueCode(),4=>_swiftCode(),_=>_composeCode()};
  Map<String,String> _projectFiles(){
    final source=_generate();
    switch(target){
      case 0:return {
        'pubspec.yaml': '''name: visual_app
description: Generated by Bisho IDE Visual Builder
publish_to: none
version: 1.0.0+1
environment:
  sdk: ">=3.3.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
  fonts:
    - family: Cairo
      fonts:
        - asset: assets/fonts/Cairo.ttf
  assets:
    - assets/fonts/Cairo.ttf
''',
        'README.md': '''# Flutter visual app

Run `flutter pub get`, then `flutter run`. For a browser build, run `flutter build web`. Main entry: `lib/main.dart`; web bootstrap: `web/index.html`. The Cairo Arabic font is bundled locally in `assets/fonts/`.
''',
        'web/index.html': '''<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta http-equiv="X-UA-Compatible" content="IE=Edge">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="Generated with Bisho IDE Visual Builder">
  <meta name="theme-color" content="#2563EB">
  <title>Visual App</title>
  <link rel="manifest" href="manifest.json">
</head>
<body>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
''',
        'web/manifest.json': jsonEncode({
          'name': 'Bisho Visual App',
          'short_name': 'Visual App',
          'start_url': '.',
          'display': 'standalone',
          'background_color': '#FFFFFF',
          'theme_color': '#2563EB',
          'description': 'Generated with Bisho IDE Visual Builder',
        }),
        'lib/main.dart':source,
      };
      case 1:return {
        'README.md':'# HTML visual app\n\nOpen `index.html` in a modern browser. The generated page is responsive, uses right-to-left layout, and loads the bundled Cairo Arabic font from `fonts/`.\n',
        'index.html':source,
      };
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title><style>@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}body{font-family:Cairo,system-ui}</style></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
        'README.md':'# React visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
        'README.md':'# Vue 3 visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp", resources: [.process("Resources")])])
''',
        'README.md':'''# SwiftUI visual app

Open `Package.swift` on macOS to run the generated SwiftUI app. Cairo is bundled in `Sources/VisualApp/Resources/Cairo.ttf` and registered at launch. For iOS, add `VisualScreen.swift` and the `Resources/Cairo.ttf` font to your Xcode App target, then call `registerVisualBuilderFont()` from the app initializer and use the first generated VisualScreen<ID> view as the root view.
''',
        'Sources/VisualApp/VisualScreen.swift':source,
      };
      default:return {
        'settings.gradle.kts':'''pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "BishoVisualApp"
include(":app")
''',
        'build.gradle.kts':'''plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}
''',
        'gradle.properties':'''android.useAndroidX=true
kotlin.code.style=official
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
''',
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("io.coil-kt:coil-compose:2.7.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
        'README.md':'# Jetpack Compose visual app\n\nOpen this folder in Android Studio and allow Gradle sync to finish. Run the `app` configuration on an Android device or emulator. Build a debug APK with `./gradlew assembleDebug`. Cairo is bundled as `app/src/main/res/font/cairo.ttf`.\n',
        'app/src/main/java/com/example/visualapp/MainActivity.kt':'''package com.example.visualapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { VisualScreen() } }
    }
}
''',
        'app/src/main/java/com/example/visualapp/VisualScreen.kt':source,
      };
    }
  }
  List<String> _designIssues() {
    _syncActivePage();
    final issues=<String>[];
    final pageIds=pages.map((page)=>page.id).toList();
    if(pageIds.toSet().length!=pageIds.length) {
      issues.add('توجد معرفات مكررة للشاشات؛ أعد إنشاء الشاشات المتأثرة.');
    }
    final names=<String>{};
    for(final page in pages) {
      final title=page.title.trim();
      if(title.isEmpty) {
        issues.add('هناك شاشة بلا اسم.');
      } else if(!names.add(title.toLowerCase())) {
        issues.add('اسم الشاشة "${title}" مكرر؛ استخدم أسماء مختلفة لتسهيل التنقل.');
      }
      if(page.nodes.isEmpty) {
        issues.add('الشاشة "${title}" فارغة؛ أضف إليها عناصر قبل التصدير.');
      }
    }
    final validPageIds=pageIds.toSet();
    final nodeIds=<int>{};
    for(final page in pages) {
      for(final node in page.nodes) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(VisualComponentCatalog.byKind(node.kind)==null) {
          issues.add('العنصر "${node.text}" يستخدم نوعاً غير مدعوم.');
        }
        if(const {'heading','text','button','card','input'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد عنصر بلا محتوى في "${page.title}".');
        }
        if((node.kind=='image'||node.kind=='avatar')&&node.text.trim().isEmpty) {
          issues.add('توجد صورة بلا رابط أو بيانات في "${page.title}".');
        }
        if(node.actionTargetPageId!=null&&!validPageIds.contains(node.actionTargetPageId)) {
          issues.add('يوجد زر في "${page.title}" يشير إلى شاشة غير موجودة.');
        }
        if(!node.value.isFinite||node.value<0||node.value>1) {
          issues.add('قيمة المكوّن "${node.text}" يجب أن تكون بين 0 و1.');
        }
        if(node.kind=='dropdown'&&node.text.split('|').where((option)=>option.trim().isNotEmpty).isEmpty) {
          issues.add('قائمة الاختيار في "${page.title}" تحتاج خياراً واحداً على الأقل.');
        }
        if(const {'heading','text','button','outlined_button','card','input','text_area','search','checkbox','switch','slider','dropdown','badge','list_tile'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد مكوّن بلا محتوى في "${page.title}".');
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
      }
    }
    return issues;
  }

  Future<void> _showDesignReport() async {
    final issues=_designIssues();
    if(!mounted)return;
    await showDialog<void>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:Row(children:[
          Icon(issues.isEmpty?Icons.verified_rounded:Icons.rule_rounded,color:issues.isEmpty?Colors.green:Colors.orange),
          const SizedBox(width:9),
          Expanded(child:Text(issues.isEmpty?'فحص التصميم: سليم':'فحص التصميم: ${issues.length} ملاحظات')),
        ]),
        content:SizedBox(
          width:420,
          child:issues.isEmpty
            ?const Text('لم نعثر على مشكلات بنيوية. يمكنك متابعة توليد المشروع. تذكّر مراجعة الصور والنصوص داخل المعاينة.')
            :SingleChildScrollView(child:Column(
              mainAxisSize:MainAxisSize.min,
              crossAxisAlignment:CrossAxisAlignment.start,
              children:issues.map((issue)=>Padding(
                padding:const EdgeInsets.only(bottom:10),
                child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  const Icon(Icons.warning_amber_rounded,color:Colors.orange,size:18),
                  const SizedBox(width:8),
                  Expanded(child:Text(issue,style:const TextStyle(fontSize:13))),
                ]),
              )).toList(),
            )),
        ),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      ),
    );
  }

  String get _exportedFontPath=>switch(target){
    0=>'assets/fonts/Cairo.ttf',
    1=>'fonts/Cairo.ttf',
    2||3=>'public/fonts/Cairo.ttf',
    4=>'Sources/VisualApp/Resources/Cairo.ttf',
    _=>'app/src/main/res/font/cairo.ttf',
  };
  List<String> _exportArtifactIssues(Map<String,String> files,Map<String,Uint8List> binaryFiles) {
    final issues=<String>[];
    final requiredFiles=switch(target){
      0=>const ['pubspec.yaml','lib/main.dart','web/index.html','web/manifest.json'],
      1=>const ['index.html'],
      2=>const ['package.json','index.html','src/main.jsx','src/App.jsx','vite.config.js'],
      3=>const ['package.json','index.html','src/main.js','src/App.vue','vite.config.js'],
      4=>const ['Package.swift','Sources/VisualApp/VisualScreen.swift'],
      _=>const ['settings.gradle.kts','build.gradle.kts','app/build.gradle.kts','app/src/main/AndroidManifest.xml','app/src/main/java/com/example/visualapp/MainActivity.kt','app/src/main/java/com/example/visualapp/VisualScreen.kt'],
    };
    for(final path in [...files.keys,...binaryFiles.keys]){
      final parts=path.split('/');
      if(path.trim().isEmpty||path.startsWith('/')||parts.any((part)=>part.isEmpty||part=='.'||part=='..')){
        issues.add('مسار ملف غير آمن أو غير صالح: $path');
      }
      if(files.containsKey(path)&&binaryFiles.containsKey(path)){
        issues.add('يوجد تعارض بين ملف نصي وثنائي: $path');
      }
    }
    for(final path in requiredFiles){
      if(!files.containsKey(path)||files[path]!.trim().isEmpty){
        issues.add('ملف أساسي مفقود أو فارغ: $path');
      }
    }
    if(!files.containsKey(fileName)||files[fileName]!.trim().isEmpty){
      issues.add('ملف نقطة الدخول غير موجود: $fileName');
    }
    final font=binaryFiles[_exportedFontPath];
    if(font==null||font.length<4){
      issues.add('ملف خط Cairo غير موجود أو تالف.');
    }else{
      final signature=font.sublist(0,4);
      final validFont=signature[0]==0&&signature[1]==1&&signature[2]==0&&signature[3]==0||
        String.fromCharCodes(signature)=='OTTO'||
        String.fromCharCodes(signature)=='true';
      if(!validFont)issues.add('ترويسة ملف خط Cairo غير صالحة.');
    }
    if(!binaryFiles.containsKey('LICENSES/Cairo-OFL.txt')||binaryFiles['LICENSES/Cairo-OFL.txt']!.isEmpty){
      issues.add('ملف ترخيص خط Cairo مفقود.');
    }
    return issues;
  }

  Future<void> _export() async {
    try{
      final designIssues=_designIssues();
      if(designIssues.isNotEmpty){
        await _showDesignReport();
        return;
      }
      final fontData=await DefaultAssetBundle.of(context).load('assets/fonts/Cairo.ttf');
      final licenseData=await DefaultAssetBundle.of(context).load('assets/fonts/OFL.txt');
      final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
      final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
      final files=_projectFiles();
      final binaryFiles=<String,Uint8List>{
        _exportedFontPath:fontBytes,
        'LICENSES/Cairo-OFL.txt':licenseBytes,
      };
      final issues=_exportArtifactIssues(files,binaryFiles);
      if(issues.isNotEmpty){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('أوقف التصدير: ${issues.join(' • ')}')));
        return;
      }
      final result=VisualBuilderExport(
        fileName:fileName,
        language:language,
        source:files[fileName]!,
        files:Map<String,String>.unmodifiable(files),
        binaryFiles:Map<String,Uint8List>.unmodifiable(binaryFiles),
      );
      final callback=widget.onExport;
      if(callback!=null){callback(result);return;}
      if(mounted)Navigator.of(context).pop(result);
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر توليد المشروع بأمان: $error')));
    }
  }

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:Material(color:Colors.transparent,child:child));
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    final template=VisualTemplateCatalog.byKey(key);
    if(template==null)return;
    _snapshot();
    setState((){
      nodes
        ..clear()
        ..addAll(template.elements.map((element)=>_addModel(element.kind,element.text)));
      selectedId=nodes.isEmpty?null:nodes.first.id;
      selectedIds.clear();
      screenTitle=template.screenTitle;
    });
    _syncActivePage();
  }

  void _applyMultiScreenTemplate(String key){
    _snapshot();
    _syncActivePage();
    final homeId=nextPageId++, catalogId=nextPageId++, profileId=nextPageId++;
    List<_Node> make(List<(String,String)> specs)=>specs.map((e)=>_addModel(e.$1,e.$2)).toList();
    late final _BuilderPage home, catalog, profile;
    if(key=='app_store'){
      final homeNodes=make([('heading','متجري'),('text','اكتشف منتجات مختارة بعناية'),('image','https://picsum.photos/640/280'),('button','تصفح المنتجات'),('button','حسابي')]);
      homeNodes[3].actionTargetPageId=catalogId;homeNodes[4].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','المنتجات'),('card','منتج مميز · 49 ر.س'),('card','منتج جديد · 79 ر.س'),('button','العودة للرئيسية')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','حسابي'),('text','بيانات العميل والطلبات والعناوين'),('button','العودة للتسوق')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'الرئيسية',homeNodes);catalog=_BuilderPage(catalogId,'المنتجات',catalogNodes);profile=_BuilderPage(profileId,'حسابي',profileNodes);
    }else{
      final homeNodes=make([('heading','لوحة التحكم'),('card','ملخص الأداء'),('button','التقارير'),('button','الإعدادات')]);homeNodes[2].actionTargetPageId=catalogId;homeNodes[3].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','التقارير'),('card','المبيعات هذا الشهر'),('card','الطلبات المكتملة'),('button','العودة للوحة التحكم')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','الإعدادات'),('text','إعدادات الحساب والتطبيق'),('button','العودة للوحة التحكم')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'لوحة التحكم',homeNodes);catalog=_BuilderPage(catalogId,'التقارير',catalogNodes);profile=_BuilderPage(profileId,'الإعدادات',profileNodes);
    }
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>[for(final template in VisualTemplateCatalog.definitions) PopupMenuItem(value:template.key,child:Text(template.title)),const PopupMenuDivider(),const PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),const PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'إدارة متغيرات التطبيق',onPressed:_manageVariables,icon:const Icon(Icons.data_object,color:cyan)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    IconButton(tooltip:'حفظ الشاشة كقالب',onPressed:_saveAsTemplate,icon:const Icon(Icons.bookmark_add_outlined,color:cyan)),
    IconButton(tooltip:'إدراج قالب محفوظ',onPressed:_loadSavedTemplate,icon:const Icon(Icons.bookmarks_outlined,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    final categories=VisualComponentCatalog.categories;
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            for(final category in categories)
              Padding(
                padding:const EdgeInsetsDirectional.only(end:12),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Padding(padding:const EdgeInsets.only(bottom:5),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                  Row(children:[
                    for(final item in VisualComponentCatalog.inCategory(category))
                      Padding(padding:const EdgeInsetsDirectional.only(end:7),child:_paletteItem(item.kind,item.icon,item.label)),
                  ]),
                ]),
              ),
          ]),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('مكتبة المكونات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView(
        children:[
          for(final category in categories)
            Padding(
              padding:const EdgeInsets.only(bottom:12),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Padding(padding:const EdgeInsets.only(bottom:6),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                Wrap(spacing:6,runSpacing:6,children:[
                  for(final item in VisualComponentCatalog.inCategory(category))
                    _paletteItem(item.kind,item.icon,item.label),
                ]),
              ]),
            ),
        ],
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
    ]));
  }
  GlobalKey _measurementKeyFor(int id)=>_previewMeasurementKeys.putIfAbsent(id,()=>GlobalKey());

  void _measureNode(_Node node){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      final render=_previewMeasurementKeys[node.id]?.currentContext?.findRenderObject();
      if(render is! RenderBox||!render.hasSize)return;
      final size=render.size;
      if(_measuredNodeSizes[node.id]==size)return;
      setState(()=>_measuredNodeSizes[node.id]=size);
    });
  }

  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    _measureNode(n);
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>nodes.where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}});
  }

  void _distributeSelectedVertically(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.01))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}});
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
    });
  }

  void _moveSelectedGroupLayer({required bool forward}){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    final reordered=List<_Node>.from(nodes);
    var changed=false;
    if(forward){
      for(var i=reordered.length-2;i>=0;i--){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i+1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i+1,item);
          changed=true;
        }
      }
    }else{
      for(var i=1;i<reordered.length;i++){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i-1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i-1,item);
          changed=true;
        }
      }
    }
    if(!changed)return;
    _snapshot();
    setState((){
      nodes..clear()..addAll(reordered);
    });
  }

  void _duplicateSelected(){
    final chosen=nodes.where((node)=>selectedIds.contains(node.id)).toList();
    final source=chosen.isEmpty?nodes.where((node)=>node.id==selectedId).toList():chosen;
    if(source.isEmpty)return;
    final lastIndex=nodes.indexWhere((node)=>node.id==source.last.id);
    _snapshot();
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,checked:node.checked,value:node.value,eventFlow:List<VisualFlowStep>.from(node.eventFlow))..actionTargetPageId=node.actionTargetPageId;
      return copy;
    }).toList();
    setState((){
      nodes.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
    });
  }

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
    _measureNode(n);
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_resolvedText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(_resolvedText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextFormField(key:ValueKey('visual_preview_input_${n.id}'),enabled:interactivePreview,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'outlined_button':child=OutlinedButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,child:Text(_resolvedText(n)));break;
      case 'text_area':child=TextFormField(key:ValueKey('visual_preview_text_area_${n.id}'),enabled:interactivePreview,maxLines:4,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'search':child=TextField(enabled:interactivePreview,controller:TextEditingController(text:_previewInputValues[n.id]??'')..selection=TextSelection.collapsed(offset:(_previewInputValues[n.id]??'').length),onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),prefixIcon:const Icon(Icons.search),border:OutlineInputBorder(borderRadius:BorderRadius.circular(30))));break;
      case 'checkbox':final checkboxVariable=n.actionVariable;final checkboxValue=checkboxVariable==null?null:variables.booleanValue(checkboxVariable);child=Material(color:Colors.transparent,child:CheckboxListTile(key:ValueKey('visual_preview_checkbox_${n.id}'),value:checkboxValue??n.checked,onChanged:!interactivePreview?null:(value){if(checkboxVariable!=null){_snapshot();variables.setValue(checkboxVariable,value??false);}setState(()=>n.checked=value??false);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'switch':final switchVariable=n.actionVariable;final switchValue=switchVariable==null?null:variables.booleanValue(switchVariable);child=Material(color:Colors.transparent,child:SwitchListTile(key:ValueKey('visual_preview_switch_${n.id}'),value:switchValue??n.checked,onChanged:!interactivePreview?null:(value){if(switchVariable!=null){_snapshot();variables.setValue(switchVariable,value);}setState(()=>n.checked=value);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'slider':child=Slider(key:ValueKey('visual_preview_slider_${n.id}'),value:n.value.clamp(0.0,1.0).toDouble(),onChanged:interactivePreview?(value)=>setState(()=>n.value=value):null);break;
      case 'dropdown':final options=n.text.split('|').where((option)=>option.trim().isNotEmpty).toList();final selectedOption=_previewDropdownValues[n.id]??(options.isEmpty?null:options.first);child=DropdownButton<String>(key:ValueKey('visual_preview_dropdown_${n.id}'),value:options.contains(selectedOption)?selectedOption:null,items:options.map((option)=>DropdownMenuItem(value:option,child:Text(option))).toList(),onChanged:interactivePreview?(value){if(value!=null)setState(()=>_previewDropdownValues[n.id]=value);}:null);break;
      case 'avatar':child=CircleAvatar(radius:n.size,backgroundImage:NetworkImage(n.text),onBackgroundImageError:(_,__){} );break;
      case 'progress':child=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_resolvedText(n),style:TextStyle(color:c,fontSize:11)),LinearProgressIndicator(value:n.value,color:Color(n.background))]);break;
      case 'badge':child=Chip(label:Text(_resolvedText(n)),backgroundColor:Color(n.background),labelStyle:TextStyle(color:c));break;
      case 'list_tile':child=Material(color:Colors.transparent,child:ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.label_outline,color:c),title:Text(_resolvedText(n))));break;
      case 'icon':child=Icon(_iconData(n.text),color:c,size:n.size);break;
      case 'spacer':child=SizedBox(height:n.height==0?18:n.height);break;
      case 'divider':child=Divider(color:c);break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return Visibility(visible:_nodeVisible(n),maintainState:true,child:GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:interactivePreview?null:()=>_toggleGroupNode(n),onTap:interactivePreview?null:()=>_selectNode(n),child:Container(key:_measurementKeyFor(n.id),margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:n.kind=='list_tile'?null:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )]))));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),IconButton(key:const ValueKey('visual_builder_toggle_interactive_preview'),tooltip:interactivePreview?'إيقاف المعاينة التفاعلية':'تشغيل المعاينة التفاعلية',onPressed:()=>setState(()=>interactivePreview=!interactivePreview),icon:Icon(interactivePreview?Icons.touch_app:Icons.touch_app_outlined,color:interactivePreview?Colors.greenAccent:Colors.white54,size:18)),IconButton(tooltip:'إظهار القياسات',onPressed:()=>setState(()=>showMeasurements=!showMeasurements),icon:Icon(Icons.straighten,color:showMeasurements?cyan:Colors.white38,size:18)),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    if(showMeasurements)Padding(padding:const EdgeInsetsDirectional.only(start:12,end:12,bottom:5),child:Align(alignment:AlignmentDirectional.centerStart,child:Text(selected==null?'حدد عنصراً لعرض قياساته':'المقاس الفعلي: ${_measuredNodeSizes[selected!.id]?.width.round()??'—'} × ${_measuredNodeSizes[selected!.id]?.height.round()??'—'} px  ·  العرض المحدد: ${selected!.width<=0?'تلقائي':'${selected!.width.round()} px'}  ·  الهامش: ${selected!.spacing.round()} px  ·  الحشو: ${selected!.padding.round()} px',key:const ValueKey('visual_builder_measurement_readout'),style:const TextStyle(color:cyan,fontSize:9,fontWeight:FontWeight.w700)))),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(13,12,13,20),
        buildDefaultDragHandles:false,
        onReorder:(oldIndex,newIndex){
          if(newIndex>oldIndex)newIndex--;
          if(oldIndex==newIndex)return;
          _snapshot();
          setState((){
            final moving=nodes.removeAt(oldIndex);
            nodes.insert(newIndex.clamp(0,nodes.length).toInt(),moving);
          });
        },
        children:[
          for(var index=0;index<nodes.length;index++)
            KeyedSubtree(
              key:ValueKey('visual_builder_node_${nodes[index].id}'),
              child:_previewNode(nodes[index],index:index),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _groupTools(){
    if(selectedIds.length<2)return const SizedBox.shrink();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('أدوات المجموعة · ${selectedIds.length} عناصر',style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
      const SizedBox(height:5),
      Wrap(spacing:5,runSpacing:5,children:[
        for(final option in const [('بداية','start'),('توسيط','center'),('نهاية','end')])
          OutlinedButton(onPressed:()=>_alignSelected(option.$2),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5)),child:Text(option.$1,style:const TextStyle(fontSize:10))),
        OutlinedButton.icon(onPressed:_distributeSelectedVertically,icon:const Icon(Icons.vertical_distribute,size:14),label:const Text('توزيع عمودي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:InputDecoration(labelText:n.kind=='dropdown'?'الخيارات (افصل بينها |)':(n.kind=='image'||n.kind=='avatar')?'رابط الصورة':n.kind=='icon'?'اسم الأيقونة (home/search/heart/cart/settings/mail/check/star)':'النص أو العنوان',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),_bindingControls(n),const SizedBox(height:8),if(n.kind=='checkbox'||n.kind=='switch')CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('الحالة',style:TextStyle(color:Colors.white70,fontSize:10)),value:n.checked,onChanged:(v){_snapshot();setState(()=>n.checked=v??false);}),if(n.kind=='slider'||n.kind=='progress')_slider('القيمة',n.value*100,0,100,(v)=>setState(()=>n.value=v/100)),_slider(n.kind=='avatar'?'قطر الصورة':'حجم الخط',n.size,10,120,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),if(n.kind=='spacer')_slider('ارتفاع المسافة',n.height==0?18:n.height,0,400,(v)=>setState(()=>n.height=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button'||n.kind=='outlined_button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
  ]));}
  Future<void> _pickImage() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final file=result.files.first;
    final bytes=file.bytes;
    if(bytes==null||bytes.isEmpty)return;
    if(bytes.length>3*1024*1024){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حجم الصورة أكبر من 3 ميغابايت. اختر صورة أصغر لتجنب استهلاك الذاكرة.')));
      return;
    }
    final convert=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('استخراج النصوص OCR'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _extractTextWithOcr(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _extractTextWithOcr(Uint8List bytes) async {
    if(_isRecognizingImage)return;
    setState(()=>_isRecognizingImage=true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content:Text('جاري استخراج النصوص العربية باستخدام Tesseract OCR...')),
    );
    String? temporaryPath;
    try {
      final temporaryDirectory=await getTemporaryDirectory();
      temporaryPath='${temporaryDirectory.path}/bisho_visual_ocr_${DateTime.now().microsecondsSinceEpoch}.png';
      await File(temporaryPath).writeAsBytes(bytes,flush:true);
      final recognized=await TesseractOcr.extractText(
        temporaryPath,
        config:OCRConfig(
          language:'ara',
          engine:OCREngine.tesseract,
          options:{
            'preserve_interword_spaces':'1',
            'tessedit_pageseg_mode':'6',
          },
        ),
      );
      if(!mounted)return;
      final normalized=recognized.replaceAll('\r\n','\n').replaceAll('\r','\n').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('\n').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','النص المستخرج من الصورة',size:22));
        for(final line in lines){
          nodes.add(_addModel('text',line,color:0xFF334155,size:15));
        }
        selectedId=nodes.length>1?nodes[1].id:nodes.first.id;
        selectedIds.clear();
        screenTitle='نص مستخرج بتقنية OCR';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('اكتمل OCR الحقيقي: تم استخراج ${lines.length} سطراً عربياً. يمكنك تعديل النصوص الآن.')),
      );
    } catch(error) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('تعذر تشغيل OCR: ${error.toString().replaceFirst('Exception: ','')}')),
        );
      }
    } finally {
      if(temporaryPath!=null){
        try{await File(temporaryPath).delete();}catch(_){}
      }
      if(mounted)setState(()=>_isRecognizingImage=false);
    }
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ التصميم محلياً على الجهاز.')));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      final saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
      final savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        variables.replaceFromJson(data['variables']);
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>p.nodes).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        selectedId=nodes.isEmpty?null:nodes.first.id;
        selectedIds.clear();
        
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final name=await _requestText(
      title:'حفظ كمكوّن قابل لإعادة الاستخدام',
      initialValue:'',
      label:'اسم المكوّن',
      hint:'بطاقة المنتج',
      confirmLabel:'حفظ',
    );
    if(!mounted||name==null||name.isEmpty)return;
    final chosen=selectedIds.isEmpty?nodes.where((n)=>n.id==selectedId).toList():nodes.where((n)=>selectedIds.contains(n.id)).toList();
    if(chosen.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أو أكثر بالضغط المطوّل أولاً.')));return;}
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList(),'variables':variables.toJson()});
    await prefs.setString('bisho_visual_builder_widgets',jsonEncode(all));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ "$name" كمكوّن.')));
  }

  Future<void> _loadCustomWidget() async {
    final prefs=await SharedPreferences.getInstance();
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    if(all.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم تحفظ أي مكوّن بعد. اضغط مطولاً لتحديد مجموعة ثم احفظها.')));return;}
    final choice=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('المكونات المحفوظة'),
      children:all.map((entry)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    final savedVariables=VisualVariableStore()..replaceFromJson(choice['variables']);
    _snapshot();
    setState((){
      for(final variable in savedVariables.values){if(!variables.contains(variable.name))variables.add(variable.name,variable.type,initialValue:variable.value);}
      for(final old in saved){
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,checked:n.checked,value:n.value,textBinding:n.textBinding,visibilityBinding:n.visibilityBinding,actionVariable:n.actionVariable,actionValue:n.actionValue)..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
  }

  Future<void> _saveAsTemplate() async {
    final name=await _requestText(
      title:'حفظ الشاشة كقالب',
      initialValue:screenTitle,
      label:'اسم القالب',
      hint:'صفحة تفاصيل المنتج',
      confirmLabel:'حفظ القالب',
    );
    if(!mounted||name==null||name.trim().isEmpty)return;
    _syncActivePage();
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    saved.removeWhere((entry)=>(entry as Map)['name']?.toString()==name.trim());
    saved.add({
      'name':name.trim(),
      'screenTitle':screenTitle,
      'nodes':nodes.map((node)=>node.toJson()).toList(),
      'variables':variables.toJson(),
    });
    await prefs.setString('bisho_visual_builder_saved_templates',jsonEncode(saved));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ القالب "$name".')));
  }

  Future<void> _loadSavedTemplate() async {
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    if(saved.isEmpty){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد قوالب محفوظة بعد.')));
      return;
    }
    final choice=await showDialog<Map<String,dynamic>>(
      context:context,
      builder:(dialogContext)=>SimpleDialog(
        title:const Text('القوالب المحفوظة'),
        children:saved.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.pop(dialogContext,Map<String,dynamic>.from(entry)),
          child:Text((entry as Map)['name']?.toString()??'قالب محفوظ'),
        )).toList(),
      ),
    );
    if(!mounted||choice==null)return;
    final restored=(choice['nodes'] as List<dynamic>)
      .map((entry)=>_Node.fromJson(Map<String,dynamic>.from(entry)))
      .where((node)=>VisualComponentCatalog.byKind(node.kind)!=null)
      .toList();
    if(restored.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القالب لا يحتوي مكونات صالحة.')));
      return;
    }
    _snapshot();
    setState((){
      variables.replaceFromJson(choice['variables']);
      nodes
        ..clear()
        ..addAll(restored.map((node)=>_Node(
          nextId++,node.kind,node.text,
          color:node.color,background:node.background,size:node.size,
          padding:node.padding,radius:node.radius,height:node.height,
          width:node.width,spacing:node.spacing,alignment:node.alignment,
          fontFamily:node.fontFamily,checked:node.checked,value:node.value,
          textBinding:node.textBinding,visibilityBinding:node.visibilityBinding,actionVariable:node.actionVariable,actionValue:node.actionValue,
        )));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle=choice['screenTitle']?.toString()??choice['name']?.toString()??'قالب محفوظ';
    });
    _syncActivePage();
  }

  void _applyPalette(String key){
    final pair=switch(key){
      'violet'=>(0xFF6D28D9,0xFFF5F3FF),
      'emerald'=>(0xFF047857,0xFFECFDF5),
      'sunset'=>(0xFFEA580C,0xFFFFF7ED),
      _=>(0xFF0369A1,0xFFF0F9FF),
    };
    _snapshot();
    setState((){
      for(final n in nodes){
        if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'||n.kind=='icon'||n.kind=='divider'){n.color=pair.$1;}
      }
    });
  }

  Future<void> _openSketchImporter() async {
    final result=await showDialog<List<List<Offset>>>(context:context,builder:(dialogContext){
      final strokes=<List<Offset>>[];
      var current=<Offset>[];
      return StatefulBuilder(builder:(ctx,setDialogState)=>AlertDialog(
        title:const Text('ارسم تخطيط الشاشة'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('ارسم خطوطاً ومستطيلات تقريبية. سيحوّلها المصمم إلى عناصر قابلة للتعديل.',style:TextStyle(fontSize:12)),
          const SizedBox(height:10),
          SizedBox(width:300,height:300,child:GestureDetector(
            onPanStart:(d)=>setDialogState((){current=[d.localPosition];}),
            onPanUpdate:(d)=>setDialogState((){current.add(d.localPosition);}),
            onPanEnd:(_)=>setDialogState((){if(current.isNotEmpty)strokes.add(List<Offset>.from(current));current=<Offset>[];}),
            child:CustomPaint(painter:_SketchPainter(strokes,current),child:Container(color:Colors.white,width:300,height:300)),
          )),
        ]),
        actions:[
          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],
      ));
    });
    if(!mounted||result==null||result.isEmpty)return;
    final ordered=result.where((stroke)=>stroke.length>1).toList()
      ..sort((a,b)=>a.map((p)=>p.dy).reduce((x,y)=>x<y?x:y).compareTo(b.map((p)=>p.dy).reduce((x,y)=>x<y?x:y)));
    _snapshot();
    setState((){
      nodes.clear();
      for(final stroke in ordered){
        final xs=stroke.map((p)=>p.dx),ys=stroke.map((p)=>p.dy);
        final width=xs.reduce((a,b)=>a>b?a:b)-xs.reduce((a,b)=>a<b?a:b);
        final height=ys.reduce((a,b)=>a>b?a:b)-ys.reduce((a,b)=>a<b?a:b);
        final kind=width>105&&height>24?'card':width>100?'heading':'button';
        final label=kind=='card'?'بطاقة من الرسم':kind=='heading'?'عنوان من الرسم':'زر من الرسم';
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));
      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';
    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:const Color(0xFF111827),foregroundColor:Colors.white,title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),actions:[IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan))]),body:SafeArea(child:Padding(padding:const EdgeInsets.all(9),child:LayoutBuilder(builder:(context,c){final wide=c.maxWidth>=760;return Column(children:[_top(),const SizedBox(height:9),Expanded(child:wide?Row(children:[SizedBox(width:166,child:_palette()),const SizedBox(width:9),Expanded(child:_canvas()),const SizedBox(width:9),SizedBox(width:230,child:_properties())]):Column(children:[SizedBox(height:c.maxHeight<560?48:58,child:_palette(horizontal:true)),const SizedBox(height:6),Expanded(child:_canvas()),if(c.maxHeight>=390)...[const SizedBox(height:6),SizedBox(height:c.maxHeight<560?125:205,child:_properties())]]))]);})))));
}

class _GridPainter extends CustomPainter{
  @override void paint(Canvas canvas,Size size){final p=Paint()..color=const Color(0x0F64748B)..strokeWidth=.6;for(double x=0;x<size.width;x+=18){canvas.drawLine(Offset(x,0),Offset(x,size.height),p);}for(double y=0;y<size.height;y+=18){canvas.drawLine(Offset(0,y),Offset(size.width,y),p);}}
  @override bool shouldRepaint(covariant CustomPainter oldDelegate)=>false;
}

class _SketchPainter extends CustomPainter {
  const _SketchPainter(this.strokes,this.current);
  final List<List<Offset>> strokes;
  final List<Offset> current;
  @override void paint(Canvas canvas,Size size){
    final paint=Paint()..color=const Color(0xFF1E293B)..strokeWidth=3..strokeCap=StrokeCap.round..style=PaintingStyle.stroke;
    for(final stroke in [...strokes,current]){
      if(stroke.length<2)continue;
      final path=Path()..moveTo(stroke.first.dx,stroke.first.dy);
      for(final point in stroke.skip(1)){path.lineTo(point.dx,point.dy);}
      canvas.drawPath(path,paint);
    }
  }
  @override bool shouldRepaint(covariant _SketchPainter oldDelegate)=>true;
}
).hasMatch(step.itemVariable!)){
              output.writeln('for (final ${step.itemVariable} in (visualState[\'${step.source}\'] as List)) {');
              output.write(compile(step.thenSteps));
              output.writeln('}');
            }
            break;
          case 'navigate':
            if(pages.any((page)=>page.id==step.targetPageId))output.writeln('Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${step.targetPageId}()));');
            break;
        }
      }
      return output.toString();
    }
    return compile(steps);
  }

  String _flutterMutation(_Node node){
    if(node.eventFlow.isNotEmpty)return _flutterFlowStatements(node.eventFlow);
    final name=node.actionVariable;
    if(name==null)return '';
    final variable=variables[name];
    if(variable==null)return '';
    final value=switch(variable.type){
      VisualVariableType.string=>"'${_dEsc(node.actionValue)}'",
      VisualVariableType.integer=>int.tryParse(node.actionValue.trim())?.toString()??'',
      VisualVariableType.boolean=>node.actionValue.trim().toLowerCase()=='toggle'?"!(visualState['$name'] as bool)":node.actionValue.trim().toLowerCase()=='true'?'true':node.actionValue.trim().toLowerCase()=='false'?'false':'',
    };
    return value.isEmpty?'':"visualState['$name'] = $value;";
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  String _flutterCode(){
    final all=_exportPages();
    final hasState=variables.length>0||all.any((page)=>page.nodes.any((node)=>node.eventFlow.isNotEmpty));
    final initialState=variables.values.map((variable){
      final value=switch(variable.type){
        VisualVariableType.string=>"'${_dEsc(variable.value.toString())}'",
        VisualVariableType.integer=>variable.value.toString(),
        VisualVariableType.boolean=>variable.value.toString(),
      };
      return "'${variable.name}': $value";
    }).join(',');
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final content="Padding(padding: EdgeInsets.symmetric(vertical: ${n.spacing}), child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, child: ${_flutterNode(n)})))";
        final visible=n.visibilityBinding!=null&&variables.booleanValue(n.visibilityBinding!)!=null?"Visibility(visible: visualState['${n.visibilityBinding}'] == true, child: $content)":content;
        return '      $visible,';
      }).join('\n');
      final title=_dEsc(page.title);
      if(hasState){
        return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
      }
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
${hasState?'final Map<String, dynamic> visualState = <String, dynamic>{$initialState};':''}
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB), fontFamily: 'Cairo'),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), gap=n.spacing.toString();
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final align=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:flex;justify-content:$align;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' onclick="showScreen(${page.id})"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;align-items:center;padding:8px;background:#F8FAFC;border-top:1px solid #E2E8F0">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${sz}px;color:$c;padding:${p}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${sz}px;color:$c;padding:${p}px;line-height:1.6;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:$b;color:$c;border:0;border-radius:${r}px;padding:${p}px 20px;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?170:n.height}px;object-fit:cover;border-radius:${r}px">';
    }else if(n.kind=='card'){
      element='<article style="$common;padding:${p}px;border-radius:${r}px;background:$b;color:$c;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' onclick="showScreen(${n.actionTargetPageId})"';
      element='<button$action type="button" style="$common;background:transparent;color:$c;border:1px solid $b;border-radius:${r}px;padding:${p}px 20px">$t</button>';
    }else if(n.kind=='text_area'){
      element='<textarea placeholder="$t" rows="4" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$c"><input type="checkbox"$checked style="accent-color:$b">${t}</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$b">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$b"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$b;color:$c;border-radius:999px;padding:5px 12px;font-size:${sz}px">$t</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${p}px;border-bottom:1px solid #E2E8F0;color:$c"><span>●</span><span>$t</span></div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${sz}px;color:$c">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $c">';
    }else{
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_webNode(node,exportPages:all)).join('\n');
      return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';
    }).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>@font-face{font-family:Cairo;src:url('./fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:Cairo,system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}img{display:block}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n,{List<_BuilderPage>? exportPages}){
    final text=jsonEncode(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",margin:"${n.spacing}px 0"';
    final common='boxSizing:"border-box",maxWidth:"100%",width:"$width",padding:${n.padding},borderRadius:${n.radius},fontFamily:${jsonEncode('${n.fontFamily}, Noto Sans Arabic, Noto Naskh Arabic, Tahoma, Arial, sans-serif')}';
    String child;
    switch(n.kind){
      case 'nav':
        final labels=jsonEncode(n.text.split('|'));
        final ids=jsonEncode((exportPages??pages).map((page)=>page.id).toList());
        child='<nav style={{display:"flex",justifyContent:"space-around",width:"100%",background:"#F8FAFC"}}>{${labels}.map((label,index)=><button key={index} onClick={() => index < ${ids}.length && setActiveScreen(${ids}[index])} style={{border:0,background:"transparent",padding:8}}>{label}</button>)}</nav>';
        break;
      case 'heading':
        child='<h1 style={{${common},fontSize:${n.size},color:"$color",fontWeight:800,margin:0}}>{${text}}</h1>';
        break;
      case 'text':
        child='<p style={{${common},fontSize:${n.size},lineHeight:1.6,color:"$color",margin:0}}>{${text}}</p>';
        break;
      case 'button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},fontSize:${n.size},background:"$background",color:"$color",border:0,cursor:"pointer"}}>{${text}}</button>';
        break;
      case 'image':
        child='<img src={${text}} alt="" style={{${common},display:"block",height:${n.height==0?170:n.height},objectFit:"cover"}} />';
        break;
      case 'card':
        child='<article style={{${common},fontSize:${n.size},background:"$background",color:"$color"}}>{${text}}</article>';
        break;
      case 'input':
        child='<input placeholder={${text}} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'outlined_button':
        final click=n.actionTargetPageId==null?'':' onClick={() => setActiveScreen(${n.actionTargetPageId})}';
        child='<button${click} style={{${common},background:"transparent",color:"$color",border:"1px solid $background",borderRadius:${n.radius},padding:${n.padding}}}>{${text}}</button>';
        break;
      case 'text_area':
        child='<textarea placeholder={${text}} rows={4} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'search':
        child='<input type="search" placeholder={${text}} style={{${common},border:"1px solid #CBD5E1",borderRadius:999}} />';
        break;
      case 'checkbox':
      case 'switch':
        child='<label style={{${common},display:"flex",alignItems:"center",gap:10,color:"$color"}}><input type="checkbox" defaultChecked={${n.checked}} />{${text}}</label>';
        break;
      case 'slider':
        child='<input type="range" min="0" max="100" defaultValue={${(n.value*100).round()}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'dropdown':
        final options=jsonEncode(n.text.split('|'));
        child='<select style={{${common},padding:12,border:"1px solid #CBD5E1"}}>{${options}.map((option,index)=><option key={index}>{option}</option>)}</select>';
        break;
      case 'avatar':
        child='<img src={${text}} alt="" style={{width:${n.size*2},height:${n.size*2},borderRadius:"50%",objectFit:"cover"}} />';
        break;
      case 'progress':
        child='<progress max="1" value={${n.value.clamp(0.0,1.0)}} style={{${common},accentColor:"$background"}} />';
        break;
      case 'badge':
        child='<span style={{${common},display:"inline-block",background:"$background",color:"$color",borderRadius:999,padding:"5px 12px"}}>{${text}}</span>';
        break;
      case 'list_tile':
        child='<div style={{${common},display:"flex",alignItems:"center",gap:12,padding:${n.padding},borderBottom:"1px solid #E2E8F0",color:"$color"}}>● {${text}}</div>';
        break;
      case 'icon':
        child='<span style={{${common},fontSize:${n.size},color:"$color"}}>{${jsonEncode(_iconGlyph(n.text))}}</span>';
        break;
      case 'divider':
        child='<hr style={{${common},border:0,borderTop:"1px solid $color"}} />';
        break;
      default:
        child='<div style={{${common},height:${n.height==0?18:n.height}}} />';
    }
    return '<div style={{${wrapper}}}>$child</div>';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){
      final body=page.nodes.map((node)=>_reactNode(node,exportPages:all)).join('\n      ');
      return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>{${jsonEncode(page.title)}}</h2>\n      $body\n      </section>';
    }).join('\n      ');
    return '''import React from "react";
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:"100vh",margin:"0 auto",padding:24,background:"#fff",fontFamily:"Cairo, system-ui"}}><style>{`@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}`}</style>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n,{List<_BuilderPage>? exportPages}){
    final t=_esc(n.text), color=_hex(n.color), background=_hex(n.background);
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final justify=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final gap=n.spacing.toString(), padding=n.padding.toString(), radius=n.radius.toString();
    final wrapper='display:flex;justify-content:$justify;width:100%;margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(n.kind=='nav'){
      final labels=n.text.split('|');
      final items=labels.asMap().entries.map((entry){
        final page=exportPages!=null&&entry.key<exportPages.length?exportPages[entry.key]:null;
        final action=page==null?'':' @click="activeScreen = ${page.id}"';
        return '<button$action type="button" style="border:0;background:transparent;padding:8px 12px">${_esc(entry.value)}</button>';
      }).join('');
      return '<div style="$wrapper"><nav style="$common;display:flex;justify-content:space-around;background:#F8FAFC">$items</nav></div>';
    }
    String element;
    if(n.kind=='heading') element='<h1 style="$common;font-size:${n.size}px;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</h1>';
    else if(n.kind=='text') element='<p style="$common;font-size:${n.size}px;line-height:1.6;color:$color;padding:${padding}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif;margin:0">$t</p>';
    else if(n.kind=='button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action style="$common;background:$background;color:$color;border:0;border-radius:${radius}px;padding:${padding}px 20px;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</button>';
    }else if(n.kind=='image'){
      element='<img src="$t" alt="" style="$common;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${radius}px">';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px">';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid $color">';
    }else if(n.kind=='outlined_button'){
      final action=n.actionTargetPageId==null?'':' @click="activeScreen = ${n.actionTargetPageId}"';
      element='<button$action type="button" style="$common;background:transparent;color:$color;border:1px solid $background;border-radius:${radius}px;padding:${padding}px">${t}</button>';
    }else if(n.kind=='text_area'){
      element='<textarea rows="4" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${radius}px"></textarea>';
    }else if(n.kind=='search'){
      element='<input type="search" placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:999px">';
    }else if(n.kind=='checkbox'||n.kind=='switch'){
      final checked=n.checked?' checked':'';
      element='<label style="$common;display:flex;align-items:center;gap:10px;color:$color"><input type="checkbox"$checked>$t</label>';
    }else if(n.kind=='slider'){
      element='<input type="range" min="0" max="100" value="${(n.value*100).round()}" style="$common;accent-color:$background">';
    }else if(n.kind=='dropdown'){
      final options=n.text.split('|').map(_esc).toList();
      element='<select style="$common;padding:12px;border:1px solid #CBD5E1">${options.map((option)=>'<option>$option</option>').join()}</select>';
    }else if(n.kind=='avatar'){
      element='<img src="$t" alt="" style="width:${n.size*2}px;height:${n.size*2}px;border-radius:50%;object-fit:cover">';
    }else if(n.kind=='progress'){
      element='<progress max="1" value="${n.value.clamp(0.0,1.0)}" style="$common;accent-color:$background"></progress>';
    }else if(n.kind=='badge'){
      element='<span style="$common;display:inline-block;background:$background;color:$color;border-radius:999px;padding:5px 12px">${t}</span>';
    }else if(n.kind=='list_tile'){
      element='<div style="$common;display:flex;align-items:center;gap:12px;padding:${padding}px;border-bottom:1px solid #E2E8F0;color:$color">● $t</div>';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:${n.size}px;color:$color">${_esc(_iconGlyph(n.text))}</span>';
    }else if(n.kind=='spacer'){
      element='<div style="$common;height:${n.height==0?18:n.height}px"></div>';
    }else{
      element='<article style="$common;padding:${padding}px;border-radius:${radius}px;background:$background;color:$color;font-size:${n.size}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }
    return '<div style="$wrapper">$element</div>';
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map((node)=>_vueNode(node,exportPages:all)).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style>
@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:Cairo,system-ui}
button,input{font:inherit}img{display:block}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=page.nodes.where((n)=>const {'input','text_area','search'}.contains(n.kind)).map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        final t=_swiftEsc(n.text), color=_hex(n.color), bg=_hex(n.background);
        final font=_swiftEsc(n.fontFamily);
        String element;
        switch(n.kind){
          case 'heading':
            element='Text("$t").font(.custom("$font", size: ${n.size})).fontWeight(.bold).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text':
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'button':
            element=n.actionTargetPageId==null?'Button("$t") {}.buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))':'NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}()).buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            break;
          case 'image':
            if(n.text.startsWith('data:image/')){
              final encoded=n.text.split(',').last;
              element='if let data = Data(base64Encoded: "$encoded"), let image = visualImage(from: data) { image.resizable().scaledToFill().frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius})) } else { ProgressView() }';
            }else{
              element='AsyncImage(url: URL(string: "$t")) { phase in if let image = phase.image { image.resizable().scaledToFill() } else { ProgressView() } }.frame(height: ${n.height==0?160:n.height}).clipped().clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
            }
            break;
          case 'input':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            element='Button("$t") { ${action} }.buttonStyle(.bordered).tint(Color(hex: "$bg")).foregroundColor(Color(hex: "$color"))';
            break;
          case 'text_area':
            element='TextEditor(text: \$input${n.id}).frame(minHeight: 90).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "$bg")))';
            break;
          case 'search':
            element='TextField("$t", text: \$input${n.id}).textFieldStyle(.roundedBorder)';
            break;
          case 'checkbox':
          case 'switch':
            element='Toggle("$t", isOn: .constant(${n.checked}))';
            break;
          case 'slider':
            element='Slider(value: .constant(${n.value.clamp(0.0,1.0)}), in: 0...1)';
            break;
          case 'dropdown':
            final options=n.text.split('|').map(_swiftEsc).toList();
            final first=options.isEmpty?'':options.first;
            element='Menu("$first") { ${options.map((option)=>'Button("$option") {}').join(' ')} }';
            break;
          case 'avatar':
            element='AsyncImage(url: URL(string: "$t")) { image in image.resizable().scaledToFill() } placeholder: { ProgressView() }.frame(width: ${n.size*2}, height: ${n.size*2}).clipShape(Circle())';
            break;
          case 'progress':
            element='ProgressView(value: ${n.value.clamp(0.0,1.0)}).tint(Color(hex: "$bg"))';
            break;
          case 'badge':
            element='Text("$t").font(.custom("$font", size: ${n.size})).padding(.horizontal, 12).padding(.vertical, 5).background(Color(hex: "$bg")).foregroundColor(Color(hex: "$color")).clipShape(Capsule())';
            break;
          case 'list_tile':
            element='Label("$t", systemImage: "tag").foregroundColor(Color(hex: "$color"))';
            break;
          case 'divider':
            element='Rectangle().fill(Color(hex: "$color")).frame(height: 1)';
            break;
          case 'nav':
            final labels=n.text.split('|');
            final links=labels.asMap().entries.map((entry){
              final target=entry.key<all.length?all[entry.key]:null;
              return target==null?'Text("${_swiftEsc(entry.value)}")':'NavigationLink("${_swiftEsc(entry.value)}", destination: VisualScreen${target.id}())';
            }).join(' , ');
            element='HStack(spacing: 12) { $links }.frame(maxWidth: .infinity).padding(8).background(Color(hex: "#F8FAFC"))';
            break;
          case 'icon':
            element='Image(systemName: "${_swiftIconName(n.text)}").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$color"))';
            break;
          case 'spacer':
            element='Color.clear.frame(height: ${n.height==0?18:n.height})';
            break;
          default:
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color")).padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
        final alignment=n.alignment=='start'?'.leading':n.alignment=='end'?'.trailing':n.alignment=='center'?'.center':'.leading';
        final width=n.width>0?'.frame(width: ${n.width}, alignment: $alignment)':n.alignment=='stretch'?'.frame(maxWidth: .infinity, alignment: $alignment)':' .fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: $alignment)';
        return '            Group { $element }.padding(.vertical, ${n.spacing}).padding(${n.padding})$width';
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
$inputState
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
$body
            }
            .padding()
            .frame(maxWidth: 768)
        }
        .frame(maxWidth: .infinity)
        .environment(\\.layoutDirection, .rightToLeft)
        .navigationTitle("${_swiftEsc(page.title)}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
import CoreText
func registerVisualBuilderFont() {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    #else
    let bundle = Bundle.main
    #endif
    if let url = bundle.url(forResource: "Cairo", withExtension: "ttf") {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
#if os(macOS)
import AppKit
private func visualImage(from data: Data) -> Image? {
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
}
#elseif canImport(UIKit)
import UIKit
private func visualImage(from data: Data) -> Image? {
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
}
#endif
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
#if os(macOS)
@main
struct VisualApp: App {
    init() { registerVisualBuilderFont() }
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
#endif
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final inputs=all.expand((page)=>page.nodes).where((n)=>const {'input','text_area','search'}.contains(n.kind))
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final common='Modifier${width}.padding(${n.padding}.dp)';
        switch(n.kind){
          case 'heading':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'text':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Button(onClick = { $action }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = ButtonDefaults.buttonColors(containerColor = Color($background), contentColor = Color($color))) { Text("$text", fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
          case 'image':
            final image=n.text.startsWith('data:image/')
              ? 'Image(bitmap = BitmapFactory.decodeByteArray(Base64.decode("${n.text.split(',').last}", Base64.DEFAULT), 0, Base64.decode("${n.text.split(',').last}", Base64.DEFAULT).size).asImageBitmap(), contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)'
              : 'AsyncImage(model = "$text", contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { $image }';
          case 'input':
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, modifier = $common) }';
          case 'outlined_button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { OutlinedButton(onClick = { ${action} }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp)) { Text("$text") } }';
          case 'text_area':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, minLines = 3, maxLines = 5, modifier = $common)';
          case 'search':
            return '            OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, placeholder = { Text("$text") }, leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) }, singleLine = true, modifier = $common)';
          case 'checkbox':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(checked = ${n.checked}, onCheckedChange = null); Text("$text") }';
          case 'switch':
            return '            Row(verticalAlignment = Alignment.CenterVertically) { Text("$text", modifier = Modifier.weight(1f)); Switch(checked = ${n.checked}, onCheckedChange = null) }';
          case 'slider':
            return '            Slider(value = ${n.value.clamp(0.0,1.0)}f, onValueChange = { })';
          case 'dropdown':
            final options=n.text.split('|').map(_kotlinEsc).toList();
            final menuItems=options.map((option)=>'DropdownMenuItem(text = { Text("$option") }, onClick = { expanded = false })').join('; ');
            return '            Box { var expanded by remember { mutableStateOf(false) }; TextButton(onClick = { expanded = true }) { Text("$text ▾") }; DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) { $menuItems } }';
          case 'avatar':
            return '            AsyncImage(model = "$text", contentDescription = null, modifier = Modifier.size(${n.size*2}.dp).clip(CircleShape), contentScale = ContentScale.Crop)';
          case 'progress':
            return '            LinearProgressIndicator(progress = { ${n.value.clamp(0.0,1.0)}f }, modifier = Modifier.fillMaxWidth())';
          case 'badge':
            return '            AssistChip(onClick = { }, label = { Text("$text") })';
          case 'list_tile':
            return '            ListItem(headlineContent = { Text("$text") }, leadingContent = { Icon(Icons.Default.Label, contentDescription = null) })';
          case 'divider':
            return '            HorizontalDivider(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), color = Color($color))';
          case 'nav':
            final labels=n.text.split('|');
            final buttons=labels.asMap().entries.map((entry){
              final page=entry.key<all.length?all[entry.key]:null;
              final action=page==null?'':'activeScreen = ${page.id}';
              return 'Button(onClick = { $action }) { Text("${_kotlinEsc(entry.value)}") }';
            }).join('; ');
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = Arrangement.SpaceEvenly) { $buttons }';
          case 'icon':
            return '            Text("${_kotlinEsc(_iconGlyph(n.text))}", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color)))';
          case 'spacer':
            return '            Spacer(modifier = Modifier.height(${n.height==0?18:n.height}.dp).padding(vertical = ${n.spacing}.dp))';
          default:
            return '            Row(modifier = Modifier.fillMaxWidth().padding(vertical = ${n.spacing}.dp), horizontalArrangement = $horizontal) { Card(modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($background))) { Text("$text", modifier = Modifier.padding(${n.padding}.dp), color = Color($color), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
        }
      }).join('\n');
      return '                ${page.id} -> {\n                    Text("${_kotlinEsc(page.title)}", style = MaterialTheme.typography.titleLarge)\n$body\n                }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.Image
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Label
import androidx.compose.material.icons.filled.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
$inputs
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
      Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
            }
        }
      }
    }
}
''';
  }
  String _generate()=>switch(target){0=>_flutterCode(),1=>_htmlCode(),2=>_reactCode(),3=>_vueCode(),4=>_swiftCode(),_=>_composeCode()};
  Map<String,String> _projectFiles(){
    final source=_generate();
    switch(target){
      case 0:return {
        'pubspec.yaml': '''name: visual_app
description: Generated by Bisho IDE Visual Builder
publish_to: none
version: 1.0.0+1
environment:
  sdk: ">=3.3.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
  fonts:
    - family: Cairo
      fonts:
        - asset: assets/fonts/Cairo.ttf
  assets:
    - assets/fonts/Cairo.ttf
''',
        'README.md': '''# Flutter visual app

Run `flutter pub get`, then `flutter run`. For a browser build, run `flutter build web`. Main entry: `lib/main.dart`; web bootstrap: `web/index.html`. The Cairo Arabic font is bundled locally in `assets/fonts/`.
''',
        'web/index.html': '''<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta http-equiv="X-UA-Compatible" content="IE=Edge">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="Generated with Bisho IDE Visual Builder">
  <meta name="theme-color" content="#2563EB">
  <title>Visual App</title>
  <link rel="manifest" href="manifest.json">
</head>
<body>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
''',
        'web/manifest.json': jsonEncode({
          'name': 'Bisho Visual App',
          'short_name': 'Visual App',
          'start_url': '.',
          'display': 'standalone',
          'background_color': '#FFFFFF',
          'theme_color': '#2563EB',
          'description': 'Generated with Bisho IDE Visual Builder',
        }),
        'lib/main.dart':source,
      };
      case 1:return {
        'README.md':'# HTML visual app\n\nOpen `index.html` in a modern browser. The generated page is responsive, uses right-to-left layout, and loads the bundled Cairo Arabic font from `fonts/`.\n',
        'index.html':source,
      };
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title><style>@font-face{font-family:Cairo;src:url('/fonts/Cairo.ttf') format('truetype');font-weight:200 1000;font-display:swap}body{font-family:Cairo,system-ui}</style></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
        'README.md':'# React visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
        'README.md':'# Vue 3 visual app\n\nInstall Node.js 20 or newer, then run `npm install` and `npm run dev`. Use `npm run build` to create the production site in `dist/`. The Cairo Arabic font is bundled in `public/fonts/`.\n',
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp", resources: [.process("Resources")])])
''',
        'README.md':'''# SwiftUI visual app

Open `Package.swift` on macOS to run the generated SwiftUI app. Cairo is bundled in `Sources/VisualApp/Resources/Cairo.ttf` and registered at launch. For iOS, add `VisualScreen.swift` and the `Resources/Cairo.ttf` font to your Xcode App target, then call `registerVisualBuilderFont()` from the app initializer and use the first generated VisualScreen<ID> view as the root view.
''',
        'Sources/VisualApp/VisualScreen.swift':source,
      };
      default:return {
        'settings.gradle.kts':'''pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "BishoVisualApp"
include(":app")
''',
        'build.gradle.kts':'''plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}
''',
        'gradle.properties':'''android.useAndroidX=true
kotlin.code.style=official
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
''',
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("io.coil-kt:coil-compose:2.7.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
        'README.md':'# Jetpack Compose visual app\n\nOpen this folder in Android Studio and allow Gradle sync to finish. Run the `app` configuration on an Android device or emulator. Build a debug APK with `./gradlew assembleDebug`. Cairo is bundled as `app/src/main/res/font/cairo.ttf`.\n',
        'app/src/main/java/com/example/visualapp/MainActivity.kt':'''package com.example.visualapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { VisualScreen() } }
    }
}
''',
        'app/src/main/java/com/example/visualapp/VisualScreen.kt':source,
      };
    }
  }
  List<String> _designIssues() {
    _syncActivePage();
    final issues=<String>[];
    final pageIds=pages.map((page)=>page.id).toList();
    if(pageIds.toSet().length!=pageIds.length) {
      issues.add('توجد معرفات مكررة للشاشات؛ أعد إنشاء الشاشات المتأثرة.');
    }
    final names=<String>{};
    for(final page in pages) {
      final title=page.title.trim();
      if(title.isEmpty) {
        issues.add('هناك شاشة بلا اسم.');
      } else if(!names.add(title.toLowerCase())) {
        issues.add('اسم الشاشة "${title}" مكرر؛ استخدم أسماء مختلفة لتسهيل التنقل.');
      }
      if(page.nodes.isEmpty) {
        issues.add('الشاشة "${title}" فارغة؛ أضف إليها عناصر قبل التصدير.');
      }
    }
    final validPageIds=pageIds.toSet();
    final nodeIds=<int>{};
    for(final page in pages) {
      for(final node in page.nodes) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(VisualComponentCatalog.byKind(node.kind)==null) {
          issues.add('العنصر "${node.text}" يستخدم نوعاً غير مدعوم.');
        }
        if(const {'heading','text','button','card','input'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد عنصر بلا محتوى في "${page.title}".');
        }
        if((node.kind=='image'||node.kind=='avatar')&&node.text.trim().isEmpty) {
          issues.add('توجد صورة بلا رابط أو بيانات في "${page.title}".');
        }
        if(node.actionTargetPageId!=null&&!validPageIds.contains(node.actionTargetPageId)) {
          issues.add('يوجد زر في "${page.title}" يشير إلى شاشة غير موجودة.');
        }
        if(!node.value.isFinite||node.value<0||node.value>1) {
          issues.add('قيمة المكوّن "${node.text}" يجب أن تكون بين 0 و1.');
        }
        if(node.kind=='dropdown'&&node.text.split('|').where((option)=>option.trim().isNotEmpty).isEmpty) {
          issues.add('قائمة الاختيار في "${page.title}" تحتاج خياراً واحداً على الأقل.');
        }
        if(const {'heading','text','button','outlined_button','card','input','text_area','search','checkbox','switch','slider','dropdown','badge','list_tile'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد مكوّن بلا محتوى في "${page.title}".');
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
      }
    }
    return issues;
  }

  Future<void> _showDesignReport() async {
    final issues=_designIssues();
    if(!mounted)return;
    await showDialog<void>(
      context:context,
      builder:(dialogContext)=>AlertDialog(
        title:Row(children:[
          Icon(issues.isEmpty?Icons.verified_rounded:Icons.rule_rounded,color:issues.isEmpty?Colors.green:Colors.orange),
          const SizedBox(width:9),
          Expanded(child:Text(issues.isEmpty?'فحص التصميم: سليم':'فحص التصميم: ${issues.length} ملاحظات')),
        ]),
        content:SizedBox(
          width:420,
          child:issues.isEmpty
            ?const Text('لم نعثر على مشكلات بنيوية. يمكنك متابعة توليد المشروع. تذكّر مراجعة الصور والنصوص داخل المعاينة.')
            :SingleChildScrollView(child:Column(
              mainAxisSize:MainAxisSize.min,
              crossAxisAlignment:CrossAxisAlignment.start,
              children:issues.map((issue)=>Padding(
                padding:const EdgeInsets.only(bottom:10),
                child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  const Icon(Icons.warning_amber_rounded,color:Colors.orange,size:18),
                  const SizedBox(width:8),
                  Expanded(child:Text(issue,style:const TextStyle(fontSize:13))),
                ]),
              )).toList(),
            )),
        ),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      ),
    );
  }

  String get _exportedFontPath=>switch(target){
    0=>'assets/fonts/Cairo.ttf',
    1=>'fonts/Cairo.ttf',
    2||3=>'public/fonts/Cairo.ttf',
    4=>'Sources/VisualApp/Resources/Cairo.ttf',
    _=>'app/src/main/res/font/cairo.ttf',
  };
  List<String> _exportArtifactIssues(Map<String,String> files,Map<String,Uint8List> binaryFiles) {
    final issues=<String>[];
    final requiredFiles=switch(target){
      0=>const ['pubspec.yaml','lib/main.dart','web/index.html','web/manifest.json'],
      1=>const ['index.html'],
      2=>const ['package.json','index.html','src/main.jsx','src/App.jsx','vite.config.js'],
      3=>const ['package.json','index.html','src/main.js','src/App.vue','vite.config.js'],
      4=>const ['Package.swift','Sources/VisualApp/VisualScreen.swift'],
      _=>const ['settings.gradle.kts','build.gradle.kts','app/build.gradle.kts','app/src/main/AndroidManifest.xml','app/src/main/java/com/example/visualapp/MainActivity.kt','app/src/main/java/com/example/visualapp/VisualScreen.kt'],
    };
    for(final path in [...files.keys,...binaryFiles.keys]){
      final parts=path.split('/');
      if(path.trim().isEmpty||path.startsWith('/')||parts.any((part)=>part.isEmpty||part=='.'||part=='..')){
        issues.add('مسار ملف غير آمن أو غير صالح: $path');
      }
      if(files.containsKey(path)&&binaryFiles.containsKey(path)){
        issues.add('يوجد تعارض بين ملف نصي وثنائي: $path');
      }
    }
    for(final path in requiredFiles){
      if(!files.containsKey(path)||files[path]!.trim().isEmpty){
        issues.add('ملف أساسي مفقود أو فارغ: $path');
      }
    }
    if(!files.containsKey(fileName)||files[fileName]!.trim().isEmpty){
      issues.add('ملف نقطة الدخول غير موجود: $fileName');
    }
    final font=binaryFiles[_exportedFontPath];
    if(font==null||font.length<4){
      issues.add('ملف خط Cairo غير موجود أو تالف.');
    }else{
      final signature=font.sublist(0,4);
      final validFont=signature[0]==0&&signature[1]==1&&signature[2]==0&&signature[3]==0||
        String.fromCharCodes(signature)=='OTTO'||
        String.fromCharCodes(signature)=='true';
      if(!validFont)issues.add('ترويسة ملف خط Cairo غير صالحة.');
    }
    if(!binaryFiles.containsKey('LICENSES/Cairo-OFL.txt')||binaryFiles['LICENSES/Cairo-OFL.txt']!.isEmpty){
      issues.add('ملف ترخيص خط Cairo مفقود.');
    }
    return issues;
  }

  Future<void> _export() async {
    try{
      final designIssues=_designIssues();
      if(designIssues.isNotEmpty){
        await _showDesignReport();
        return;
      }
      final fontData=await DefaultAssetBundle.of(context).load('assets/fonts/Cairo.ttf');
      final licenseData=await DefaultAssetBundle.of(context).load('assets/fonts/OFL.txt');
      final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
      final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
      final files=_projectFiles();
      final binaryFiles=<String,Uint8List>{
        _exportedFontPath:fontBytes,
        'LICENSES/Cairo-OFL.txt':licenseBytes,
      };
      final issues=_exportArtifactIssues(files,binaryFiles);
      if(issues.isNotEmpty){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('أوقف التصدير: ${issues.join(' • ')}')));
        return;
      }
      final result=VisualBuilderExport(
        fileName:fileName,
        language:language,
        source:files[fileName]!,
        files:Map<String,String>.unmodifiable(files),
        binaryFiles:Map<String,Uint8List>.unmodifiable(binaryFiles),
      );
      final callback=widget.onExport;
      if(callback!=null){callback(result);return;}
      if(mounted)Navigator.of(context).pop(result);
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر توليد المشروع بأمان: $error')));
    }
  }

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:Material(color:Colors.transparent,child:child));
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    final template=VisualTemplateCatalog.byKey(key);
    if(template==null)return;
    _snapshot();
    setState((){
      nodes
        ..clear()
        ..addAll(template.elements.map((element)=>_addModel(element.kind,element.text)));
      selectedId=nodes.isEmpty?null:nodes.first.id;
      selectedIds.clear();
      screenTitle=template.screenTitle;
    });
    _syncActivePage();
  }

  void _applyMultiScreenTemplate(String key){
    _snapshot();
    _syncActivePage();
    final homeId=nextPageId++, catalogId=nextPageId++, profileId=nextPageId++;
    List<_Node> make(List<(String,String)> specs)=>specs.map((e)=>_addModel(e.$1,e.$2)).toList();
    late final _BuilderPage home, catalog, profile;
    if(key=='app_store'){
      final homeNodes=make([('heading','متجري'),('text','اكتشف منتجات مختارة بعناية'),('image','https://picsum.photos/640/280'),('button','تصفح المنتجات'),('button','حسابي')]);
      homeNodes[3].actionTargetPageId=catalogId;homeNodes[4].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','المنتجات'),('card','منتج مميز · 49 ر.س'),('card','منتج جديد · 79 ر.س'),('button','العودة للرئيسية')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','حسابي'),('text','بيانات العميل والطلبات والعناوين'),('button','العودة للتسوق')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'الرئيسية',homeNodes);catalog=_BuilderPage(catalogId,'المنتجات',catalogNodes);profile=_BuilderPage(profileId,'حسابي',profileNodes);
    }else{
      final homeNodes=make([('heading','لوحة التحكم'),('card','ملخص الأداء'),('button','التقارير'),('button','الإعدادات')]);homeNodes[2].actionTargetPageId=catalogId;homeNodes[3].actionTargetPageId=profileId;
      final catalogNodes=make([('heading','التقارير'),('card','المبيعات هذا الشهر'),('card','الطلبات المكتملة'),('button','العودة للوحة التحكم')]);catalogNodes.last.actionTargetPageId=homeId;
      final profileNodes=make([('heading','الإعدادات'),('text','إعدادات الحساب والتطبيق'),('button','العودة للوحة التحكم')]);profileNodes.last.actionTargetPageId=homeId;
      home=_BuilderPage(homeId,'لوحة التحكم',homeNodes);catalog=_BuilderPage(catalogId,'التقارير',catalogNodes);profile=_BuilderPage(profileId,'الإعدادات',profileNodes);
    }
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>[for(final template in VisualTemplateCatalog.definitions) PopupMenuItem(value:template.key,child:Text(template.title)),const PopupMenuDivider(),const PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),const PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'إدارة متغيرات التطبيق',onPressed:_manageVariables,icon:const Icon(Icons.data_object,color:cyan)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    IconButton(tooltip:'حفظ الشاشة كقالب',onPressed:_saveAsTemplate,icon:const Icon(Icons.bookmark_add_outlined,color:cyan)),
    IconButton(tooltip:'إدراج قالب محفوظ',onPressed:_loadSavedTemplate,icon:const Icon(Icons.bookmarks_outlined,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    final categories=VisualComponentCatalog.categories;
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            for(final category in categories)
              Padding(
                padding:const EdgeInsetsDirectional.only(end:12),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Padding(padding:const EdgeInsets.only(bottom:5),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                  Row(children:[
                    for(final item in VisualComponentCatalog.inCategory(category))
                      Padding(padding:const EdgeInsetsDirectional.only(end:7),child:_paletteItem(item.kind,item.icon,item.label)),
                  ]),
                ]),
              ),
          ]),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('مكتبة المكونات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView(
        children:[
          for(final category in categories)
            Padding(
              padding:const EdgeInsets.only(bottom:12),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Padding(padding:const EdgeInsets.only(bottom:6),child:Text(category,style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800))),
                Wrap(spacing:6,runSpacing:6,children:[
                  for(final item in VisualComponentCatalog.inCategory(category))
                    _paletteItem(item.kind,item.icon,item.label),
                ]),
              ]),
            ),
        ],
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
    ]));
  }
  GlobalKey _measurementKeyFor(int id)=>_previewMeasurementKeys.putIfAbsent(id,()=>GlobalKey());

  void _measureNode(_Node node){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      final render=_previewMeasurementKeys[node.id]?.currentContext?.findRenderObject();
      if(render is! RenderBox||!render.hasSize)return;
      final size=render.size;
      if(_measuredNodeSizes[node.id]==size)return;
      setState(()=>_measuredNodeSizes[node.id]=size);
    });
  }

  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    _measureNode(n);
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>nodes.where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}});
  }

  void _distributeSelectedVertically(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.01))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}});
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
    });
  }

  void _moveSelectedGroupLayer({required bool forward}){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    final reordered=List<_Node>.from(nodes);
    var changed=false;
    if(forward){
      for(var i=reordered.length-2;i>=0;i--){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i+1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i+1,item);
          changed=true;
        }
      }
    }else{
      for(var i=1;i<reordered.length;i++){
        if(ids.contains(reordered[i].id)&&!ids.contains(reordered[i-1].id)){
          final item=reordered.removeAt(i);
          reordered.insert(i-1,item);
          changed=true;
        }
      }
    }
    if(!changed)return;
    _snapshot();
    setState((){
      nodes..clear()..addAll(reordered);
    });
  }

  void _duplicateSelected(){
    final chosen=nodes.where((node)=>selectedIds.contains(node.id)).toList();
    final source=chosen.isEmpty?nodes.where((node)=>node.id==selectedId).toList():chosen;
    if(source.isEmpty)return;
    final lastIndex=nodes.indexWhere((node)=>node.id==source.last.id);
    _snapshot();
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,checked:node.checked,value:node.value,eventFlow:List<VisualFlowStep>.from(node.eventFlow))..actionTargetPageId=node.actionTargetPageId;
      return copy;
    }).toList();
    setState((){
      nodes.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
    });
  }

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
    _measureNode(n);
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(_resolvedText(n),style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_resolvedText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(_resolvedText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextFormField(key:ValueKey('visual_preview_input_${n.id}'),enabled:interactivePreview,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'outlined_button':child=OutlinedButton(onPressed:interactivePreview?()=>_runNodeAction(n):null,child:Text(_resolvedText(n)));break;
      case 'text_area':child=TextFormField(key:ValueKey('visual_preview_text_area_${n.id}'),enabled:interactivePreview,maxLines:4,initialValue:_previewInputValues[n.id]??'',onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'search':child=TextField(enabled:interactivePreview,controller:TextEditingController(text:_previewInputValues[n.id]??'')..selection=TextSelection.collapsed(offset:(_previewInputValues[n.id]??'').length),onChanged:(value)=>setState(()=>_previewInputValues[n.id]=value),decoration:InputDecoration(hintText:_resolvedText(n),prefixIcon:const Icon(Icons.search),border:OutlineInputBorder(borderRadius:BorderRadius.circular(30))));break;
      case 'checkbox':final checkboxVariable=n.actionVariable;final checkboxValue=checkboxVariable==null?null:variables.booleanValue(checkboxVariable);child=Material(color:Colors.transparent,child:CheckboxListTile(key:ValueKey('visual_preview_checkbox_${n.id}'),value:checkboxValue??n.checked,onChanged:!interactivePreview?null:(value){if(checkboxVariable!=null){_snapshot();variables.setValue(checkboxVariable,value??false);}setState(()=>n.checked=value??false);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'switch':final switchVariable=n.actionVariable;final switchValue=switchVariable==null?null:variables.booleanValue(switchVariable);child=Material(color:Colors.transparent,child:SwitchListTile(key:ValueKey('visual_preview_switch_${n.id}'),value:switchValue??n.checked,onChanged:!interactivePreview?null:(value){if(switchVariable!=null){_snapshot();variables.setValue(switchVariable,value);}setState(()=>n.checked=value);},title:Text(_resolvedText(n)),contentPadding:EdgeInsets.zero));break;
      case 'slider':child=Slider(key:ValueKey('visual_preview_slider_${n.id}'),value:n.value.clamp(0.0,1.0).toDouble(),onChanged:interactivePreview?(value)=>setState(()=>n.value=value):null);break;
      case 'dropdown':final options=n.text.split('|').where((option)=>option.trim().isNotEmpty).toList();final selectedOption=_previewDropdownValues[n.id]??(options.isEmpty?null:options.first);child=DropdownButton<String>(key:ValueKey('visual_preview_dropdown_${n.id}'),value:options.contains(selectedOption)?selectedOption:null,items:options.map((option)=>DropdownMenuItem(value:option,child:Text(option))).toList(),onChanged:interactivePreview?(value){if(value!=null)setState(()=>_previewDropdownValues[n.id]=value);}:null);break;
      case 'avatar':child=CircleAvatar(radius:n.size,backgroundImage:NetworkImage(n.text),onBackgroundImageError:(_,__){} );break;
      case 'progress':child=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_resolvedText(n),style:TextStyle(color:c,fontSize:11)),LinearProgressIndicator(value:n.value,color:Color(n.background))]);break;
      case 'badge':child=Chip(label:Text(_resolvedText(n)),backgroundColor:Color(n.background),labelStyle:TextStyle(color:c));break;
      case 'list_tile':child=Material(color:Colors.transparent,child:ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.label_outline,color:c),title:Text(_resolvedText(n))));break;
      case 'icon':child=Icon(_iconData(n.text),color:c,size:n.size);break;
      case 'spacer':child=SizedBox(height:n.height==0?18:n.height);break;
      case 'divider':child=Divider(color:c);break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return Visibility(visible:_nodeVisible(n),maintainState:true,child:GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:interactivePreview?null:()=>_toggleGroupNode(n),onTap:interactivePreview?null:()=>_selectNode(n),child:Container(key:_measurementKeyFor(n.id),margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:n.kind=='list_tile'?null:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )]))));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),IconButton(key:const ValueKey('visual_builder_toggle_interactive_preview'),tooltip:interactivePreview?'إيقاف المعاينة التفاعلية':'تشغيل المعاينة التفاعلية',onPressed:()=>setState(()=>interactivePreview=!interactivePreview),icon:Icon(interactivePreview?Icons.touch_app:Icons.touch_app_outlined,color:interactivePreview?Colors.greenAccent:Colors.white54,size:18)),IconButton(tooltip:'إظهار القياسات',onPressed:()=>setState(()=>showMeasurements=!showMeasurements),icon:Icon(Icons.straighten,color:showMeasurements?cyan:Colors.white38,size:18)),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    if(showMeasurements)Padding(padding:const EdgeInsetsDirectional.only(start:12,end:12,bottom:5),child:Align(alignment:AlignmentDirectional.centerStart,child:Text(selected==null?'حدد عنصراً لعرض قياساته':'المقاس الفعلي: ${_measuredNodeSizes[selected!.id]?.width.round()??'—'} × ${_measuredNodeSizes[selected!.id]?.height.round()??'—'} px  ·  العرض المحدد: ${selected!.width<=0?'تلقائي':'${selected!.width.round()} px'}  ·  الهامش: ${selected!.spacing.round()} px  ·  الحشو: ${selected!.padding.round()} px',key:const ValueKey('visual_builder_measurement_readout'),style:const TextStyle(color:cyan,fontSize:9,fontWeight:FontWeight.w700)))),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(13,12,13,20),
        buildDefaultDragHandles:false,
        onReorder:(oldIndex,newIndex){
          if(newIndex>oldIndex)newIndex--;
          if(oldIndex==newIndex)return;
          _snapshot();
          setState((){
            final moving=nodes.removeAt(oldIndex);
            nodes.insert(newIndex.clamp(0,nodes.length).toInt(),moving);
          });
        },
        children:[
          for(var index=0;index<nodes.length;index++)
            KeyedSubtree(
              key:ValueKey('visual_builder_node_${nodes[index].id}'),
              child:_previewNode(nodes[index],index:index),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _groupTools(){
    if(selectedIds.length<2)return const SizedBox.shrink();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('أدوات المجموعة · ${selectedIds.length} عناصر',style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
      const SizedBox(height:5),
      Wrap(spacing:5,runSpacing:5,children:[
        for(final option in const [('بداية','start'),('توسيط','center'),('نهاية','end')])
          OutlinedButton(onPressed:()=>_alignSelected(option.$2),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5)),child:Text(option.$1,style:const TextStyle(fontSize:10))),
        OutlinedButton.icon(onPressed:_distributeSelectedVertically,icon:const Icon(Icons.vertical_distribute,size:14),label:const Text('توزيع عمودي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:InputDecoration(labelText:n.kind=='dropdown'?'الخيارات (افصل بينها |)':(n.kind=='image'||n.kind=='avatar')?'رابط الصورة':n.kind=='icon'?'اسم الأيقونة (home/search/heart/cart/settings/mail/check/star)':'النص أو العنوان',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),_bindingControls(n),const SizedBox(height:8),if(n.kind=='checkbox'||n.kind=='switch')CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('الحالة',style:TextStyle(color:Colors.white70,fontSize:10)),value:n.checked,onChanged:(v){_snapshot();setState(()=>n.checked=v??false);}),if(n.kind=='slider'||n.kind=='progress')_slider('القيمة',n.value*100,0,100,(v)=>setState(()=>n.value=v/100)),_slider(n.kind=='avatar'?'قطر الصورة':'حجم الخط',n.size,10,120,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),if(n.kind=='spacer')_slider('ارتفاع المسافة',n.height==0?18:n.height,0,400,(v)=>setState(()=>n.height=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button'||n.kind=='outlined_button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
  ]));}
  Future<void> _pickImage() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final file=result.files.first;
    final bytes=file.bytes;
    if(bytes==null||bytes.isEmpty)return;
    if(bytes.length>3*1024*1024){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حجم الصورة أكبر من 3 ميغابايت. اختر صورة أصغر لتجنب استهلاك الذاكرة.')));
      return;
    }
    final convert=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('استخراج النصوص OCR'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _extractTextWithOcr(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _extractTextWithOcr(Uint8List bytes) async {
    if(_isRecognizingImage)return;
    setState(()=>_isRecognizingImage=true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content:Text('جاري استخراج النصوص العربية باستخدام Tesseract OCR...')),
    );
    String? temporaryPath;
    try {
      final temporaryDirectory=await getTemporaryDirectory();
      temporaryPath='${temporaryDirectory.path}/bisho_visual_ocr_${DateTime.now().microsecondsSinceEpoch}.png';
      await File(temporaryPath).writeAsBytes(bytes,flush:true);
      final recognized=await TesseractOcr.extractText(
        temporaryPath,
        config:OCRConfig(
          language:'ara',
          engine:OCREngine.tesseract,
          options:{
            'preserve_interword_spaces':'1',
            'tessedit_pageseg_mode':'6',
          },
        ),
      );
      if(!mounted)return;
      final normalized=recognized.replaceAll('\r\n','\n').replaceAll('\r','\n').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('\n').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','النص المستخرج من الصورة',size:22));
        for(final line in lines){
          nodes.add(_addModel('text',line,color:0xFF334155,size:15));
        }
        selectedId=nodes.length>1?nodes[1].id:nodes.first.id;
        selectedIds.clear();
        screenTitle='نص مستخرج بتقنية OCR';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('اكتمل OCR الحقيقي: تم استخراج ${lines.length} سطراً عربياً. يمكنك تعديل النصوص الآن.')),
      );
    } catch(error) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('تعذر تشغيل OCR: ${error.toString().replaceFirst('Exception: ','')}')),
        );
      }
    } finally {
      if(temporaryPath!=null){
        try{await File(temporaryPath).delete();}catch(_){}
      }
      if(mounted)setState(()=>_isRecognizingImage=false);
    }
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ التصميم محلياً على الجهاز.')));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      final saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
      final savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        variables.replaceFromJson(data['variables']);
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>p.nodes).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        selectedId=nodes.isEmpty?null:nodes.first.id;
        selectedIds.clear();
        
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final name=await _requestText(
      title:'حفظ كمكوّن قابل لإعادة الاستخدام',
      initialValue:'',
      label:'اسم المكوّن',
      hint:'بطاقة المنتج',
      confirmLabel:'حفظ',
    );
    if(!mounted||name==null||name.isEmpty)return;
    final chosen=selectedIds.isEmpty?nodes.where((n)=>n.id==selectedId).toList():nodes.where((n)=>selectedIds.contains(n.id)).toList();
    if(chosen.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أو أكثر بالضغط المطوّل أولاً.')));return;}
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList(),'variables':variables.toJson()});
    await prefs.setString('bisho_visual_builder_widgets',jsonEncode(all));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ "$name" كمكوّن.')));
  }

  Future<void> _loadCustomWidget() async {
    final prefs=await SharedPreferences.getInstance();
    final all=jsonDecode(prefs.getString('bisho_visual_builder_widgets')??'[]') as List<dynamic>;
    if(all.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم تحفظ أي مكوّن بعد. اضغط مطولاً لتحديد مجموعة ثم احفظها.')));return;}
    final choice=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('المكونات المحفوظة'),
      children:all.map((entry)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    final savedVariables=VisualVariableStore()..replaceFromJson(choice['variables']);
    _snapshot();
    setState((){
      for(final variable in savedVariables.values){if(!variables.contains(variable.name))variables.add(variable.name,variable.type,initialValue:variable.value);}
      for(final old in saved){
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,checked:n.checked,value:n.value,textBinding:n.textBinding,visibilityBinding:n.visibilityBinding,actionVariable:n.actionVariable,actionValue:n.actionValue)..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
  }

  Future<void> _saveAsTemplate() async {
    final name=await _requestText(
      title:'حفظ الشاشة كقالب',
      initialValue:screenTitle,
      label:'اسم القالب',
      hint:'صفحة تفاصيل المنتج',
      confirmLabel:'حفظ القالب',
    );
    if(!mounted||name==null||name.trim().isEmpty)return;
    _syncActivePage();
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    saved.removeWhere((entry)=>(entry as Map)['name']?.toString()==name.trim());
    saved.add({
      'name':name.trim(),
      'screenTitle':screenTitle,
      'nodes':nodes.map((node)=>node.toJson()).toList(),
      'variables':variables.toJson(),
    });
    await prefs.setString('bisho_visual_builder_saved_templates',jsonEncode(saved));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم حفظ القالب "$name".')));
  }

  Future<void> _loadSavedTemplate() async {
    final prefs=await SharedPreferences.getInstance();
    final saved=jsonDecode(prefs.getString('bisho_visual_builder_saved_templates')??'[]') as List<dynamic>;
    if(saved.isEmpty){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد قوالب محفوظة بعد.')));
      return;
    }
    final choice=await showDialog<Map<String,dynamic>>(
      context:context,
      builder:(dialogContext)=>SimpleDialog(
        title:const Text('القوالب المحفوظة'),
        children:saved.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.pop(dialogContext,Map<String,dynamic>.from(entry)),
          child:Text((entry as Map)['name']?.toString()??'قالب محفوظ'),
        )).toList(),
      ),
    );
    if(!mounted||choice==null)return;
    final restored=(choice['nodes'] as List<dynamic>)
      .map((entry)=>_Node.fromJson(Map<String,dynamic>.from(entry)))
      .where((node)=>VisualComponentCatalog.byKind(node.kind)!=null)
      .toList();
    if(restored.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القالب لا يحتوي مكونات صالحة.')));
      return;
    }
    _snapshot();
    setState((){
      variables.replaceFromJson(choice['variables']);
      nodes
        ..clear()
        ..addAll(restored.map((node)=>_Node(
          nextId++,node.kind,node.text,
          color:node.color,background:node.background,size:node.size,
          padding:node.padding,radius:node.radius,height:node.height,
          width:node.width,spacing:node.spacing,alignment:node.alignment,
          fontFamily:node.fontFamily,checked:node.checked,value:node.value,
          textBinding:node.textBinding,visibilityBinding:node.visibilityBinding,actionVariable:node.actionVariable,actionValue:node.actionValue,
        )));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle=choice['screenTitle']?.toString()??choice['name']?.toString()??'قالب محفوظ';
    });
    _syncActivePage();
  }

  void _applyPalette(String key){
    final pair=switch(key){
      'violet'=>(0xFF6D28D9,0xFFF5F3FF),
      'emerald'=>(0xFF047857,0xFFECFDF5),
      'sunset'=>(0xFFEA580C,0xFFFFF7ED),
      _=>(0xFF0369A1,0xFFF0F9FF),
    };
    _snapshot();
    setState((){
      for(final n in nodes){
        if(n.kind=='button'||n.kind=='outlined_button'||n.kind=='card'||n.kind=='badge'||n.kind=='progress'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'||n.kind=='icon'||n.kind=='divider'){n.color=pair.$1;}
      }
    });
  }

  Future<void> _openSketchImporter() async {
    final result=await showDialog<List<List<Offset>>>(context:context,builder:(dialogContext){
      final strokes=<List<Offset>>[];
      var current=<Offset>[];
      return StatefulBuilder(builder:(ctx,setDialogState)=>AlertDialog(
        title:const Text('ارسم تخطيط الشاشة'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('ارسم خطوطاً ومستطيلات تقريبية. سيحوّلها المصمم إلى عناصر قابلة للتعديل.',style:TextStyle(fontSize:12)),
          const SizedBox(height:10),
          SizedBox(width:300,height:300,child:GestureDetector(
            onPanStart:(d)=>setDialogState((){current=[d.localPosition];}),
            onPanUpdate:(d)=>setDialogState((){current.add(d.localPosition);}),
            onPanEnd:(_)=>setDialogState((){if(current.isNotEmpty)strokes.add(List<Offset>.from(current));current=<Offset>[];}),
            child:CustomPaint(painter:_SketchPainter(strokes,current),child:Container(color:Colors.white,width:300,height:300)),
          )),
        ]),
        actions:[
          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],
      ));
    });
    if(!mounted||result==null||result.isEmpty)return;
    final ordered=result.where((stroke)=>stroke.length>1).toList()
      ..sort((a,b)=>a.map((p)=>p.dy).reduce((x,y)=>x<y?x:y).compareTo(b.map((p)=>p.dy).reduce((x,y)=>x<y?x:y)));
    _snapshot();
    setState((){
      nodes.clear();
      for(final stroke in ordered){
        final xs=stroke.map((p)=>p.dx),ys=stroke.map((p)=>p.dy);
        final width=xs.reduce((a,b)=>a>b?a:b)-xs.reduce((a,b)=>a<b?a:b);
        final height=ys.reduce((a,b)=>a>b?a:b)-ys.reduce((a,b)=>a<b?a:b);
        final kind=width>105&&height>24?'card':width>100?'heading':'button';
        final label=kind=='card'?'بطاقة من الرسم':kind=='heading'?'عنوان من الرسم':'زر من الرسم';
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));
      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';
    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  @override Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:const Color(0xFF111827),foregroundColor:Colors.white,title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),actions:[IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan))]),body:SafeArea(child:Padding(padding:const EdgeInsets.all(9),child:LayoutBuilder(builder:(context,c){final wide=c.maxWidth>=760;return Column(children:[_top(),const SizedBox(height:9),Expanded(child:wide?Row(children:[SizedBox(width:166,child:_palette()),const SizedBox(width:9),Expanded(child:_canvas()),const SizedBox(width:9),SizedBox(width:230,child:_properties())]):Column(children:[SizedBox(height:c.maxHeight<560?48:58,child:_palette(horizontal:true)),const SizedBox(height:6),Expanded(child:_canvas()),if(c.maxHeight>=390)...[const SizedBox(height:6),SizedBox(height:c.maxHeight<560?125:205,child:_properties())]]))]);})))));
}

class _GridPainter extends CustomPainter{
  @override void paint(Canvas canvas,Size size){final p=Paint()..color=const Color(0x0F64748B)..strokeWidth=.6;for(double x=0;x<size.width;x+=18){canvas.drawLine(Offset(x,0),Offset(x,size.height),p);}for(double y=0;y<size.height;y+=18){canvas.drawLine(Offset(0,y),Offset(size.width,y),p);}}
  @override bool shouldRepaint(covariant CustomPainter oldDelegate)=>false;
}

class _SketchPainter extends CustomPainter {
  const _SketchPainter(this.strokes,this.current);
  final List<List<Offset>> strokes;
  final List<Offset> current;
  @override void paint(Canvas canvas,Size size){
    final paint=Paint()..color=const Color(0xFF1E293B)..strokeWidth=3..strokeCap=StrokeCap.round..style=PaintingStyle.stroke;
    for(final stroke in [...strokes,current]){
      if(stroke.length<2)continue;
      final path=Path()..moveTo(stroke.first.dx,stroke.first.dy);
      for(final point in stroke.skip(1)){path.lineTo(point.dx,point.dy);}
      canvas.drawPath(path,paint);
    }
  }
  @override bool shouldRepaint(covariant _SketchPainter oldDelegate)=>true;
}
