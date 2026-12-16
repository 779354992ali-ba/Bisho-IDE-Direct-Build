import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';
import 'package:bisho_ide/core/services/visual_block_dart_compiler.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

class VisualBuilderExport {
  const VisualBuilderExport({required this.fileName, required this.language, required this.source, this.files=const {}, this.binaryFiles=const {}});
  final String fileName;
  final String language;
  final String source;
  final Map<String,String> files;
  final Map<String,Uint8List> binaryFiles;
}

/// A JSON-tree node: each visual component owns its properties, events and children.
/// The reader accepts the previous flat format so existing saved projects remain compatible.
class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.width=0,this.spacing=6,this.marginHorizontal=0,this.alignment='stretch',this.fontFamily='Cairo',List<_Node>? children,Map<String,String>? events})
      : children=children??< _Node >[], events=events??<String,String>{};
  final int id;
  final String kind;
  String text;
  int color, background;
  double size, padding, radius, height, width, spacing, marginHorizontal;
  String alignment;
  String fontFamily;
  String? textVariable, visibilityVariable, assetImage;
  String iconName='star';
  int? actionTargetPageId;
  final List<_Node> children;
  final Map<String,String> events;
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,width:width,spacing:spacing,marginHorizontal:marginHorizontal,alignment:alignment,fontFamily:fontFamily,children:children.map((node)=>node.copy()).toList(),events:Map<String,String>.from(events))..textVariable=textVariable..visibilityVariable=visibilityVariable..assetImage=assetImage..iconName=iconName..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{
    'schemaVersion':1,'id':id,'type':kind,
    'properties':{'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'width':width,'spacing':spacing,'marginHorizontal':marginHorizontal,'alignment':alignment,'fontFamily':fontFamily,'textVariable':textVariable,'visibilityVariable':visibilityVariable,'assetImage':assetImage,'iconName':iconName,'actionTargetPageId':actionTargetPageId},
    'events':events,
    'children':children.map((node)=>node.toJson()).toList(),
  };
  factory _Node.fromJson(Map<String,dynamic> value){
    final properties=value['properties'] is Map
        ? Map<String,dynamic>.from(value['properties'] as Map)
        : value;
    final childValues=(value['children'] as List<dynamic>?)??const <dynamic>[];
    final eventValues=value['events'] is Map?Map<String,dynamic>.from(value['events'] as Map):const <String,dynamic>{};
    final node=_Node(
      (value['id'] as num?)?.toInt()??0,
      (value['type']??value['kind'])?.toString()??'text',
      properties['text']?.toString()??'',
      color:(properties['color'] as num?)?.toInt()??0xFF1F2937,
      background:(properties['background'] as num?)?.toInt()??0xFF2563EB,
      size:(properties['size'] as num?)?.toDouble()??16,
      padding:(properties['padding'] as num?)?.toDouble()??12,
      radius:(properties['radius'] as num?)?.toDouble()??12,
      height:(properties['height'] as num?)?.toDouble()??0,
      width:(properties['width'] as num?)?.toDouble()??0,
      spacing:(properties['spacing'] as num?)?.toDouble()??6,
      marginHorizontal:(properties['marginHorizontal'] as num?)?.toDouble()??0,
      alignment:properties['alignment']?.toString()??'stretch',
      fontFamily:properties['fontFamily']?.toString()??'Cairo',
      children:childValues.whereType<Map>().map((child)=>_Node.fromJson(Map<String,dynamic>.from(child))).toList(),
      events:eventValues.map((key,value)=>MapEntry(key,value.toString())),
    );
    node.textVariable=properties['textVariable']?.toString();
    node.visibilityVariable=properties['visibilityVariable']?.toString();
    node.assetImage=properties['assetImage']?.toString();
    node.iconName=properties['iconName']?.toString()??'star';
    node.actionTargetPageId=(properties['actionTargetPageId'] as num?)?.toInt();
    return node;
  }
}

class _VisualVariable {
  _VisualVariable(this.name,this.type,this.value);
  String name;
  String type;
  String value;
  Map<String,dynamic> toJson()=>{'name':name,'type':type,'value':value};
  factory _VisualVariable.fromJson(Map<String,dynamic> value)=>_VisualVariable(value['name']?.toString()??'',value['type']?.toString()??'String',value['value']?.toString()??'');
  _VisualVariable copy()=>_VisualVariable(name,type,value);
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
  final List<_BuilderPage> pages;
  final int activePageId, nextPageId, nextId;
  final int? selectedId;
  final Set<int> selectedIds;
  final List<_VisualVariable> variables;
}

class VisualAppBuilderScreen extends StatefulWidget {
  const VisualAppBuilderScreen({super.key, this.initialTemplateKey, this.initialTarget=0, this.onExport, this.exportOnInit=false, this.onRun, this.onBuild, this.onPreview, this.onTerminal, this.onExitToCode, this.onSourceChanged, this.embedded=false});
  final String? initialTemplateKey;
  final int initialTarget;
  final bool embedded;
  final ValueChanged<VisualBuilderExport>? onExport;
  final bool exportOnInit;
  final ValueChanged<VisualBuilderExport>? onRun;
  final ValueChanged<VisualBuilderExport>? onBuild;
  final VoidCallback? onPreview;
  final VoidCallback? onTerminal;
  final VoidCallback? onExitToCode;
  final ValueChanged<String>? onSourceChanged;
  @override State<VisualAppBuilderScreen> createState()=>_VisualAppBuilderScreenState();
}

class _VisualAppBuilderScreenState extends State<VisualAppBuilderScreen> {
  static const bg=Color(0xFF0B1120), panel=Color(0xFF151F32), cyan=Color(0xFF0066FF), violet=Color(0xFF0066FF);
  final nodes=< _Node >[];
  final pages=< _BuilderPage>[];
  int nextPageId=1, activePageId=1;
  final undoStack=<_BuilderSnapshot>[], redoStack=<_BuilderSnapshot>[];
  final variables=<_VisualVariable>[];
  int nextId=1, target=0, devicePreset=1;
  int? selectedId;
  final Set<int> selectedIds=<int>{};
  int? _editingNodeId;
  String? _editingEventKey;
  int _propertyFieldRevision=0;
  String _activeEventName='onPressed';
  bool _isRecognizingImage=false;
  bool showGrid=true;
  int _paletteCategory=-1;
  int _mobileWorkspaceTab=0;
  int _mobileInspectorTab=0;
  bool _mobileInspectorExpanded=true;
  bool _showLayoutBounds=false;
  double _canvasZoom=1;
  Timer? _sourceSyncTimer;
  bool _sourceSyncPending=false;
  String screenTitle='شاشتي الجديدة';
  _Node? get selected { for (final n in _walkNodes(nodes)) { if (n.id == selectedId) return n; } return null; }

  @override void setState(VoidCallback fn) {
    super.setState(fn);
    if(widget.onSourceChanged!=null&&_sourceSyncPending){
      _sourceSyncPending=false;
      _sourceSyncTimer?.cancel();
      _sourceSyncTimer=Timer(const Duration(milliseconds:220),_emitGeneratedCode);
    }
  }
  void _emitGeneratedCode(){
    if(!mounted||widget.onSourceChanged==null)return;
    try{widget.onSourceChanged!(_generate());}catch(_){
      // Incomplete visual blocks remain editable; export reports diagnostics.
    }
  }
  @override void dispose(){
    _sourceSyncTimer?.cancel();
    super.dispose();
  }

  @override void initState(){
    super.initState();
    target=widget.initialTarget.clamp(0,5);
    nodes.addAll([_addModel('heading','مرحباً بك 👋',size:24),_addModel('text','سجّل الدخول إلى حسابك للمتابعة',color:0xFF64748B,size:13),_addModel('input','البريد الإلكتروني'),_addModel('input','كلمة المرور'),_addModel('button','ابدأ الآن',color:0xFFFFFFFF),_addModel('text','ليس لديك حساب؟ أنشئ حساباً',color:0xFF2563EB,size:11)]);
    selectedId=nodes.first.id;
    pages.add(_BuilderPage(nextPageId++,screenTitle,nodes.map((n)=>n.copy()).toList()));
    final template=widget.initialTemplateKey;
    if(template!=null){_applyTemplate(template);undoStack.clear();redoStack.clear();}
    if(widget.exportOnInit){WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_export();});}
  }
  void _syncActivePage(){final i=pages.indexWhere((p)=>p.id==activePageId);if(i>=0){pages[i].title=screenTitle;pages[i].nodes=nodes.map((n)=>n.copy()).toList();}}
  void _sanitizePageLinks(){final ids=pages.map((page)=>page.id).toSet();for(final page in pages){for(final node in page.nodes){if(node.actionTargetPageId!=null&&!ids.contains(node.actionTargetPageId))node.actionTargetPageId=null;}}}
  List<_BuilderPage> _exportPages(){_syncActivePage();_sanitizePageLinks();return pages;}
  void _openPage(int id){if(id==activePageId)return;_sourceSyncPending=true;_syncActivePage();final i=pages.indexWhere((p)=>p.id==id);if(i<0)return;final p=pages[i];setState((){activePageId=id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();});}
  Future<String?> _requestText({
    required String title,
    required String initialValue,
    required String label,
    required String confirmLabel,
    String? hint,
  }) {
    return showDialog<String>(
      context:context,
      builder:(dialogContext)=>_VisualBuilderTextRequestDialog(
        title:title,
        initialValue:initialValue,
        label:label,
        confirmLabel:confirmLabel,
        hint:hint,
        onCancel:()=>Navigator.pop(dialogContext),
        onConfirm:(value)=>Navigator.pop(dialogContext,value.trim()),
      ),
    );
  }

  Future<void> _createPage() async {final title=await _requestText(title:'إنشاء شاشة جديدة',initialValue:'شاشة ${pages.length+1}',label:'اسم الشاشة',confirmLabel:'إنشاء');if(!mounted||title==null||title.isEmpty)return;_snapshot();_syncActivePage();final p=_BuilderPage(nextPageId++,title,[]);setState((){pages.add(p);activePageId=p.id;screenTitle=p.title;nodes.clear();selectedId=null;selectedIds.clear();});}
  void _deletePage(){if(pages.length<=1){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('يجب الإبقاء على شاشة واحدة على الأقل.')));return;}_snapshot();_syncActivePage();final removedId=activePageId;final i=pages.indexWhere((p)=>p.id==removedId);for(final page in pages){for(final node in page.nodes){if(node.actionTargetPageId==removedId)node.actionTargetPageId=null;}}setState((){pages.removeAt(i);final p=pages[i.clamp(0,pages.length-1).toInt()];activePageId=p.id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();});}
  _Node _addModel(String kind,String text,{int color=0xFF1F2937,double size=16})=>_Node(nextId++,kind,text,color:color,size:size);
  Iterable<_Node> _walkNodes(Iterable<_Node> source) sync* {
    for(final node in source){yield node;yield* _walkNodes(node.children);}
  }
  List<_Node>? _siblingsForNode(int id,[List<_Node>? source]) {
    final current=source??nodes;
    for(final node in current){
      if(node.id==id)return current;
      final nested=_siblingsForNode(id,node.children);
      if(nested!=null)return nested;
    }
    return null;
  }
  void _removeNodeIds(List<_Node> source,Set<int> ids){
    source.removeWhere((node)=>ids.contains(node.id));
    for(final node in source){_removeNodeIds(node.children,ids);}
  }

  _Node? _findNodeById(int id,[Iterable<_Node>? source]){
    for(final node in source??nodes){
      if(node.id==id)return node;
      final nested=_findNodeById(id,node.children);
      if(nested!=null)return nested;
    }
    return null;
  }
  bool _treeContainsId(_Node root,int id){
    if(root.id==id)return true;
    return root.children.any((child)=>_treeContainsId(child,id));
  }
  bool _canAcceptExistingNode(int movingId,_Node target){
    if(movingId==target.id)return false;
    final moving=_findNodeById(movingId);
    if(moving==null||!const {'column','row','container','card','listView','drawer'}.contains(target.kind))return false;
    return !_treeContainsId(moving,target.id);
  }
  void _moveExistingNodeInto(int movingId,_Node target){
    if(!_canAcceptExistingNode(movingId,target))return;
    final source=_siblingsForNode(movingId);
    if(source==null)return;
    final index=source.indexWhere((node)=>node.id==movingId);
    if(index<0)return;
    final moving=source[index];
    _snapshot();
    setState((){
      source.removeAt(index);
      target.children.add(moving);
      selectedId=moving.id;
      selectedIds.clear();
    });
  }
  Map<String,dynamic> _cloneVisualBlock(Map<String,dynamic> source){
    final clone=Map<String,dynamic>.from(source);
    clone['id']='block-${nextId++}';
    final children=clone['children'];
    if(children is List){
      clone['children']=children.whereType<Map>().map((item)=>_cloneVisualBlock(Map<String,dynamic>.from(item))).toList();
    }
    final rawInputs=clone['inputs'];
    if(rawInputs is Map){
      final inputs=Map<String,dynamic>.from(rawInputs);
      final elseBlocks=inputs['elseBlocks'];
      if(elseBlocks is List){
        inputs['elseBlocks']=elseBlocks.whereType<Map>().map((item)=>_cloneVisualBlock(Map<String,dynamic>.from(item))).toList();
      }
      final condition=inputs['condition'];
      if(condition is Map){
        inputs['condition']=_cloneVisualBlock(Map<String,dynamic>.from(condition));
      }
      clone['inputs']=inputs;
    }
    final next=clone['next'];
    if(next is Map){clone['next']=_cloneVisualBlock(Map<String,dynamic>.from(next));}
    return clone;
  }
  _Node _cloneWithFreshIds(_Node source){
    final events=<String,String>{};
    for(final entry in source.events.entries){
      if(entry.key.startsWith('__visualBlocks_')){
        try{
          final decoded=jsonDecode(entry.value);
          if(decoded is List){
            events[entry.key]=jsonEncode(decoded.whereType<Map>().map((item)=>_cloneVisualBlock(Map<String,dynamic>.from(item))).toList());
          }else{events[entry.key]=entry.value;}
        }catch(_){events[entry.key]=entry.value;}
      }else{events[entry.key]=entry.value;}
    }
    return _Node(nextId++,source.kind,source.text,color:source.color,background:source.background,size:source.size,padding:source.padding,radius:source.radius,height:source.height,width:source.width,spacing:source.spacing,marginHorizontal:source.marginHorizontal,alignment:source.alignment,fontFamily:source.fontFamily,children:source.children.map(_cloneWithFreshIds).toList(),events:events)..textVariable=source.textVariable..visibilityVariable=source.visibilityVariable..assetImage=source.assetImage..iconName=source.iconName..actionTargetPageId=source.actionTargetPageId;
  }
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
      variables:variables.map((item)=>item.copy()).toList(),
    );
  }
  void _snapshot(){
    _sourceSyncPending=true;
    undoStack.add(_captureSnapshot());
    if(undoStack.length>50)undoStack.removeAt(0);
    redoStack.clear();
  }
  void _restore(_BuilderSnapshot snapshot){
    _sourceSyncPending=true;
    setState((){
    _propertyFieldRevision++;
    pages..clear()..addAll(snapshot.pages.map((page)=>_BuilderPage(page.id,page.title,page.nodes.map((node)=>node.copy()).toList())));
    activePageId=snapshot.activePageId;
    nextPageId=snapshot.nextPageId;
    nextId=snapshot.nextId;
    final active=pages.firstWhere((page)=>page.id==activePageId,orElse:()=>pages.first);
    activePageId=active.id;
    screenTitle=active.title;
    nodes..clear()..addAll(active.nodes.map((node)=>node.copy()));
    final restoredIds=_walkNodes(nodes).map((node)=>node.id).toSet();
    selectedId=snapshot.selectedId!=null&&restoredIds.contains(snapshot.selectedId)?snapshot.selectedId:(nodes.isEmpty?null:nodes.first.id);
    selectedIds..clear()..addAll(snapshot.selectedIds.where(restoredIds.contains));
    variables..clear()..addAll(snapshot.variables.map((item)=>item.copy()));
    });
  }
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
  void _addFromPalette(String kind,bool compact,{bool nestInSelection=false}){
    final parent=selected;
    final canNest=nestInSelection&&parent!=null&&
        const {'column','row','container','card','listView','drawer'}.contains(parent.kind);
    _snapshot();
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':'','column':'','row':'','container':'','listView':'','drawer':'القائمة الجانبية'};
    final n=_addModel(kind,labels[kind]??'عنصر جديد');
    if(const {'column','row','container','listView','drawer'}.contains(kind)){n.height=kind=='container'?120:kind=='drawer'?180:72;}
    setState(() {
      if(canNest){parent.children.add(n);}else{nodes.add(n);}
      selectedId=n.id;
      selectedIds.clear();
      if(compact)_mobileWorkspaceTab=0;
      _syncActivePage();
    });
  }
  void _add(String kind){
    _addFromPalette(kind,MediaQuery.sizeOf(context).width<760);
  }
  void _addChild(int parentId,String kind){
    _snapshot();
    // The active editor tree is the write model. Resolve by stable id after
    // snapshot synchronization, then persist the same tree into its page.
    final parent=_findNodeById(parentId);
    if(parent==null||!const {'column','row','container','card','listView','drawer'}.contains(parent.kind))return;
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':'','column':'','row':'','container':'','listView':'','drawer':'القائمة الجانبية'};
    final child=_addModel(kind,labels[kind]??'عنصر جديد');
    if(const {'column','row','container','listView','drawer'}.contains(kind)){child.height=kind=='container'?112:kind=='drawer'?160:64;}
    setState((){
      parent.children.add(child);
      selectedId=child.id;
      selectedIds.clear();
      _syncActivePage();
    });
  }
  Future<void> _chooseNestedChild(int parentId) async {
    final kind=await showModalBottomSheet<String>(
      context:context,
      backgroundColor:panel,
      builder:(sheetContext)=>SafeArea(
        child:Wrap(children:[
          const ListTile(title:Text('إضافة عنصر داخل الحاوية',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),
          for(final item in const [('heading','عنوان'),('text','نص'),('button','زر'),('image','صورة'),('card','بطاقة'),('input','حقل إدخال'),('icon','أيقونة'),('divider','فاصل')])
            ListTile(
              key:ValueKey('visual_builder_nested_choice_${item.$1}'),
              leading:Icon(_nodeIcon(item.$1),color:cyan),
              title:Text(item.$2,style:const TextStyle(color:Colors.white)),
              onTap:()=>Navigator.pop(sheetContext,item.$1),
            ),
        ]),
      ),
    );
    if(!mounted||kind==null)return;
    _addChild(parentId,kind);
  }
  void _delete(){if(selected==null)return;_snapshot();setState((){final ids=selectedIds.isNotEmpty?Set<int>.from(selectedIds):<int>{selectedId!};_removeNodeIds(nodes,ids);selectedIds.clear();final remaining=_walkNodes(nodes).toList();selectedId=remaining.isEmpty?null:remaining.last.id;});}
  void _wrapSelected(String wrapper){
    final node=selected;
    if(node==null)return;
    final siblings=_siblingsForNode(node.id);
    if(siblings==null)return;
    final index=siblings.indexWhere((item)=>item.id==node.id);
    if(index<0)return;
    _snapshot();
    final kind=switch(wrapper){'Row'=>'row','Column'=>'column',_=>'container'};
    final parent=_addModel(kind,'');
    parent.padding=wrapper=='Padding'?16:wrapper=='Container'?12:0;
    parent.alignment=wrapper=='Center'?'center':'stretch';
    parent.children.add(node);
    setState((){siblings[index]=parent;selectedId=parent.id;selectedIds.clear();_syncActivePage();});
  }
  Future<void> _editInlineText(_Node node) async {
    if(!const {'heading','text','button','card'}.contains(node.kind))return;
    final value=await _requestText(title:'تعديل مباشر',initialValue:node.text,label:'النص',confirmLabel:'حفظ');
    if(!mounted||value==null||value==node.text)return;
    _snapshot();setState(()=>node.text=value);_syncActivePage();
  }
  Widget _canvasContextPill(_Node node){
    final siblings=_siblingsForNode(node.id)??nodes;
    final index=siblings.indexWhere((item)=>item.id==node.id);
    return Material(color:const Color(0xFF17243A),elevation:5,borderRadius:BorderRadius.circular(18),child:Padding(padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),child:Row(mainAxisSize:MainAxisSize.min,children:[
      PopupMenuButton<String>(tooltip:'تغليف بـ',icon:const Icon(Icons.wrap_text,color:Color(0xFF60A5FA),size:17),padding:EdgeInsets.zero,onSelected:_wrapSelected,itemBuilder:(_)=>const [PopupMenuItem(value:'Container',child:Text('Container')),PopupMenuItem(value:'Padding',child:Text('Padding')),PopupMenuItem(value:'Center',child:Text('Center')),PopupMenuItem(value:'Row',child:Text('Row')),PopupMenuItem(value:'Column',child:Text('Column')),PopupMenuItem(value:'Expanded',child:Text('Expanded'))]),
      IconButton(tooltip:'تحريك لأعلى',onPressed:index>0?()=>_move(-1):null,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white,size:17)),
      IconButton(tooltip:'تحريك لأسفل',onPressed:index>=0&&index<siblings.length-1?()=>_move(1):null,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white,size:17)),
      IconButton(tooltip:'تكرار',onPressed:_duplicateSelected,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.copy,color:Colors.white,size:15)),
      IconButton(tooltip:'حذف',onPressed:_delete,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:15)),
      if(const {'heading','text','button','card'}.contains(node.kind))IconButton(tooltip:'تعديل مباشر',onPressed:()=>_editInlineText(node),constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.edit,color:Colors.white,size:15)),
    ])));
  }
  Widget _canvasMicroToolbar()=>Container(height:34,margin:const EdgeInsets.symmetric(horizontal:7,vertical:3),padding:const EdgeInsets.symmetric(horizontal:5),decoration:BoxDecoration(color:const Color(0xFF151F32),borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x334D91FF))),child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:31,height:30),icon:const Icon(Icons.undo,color:Colors.white70,size:17)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:31,height:30),icon:const Icon(Icons.redo,color:Colors.white70,size:17)),
    IconButton(tooltip:'حدود العناصر',onPressed:()=>setState(()=>_showLayoutBounds=!_showLayoutBounds),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:31,height:30),icon:Icon(Icons.border_outer,color:_showLayoutBounds?cyan:Colors.white54,size:17)),
    PopupMenuButton<int>(tooltip:'مقاس الشاشة',padding:EdgeInsets.zero,icon:const Icon(Icons.devices_outlined,color:Colors.white70,size:18),initialValue:devicePreset,onSelected:(value)=>setState(()=>devicePreset=value),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('Mobile Small · 360px')),PopupMenuItem(value:1,child:Text('Mobile Standard · 412px')),PopupMenuItem(value:2,child:Text('Tablet · 768px'))]),
    IconButton(tooltip:'معاينة الكود',onPressed:_showGeneratedCode,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:31,height:30),icon:const Icon(Icons.code,color:cyan,size:18)),
  ]));
  void _move(int delta){if(selectedId==null)return;final siblings=_siblingsForNode(selectedId!);if(siblings==null)return;final i=siblings.indexWhere((node)=>node.id==selectedId);if(i<0||i+delta<0||i+delta>=siblings.length)return;_snapshot();setState((){final node=siblings.removeAt(i);siblings.insert(i+delta,node);});}
  String get language=>const ['Dart','HTML','JavaScript','Vue','Swift','Kotlin'][target.clamp(0,5).toInt()];
  String get fileName=>const ['lib/main.dart','index.html','src/App.jsx','src/App.vue','Sources/VisualApp/VisualScreen.swift','app/src/main/java/com/example/visualapp/VisualScreen.kt'][target.clamp(0,5).toInt()];
  String _hex(int c)=>'#'+(c&0xFFFFFF).toRadixString(16).padLeft(6,'0');
  String _esc(String s)=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;');
  String _dEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll("'", "\\'").replaceAll(r'$', r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n');
  String _swiftEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');
  String _kotlinEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');

  String _flutterNode(_Node n){
    final child=n.events['__boundIcon']=='true'?"Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.${n.iconName}), ${_flutterNodeRaw(n)}])":_flutterNodeRaw(n);
    final withImage=n.assetImage==null?child:"Stack(children: [Positioned.fill(child: Image.memory(base64Decode('${n.assetImage!.split(',').last}'), fit: BoxFit.cover)), $child])";
    return "      Visibility(visible: ${n.visibilityVariable??'true'}, child: $withImage),";
  }
  String _flutterNodeRaw(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=_dEsc(n.fontFamily);
    final navItems=n.text.split('|').asMap().entries.map((entry){
      final page=entry.key<pages.length?pages[entry.key]:null;
      final action=page==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${page.id}()))';
      return "TextButton(onPressed: $action, child: Text('${_dEsc(entry.value)}'))";
    }).join(', ');
    switch(n.kind){
      case 'expanded': return "      Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\\n')} ])),";
      case 'drawer': return "      Drawer(child: SafeArea(child: ListView(children: [${n.children.isEmpty?"const ListTile(title: Text('القائمة الجانبية'))":n.children.map(_flutterNode).join('\n')} ]))),";
      case 'listView': return "      Padding(padding: EdgeInsets.all($p), child: ListView(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), children: [${n.children.map(_flutterNode).join('\n')} ])),";

      case 'column': return "      Padding(padding: EdgeInsets.all($p), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\n')} ])),";

      case 'row': return "      Padding(padding: EdgeInsets.all($p), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\n')} ]))),";

      case 'container': return "      Container(width: ${n.width>0?n.width:'double.infinity'}, constraints: const BoxConstraints(minHeight: 64), padding: EdgeInsets.all($p), decoration: BoxDecoration(color: _visualBackgroundColors[${n.id}] ?? Color($b), border: Border.all(color: (_visualBackgroundColors[${n.id}] ?? Color($b)).withValues(alpha: .75)), borderRadius: BorderRadius.circular($r)), child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.isEmpty?"const Text('أفلت عنصراً هنا')":n.children.map(_flutterNode).join('\n')} ])),";

      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text(_visualText[${n.id}] ?? ${n.textVariable??"'$t'"}, style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: _visualTextColors[${n.id}] ?? Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text(_visualText[${n.id}] ?? ${n.textVariable??"'$t'"}, style: TextStyle(fontSize: $sz, color: _visualTextColors[${n.id}] ?? Color($c), height: 1.6, fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${_buttonOnPressed(n)}, style: FilledButton.styleFrom(backgroundColor: _visualBackgroundColors[${n.id}] ?? Color($b), foregroundColor: _visualTextColors[${n.id}] ?? Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text(_visualText[${n.id}] ?? '$t', style: TextStyle(fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))),";

      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card': {
        final cardChildren=<String>[];
        if(n.text.trim().isNotEmpty){cardChildren.add("Text(_visualText[${n.id}] ?? ${n.textVariable??"'$t'"}, style: TextStyle(fontSize: $sz, color: _visualTextColors[${n.id}] ?? Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])),");}
        cardChildren.addAll(n.children.map(_flutterNode));
        final cardBody=cardChildren.isEmpty?'const SizedBox.shrink()':'Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [${cardChildren.join('\n')}])';
        return "      Card(margin: EdgeInsets.zero, elevation: 0, color: _visualBackgroundColors[${n.id}] ?? Color($b), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r)), child: Padding(padding: EdgeInsets.all($p), child: $cardBody)),";
      }
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(obscureText: '$t'.toLowerCase().contains('password') || '$t'.contains('كلمة المرور'), onChanged: (value){ _visualInputValues[${n.id}]=value; (${_eventCallback(n,'onChanged',argument:'value')})(value); }, decoration: InputDecoration(hintText: '$t', border: OutlineInputBorder(borderRadius: BorderRadius.circular($r))))),";
      case 'icon':return "      Icon(Icons.${n.iconName}, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  String _flutterCode(){
    final all=_exportPages();
    final validScreenIds=all.map((page)=>page.id).toSet();
    final validNodeIds=_walkNodes(all.expand((page)=>page.nodes)).map((node)=>node.id).toSet();
    final blockImports=<String>{};
    final blockDiagnostics=<String>[];
    for(final node in _walkNodes(all.expand((page)=>page.nodes))){
      final eventNames=<String>{
        ...node.events.keys.where((key)=>!key.startsWith('__visualBlocks_')),
        ...node.events.keys
            .where((key)=>key.startsWith('__visualBlocks_'))
            .map((key)=>key.substring('__visualBlocks_'.length)),
      };
      for(final eventName in eventNames){
        final compiled=const VisualBlockDartCompiler().compile(
          _visualBlocks(node,eventName),
          validScreenIds:validScreenIds,
          validNodeIds:validNodeIds,
        );
        blockImports.addAll(compiled.imports);
        for(final diagnostic in compiled.diagnostics){
          blockDiagnostics.add('العنصر ${node.text.isEmpty?node.kind:node.text} · $eventName: $diagnostic');
        }
      }
    }
    if(blockDiagnostics.isNotEmpty){
      throw ArgumentError('تعذر توليد كود آمن للكتل المرئية:\n${blockDiagnostics.join('\n')}');
    }
    final extraImports=blockImports.map((value)=>"import '$value';").join('\n');
    final usesHive=blockImports.contains('package:hive_flutter/hive_flutter.dart');
    final usesFirebase=blockImports.contains('package:firebase_core/firebase_core.dart');
    final usesAudio=blockImports.contains('package:audioplayers/audioplayers.dart');
    final initialization=<String>[
      if(usesHive)'await Hive.initFlutter();',
      if(usesFirebase)'await Firebase.initializeApp();',
    ].join('\n  ');
    final audioState=usesAudio?'final Map<String, AudioPlayer> _visualAudioPlayers = {};':'';
    final audioCleanup=usesAudio?'for(final player in _visualAudioPlayers.values){ player.dispose(); }':'';
    final screenCode=all.map((page){
      final initCode=_walkNodes(page.nodes).map((node)=>node.events['onInit']?.trim()??'').where((code)=>code.isNotEmpty).join('\n    ');
      final disposeCode=_walkNodes(page.nodes).map((node)=>node.events['onDispose']?.trim()??'').where((code)=>code.isNotEmpty).join('\n    ');
      final drawerNodes=page.nodes.where((n)=>n.kind=='drawer').toList();
      if(drawerNodes.length>1)throw ArgumentError('كل شاشة تدعم قائمة جانبية واحدة فقط.');
      final drawerCode=drawerNodes.isEmpty?'':'drawer: ${_flutterNode(drawerNodes.first)}';
      final variableDeclarations=variables.map((item){
        final name=item.name;
        return switch(item.type){
          'int'=>'  int $name = ${int.tryParse(item.value)??0};',
          'bool'=>'  bool $name = ${item.value.toLowerCase()=='true'};',
          _=>"  String $name = '${_dEsc(item.value)}';",
        };
      }).join('\\n');
      final body=page.nodes.where((n)=>n.kind!='drawer').map((n){
        final margin=n.marginHorizontal==0
            ?'EdgeInsets.symmetric(vertical: ${n.spacing})'
            :'EdgeInsets.symmetric(vertical: ${n.spacing}, horizontal: ${n.marginHorizontal})';
        return "      Padding(padding: $margin, child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, height: ${n.height>0?n.height.toString():'null'}, child: ${_flutterNode(n)}))),";
      }).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  final Map<int, String> _visualText = {};
  final Map<int, String> _visualInputValues = {};
  final Map<int, Color> _visualTextColors = {};
  final Map<int, Color> _visualBackgroundColors = {};
$variableDeclarations
  $audioState
  @override void initState() {
    super.initState();
    $initCode
  }
  @override void dispose() {
    $disposeCode
    $audioCleanup
    super.dispose();
  }
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    $drawerCode
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
$extraImports
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  $initialization
  runApp(const VisualApp());
}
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
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), gap=n.spacing.toString(), marginX=n.marginHorizontal.toString();
    final width=n.width>0?'${n.width}px':n.alignment=='stretch'?'100%':'fit-content';
    final align=n.alignment=='start'?'flex-start':n.alignment=='end'?'flex-end':n.alignment=='center'?'center':'stretch';
    final wrapper='display:flex;justify-content:$align;width:100%;height:${n.height>0?'${n.height}px':'auto'};margin:$gap ${n.marginHorizontal==0?'0':'${marginX}px'}';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(const {'column','row','container','card','listView','drawer','expanded'}.contains(n.kind)){
      final children=n.children.isEmpty
        ? n.kind=='card' ? '<div style="color:$c;font-size:${sz}px">$t</div>' : '<div style="min-height:56px;border:1px dashed #94A3B8;border-radius:8px;display:grid;place-items:center;color:#64748B">اسحب عنصراً هنا</div>'
        : '${n.kind=='card'&&n.text.trim().isNotEmpty?'<div style="color:$c;font-size:${sz}px">$t</div>':''}${n.children.map((child)=>_webNode(child,exportPages:exportPages)).join('')}';
      final direction=n.kind=='row'?'row':'column';
      final surface=n.kind=='container'||n.kind=='card'||n.kind=='drawer'?'background:${_hex(n.background)};border:1px solid #CBD5E1;border-radius:${r}px;min-height:64px;':'';
      return '<div style="$wrapper"><div style="$common;display:flex;flex-direction:$direction;gap:${n.spacing}px;align-items:stretch;padding:${p}px;$surface">$children</div></div>';
    }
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
      element='<img src="$t" alt="" style="$common;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
    }else if(n.kind=='card'){
      element='<article style="$common;padding:${p}px;border-radius:${r}px;background:$b;color:$c;font-size:${sz}px;font-family:\'${_esc(n.fontFamily)}\',\'Noto Sans Arabic\',\'Noto Naskh Arabic\',Tahoma,Arial,sans-serif">$t</article>';
    }else if(n.kind=='input'){
      element='<input placeholder="$t" style="$common;padding:12px;border:1px solid #CBD5E1;border-radius:${r}px">';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:30px;color:$c">★</span>';
    }else if(n.kind=='divider'){
      element='<hr style="$common;border:0;border-top:1px solid #CBD5E1">';
    }else{
      element='<div style="$common;height:18px"></div>';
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
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",height:${n.height>0?'${n.height}':'"auto"'},margin:"${n.spacing}px ${n.marginHorizontal==0?'0':'${n.marginHorizontal}px'}"';
    final common='boxSizing:"border-box",maxWidth:"100%",width:"$width",padding:${n.padding},borderRadius:${n.radius},fontFamily:${jsonEncode('${n.fontFamily}, Noto Sans Arabic, Noto Naskh Arabic, Tahoma, Arial, sans-serif')}';
    String child;
    if(const {'column','row','container','card','listView','drawer'}.contains(n.kind)){
      final children=n.children.isEmpty
        ? '<div style={{minHeight:56,border:"1px dashed #94A3B8",borderRadius:8,display:"grid",placeItems:"center",color:"#64748B"}}>اسحب عنصراً هنا</div>'
        : n.children.map((node)=>_reactNode(node,exportPages:exportPages)).join('');
      final direction=n.kind=='row'?'row':'column';
      final surface=n.kind=='container'||n.kind=='drawer'?'background:"$background",border:"1px dashed #93C5FD",borderRadius:${n.radius},minHeight:64,':'';
      child='<div style={{${common},display:"flex",flexDirection:"$direction",gap:${n.spacing},alignItems:"stretch",padding:${n.padding},${surface}}}>$children</div>';
      return '<div style={{${wrapper}}}>$child</div>';
    }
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
        child='<img src={${text}} alt="" style={{${common},display:"block",height:${n.height==0?160:n.height},objectFit:"cover"}} />';
        break;
      case 'card':
        child='<article style={{${common},fontSize:${n.size},background:"$background",color:"$color"}}>{${text}}</article>';
        break;
      case 'input':
        child='<input placeholder={${text}} style={{${common},border:"1px solid #CBD5E1"}} />';
        break;
      case 'icon':
        child='<span style={{${common},fontSize:30,color:"$color"}}>★</span>';
        break;
      case 'divider':
        child='<hr style={{${common},border:0,borderTop:"1px solid #CBD5E1"}} />';
        break;
      default:
        child='<div style={{${common},height:18}} />';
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
    final wrapper='display:flex;justify-content:$justify;width:100%;height:${n.height>0?'${n.height}px':'auto'};margin:$gap 0';
    final common='box-sizing:border-box;max-width:100%;width:$width';
    if(const {'column','row','container','card','listView','drawer'}.contains(n.kind)){
      final children=n.children.isEmpty
        ? '<div style="min-height:56px;border:1px dashed #94A3B8;border-radius:8px;display:grid;place-items:center;color:#64748B">اسحب عنصراً هنا</div>'
        : n.children.map((node)=>_vueNode(node,exportPages:exportPages)).join('');
      final direction=n.kind=='row'?'row':'column';
      final surface=n.kind=='container'||n.kind=='drawer'?'background:$background;border:1px dashed #93C5FD;border-radius:${radius}px;min-height:64px;':'';
      return '<div style="$wrapper"><div style="$common;display:flex;flex-direction:$direction;gap:${gap}px;align-items:stretch;padding:${padding}px;$surface">$children</div></div>';
    }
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
      element='<hr style="$common;border:0;border-top:1px solid #CBD5E1">';
    }else if(n.kind=='icon'){
      element='<span style="$common;font-size:30px;color:$color">★</span>';
    }else if(n.kind=='spacer'){
      element='<div style="$common;height:18px"></div>';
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

  String _swiftTreeNode(_Node n,{required List<_BuilderPage> exportPages}){
    final t=_swiftEsc(n.text), fg=_hex(n.color), bg=_hex(n.background);
    if(const {'column','row','container','drawer'}.contains(n.kind)){
      final children=n.children.isEmpty ? 'Text("اسحب عنصراً هنا").foregroundColor(.secondary)' : n.children.map((child)=>_swiftTreeNode(child,exportPages:exportPages)).join('\n        ');
      final stack=n.kind=='row' ? 'HStack(alignment: .center, spacing: ${n.spacing}) { ${children} }' : 'VStack(alignment: .leading, spacing: ${n.spacing}) { ${children} }';
      if(n.kind=='container') return '${stack}.padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "${bg}").opacity(0.10)).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "#93C5FD"), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
      return '${stack}.padding(${n.padding})';
    }
    switch(n.kind){
      case 'heading': return 'Text("${t}").font(.system(size: ${n.size}, weight: .bold)).foregroundColor(Color(hex: "${fg}")).padding(${n.padding})';
      case 'text': return 'Text("${t}").foregroundColor(Color(hex: "${fg}")).padding(${n.padding})';
      case 'button':
        final destinations=exportPages.where((page)=>page.id==n.actionTargetPageId).toList();
        return destinations.isEmpty
          ? 'Button("${t}") {}.buttonStyle(.borderedProminent).tint(Color(hex: "${bg}")).padding(${n.padding})'
          : 'NavigationLink("${t}", destination: VisualScreen${destinations.first.id}()).buttonStyle(.borderedProminent).tint(Color(hex: "${bg}")).padding(${n.padding})';
      case 'input': return 'TextField("${t}", text: .constant("")).textFieldStyle(.roundedBorder).padding(${n.padding})';
      case 'divider': return 'Divider().padding(.vertical, ${n.spacing})';
      case 'spacer': return 'Color.clear.frame(height: 18)';
      default: return 'Text("${t}").padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "${bg}").opacity(0.12))';
    }
  }

  String _composeTreeNode(_Node n,{required List<_BuilderPage> exportPages}){
    final t=_kotlinEsc(n.text);
    final fg='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
    final bg='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
    if(const {'column','row','container','drawer'}.contains(n.kind)){
      final children=n.children.isEmpty ? 'Text("اسحب عنصراً هنا", color = Color(0xFF64748B))' : n.children.map((child)=>_composeTreeNode(child,exportPages:exportPages)).join('\n');
      final stack=n.kind=='row' ? 'Row(horizontalArrangement = Arrangement.spacedBy(${n.spacing}.dp), verticalAlignment = Alignment.CenterVertically) { ${children} }' : 'Column(verticalArrangement = Arrangement.spacedBy(${n.spacing}.dp), horizontalAlignment = Alignment.Start) { ${children} }';
      if(n.kind=='container') return 'Card(modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color(${bg}).copy(alpha = 0.10f))) { ${stack} }';
      return stack;
    }
    switch(n.kind){
      case 'heading': return 'Text("${t}", modifier = Modifier.padding(${n.padding}.dp), style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color(${fg})))';
      case 'text': return 'Text("${t}", modifier = Modifier.padding(${n.padding}.dp), style = TextStyle(fontSize = ${n.size}.sp, color = Color(${fg})))';
      case 'button':
        final destinations=exportPages.where((page)=>page.id==n.actionTargetPageId).toList();
        final action=destinations.isEmpty?'':'activeScreen = ${destinations.first.id}';
        return 'Button(onClick = { ${action} }, modifier = Modifier.padding(${n.padding}.dp)) { Text("${t}") }';
      case 'input': return 'OutlinedTextField(value = "", onValueChange = { }, label = { Text("${t}") })';
      case 'divider': return 'HorizontalDivider(modifier = Modifier.padding(vertical = ${n.spacing}.dp))';
      case 'spacer': return 'Spacer(modifier = Modifier.height(18.dp))';
      default: return 'Text("${t}", modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), color = Color(${fg}))';
    }
  }
  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=_walkNodes(page.nodes).where((n)=>n.kind=='input').map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        if(const {'column','row','container'}.contains(n.kind)) return '            '+_swiftTreeNode(n,exportPages:all);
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
          case 'divider':
            element='Divider()';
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
            element='Image(systemName: "star.fill").font(.system(size: 30)).foregroundColor(Color(hex: "$color"))';
            break;
          case 'spacer':
            element='Color.clear.frame(height: 18)';
            break;
          default:
            element='Text("$t").font(.custom("$font", size: ${n.size})).foregroundColor(Color(hex: "$color")).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
        final alignment=n.alignment=='start'?'.leading':n.alignment=='end'?'.trailing':n.alignment=='center'?'.center':'.leading';
        final width=n.width>0?'.frame(width: ${n.width}, alignment: $alignment)':n.alignment=='stretch'?'.frame(maxWidth: .infinity, alignment: $alignment)':' .fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: $alignment)';
        return '            Group { $element }.frame(height: ${n.height>0?n.height:'nil'}).padding(.vertical, ${n.spacing}).padding(.horizontal, ${n.marginHorizontal}).padding(${n.padding})$width';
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
    final inputs=all.expand((page)=>_walkNodes(page.nodes)).where((n)=>n.kind=='input')
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        if(const {'column','row','container'}.contains(n.kind)) return '            '+_composeTreeNode(n,exportPages:all);
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final horizontalMargin=n.marginHorizontal==0?'':'.padding(horizontal = ${n.marginHorizontal}.dp)';
    final rowModifier='Modifier.fillMaxWidth()${n.height>0?'.height(${n.height}.dp)':''}.padding(vertical = ${n.spacing}.dp)$horizontalMargin';
        final common='Modifier${width}${n.height>0?'.height(${n.height}.dp)':''}.padding(${n.padding}.dp)';
        switch(n.kind){
          case 'heading':
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'text':
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { Text("$text", modifier = $common, style = TextStyle(fontSize = ${n.size}.sp, color = Color($color), fontFamily = FontFamily(Font(R.font.cairo)))) }';
          case 'button':
            final action=n.actionTargetPageId==null?'':'activeScreen = ${n.actionTargetPageId}';
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { Button(onClick = { $action }, modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = ButtonDefaults.buttonColors(containerColor = Color($background), contentColor = Color($color))) { Text("$text", fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
          case 'image':
            final image=n.text.startsWith('data:image/')
              ? 'Image(bitmap = BitmapFactory.decodeByteArray(Base64.decode("${n.text.split(',').last}", Base64.DEFAULT), 0, Base64.decode("${n.text.split(',').last}", Base64.DEFAULT).size).asImageBitmap(), contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)'
              : 'AsyncImage(model = "$text", contentDescription = null, modifier = Modifier${width}.height(${n.height==0?160:n.height}.dp).clip(RoundedCornerShape(${n.radius}.dp)), contentScale = ContentScale.Crop)';
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { $image }';
          case 'input':
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { OutlinedTextField(value = input${n.id}, onValueChange = { input${n.id} = it }, label = { Text("$text") }, modifier = $common) }';
          case 'divider':
            return '            HorizontalDivider(modifier = Modifier.fillMaxWidth()${n.height>0?'.height(${n.height}.dp)':''}.padding(vertical = ${n.spacing}.dp))';
          case 'nav':
            final labels=n.text.split('|');
            final buttons=labels.asMap().entries.map((entry){
              final page=entry.key<all.length?all[entry.key]:null;
              final action=page==null?'':'activeScreen = ${page.id}';
              return 'Button(onClick = { $action }) { Text("${_kotlinEsc(entry.value)}") }';
            }).join('; ');
            return '            Row(modifier = $rowModifier, horizontalArrangement = Arrangement.SpaceEvenly) { $buttons }';
          case 'icon':
            return '            Text("★", modifier = $common, style = TextStyle(fontSize = 30.sp, color = Color($color)))';
          case 'spacer':
            return '            Spacer(modifier = Modifier.height(18.dp).padding(vertical = ${n.spacing}.dp))';
          default:
            return '            Row(modifier = $rowModifier, horizontalArrangement = $horizontal) { Card(modifier = $common, shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($background))) { Text("$text", color = Color($color), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo))) } }';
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.*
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
    final generatedDependencies=<String>[
      if(source.contains("package:url_launcher/"))'  url_launcher: ^6.3.2',
      if(source.contains("package:file_picker/"))'  file_picker: ^10.3.3',
      if(source.contains("package:image_picker/"))'  image_picker: ^1.1.2',
      if(source.contains("package:audioplayers/"))'  audioplayers: ^6.1.0',
      if(source.contains("package:hive_flutter/"))'  hive_flutter: ^1.1.0',
      if(source.contains("package:firebase_core/"))'  firebase_core: ^3.8.1',
      if(source.contains("package:firebase_auth/"))'  firebase_auth: ^5.3.4',
      if(source.contains("package:cloud_firestore/"))'  cloud_firestore: ^5.5.1',
    ].join('\n');
    final firebaseSetup=source.contains('package:firebase_core/')
        ?'\nFirebase setup: configure your own Firebase project, add google-services.json and the Google Services Gradle plugin for Android, or GoogleService-Info.plist for iOS. The generated entry point calls Firebase.initializeApp() and reads the native platform configuration.\n'
        :'';
    final cameraSetup=source.contains('package:image_picker/')
        ?'\nCamera permissions: add android.permission.CAMERA to the Android manifest and the appropriate camera usage description to iOS Info.plist.\n'
        :'';
    switch(target){
      case 0:return {
        'pubspec.yaml': '''name: visual_app
description: Generated by Bisho IDE Visual Builder
publish_to: none
version: 1.0.0+1
environment:
  sdk: ">=3.6.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.2
  shared_preferences: ^2.3.2
$generatedDependencies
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

Run `flutter pub get`, then `flutter run`. Main entry: `lib/main.dart`. The Cairo Arabic font is bundled locally in `assets/fonts/`.
$firebaseSetup$cameraSetup
''',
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
      for(final node in _walkNodes(page.nodes)) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(!const {'heading','text','button','card','input','image','icon','nav','divider','spacer','column','row','container','listView','expanded'}.contains(node.kind)) {
          issues.add('العنصر "${node.text}" يستخدم نوعاً غير مدعوم.');
        }
        if(const {'heading','text','button','card','input'}.contains(node.kind)&&node.text.trim().isEmpty) {
          issues.add('يوجد عنصر بلا محتوى في "${page.title}".');
        }
        if(node.kind=='image'&&node.text.trim().isEmpty) {
          issues.add('توجد صورة بلا رابط أو بيانات في "${page.title}".');
        }
        if(node.actionTargetPageId!=null&&!validPageIds.contains(node.actionTargetPageId)) {
          issues.add('يوجد زر في "${page.title}" يشير إلى شاشة غير موجودة.');
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
        final eventBlocks=_visualBlocks(node,'onPressed');
        if(eventBlocks.isNotEmpty){
          final compiled=const VisualBlockDartCompiler().compile(
            eventBlocks,
            validScreenIds:validPageIds,
          );
          for(final diagnostic in compiled.diagnostics){
            issues.add('حدث العنصر "${node.text}" في "${page.title}": $diagnostic');
          }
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
  Future<void> _export({ValueChanged<VisualBuilderExport>? onComplete}) async {
    try {
    final fontData=await rootBundle.load('assets/fonts/Cairo.ttf');
    final licenseData=await rootBundle.load('assets/fonts/OFL.txt');
    final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
    final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
    final files=_projectFiles();
    final binaryFiles=<String,Uint8List>{
      _exportedFontPath:fontBytes,
      'LICENSES/Cairo-OFL.txt':licenseBytes,
    };
    final result=VisualBuilderExport(
      fileName:fileName,
      language:language,
      source:files[fileName]??_generate(),
      files:files,
      binaryFiles:binaryFiles,
    );
    final callback=onComplete??widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
    } catch(error) {
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر توليد المشروع: ${error.toString().replaceFirst('ArgumentError: ','')}')));
      }
    }
  }

  Future<void> _showGeneratedCode() async {
    try {
      final source=_generate();
      await showDialog<void>(
        context:context,
        builder:(dialogContext)=>Directionality(
          textDirection:TextDirection.ltr,
          child:AlertDialog(
            backgroundColor:panel,
            title:const Text('الكود الناتج',style:TextStyle(color:Colors.white)),
            content:SizedBox(
              width:double.maxFinite,
              height:MediaQuery.sizeOf(context).height*.62,
              child:SelectableText(source,style:const TextStyle(color:Color(0xFFE2E8F0),fontFamily:'monospace',fontSize:11)),
            ),
            actions:[
              TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
              FilledButton.icon(onPressed:()=>Clipboard.setData(ClipboardData(text:source)),icon:const Icon(Icons.copy,size:16),label:const Text('نسخ الكود')),
            ],
          ),
        ),
      );
    } catch(error) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عرض الكود: $error')));
    }
  }


  bool _validVariableName(String value)=>RegExp(r'^[A-Za-z_][A-Za-z0-9_]*
    height:46,
    padding:const EdgeInsets.all(4),
    decoration:BoxDecoration(color:const Color(0xFF111827),borderRadius:BorderRadius.circular(13),border:Border.all(color:const Color(0x2638BDF8))),
    child:Row(children:[
      _modeButton('محرر الأكواد',Icons.code_rounded,false,onTap:widget.onExitToCode),
      _modeButton('التصميم المرئي',Icons.dashboard_customize_rounded,true,onTap:null),
      _modeButton('المعاينة',Icons.preview_rounded,false,onTap:widget.onPreview),
      _modeButton('الطرفية',Icons.terminal_rounded,false,onTap:widget.onTerminal),
    ]),
  );
  Widget _modeButton(String label,IconData icon,bool selected,{VoidCallback? onTap})=>Expanded(
    child:Padding(
      padding:const EdgeInsets.symmetric(horizontal:2),
      child:Material(
        color:selected?const Color(0xFF0066FF).withValues(alpha:.22):Colors.transparent,
        borderRadius:BorderRadius.circular(9),
        child:InkWell(
          onTap:onTap,
          borderRadius:BorderRadius.circular(9),
          child:Padding(
            padding:const EdgeInsets.symmetric(vertical:7,horizontal:2),
            child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
              Icon(icon,size:14,color:selected?const Color(0xFF4D91FF):Colors.white60),
              const SizedBox(width:3),
              Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:8.5,fontWeight:selected?FontWeight.w800:FontWeight.w500,color:selected?Colors.white:Colors.white60))),
            ]),
          ),
        ),
      ),
    ),
  );

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:child);
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    _snapshot();
    final specs = key=='login'
      ? <List<String>>[['heading','تسجيل الدخول'],['text','مرحباً بعودتك، أدخل بياناتك للمتابعة'],['input','البريد الإلكتروني'],['input','كلمة المرور'],['button','تسجيل الدخول'],['text','ليس لديك حساب؟ أنشئ حساباً']]
      : key=='store'
      ? <List<String>>[['heading','متجري الإلكتروني'],['text','اكتشف أحدث المنتجات والعروض'],['image','https://picsum.photos/640/360'],['card','منتج مميز — أضف وصف المنتج والسعر'],['button','أضف إلى السلة']]
      : key=='dashboard'
      ? <List<String>>[['heading','لوحة التحكم'],['text','ملخص سريع لنشاطك اليوم'],['card','إجمالي الطلبات: 128'],['card','المبيعات هذا الشهر: 4,820'],['button','عرض التقارير']]
      : key=='profile'
      ? <List<String>>[['heading','الملف الشخصي'],['image','https://picsum.photos/300/300'],['text','الاسم الكامل'],['text','نبذة قصيرة عن المستخدم'],['button','تعديل الملف']]
      : key=='products'
      ? <List<String>>[['heading','منتجاتنا'],['text','اكتشف المنتجات الأكثر طلباً'],['image','https://picsum.photos/640/360'],['card','اسم المنتج — السعر'],['button','أضف إلى السلة'],['card','منتج آخر — السعر']]
      : key=='navigation'
      ? <List<String>>[['heading','الرئيسية'],['text','محتوى الشاشة'],['divider',''],['nav','الرئيسية|بحث|حسابي']]
      : <List<String>>[['heading','أنشئ شيئاً رائعاً'],['text','واجهة بسيطة لعرض فكرتك أو منتجك'],['image','https://picsum.photos/640/360'],['button','ابدأ الآن']];
    setState((){
      nodes..clear();
      for(final item in specs){nodes.add(_addModel(item[0],item[1]));}
      selectedId=nodes.isEmpty?null:nodes.first.id;
      screenTitle=key=='login'?'تسجيل الدخول':key=='store'?'المتجر':key=='dashboard'?'لوحة التحكم':key=='profile'?'الملف الشخصي':key=='products'?'المنتجات':key=='navigation'?'التنقل السفلي':'الصفحة الرئيسية';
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
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label){
    final compact=MediaQuery.sizeOf(context).width<760;
    return Container(
      width:compact?double.infinity:132,
      decoration:BoxDecoration(
        color:const Color(0xFF24334A),
        borderRadius:BorderRadius.circular(10),
      ),
      child:Row(children:[
        Expanded(
          child:Material(
            color:Colors.transparent,
            borderRadius:BorderRadius.circular(10),
            child:InkWell(
              key:ValueKey('visual_builder_add_$kind'),
              borderRadius:BorderRadius.circular(10),
              onTap:()=>_addFromPalette(kind,compact,nestInSelection:true),
              child:Padding(
                padding:EdgeInsetsDirectional.fromSTEB(compact?5:9,compact?7:11,4,compact?7:11),
                child:Row(children:[
                  Icon(icon,size:compact?14:17,color:cyan),
                  SizedBox(width:compact?3:7),
                  Expanded(
                    child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:compact?9:11)),
                  ),
                  const Icon(Icons.add,color:Colors.white38,size:14),
                ]),
              ),
            ),
          ),
        ),
        Padding(
          padding:const EdgeInsetsDirectional.only(end:7),
          child:LongPressDraggable<String>(
            key:ValueKey('visual_builder_drag_$kind'),
            data:kind,
            feedback:Material(
              color:Colors.transparent,
              child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet),
            ),
            child:Tooltip(
              message:'اسحب لإضافة $label',
              child:const Icon(Icons.drag_indicator,color:Colors.white54,size:18),
            ),
          ),
        ),
      ]),
    );
  }
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('column',Icons.view_agenda,'عمود'),('row',Icons.view_week,'صف'),('container',Icons.crop_square,'حاوية'),('listView',Icons.list_alt,'قائمة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final visibleItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory)).toList();
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:visibleItems.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_mobile_tab_1'):null,
                label:Text(categories[i],style:const TextStyle(fontSize:10)),
                selected:_paletteCategory==i||(_paletteCategory<0&&i==0),
                onSelected:(_)=>setState(()=>_paletteCategory=i==0?-1:i),
                selectedColor:violet,
                backgroundColor:const Color(0xFF24334A),
                labelStyle:TextStyle(color:_paletteCategory==i?Colors.white:Colors.white70),
                visualDensity:VisualDensity.compact,
                materialTapTargetSize:MaterialTapTargetSize.shrinkWrap,
              ),
            ),
        ]),
      ),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:visibleItems.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(visibleItems[i].$1,visibleItems[i].$2,visibleItems[i].$3),
      )),
      const SizedBox(height:7),
      DragTarget<String>(
        onAcceptWithDetails:(details)=>_add(details.data),
        builder:(context,candidates,rejected)=>Container(
          width:double.infinity,
          padding:const EdgeInsets.symmetric(vertical:13,horizontal:8),
          decoration:BoxDecoration(
            color:candidates.isNotEmpty?const Color(0x220066FF):Colors.transparent,
            border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0xFF64748B),style:BorderStyle.solid),
            borderRadius:BorderRadius.circular(10),
          ),
          child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            Icon(Icons.add_circle_outline,color:candidates.isNotEmpty?cyan:Colors.white54,size:16),
            const SizedBox(width:6),
            const Flexible(child:Text('+ إضافة عنصر بالسحب والإفلات',textAlign:TextAlign.center,style:TextStyle(color:Colors.white70,fontSize:10))),
          ]),
        ),
      ),
    ]));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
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

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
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

  void _matchSelectedHeights(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final height=group.map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0)).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){for(final node in group){node.height=height;}});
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
    final copies=source.map(_cloneWithFreshIds).toList();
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
  }

  void _moveExistingNodeBefore(int movingId,int targetId){
    final source=_siblingsForNode(movingId);
    final targetSource=_siblingsForNode(targetId);
    if(source==null||!identical(source,targetSource)||movingId==targetId)return;
    final from=source.indexWhere((node)=>node.id==movingId);
    if(from<0)return;
    _snapshot();
    setState((){
      final moving=source.removeAt(from);
      final targetIndex=source.indexWhere((node)=>node.id==targetId);
      if(targetIndex>=0)source.insert(targetIndex,moving);
      else source.add(moving);
    });
  }
  Widget _previewNestedDropTarget(_Node child,List<_Node> siblings){
    return DragTarget<int>(
      onWillAcceptWithDetails:(details)=>details.data!=child.id&&identical(_siblingsForNode(details.data),siblings),
      onAcceptWithDetails:(details)=>_moveExistingNodeBefore(details.data,child.id),
      builder:(context,candidates,rejected)=>AnimatedContainer(
        duration:const Duration(milliseconds:100),
        decoration:BoxDecoration(border:Border(top:BorderSide(color:candidates.isNotEmpty?const Color(0xFF2563EB):Colors.transparent,width:candidates.isNotEmpty?3:0))),
        child:_previewTreeNode(child),
      ),
    );
  }
  Widget _previewTreeNode(_Node n,{int? index,bool root=false}){

    final active=n.id==selectedId||selectedIds.contains(n.id);
    Widget content;
    if(const {'column','row','container','card','listView','drawer'}.contains(n.kind)){
      final children=n.children;
      final empty=children.isEmpty;
      final rendered=empty
        ? <Widget>[Container(
            constraints:const BoxConstraints(minHeight:54,minWidth:70),
            alignment:Alignment.center,
            decoration:BoxDecoration(border:Border.all(color:const Color(0xFF60A5FA)),borderRadius:BorderRadius.circular(7),color:const Color(0xFFEFF6FF)),
            child:Text(n.kind=='drawer'?'قائمة جانبية':'أفلت عنصراً هنا',style:const TextStyle(color:Color(0xFF2563EB),fontSize:10)),
          )]
        : children.map((child)=>_previewNestedDropTarget(child,children)).toList();
      if(n.kind=='card'&&n.text.trim().isNotEmpty){
        rendered.insert(0,Text(n.text,style:TextStyle(color:Color(n.color),fontSize:n.size,fontFamily:n.fontFamily)));
      }
      content=DragTarget<int>(
        onWillAcceptWithDetails:(details)=>_canAcceptExistingNode(details.data,n),
        onAcceptWithDetails:(details)=>_moveExistingNodeInto(details.data,n),
        builder:(context,movingCandidates,movingRejected)=>DragTarget<String>(
          key:ValueKey('visual_builder_child_drop_${n.id}'),
          onWillAcceptWithDetails:(_)=>true,
          onAcceptWithDetails:(details)=>_addChild(n.id,details.data),
          builder:(context,candidates,rejected){
            final isHovering=candidates.isNotEmpty||movingCandidates.isNotEmpty;
            final border=isHovering?const Color(0xFF2563EB):const Color(0xFF93C5FD);
            final child=n.kind=='row'
              ? SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:rendered))
              : Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered);
            return AnimatedContainer(
              duration:const Duration(milliseconds:120),
              constraints:const BoxConstraints(minHeight:64,minWidth:84),
              width:n.width>0?n.width:null,
              padding:EdgeInsets.all(n.padding),
              decoration:BoxDecoration(
                color:n.kind=='container'||n.kind=='card'||n.kind=='drawer'?Color(n.background):const Color(0xFFF8FAFC),
                border:Border.all(color:border,width:isHovering?2.5:1),
                borderRadius:BorderRadius.circular(n.radius),
                boxShadow:isHovering?const [BoxShadow(color:Color(0x553B82F6),blurRadius:9,spreadRadius:1)]:const [],
              ),
              child:child,
            );
          },
        ),
      );
    }else{
      final c=Color(n.color);
      switch(n.kind){
        case 'heading':content=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'text':content=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'button':content=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'image':content=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
        case 'card':content=Container(padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'nav':content=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
        case 'input':content=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
        case 'icon':content=Icon(_iconData(n.iconName),color:c,size:32);break;
        case 'divider':content=const Divider();break;
        default:content=SizedBox(height:n.height>0?n.height:18);
      }
    }
    return Draggable<int>(
      data:n.id,
      maxSimultaneousDrags:1,
      feedback:Material(
        color:Colors.transparent,
        child:ConstrainedBox(
          constraints:const BoxConstraints(maxWidth:220),
          child:Opacity(
            opacity:.88,
            child:DecoratedBox(
              decoration:BoxDecoration(color:const Color(0xFFEFF6FF),border:Border.all(color:const Color(0xFF2563EB),width:2),borderRadius:BorderRadius.circular(9),boxShadow:const [BoxShadow(color:Color(0x553B82F6),blurRadius:12)]),
              child:Padding(padding:const EdgeInsets.all(10),child:Text(n.text.isEmpty?n.kind:n.text,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF1E3A8A),fontSize:12,fontWeight:FontWeight.w700))),
            ),
          ),
        ),
      ),
      child:GestureDetector(
        key:ValueKey('visual_builder_canvas_node_${n.kind}_${n.id}'),
        onLongPress:()=>_toggleGroupNode(n),
        onDoubleTap:()=>_editInlineText(n),
        onTap:()=>_selectNode(n),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(active)_canvasContextPill(n),
          Container(
            margin:EdgeInsets.symmetric(vertical:n.spacing,horizontal:n.marginHorizontal),
            padding:EdgeInsets.all(active?3:1),
            decoration:BoxDecoration(border:Border.all(color:active?violet:_showLayoutBounds&&const {'container','row','column','padding'}.contains(n.kind)?const Color(0xFF38BDF8):Colors.transparent,width:active?1.5:_showLayoutBounds&&const {'container','row','column','padding'}.contains(n.kind)?1:0),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),
            child:root
              ? Row(children:[
                  Expanded(child:Padding(
                    padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container'}.contains(n.kind)?0:n.padding),
                    child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:content)),
                  )),
                  if(index!=null)ReorderableDragStartListener(index:index,child:Tooltip(message:'اسحب لإعادة الترتيب',child:Icon(Icons.drag_indicator,color:active?violet:Colors.blueGrey,size:16))),
                ])
              : Padding(padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container'}.contains(n.kind)?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:null,height:n.height>0?n.height:null,child:content))),
          ),
        ]),
      ),
    );
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Row(children:[
      const Icon(Icons.phone_iphone,color:cyan,size:16),const SizedBox(width:6),
      const Expanded(child:Text('المعاينة الفورية',key:ValueKey('visual_builder_mobile_tab_0'),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
      PopupMenuButton<int>(tooltip:'الشاشات',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:17)),
    ])),
    _canvasMicroToolbar(),
    Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:2),child:Row(children:[Expanded(child:Text(screenTitle,style:const TextStyle(color:Colors.white54,fontSize:9))),Text('${devicePreset==0?360:devicePreset==1?412:768}px',style:const TextStyle(color:cyan,fontSize:9))])),
    Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:[
PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),
IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent,size:18)),
IconButton(tooltip:'إعادة تسمية الشاشة',onPressed:_rename,icon:const Icon(Icons.edit_outlined,color:cyan,size:18)),
PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan,size:17),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
IconButton(tooltip:'توليد الكود',onPressed:_showGeneratedCode,icon:const Icon(Icons.code,color:cyan,size:18)),
IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan,size:18)),
IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan,size:18)),
IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70,size:18)),
IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70,size:18)),
IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan,size:18)),
IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan,size:18)),
IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan,size:18)),
IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan,size:18)),
if(widget.embedded)IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan,size:18)),
if(widget.embedded)IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan,size:18)),
DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:10),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
IconButton(tooltip:'استيراد صورة / OCR',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan,size:18)),
PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'تصغير',onPressed:()=>setState(()=>_canvasZoom=(_canvasZoom-.1).clamp(.6,1.4)),icon:const Icon(Icons.zoom_out,color:Colors.white70,size:18)),Padding(padding:const EdgeInsets.symmetric(horizontal:2),child:Text('${(_canvasZoom*100).round()}%',style:const TextStyle(color:Colors.white54,fontSize:9))),IconButton(tooltip:'تكبير',onPressed:()=>setState(()=>_canvasZoom=(_canvasZoom+.1).clamp(.6,1.4)),icon:const Icon(Icons.zoom_in,color:Colors.white70,size:18)),IconButton(tooltip:'ملاءمة الشاشة',onPressed:()=>setState(()=>_canvasZoom=1),icon:const Icon(Icons.fit_screen,color:Colors.white70,size:18)),IconButton(tooltip:'عرض الكود الناتج',onPressed:_showGeneratedCode,icon:const Icon(Icons.code,color:cyan,size:18)),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18)),IconButton(tooltip:'حدود العناصر',onPressed:()=>setState(()=>_showLayoutBounds=!_showLayoutBounds),icon:Icon(Icons.border_outer,color:_showLayoutBounds?cyan:Colors.white38,size:18))])))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?360.0:devicePreset==1?412.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-8:(box.maxHeight-12).clamp(220.0,900.0);return Center(child:Transform.scale(scale:_canvasZoom,child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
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
              child:_previewTreeNode(nodes[index],index:index,root:true),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ])))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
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
        OutlinedButton.icon(onPressed:_normalizeSelectedSpacing,icon:const Icon(Icons.space_bar,size:14),label:const Text('توزيع رأسي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedHeights,icon:const Icon(Icons.height,size:14),label:const Text('توحيد الارتفاع',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),if(n!=null&&const {'column','row','container','card','listView','drawer'}.contains(n.kind))IconButton(tooltip:'إضافة عنصر داخل الحاوية',onPressed:()=>_chooseNestedChild(n.id),icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),_slider('الهامش الأفقي',n.marginHorizontal,0,32,(v)=>setState(()=>n.marginHorizontal=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(const {'button','card','container'}.contains(n.kind))... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v){_snapshot();setState(()=>n.background=v);},n.background)]]))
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

  VisualAstNode _toAstNode(_Node node) {
    final type = switch (node.kind) {
      'heading' || 'text' => VisualAstNodeType.text,
      'button' => VisualAstNodeType.button,
      'image' => VisualAstNodeType.image,
      'card' => VisualAstNodeType.card,
      'input' => VisualAstNodeType.textField,
      'icon' => VisualAstNodeType.icon,
      'divider' => VisualAstNodeType.divider,
      'spacer' => VisualAstNodeType.spacer,
      'row' => VisualAstNodeType.row,
      'column' => VisualAstNodeType.column,
      'listView' => VisualAstNodeType.listView,
      'container' => VisualAstNodeType.container,
      _ => VisualAstNodeType.custom,
    };
    final properties = <String, Object?>{
      'legacyKind': node.kind,
      'text': node.text,
      'color': node.color,
      'background': node.background,
      'size': node.size,
      'padding': node.padding,
      'radius': node.radius,
      'height': node.height,
      'width': node.width,
      'spacing': node.spacing,
      'marginHorizontal': node.marginHorizontal,
      'alignment': node.alignment,
      'fontFamily': node.fontFamily,
      'actionTargetPageId': node.actionTargetPageId,
    };
    return VisualAstNode(
      id: node.id.toString(),
      type: type,
      properties: properties,
      children: node.children.map(_toAstNode).toList(),
      events: <String>{
        ...node.events.keys.where((key)=>!key.startsWith('__visualBlocks_')),
        ...node.events.keys
            .where((key)=>key.startsWith('__visualBlocks_'))
            .map((key)=>key.substring('__visualBlocks_'.length)),
      }.map((eventName) {
        final blocks=<VisualAstBlock>[];
        final rawBlocks=_visualBlocks(node,eventName);
        for(final raw in rawBlocks){
          try{blocks.add(VisualAstBlock.fromJson(Map<String,Object?>.from(raw)));}catch(_){}
        }
        final source=node.events[eventName]?.trim()??'';
        if(source.isNotEmpty){
          blocks.add(VisualAstBlock(
            id:'source-${node.id}-$eventName',
            type:VisualAstBlockType.callFunction,
            inputs:{'source':source,'language':'dart'},
          ));
        }
        return VisualAstEvent(
          id:'event-${node.id}-$eventName',
          name:eventName,
          trigger:eventName,
          blocks:blocks,
        );
      }).toList(),
    );
  }

  Map<String, dynamic> _fromAstNode(VisualAstNode node) {
    final properties = Map<String, Object?>.from(node.properties);
    final events = <String, String>{};
    for (final event in node.events) {
      final sourceBlocks=event.blocks.where((block)=>block.type==VisualAstBlockType.callFunction);
      if(sourceBlocks.isNotEmpty){
        final source=sourceBlocks.first.inputs['source'];
        if(source is String)events[event.name]=source;
      }
      final visualBlocks=event.blocks.where((block)=>block.type!=VisualAstBlockType.callFunction).toList();
      if(visualBlocks.isNotEmpty){
        events['__visualBlocks_${event.name}']=jsonEncode(visualBlocks.map((block)=>block.toJson()).toList());
      }
    }
    return {
      'id': int.tryParse(node.id) ?? 0,
      'type': properties['legacyKind']?.toString() ?? switch (node.type) {
        VisualAstNodeType.text => 'text',
        VisualAstNodeType.button => 'button',
        VisualAstNodeType.image => 'image',
        VisualAstNodeType.icon => 'icon',
        VisualAstNodeType.card => 'card',
        VisualAstNodeType.textField => 'input',
        VisualAstNodeType.row => 'row',
        VisualAstNodeType.column => 'column',
        VisualAstNodeType.listView => 'listView',
        VisualAstNodeType.container => 'container',
        VisualAstNodeType.divider => 'divider',
        VisualAstNodeType.spacer => 'spacer',
        _ => 'container',
      },
      'properties': properties,
      'events': events,
      'children': node.children.map(_fromAstNode).toList(),
    };
  }

  VisualBuilderAst _buildAstDocument() {
    _syncActivePage();
    return VisualBuilderAst(
      id: 'bisho-visual-${pages.first.id}',
      name: screenTitle,
      target: language.toLowerCase(),
      screens: pages.map((page) => VisualAstScreen(
        id: page.id.toString(),
        name: page.title,
        initial: page.id == pages.first.id,
        nodes: page.nodes.map(_toAstNode).toList(),
      )).toList(),
    );
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    final ast = _buildAstDocument();
    final astIssues = ast.validate();
    if (astIssues.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ بنية التصميم: ${astIssues.first}')),
        );
      }
      return;
    }
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'format':'bisho-visual-builder-draft',
      'schemaVersion':VisualBuilderAst.currentSchemaVersion,
      'ast':ast.toJson(),
      // Keep legacy fields for older installed app versions.
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.map((item)=>item.toJson()).toList(),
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
      List<_Node> saved;
      List<_BuilderPage> savedPages;
      if (data['ast'] is Map) {
        final ast = VisualBuilderAst.fromJson(
          Map<String, Object?>.from(data['ast'] as Map),
        );
        final astIssues = ast.validate();
        if (astIssues.isNotEmpty) {
          throw FormatException('Invalid visual AST: ${astIssues.first}');
        }
        savedPages = ast.screens.map((page) => _BuilderPage(
          int.tryParse(page.id) ?? 0,
          page.name,
          page.nodes.map((node) => _Node.fromJson(_fromAstNode(node))).toList(),
        )).toList();
        saved = savedPages.first.nodes.map((node) => node.copy()).toList();
      } else {
        // Backward compatibility with drafts saved before the AST format.
        saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
        savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      }
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>_walkNodes(p.nodes)).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        variables..clear()..addAll(((data['variables'] as List?)??const []).whereType<Map>().map((item)=>_VisualVariable.fromJson(Map<String,dynamic>.from(item))));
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
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList()});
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
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry as Map)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    _snapshot();
    setState((){
      for(final old in saved){
        final clone=_cloneWithFreshIds(old);
        for(final nested in _walkNodes([clone])){
          if(nested.actionTargetPageId!=null&&!pages.any((page)=>page.id==nested.actionTargetPageId)){
            nested.actionTargetPageId=null;
          }
        }
        nodes.add(clone);
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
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
        if(n.kind=='button'||n.kind=='card'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'){n.color=pair.$1;}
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
  Future<void> _showMobileDesignerPanel(String title, Widget child) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: bg,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .52,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
              IconButton(tooltip:'إغلاق اللوحة',onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close, color: Colors.white70)),
            ]),
            const Divider(color: Colors.white12, height: 1),
            const SizedBox(height: 8),
            Expanded(child: child),
          ]),
        ),
      ),
    );
  }

  Widget _mobileDesignerTopBar()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:7,vertical:3),
    decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
    child:ListView(scrollDirection:Axis.horizontal,children:[
      PopupMenuButton<int>(
        tooltip:'الشاشات',
        icon:const Icon(Icons.layers_outlined,color:cyan),
        onSelected:_openPage,
        itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList(),
      ),
      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),
      IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),
      IconButton(tooltip:'إعادة تسمية الشاشة',onPressed:_rename,icon:const Icon(Icons.edit_outlined,color:cyan)),
      PopupMenuButton<String>(
        tooltip:'قوالب جاهزة',
        icon:const Icon(Icons.auto_awesome,color:cyan),
        onSelected:_applyTemplate,
        itemBuilder:(_)=>const [
          PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),
          PopupMenuItem(value:'store',child:Text('متجر')),
          PopupMenuItem(value:'profile',child:Text('ملف شخصي')),
          PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),
          PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متعدد الشاشات')),
        ],
      ),
      DropdownButton<int>(
        value:target,dropdownColor:panel,underline:const SizedBox.shrink(),
        style:const TextStyle(color:Colors.white,fontSize:11),
        items:const [
          DropdownMenuItem(value:0,child:Text('Flutter')),
          DropdownMenuItem(value:1,child:Text('HTML')),
          DropdownMenuItem(value:2,child:Text('React')),
          DropdownMenuItem(value:3,child:Text('Vue')),
          DropdownMenuItem(value:4,child:Text('SwiftUI')),
          DropdownMenuItem(value:5,child:Text('Compose')),
        ],
        onChanged:(value)=>setState(()=>target=value??target),
      ),
      IconButton(tooltip:'استيراد صورة / OCR',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
      IconButton(tooltip:'حفظ كمكوّن',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
      IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
      IconButton(tooltip:'فحص التصميم',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    ]),
  );

  Widget _mobilePropertyBar(){
    final node=selected;
    if(node==null)return Container(
      height:48,alignment:Alignment.center,
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12)),
      child:const Text('اختر عنصراً لعرض خصائصه',style:TextStyle(color:Colors.white54,fontSize:11)),
    );
    Widget action(String label,IconData icon,VoidCallback onTap)=>Padding(
      padding:const EdgeInsetsDirectional.only(end:6),
      child:OutlinedButton(
        onPressed:onTap,
        style:OutlinedButton.styleFrom(
          foregroundColor:Colors.white,
          side:const BorderSide(color:Color(0x558B5CF6)),
          padding:const EdgeInsets.symmetric(horizontal:10,vertical:8),
          visualDensity:VisualDensity.compact,
        ),
        child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,size:15,color:cyan),const SizedBox(width:5),Text(label,style:const TextStyle(fontSize:10))]),
      ),
    );
    Future<void> editNumber(String label,double current,ValueChanged<double> apply) async {
      final value=await _requestText(title:label,initialValue:current.toString(),label:label,confirmLabel:'تطبيق');
      final parsed=double.tryParse(value??'');
      if(!mounted||parsed==null||!parsed.isFinite||parsed<0)return;
      _snapshot();setState(()=>apply(parsed));
    }
    return Container(
      height:50,
      padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:ListView(scrollDirection:Axis.horizontal,children:[
        action('النص',Icons.text_fields,()async{
          final value=await _requestText(title:'محتوى العنصر',initialValue:node.text,label:'النص',confirmLabel:'حفظ');
          if(!mounted||value==null)return;_snapshot();setState(()=>node.text=value);
        }),
        action('العرض',Icons.width_wide,()=>editNumber('العرض',node.width,(v)=>node.width=v)),
        action('الارتفاع',Icons.height,()=>editNumber('الارتفاع',node.height,(v)=>node.height=v)),
        action('Padding',Icons.padding,()=>editNumber('المسافة الداخلية',node.padding,(v)=>node.padding=v)),
        action('Margin V',Icons.space_bar,()=>editNumber('الهامش الرأسي',node.spacing,(v)=>node.spacing=v)),
        action('Margin H',Icons.swap_horiz,()=>editNumber('الهامش الأفقي',node.marginHorizontal,(v)=>node.marginHorizontal=v)),
        action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',_colors((v)=>setState(()=>node.color=v),node.color))),
        action('المحاذاة',Icons.align_horizontal_center,(){
          _showMobileDesignerPanel('محاذاة العنصر',Wrap(spacing:8,children:[
            for(final item in const [('تمدد','stretch'),('بداية','start'),('توسيط','center'),('نهاية','end')])
              OutlinedButton(onPressed:(){_snapshot();setState(()=>node.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1)),
          ]));
        }),
        action('الأحداث',Icons.bolt,()=>_showMobileDesignerPanel('أحداث العنصر',_eventEditor(node))),
      ]),
    );
  }

  String _visualBlocksKey(String eventName)=>'__visualBlocks_$eventName';
  List<Map<String,dynamic>> _visualBlocks(_Node node,String eventName){
    try{
      final decoded=jsonDecode(node.events[_visualBlocksKey(eventName)]??'[]');
      if(decoded is! List)return <Map<String,dynamic>>[];
      return decoded.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
    }catch(_){return <Map<String,dynamic>>[];}
  }
  bool _commitVisualBlock({
    required int pageId,
    required int nodeId,
    required String eventName,
    required Map<String,dynamic> block,
  }) {
    if(!mounted)return false;
    final isActive=activePageId==pageId;
    if(!pages.any((page)=>page.id==pageId))return false;

    // Snapshot first: it synchronizes the active editor tree into the page
    // model. Resolve the node only after that synchronization so the write
    // always targets the page's current canonical tree, never a stale widget
    // reference captured before an async configuration dialog.
    _snapshot();
    final pageIndex=pages.indexWhere((page)=>page.id==pageId);
    if(pageIndex<0)return false;
    final page=pages[pageIndex];
    final targetNode=isActive
      ? _findNodeById(nodeId)
      : _findNodeById(nodeId,page.nodes);
    if(targetNode==null)return false;

    final updated=_visualBlocks(targetNode,eventName)
      ..add(Map<String,dynamic>.from(block));
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(updated);

    // Active-page edits are committed to the live editor tree first, then
    // synchronized into the page snapshot. Inactive pages are updated in
    // their own stored tree. This avoids writing to a copied page node and
    // subsequently overwriting that write during export synchronization.
    if(isActive)_syncActivePage();
    setState((){});
    return true;
  }
  Future<void> _addVisualBlock(_Node node,String type,{String eventName='onPressed',VoidCallback? onCommitted}) async {
    // Keep stable identifiers, not a mutable node reference, across dialogs.
    // The active page/tree can be rebuilt while the user configures a block.
    final nodeId=node.id;
    final pageId=activePageId;
    final targetEvent=eventName;
    final block=<String,dynamic>{'id':'block-$nodeId-${DateTime.now().microsecondsSinceEpoch}','type':type,'inputs':<String,dynamic>{}};
    if(type=='showMessage'){
      final message=await _requestText(title:'كتلة عرض رسالة',initialValue:'تم بنجاح',label:'نص الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'message':message};
    }else if(type=='callFunction'){
      final name=await _requestText(title:'استدعاء دالة',initialValue:'refreshData',label:'اسم دالة Dart',confirmLabel:'التالي');
      if(!mounted||name==null||name.trim().isEmpty)return;
      final arguments=await _requestText(title:'وسائط الدالة',initialValue:'',label:'وسائط مفصولة بفواصل (اختياري)',confirmLabel:'إضافة');
      if(!mounted||arguments==null)return;
      block['inputs']={'name':name.trim(),'arguments':arguments.trim()};
    }else if(type=='showDialog'){
      final title=await _requestText(title:'عنوان مربع الحوار',initialValue:'تأكيد العملية',label:'العنوان',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final message=await _requestText(title:'محتوى مربع الحوار',initialValue:'هل تريد المتابعة؟',label:'الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'title':title,'message':message};
    }else if(type=='navigate'){
      final pageId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('انتقال إلى شاشة'),
        children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
      ));
      if(!mounted||pageId==null)return;
      block['inputs']={'screenId':pageId};
    }else if(type=='setVariable'){
      final name=await _requestText(title:'إنشاء متغير',initialValue:'counter',label:'اسم المتغير',confirmLabel:'التالي');
      if(!mounted||name==null||name.isEmpty)return;
      final expression=await _requestText(title:'قيمة المتغير',initialValue:'0',label:'قيمة Dart أو نص',confirmLabel:'إضافة');
      if(!mounted||expression==null)return;
      block['inputs']={'name':name,'expression':expression};
    }else if(type=='ifElse'){
      final conditionType=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'compare'),child:const Text('مقارنة قيمتين')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'logical'),child:const Text('شرط منطقي AND / OR')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'literal'),child:const Text('شرط مباشر true / false')),
        ],
      ));
      if(!mounted||conditionType==null)return;
      Map<String,dynamic> condition;
      if(conditionType=='compare'){
        final left=await _requestText(title:'القيمة الأولى',initialValue:'counter',label:'تعبير Dart',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('عامل المقارنة'),
          children:[for(final op in const ['==','!=','>','<','>=','<='])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,op),child:Text(op))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'القيمة الثانية',initialValue:'0',label:'تعبير Dart',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'compare','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='logical'){
        final left=await _requestText(title:'الشرط الأول',initialValue:'isLoggedIn',label:'تعبير Dart منطقي',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('العامل المنطقي'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'&&'),child:const Text('AND · &&')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'||'),child:const Text('OR · ||'))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'الشرط الثاني',initialValue:'hasPermission',label:'تعبير Dart منطقي',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'logical','inputs':{'left':left,'operator':operator,'right':right}};
      }else{
        final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('قيمة الشرط'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false'))],
        ));
        if(!mounted||value==null)return;
        condition={'id':'${block['id']}-condition','type':'literal','inputs':{'value':value}};
      }
      final message=await _requestText(title:'إجراء عند تحقق الشرط',initialValue:'الشرط تحقق',label:'رسالة فرع If',confirmLabel:'التالي');
      if(!mounted||message==null)return;
      final elseMessage=await _requestText(title:'إجراء فرع Else',initialValue:'',label:'اتركه فارغاً إذا لا تريد فرع Else',confirmLabel:'إضافة الشرط');
      if(!mounted||elseMessage==null)return;
      block['inputs']={'condition':condition};
      block['children']=[{'id':'${block['id']}-child','type':'showMessage','inputs':{'message':message}}];
      if(elseMessage.trim().isNotEmpty){
        block['inputs']['elseBlocks']=[{'id':'${block['id']}-else','type':'showMessage','inputs':{'message':elseMessage}}];
      }
    }else if(type=='loop'){
      final rawCount=await _requestText(title:'حلقة تكرار',initialValue:'3',label:'عدد التكرارات (0 - 10000)',confirmLabel:'التالي');
      if(!mounted||rawCount==null)return;
      final count=int.tryParse(rawCount);
      if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}
      final message=await _requestText(title:'محتوى الحلقة',initialValue:'التكرار يعمل',label:'رسالة داخل الحلقة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'count':count,'index':'index_${node.id}'};
      block['children']=[{'id':'${block['id']}-child','type':'showMessage','inputs':{'message':message}}];
    }else if(type=='httpRequest'){
      final url=await _requestText(title:'طلب HTTP',initialValue:'https://example.com/api',label:'رابط API',confirmLabel:'التالي');
      if(!mounted||url==null||url.isEmpty)return;
      final method=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('طريقة الطلب'),
        children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item),child:Text(item))],
      ));
      if(!mounted||method==null)return;
      String body='';
      if(method=='POST'||method=='PUT'){
        final value=await _requestText(title:'جسم الطلب',initialValue:'{}',label:'JSON أو نص الطلب',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        body=value;
      }
      block['inputs']={'url':url,'method':method,'body':body,'responseVariable':'response_${node.id}'};
    }else if(type=='setText'||type=='setColor'){
      final targets=_walkNodes(nodes).toList();
      if(targets.isEmpty)return;
      final targetId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر العنصر المستهدف'),
        children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList(),
      ));
      if(!mounted||targetId==null)return;
      if(type=='setText'){
        final value=await _requestText(title:'تغيير نص العنصر',initialValue:'نص جديد',label:'النص الجديد',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'targetNodeId':targetId,'text':value};
      }else{
        final property=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع اللون'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'text'),child:const Text('لون النص'))],
        ));
        if(!mounted||property==null)return;
        final color=await _requestText(title:'تغيير اللون',initialValue:'#2563EB',label:'HEX مثل #2563EB',confirmLabel:'إضافة');
        if(!mounted||color==null)return;
        block['inputs']={'targetNodeId':targetId,'property':property,'color':color};
      }
    }else if(type=='openUrl'){
      final url=await _requestText(title:'فتح رابط خارجي',initialValue:'https://example.com',label:'الرابط URL',confirmLabel:'إضافة');
      if(!mounted||url==null||url.isEmpty)return;
      block['inputs']={'url':url};
    }else if(type=='pickFile'){
      final variable=await _requestText(title:'اختيار ملف',initialValue:'selectedFilePath',label:'اسم متغير مسار الملف',confirmLabel:'إضافة');
      if(!mounted||variable==null||variable.isEmpty)return;
      block['inputs']={'variable':variable};
    }else if(type=='pickImage'){
      final source=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('مصدر الصورة'),
        children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'camera'),child:const Text('الكاميرا')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'gallery'),child:const Text('المعرض'))],
      ));
      if(!mounted||source==null)return;
      final variable=await _requestText(title:'مسار الصورة',initialValue:'selectedImagePath',label:'اسم متغير مسار الصورة',confirmLabel:'إضافة');
      if(!mounted||variable==null||variable.isEmpty)return;
      block['inputs']={'source':source,'variable':variable};
    }else if(type=='playAudio'){
      final url=await _requestText(title:'تشغيل ملف صوتي',initialValue:'https://example.com/audio.mp3',label:'رابط الملف الصوتي',confirmLabel:'إضافة');
      if(!mounted||url==null||url.isEmpty)return;
      block['inputs']={'url':url};
    }else if(type=='hiveSave'||type=='hiveRead'){
      final box=await _requestText(title:'قاعدة Hive',initialValue:'app',label:'اسم صندوق التخزين',confirmLabel:'التالي');
      if(!mounted||box==null||box.isEmpty)return;
      final key=await _requestText(title:'مفتاح Hive',initialValue:'user_value',label:'المفتاح',confirmLabel:'التالي');
      if(!mounted||key==null||key.isEmpty)return;
      if(type=='hiveSave'){
        final value=await _requestText(title:'قيمة Hive',initialValue:'hello',label:'القيمة النصية',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'box':box,'key':key,'value':value};
      }else{
        final variable=await _requestText(title:'قراءة Hive',initialValue:'storedValue',label:'اسم المتغير الناتج',confirmLabel:'إضافة');
        if(!mounted||variable==null||variable.isEmpty)return;
        block['inputs']={'box':box,'key':key,'variable':variable};
      }
    }else if(type=='firebaseSignIn'){
      final inputNodes=_walkNodes(nodes).where((item)=>item.kind=='input').toList();
      if(inputNodes.length<2){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أضف حقلي إدخال للبريد وكلمة المرور أولاً.')));
        return;
      }
      final emailNodeId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل البريد الإلكتروني'),
        children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||emailNodeId==null)return;
      final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
      final passwordNodeId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل كلمة المرور'),
        children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||passwordNodeId==null)return;
      block['inputs']={'emailNodeId':emailNodeId,'passwordNodeId':passwordNodeId};
    }else if(type=='firestoreWrite'||type=='firestoreRead'){
      final collection=await _requestText(title:'Firestore',initialValue:'users',label:'اسم المجموعة Collection',confirmLabel:'التالي');
      if(!mounted||collection==null||collection.isEmpty)return;
      final document=await _requestText(title:'مستند Firestore',initialValue:'user_1',label:'معرّف المستند Document ID',confirmLabel:'التالي');
      if(!mounted||document==null||document.isEmpty)return;
      if(type=='firestoreWrite'){
        final json=await _requestText(title:'بيانات المستند',initialValue:'{"name":"User"}',label:'كائن JSON صالح',confirmLabel:'إضافة');
        if(!mounted||json==null)return;
        block['inputs']={'collection':collection,'document':document,'json':json};
      }else{
        final variable=await _requestText(title:'قراءة المستند',initialValue:'userData',label:'اسم متغير البيانات',confirmLabel:'إضافة');
        if(!mounted||variable==null||variable.isEmpty)return;
        block['inputs']={'collection':collection,'document':document,'variable':variable};
      }
    }else if(type=='saveLocal'||type=='readLocal'){
      final key=await _requestText(title:type=='saveLocal'?'حفظ محلي':'قراءة محلية',initialValue:'user_value',label:'مفتاح التخزين',confirmLabel:'التالي');
      if(!mounted||key==null||key.isEmpty)return;
      if(type=='saveLocal'){
        final value=await _requestText(title:'قيمة التخزين',initialValue:'hello',label:'النص المراد حفظه',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'key':key,'value':value};
      }else{
        block['inputs']={'key':key,'variable':'saved_${node.id}'};
      }
    }
    final committed=_commitVisualBlock(
      pageId:pageId,
      nodeId:nodeId,
      eventName:targetEvent,
      block:block,
    );
    if(committed)onCommitted?.call();
  }
  Future<void> _editVisualBlock(_Node node,int index,{String eventName='onPressed'}) async {
    final blocks=_visualBlocks(node,eventName);
    if(index<0||index>=blocks.length)return;
    final original=Map<String,dynamic>.from(blocks[index]);
    final type=original['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((original['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String label,String key,{String fallback=''})=>
      _requestText(title:title,label:label,initialValue:inputs[key]?.toString()??fallback,confirmLabel:'حفظ التعديل');
    switch(type){
      case 'showMessage':
      case 'openUrl':
      case 'playAudio':
        final key=type=='showMessage'?'message':'url';
        final value=await ask(type=='showMessage'?'تعديل الرسالة':type=='openUrl'?'تعديل الرابط':'تعديل رابط الصوت',type=='showMessage'?'نص الرسالة':'URL',key,fallback:type=='showMessage'?'تم بنجاح':'https://example.com');
        if(!mounted||value==null)return;
        inputs[key]=value;
        break;
      case 'showDialog':
        final title=await ask('تعديل عنوان الحوار','العنوان','title',fallback:'تأكيد');
        if(!mounted||title==null)return;
        final message=await ask('تعديل محتوى الحوار','الرسالة','message',fallback:'هل تريد المتابعة؟');
        if(!mounted||message==null)return;
        inputs['title']=title;inputs['message']=message;
        break;
      case 'callFunction':
        final name=await ask('تعديل الدالة','اسم الدالة','name',fallback:'refreshData');
        if(!mounted||name==null||name.isEmpty)return;
        final args=await ask('تعديل وسائط الدالة','وسائط مفصولة بفواصل','arguments');
        if(!mounted||args==null)return;
        inputs['name']=name;inputs['arguments']=args;
        break;
      case 'setVariable':
        final name=await ask('تعديل المتغير','اسم المتغير','name',fallback:'counter');
        if(!mounted||name==null||name.isEmpty)return;
        final value=await ask('تعديل القيمة','تعبير Dart','expression',fallback:'0');
        if(!mounted||value==null)return;
        inputs['name']=name;inputs['expression']=value;
        break;
      case 'httpRequest':
        final url=await ask('تعديل طلب HTTP','رابط API','url',fallback:'https://example.com/api');
        if(!mounted||url==null||url.isEmpty)return;
        final method=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('طريقة الطلب'),
          children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item),child:Text(item))],
        ));
        if(!mounted||method==null)return;
        inputs['url']=url;inputs['method']=method;
        if(method=='POST'||method=='PUT'){
          final body=await ask('تعديل جسم الطلب','JSON أو نص','body',fallback:'{}');
          if(!mounted||body==null)return;
          inputs['body']=body;
        }
        break;
      case 'pickFile':
      case 'pickImage':
      case 'hiveRead':
        final key='variable';
        final value=await ask('تعديل اسم المتغير','اسم المتغير',key,fallback:'resultValue');
        if(!mounted||value==null||value.isEmpty)return;
        inputs[key]=value;
        break;
      case 'hiveSave':
        final box=await ask('تعديل صندوق Hive','اسم الصندوق','box',fallback:'app');
        if(!mounted||box==null||box.isEmpty)return;
        final key=await ask('تعديل مفتاح Hive','المفتاح','key',fallback:'value');
        if(!mounted||key==null||key.isEmpty)return;
        final value=await ask('تعديل قيمة Hive','القيمة','value');
        if(!mounted||value==null)return;
        inputs['box']=box;inputs['key']=key;inputs['value']=value;
        break;
      case 'firestoreWrite':
      case 'firestoreRead':
        final collection=await ask('تعديل مجموعة Firestore','Collection','collection',fallback:'users');
        if(!mounted||collection==null||collection.isEmpty)return;
        final document=await ask('تعديل المستند','Document ID','document',fallback:'user_1');
        if(!mounted||document==null||document.isEmpty)return;
        inputs['collection']=collection;inputs['document']=document;
        if(type=='firestoreWrite'){
          final json=await ask('تعديل بيانات Firestore','JSON','json',fallback:'{}');
          if(!mounted||json==null)return;
          inputs['json']=json;
        }else{
          final variable=await ask('تعديل متغير Firestore','اسم المتغير','variable',fallback:'documentData');
          if(!mounted||variable==null)return;
          inputs['variable']=variable;
        }
        break;
      default:
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تحرير هذه الكتلة يتم بحذفها وإضافتها من جديد حالياً.')));
        return;
    }
    _snapshot();
    blocks[index]={...original,'inputs':inputs};
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _removeVisualBlock(_Node node,int index,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    if(index<0||index>=blocks.length)return;
    _snapshot();
    blocks.removeAt(index);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _moveVisualBlock(_Node node,int index,int delta,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _reorderVisualBlock(_Node node,int oldIndex,int newIndex,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    if(oldIndex<0||oldIndex>=blocks.length)return;
    if(newIndex>oldIndex)newIndex--;
    if(newIndex<0||newIndex>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(oldIndex);
    blocks.insert(newIndex,moving);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  String _visualBlockDart(Map<String,dynamic> block){
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    switch(block['type']){
      case 'showMessage':
        return "ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));";
      case 'navigate':
        final id=(inputs['screenId'] as num?)?.toInt();
        if(id==null||!pages.any((page)=>page.id==id))return '';
        return "Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen$id()));";
      default:return '';
    }
  }
  String _eventCallback(_Node node,String eventName,{String? argument}){
    final compiled=const VisualBlockDartCompiler().compile(
      _visualBlocks(node,eventName),
      validScreenIds:pages.map((page)=>page.id).toSet(),
    );
    final statements=<String>[];
    final source=node.events[eventName]?.trim()??'';
    if(source.isNotEmpty)statements.add(source);
    if(compiled.code.trim().isNotEmpty)statements.add(compiled.code);
    if(statements.isNotEmpty){
      final body=statements.join(' ');
      final signature=argument==null?'()':'($argument)';
      return compiled.isAsync?'$signature async { $body }':'$signature { $body }';
    }
    if(eventName=='onPressed'&&node.actionTargetPageId!=null)return '() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()))';
    return argument==null?'() {}':'($argument) {}';
  }
  String _buttonOnPressed(_Node node)=>_eventCallback(node,'onPressed');

  Widget _draggableBlockTool(String type, Widget child) => Draggable<String>(
    key: ValueKey('visual_builder_logic_tool_$type'),
    data: type,
    feedback: Material(
      color: Colors.transparent,
      elevation: 8,
      child: Opacity(opacity: .88, child: child),
    ),
    childWhenDragging: Opacity(opacity: .35, child: child),
    child: child,
  );

  Widget _eventEditor(_Node node)=>StatefulBuilder(
    builder:(context,refresh){
      // The bottom sheet may outlive the node instance captured when it opened.
      // Resolve the latest node by its stable id whenever the editor rebuilds.
      final editorNode=_findNodeById(node.id)??node;
      Future<void> addBlock(String type)=>_addVisualBlock(
        editorNode,type,eventName:_activeEventName,onCommitted:()=>refresh((){}),
      );
      return ListView(
    padding:const EdgeInsets.all(8),
    children:[
      const Text('الحدث المستهدف',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      DragTarget<String>(
        key: const ValueKey('visual_builder_logic_drop_zone'),
        onWillAccept:(type)=>type!=null,
        onAccept:(type){addBlock(type);},
        builder:(context,candidates,rejected)=>Container(
          constraints:const BoxConstraints(minHeight:64),
          margin:const EdgeInsets.symmetric(vertical:8),
          decoration:BoxDecoration(
            color:candidates.isNotEmpty?cyan.withOpacity(.12):const Color(0xFF172536),
            border:Border.all(color:candidates.isNotEmpty?cyan:Colors.white24,width:1.5),
            borderRadius:BorderRadius.circular(12),
          ),
          child:Padding(
            padding:const EdgeInsets.symmetric(horizontal:10,vertical:12),
            child:Wrap(
              alignment:WrapAlignment.center,
              crossAxisAlignment:WrapCrossAlignment.center,
              spacing:8,
              children:[
                Icon(Icons.add_circle_outline,color:candidates.isNotEmpty?cyan:Colors.white70,size:18),
                Text(candidates.isNotEmpty?'أفلت الكتلة هنا':'اسحب كتلة من الأدوات إلى هنا',
                  textAlign:TextAlign.center,
                  softWrap:true,
                  style:TextStyle(color:candidates.isNotEmpty?cyan:Colors.white70,fontSize:12,fontWeight:FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
      DropdownButton<String>(isExpanded:true,value:_activeEventName,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [
        DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
        DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
        DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة initState')),
        DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة dispose')),
      ],onChanged:(value){if(value!=null)setState(()=>_activeEventName=value);}),
      const SizedBox(height:6),
      TextFormField(
        key:ValueKey('event_${_activeEventName}_${editorNode.id}_$_propertyFieldRevision'),
        initialValue:editorNode.events[_activeEventName]??'',
        minLines:3,maxLines:7,
        style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:12),
        decoration:const InputDecoration(hintText:'// اكتب أوامر Dart التي تنفذ عند الضغط',border:OutlineInputBorder()),
        onChanged:(value){
          final eventKey='${editorNode.id}:$_activeEventName';
          if(_editingEventKey!=eventKey){
            _snapshot();
            _editingEventKey=eventKey;
          }
          setState(()=>editorNode.events[_activeEventName]=value);
        },
        onEditingComplete:()=>_editingEventKey=null,
        onFieldSubmitted:(_)=>_editingEventKey=null,
      ),
      if(_activeEventName=='onPressed'||_activeEventName=='onChanged') ...[
      const SizedBox(height:12),
      const Text('كتل مرئية — تُحفظ مع الحدث وتتحول إلى كود Flutter',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('showMessage', OutlinedButton.icon(onPressed:()=>addBlock('showMessage'),icon:const Icon(Icons.message_outlined,size:16),label:const Text('رسالة'))),
        _draggableBlockTool('showDialog', OutlinedButton.icon(onPressed:()=>addBlock('showDialog'),icon:const Icon(Icons.chat_bubble_outline,size:16),label:const Text('حوار'))),
        _draggableBlockTool('callFunction', OutlinedButton.icon(onPressed:()=>addBlock('callFunction'),icon:const Icon(Icons.functions,size:16),label:const Text('دالة'))),
        _draggableBlockTool('navigate', OutlinedButton.icon(onPressed:()=>addBlock('navigate'),icon:const Icon(Icons.navigation_outlined,size:16),label:const Text('انتقال'))),
        _draggableBlockTool('setVariable', OutlinedButton.icon(onPressed:()=>addBlock('setVariable'),icon:const Icon(Icons.data_object,size:16),label:const Text('متغير'))),
        _draggableBlockTool('ifElse', OutlinedButton.icon(onPressed:()=>addBlock('ifElse'),icon:const Icon(Icons.call_split,size:16),label:const Text('شرط'))),
        _draggableBlockTool('loop', OutlinedButton.icon(onPressed:()=>addBlock('loop'),icon:const Icon(Icons.repeat,size:16),label:const Text('تكرار'))),
        _draggableBlockTool('httpRequest', OutlinedButton.icon(onPressed:()=>addBlock('httpRequest'),icon:const Icon(Icons.cloud_outlined,size:16),label:const Text('HTTP'))),
        _draggableBlockTool('saveLocal', OutlinedButton.icon(onPressed:()=>addBlock('saveLocal'),icon:const Icon(Icons.save_outlined,size:16),label:const Text('حفظ'))),
        _draggableBlockTool('readLocal', OutlinedButton.icon(onPressed:()=>addBlock('readLocal'),icon:const Icon(Icons.folder_open,size:16),label:const Text('قراءة'))),
        _draggableBlockTool('setText', OutlinedButton.icon(onPressed:()=>addBlock('setText'),icon:const Icon(Icons.text_fields,size:16),label:const Text('تغيير نص'))),
        _draggableBlockTool('setColor', OutlinedButton.icon(onPressed:()=>addBlock('setColor'),icon:const Icon(Icons.palette_outlined,size:16),label:const Text('تغيير لون'))),
      ]),
      const SizedBox(height:8),
      const Text('التكاملات والخدمات',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('openUrl', OutlinedButton.icon(onPressed:()=>addBlock('openUrl'),icon:const Icon(Icons.open_in_new,size:16),label:const Text('رابط'))),
        _draggableBlockTool('pickFile', OutlinedButton.icon(onPressed:()=>addBlock('pickFile'),icon:const Icon(Icons.attach_file,size:16),label:const Text('ملف'))),
        _draggableBlockTool('pickImage', OutlinedButton.icon(onPressed:()=>addBlock('pickImage'),icon:const Icon(Icons.camera_alt_outlined,size:16),label:const Text('صورة/كاميرا'))),
        _draggableBlockTool('playAudio', OutlinedButton.icon(onPressed:()=>addBlock('playAudio'),icon:const Icon(Icons.volume_up_outlined,size:16),label:const Text('صوت'))),
        _draggableBlockTool('hiveSave', OutlinedButton.icon(onPressed:()=>addBlock('hiveSave'),icon:const Icon(Icons.storage,size:16),label:const Text('Hive حفظ'))),
        _draggableBlockTool('hiveRead', OutlinedButton.icon(onPressed:()=>addBlock('hiveRead'),icon:const Icon(Icons.storage_outlined,size:16),label:const Text('Hive قراءة'))),
        _draggableBlockTool('firebaseSignIn', OutlinedButton.icon(onPressed:()=>addBlock('firebaseSignIn'),icon:const Icon(Icons.verified_user_outlined,size:16),label:const Text('Firebase دخول'))),
        _draggableBlockTool('firestoreWrite', OutlinedButton.icon(onPressed:()=>addBlock('firestoreWrite'),icon:const Icon(Icons.cloud_upload_outlined,size:16),label:const Text('Firestore حفظ'))),
        _draggableBlockTool('firestoreRead', OutlinedButton.icon(onPressed:()=>addBlock('firestoreRead'),icon:const Icon(Icons.cloud_download_outlined,size:16),label:const Text('Firestore قراءة'))),
      ]),
      const SizedBox(height:8),
      DragTarget<String>(
        onWillAccept: (type) => type != null,
        onAccept: (type) { addBlock(type); },
        builder:(context,candidates,rejected)=>Container(
          decoration:BoxDecoration(
            border:Border.all(color:candidates.isNotEmpty?cyan:Colors.transparent,width:2),
            borderRadius:BorderRadius.circular(12),
          ),
          child:ConstrainedBox(
        constraints:const BoxConstraints(minHeight:72,maxHeight:260),
        child:ReorderableListView.builder(
          shrinkWrap:true,
          physics:const ClampingScrollPhysics(),
          itemCount:_visualBlocks(editorNode,_activeEventName).length,
          onReorder:(oldIndex,newIndex)=>_reorderVisualBlock(editorNode,oldIndex,newIndex,eventName:_activeEventName),
          itemBuilder:(context,index){
        final block=_visualBlocks(editorNode,_activeEventName)[index];
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        final type=block['type']?.toString()??'unknown';
        final matchingPages=pages.where((item)=>item.id==(inputs['screenId'] as num?)?.toInt());
        final page=matchingPages.isEmpty?null:matchingPages.first;
        final label=switch(type){
          'showMessage'=>'رسالة: ${inputs['message']??''}',
          'showDialog'=>'حوار: ${inputs['title']??''}',
          'callFunction'=>'استدعاء: ${inputs['name']??''}',
          'navigate'=>'انتقال إلى: ${page?.title??'شاشة غير موجودة'}',
          'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
          'ifElse'=>'إذا ${(inputs['condition'] is Map)?(inputs['condition'] as Map)['type']??'شرط':inputs['expression']??''}',
          'loop'=>'تكرار ${inputs['count']??0} مرة',
          'httpRequest'=>'طلب ${inputs['method']??'GET'}: ${inputs['url']??''}',
          'saveLocal'=>'حفظ: ${inputs['key']??''}',
          'readLocal'=>'قراءة: ${inputs['key']??''}',
          'setText'=>'تغيير النص للعنصر ${inputs['targetNodeId']??''}',
          'setColor'=>'تغيير اللون للعنصر ${inputs['targetNodeId']??''}',
          'openUrl'=>'فتح: ${inputs['url']??''}',
          'pickFile'=>'اختيار ملف → ${inputs['variable']??''}',
          'pickImage'=>'اختيار صورة من ${inputs['source']??''}',
          'playAudio'=>'تشغيل صوت: ${inputs['url']??''}',
          'hiveSave'=>'Hive حفظ: ${inputs['box']??''}/${inputs['key']??''}',
          'hiveRead'=>'Hive قراءة: ${inputs['box']??''}/${inputs['key']??''}',
          'firebaseSignIn'=>'Firebase دخول من حقلي ${inputs['emailNodeId']??''} و${inputs['passwordNodeId']??''}',
          'firestoreWrite'=>'Firestore حفظ: ${inputs['collection']??''}',
          'firestoreRead'=>'Firestore قراءة: ${inputs['collection']??''}',
          _=>'كتلة غير معروفة: $type',
        };
        return Card(key:ValueKey(block['id']??'block-$index'),color:const Color(0xFF1E293B),child:ListTile(
          dense:true,
          leading:Icon(switch(type){'showMessage'=>Icons.message_outlined,'showDialog'=>Icons.chat_bubble_outline,'callFunction'=>Icons.functions,'navigate'=>Icons.navigation_outlined,'setVariable'=>Icons.data_object,'ifElse'=>Icons.call_split,'loop'=>Icons.repeat,'httpRequest'=>Icons.cloud_outlined,'saveLocal'=>Icons.save_outlined,'readLocal'=>Icons.folder_open,'setText'=>Icons.text_fields,'setColor'=>Icons.palette_outlined,'openUrl'=>Icons.open_in_new,'pickFile'=>Icons.attach_file,'pickImage'=>Icons.camera_alt_outlined,'playAudio'=>Icons.volume_up_outlined,'hiveSave'=>Icons.storage,'hiveRead'=>Icons.storage_outlined,'firebaseSignIn'=>Icons.verified_user_outlined,'firestoreWrite'=>Icons.cloud_upload_outlined,'firestoreRead'=>Icons.cloud_download_outlined,_=>Icons.widgets_outlined},color:cyan),
          title:Text(label,style:const TextStyle(color:Colors.white,fontSize:12)),
          subtitle:Text('اضغط للتعديل · كتلة ${index+1} · $_activeEventName',style:const TextStyle(color:Colors.white54,fontSize:10)),
          onTap:()=>_editVisualBlock(editorNode,index,eventName:_activeEventName),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            IconButton(tooltip:'تحريك لأعلى',onPressed:index==0?null:()=>_moveVisualBlock(editorNode,index,-1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:18)),
            IconButton(tooltip:'تحريك لأسفل',onPressed:index==_visualBlocks(editorNode,_activeEventName).length-1?null:()=>_moveVisualBlock(editorNode,index,1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:18)),
            IconButton(tooltip:'حذف الكتلة',onPressed:()=>_removeVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:18)),
          ]),
        ));
          },
        ),
          ),
        ),
      ),
      ],
    ],
  );
    },
  );


  Widget _layerTree(){
    final all=_walkNodes(nodes).toList();
    if(all.isEmpty)return _panel(const Center(child:Text('لا توجد عناصر في هذه الشاشة',style:TextStyle(color:Colors.white54))));
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('طبقات الشاشة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Expanded(child:ListView.builder(
        key:const ValueKey('visual_builder_layer_tree_list'),
        itemCount:all.length,
        itemBuilder:(context,index){
          final node=all[index];
          final depth=_nodeDepth(node.id);
          final active=node.id==selectedId;
          return Padding(
            padding:EdgeInsetsDirectional.only(start:depth*13.0),
            child:Material(
              color:Colors.transparent,
              child:ListTile(
                key:ValueKey('visual_builder_layer_node_${node.id}'),
                dense:true,
                visualDensity:VisualDensity.compact,
                selected:active,
                selectedTileColor:const Color(0x330066FF),
                leading:Icon(_nodeIcon(node.kind),size:17,color:active?cyan:Colors.white54),
                title:Text(node.text.isEmpty?node.kind:node.text,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.white:Colors.white70,fontSize:11,fontWeight:active?FontWeight.w800:FontWeight.w500)),
                subtitle:Text(node.kind,style:const TextStyle(color:Colors.white38,fontSize:9)),
                onTap:(){_selectNode(node);if(Navigator.of(context).canPop())Navigator.pop(context);},
              ),
            ),
          );
        },
      )),
    ]));
  }
  int _nodeDepth(int id){
    int walk(Iterable<_Node> source,int depth){
      for(final node in source){
        if(node.id==id)return depth;
        final found=walk(node.children,depth+1);
        if(found>=0)return found;
      }
      return -1;
    }
    return walk(nodes,0).clamp(0,20).toInt();
  }
  IconData _iconData(String name)=>switch(name){'home'=>Icons.home,'person'=>Icons.person,'search'=>Icons.search,'settings'=>Icons.settings,'favorite'=>Icons.favorite,'shopping_cart'=>Icons.shopping_cart,'menu'=>Icons.menu,'star'=>Icons.star,'email'=>Icons.email,'lock'=>Icons.lock,'visibility'=>Icons.visibility,'phone'=>Icons.phone,'add'=>Icons.add,'delete'=>Icons.delete,'edit'=>Icons.edit,'notifications'=>Icons.notifications,'camera_alt'=>Icons.camera_alt,'image'=>Icons.image,'check'=>Icons.check,'arrow_back'=>Icons.arrow_back,_=>Icons.star};
  IconData _nodeIcon(String kind)=>switch(kind){
    'column'=>Icons.view_agenda,'row'=>Icons.view_week,
    'container'=>Icons.crop_square,'card'=>Icons.credit_card,
    'button'=>Icons.smart_button,'input'=>Icons.input,
    'image'=>Icons.image_outlined,'heading'=>Icons.title,'text'=>Icons.notes,
    'listView'=>Icons.list_alt,'nav'=>Icons.navigation_outlined,
    _=>Icons.widgets_outlined,
  };

  Widget _mobileWorkspaceBody(){
    switch(_mobileWorkspaceTab){
      case 1:return _palette();
      case 2:
        final node=selected;
        return node==null
          ?_panel(const Center(child:Text('اختر عنصراً من المعاينة لربط الأحداث به.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white70))))
          :_panel(_eventEditor(node));
      case 3:return _properties();
      case 4:return _layerTree();
      default:return Column(
        children:[
          Expanded(child:_canvas()),
          const SizedBox(height:6),
          _mobileInspector(),
        ],
      );
    }
  }

  Widget _mobileInspector(){
    final node=selected;
    return AnimatedContainer(
      duration:const Duration(milliseconds:180),
      curve:Curves.easeOut,
      height:_mobileInspectorExpanded?180:44,
      decoration:BoxDecoration(
        color:panel,
        borderRadius:BorderRadius.circular(13),
        border:Border.all(color:const Color(0x2638BDF8)),
      ),
      clipBehavior:Clip.antiAlias,
      child:Column(children:[
        SizedBox(
          height:40,
          child:Row(children:[
            const SizedBox(width:10),
            const Expanded(child:Text('لوحة الفحص',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800,fontSize:11))),
            if(_mobileInspectorExpanded) ...[
              for(final item in const [(0,'الخصائص',Icons.tune),(1,'الطبقات',Icons.layers),(2,'الأحداث',Icons.bolt)])
                Padding(
                  padding:const EdgeInsetsDirectional.only(start:3),
                  child:TextButton(
                    key:ValueKey('visual_builder_inspector_tab_${item.$1}'),
                    onPressed:()=>setState(()=>_mobileInspectorTab=item.$1),
                    style:TextButton.styleFrom(
                      foregroundColor:_mobileInspectorTab==item.$1?cyan:Colors.white60,
                      padding:const EdgeInsets.symmetric(horizontal:7),
                      minimumSize:const Size(0,30),
                      visualDensity:VisualDensity.compact,
                    ),
                    child:Text(item.$2,style:const TextStyle(fontSize:9)),
                  ),
                ),
            ],
            IconButton(
              key:const ValueKey('visual_builder_inspector_toggle'),
              tooltip:_mobileInspectorExpanded?'طي لوحة الفحص':'فتح لوحة الفحص',
              onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),
              icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:20),
            ),
          ]),
        ),
        if(_mobileInspectorExpanded)
          Expanded(
            child:Padding(
              padding:const EdgeInsets.fromLTRB(5,0,5,3),
              child:switch(_mobileInspectorTab){
                1=>_layerTree(),
                2=>node==null
                  ?_panel(const Center(child:Text('اختر عنصراً لإضافة حدث.',style:TextStyle(color:Colors.white60,fontSize:10))))
                  :_panel(_eventEditor(node)),
                _=>_properties(),
              },
            ),
          ),
      ]),
    );
  }

  Widget _mobileWorkspaceNavigation()=>Container(
    height:46,
    padding:const EdgeInsets.all(4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(13),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      for(final item in const [
        (0,'واجهة',Icons.dashboard_customize_outlined),
        (2,'أحداث',Icons.account_tree_outlined),
        (1,'مكونات',Icons.widgets_outlined),
      ])
        Expanded(child:Padding(
          padding:const EdgeInsets.symmetric(horizontal:2),
          child:Material(
            color:_mobileWorkspaceTab==item.$1?violet.withValues(alpha:.28):Colors.transparent,
            borderRadius:BorderRadius.circular(9),
            child:InkWell(
              key:ValueKey('visual_builder_mobile_tab_${item.$1}'),
              borderRadius:BorderRadius.circular(9),
              onTap:()=>setState(()=>_mobileWorkspaceTab=item.$1),
              child:Padding(
                padding:const EdgeInsets.symmetric(vertical:2,horizontal:1),
                child:Row(mainAxisAlignment:MainAxisAlignment.center,mainAxisSize:MainAxisSize.min,children:[
                  Icon(item.$3,size:13,color:_mobileWorkspaceTab==item.$1?cyan:Colors.white60),
                  const SizedBox(width:3),
                  Flexible(child:Text(item.$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:8,fontWeight:_mobileWorkspaceTab==item.$1?FontWeight.w800:FontWeight.w500,color:_mobileWorkspaceTab==item.$1?Colors.white:Colors.white60))),
                ]),
              ),
            ),
          ),
        )),
    ]),
  );

  Widget _mobilePrototypeFooter()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:5,vertical:4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      Expanded(child:_mobileAction(Icons.play_arrow_rounded,'تشغيل',()=>_export(onComplete:widget.onRun))),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.build_rounded,'بناء APK',()=>_export(onComplete:widget.onBuild))),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.ios_share_rounded,'تصدير',_export)),
    ]),
  );

  Widget _mobileAction(IconData icon, String label, VoidCallback onPressed) =>
    OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0x558B5CF6)),
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 5),
        visualDensity: VisualDensity.compact,
      ),
    );

  Future<void> _editCompactNumber(String label,double current,ValueChanged<double> apply) async {
    final value=await _requestText(title:label,initialValue:current.toString(),label:label,confirmLabel:'تطبيق');
    final parsed=double.tryParse(value??'');
    if(!mounted||parsed==null||!parsed.isFinite||parsed<0)return;
    _snapshot();
    setState(()=>apply(parsed));
  }

  Widget _compactInspector(){
    final node=selected;
    Widget action(String label,IconData icon,VoidCallback onTap)=>OutlinedButton.icon(
      onPressed:node==null?null:onTap,
      icon:Icon(icon,size:12),
      label:FittedBox(fit:BoxFit.scaleDown,child:Text(label,maxLines:1,softWrap:false,style:const TextStyle(fontSize:9))),
      style:OutlinedButton.styleFrom(
        foregroundColor:Colors.white,
        side:const BorderSide(color:Color(0x334D91FF)),
        padding:const EdgeInsets.symmetric(horizontal:2,vertical:1),
        minimumSize:const Size(0,25),
        visualDensity:VisualDensity.compact,
      ),
    );
    return Container(
      height:_mobileInspectorExpanded?126:30,
      padding:const EdgeInsets.fromLTRB(6,3,6,4),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:Column(children:[
        Row(children:[
          Expanded(child:GestureDetector(key:const ValueKey('visual_builder_inspector_tab_0'),onTap:()=>_showMobileDesignerPanel('خصائص العنصر',_properties()),child:const Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w800)))),
          if(_mobileInspectorExpanded&&node!=null)Text(node.kind,style:const TextStyle(color:cyan,fontSize:9)),
          if(_mobileInspectorExpanded)TextButton(key:const ValueKey('visual_builder_inspector_tab_1'),onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree()),style:TextButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:3),minimumSize:const Size(0,22),visualDensity:VisualDensity.compact),child:const Text('الطبقات',style:TextStyle(fontSize:8))),
          if(_mobileInspectorExpanded)KeyedSubtree(key:const ValueKey('visual_builder_mobile_tab_2'),child:TextButton(key:const ValueKey('visual_builder_inspector_tab_2'),onPressed:node==null?null:()=>_showMobileDesignerPanel('أحداث العنصر',_eventEditor(node)),style:TextButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:3),minimumSize:const Size(0,22),visualDensity:VisualDensity.compact),child:const Text('الأحداث',style:TextStyle(fontSize:8)))),
          IconButton(key:const ValueKey('visual_builder_inspector_toggle'),tooltip:_mobileInspectorExpanded?'طي الخصائص':'فتح الخصائص',onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:23,height:23),icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:17)),
        ]),
        if(_mobileInspectorExpanded)Expanded(child:GridView.count(
          crossAxisCount:3,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
          mainAxisSpacing:3,crossAxisSpacing:4,childAspectRatio:3.6,
          children:[
            action('العرض',Icons.width_wide,()=>_editCompactNumber('العرض',node!.width,(v)=>node.width=v)),
            action('الارتفاع',Icons.height,()=>_editCompactNumber('الارتفاع',node!.height,(v)=>node.height=v)),
            action('المحاذاة',Icons.align_horizontal_center,()=>_showMobileDesignerPanel('محاذاة العنصر',Wrap(spacing:5,children:[for(final item in const [('بداية','start'),('توسيط','center'),('نهاية','end'),('تمدد','stretch')])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1,style:const TextStyle(fontSize:10)))]))),
            action('الحشو',Icons.padding,()=>_editCompactNumber('الحشو',node!.padding,(v)=>node.padding=v)),
            action('الهامش',Icons.space_bar,()=>_editCompactNumber('الهامش',node!.spacing,(v)=>node.spacing=v)),
            action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',_colors((v)=>setState(()=>node!.color=v),node!.color))),
            action('الخط',Icons.text_fields,()=>_showMobileDesignerPanel('الخط العربي',Wrap(spacing:5,children:[for(final font in const ['Cairo','Tajawal','Almarai','Noto Naskh Arabic','Arial'])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.fontFamily=font);Navigator.pop(context);},child:Text(font,style:const TextStyle(fontSize:9)))]))),
          ],
        )),
      ]),
    );
  }

  Widget _workspaceLayout(BuildContext context,{required bool includeModeSwitcher})=>
    SafeArea(child:LayoutBuilder(builder:(context,c){
      return Padding(
        padding:const EdgeInsets.fromLTRB(5,4,5,5),
        child:Column(children:[
          if(includeModeSwitcher)...[_ideModeSwitcher(),const SizedBox(height:5)],
          Expanded(child:Row(
            textDirection:TextDirection.rtl,
            children:[
              Expanded(flex:68,child:KeyedSubtree(key:const ValueKey('visual_builder_phone_canvas'),child:_canvas())),
              const SizedBox(width:4),
              Expanded(flex:32,child:KeyedSubtree(key:const ValueKey('visual_builder_widget_palette'),child:_palette())),
            ],
          )),
          const SizedBox(height:5),
          _compactInspector(),
          const SizedBox(height:5),
          _mobilePrototypeFooter(),
        ]),
      );
    }));

  @override
  Widget build(BuildContext context){
    if(widget.embedded){
      return Directionality(
        textDirection:TextDirection.rtl,
        child:Container(color:bg,child:_workspaceLayout(context,includeModeSwitcher:false)),
      );
    }
    return Directionality(
      textDirection:TextDirection.rtl,
      child:Scaffold(
        backgroundColor:bg,
        appBar:AppBar(
          backgroundColor:const Color(0xFF111827),
          foregroundColor:Colors.white,
          title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),
          actions:[
            IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),
            IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),
            IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),
            IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan)),
          ],
        ),
        body:_workspaceLayout(context,includeModeSwitcher:true),
      ),
    );
  }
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


/// Owns the text controller for the full lifetime of the dialog route.
///
/// showDialog may complete before the reverse transition has removed its
/// overlay subtree. Keeping the controller in this State prevents the
/// TextFormField animation from listening to a controller disposed by the
/// caller while the dialog is still mounted.
class _VisualBuilderTextRequestDialog extends StatefulWidget {
  const _VisualBuilderTextRequestDialog({
    required this.title,
    required this.initialValue,
    required this.label,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
    this.hint,
  });

  final String title;
  final String initialValue;
  final String label;
  final String confirmLabel;
  final String? hint;
  final VoidCallback onCancel;
  final ValueChanged<String> onConfirm;

  @override
  State<_VisualBuilderTextRequestDialog> createState() =>
      _VisualBuilderTextRequestDialogState();
}

class _VisualBuilderTextRequestDialogState
    extends State<_VisualBuilderTextRequestDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextFormField(
          key: const ValueKey('visual_builder_request_text_field'),
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: widget.onCancel,
            child: const Text('إلغاء'),
          ),
          FilledButton(
            key: const ValueKey('visual_builder_request_text_confirm'),
            onPressed: () => widget.onConfirm(_controller.text),
            child: Text(widget.confirmLabel),
          ),
        ],
      );
}
).hasMatch(value);
  Future<void> _createVariable() async {
    final name=await _requestText(title:'متغير جديد',initialValue:'userName',label:'اسم المتغير (A-Z, 0-9, _)',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>item.name==name)){
      if(mounted&&name!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));
      return;
    }
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('نوع المتغير'),children:[
      for(final value in const ['String','int','bool'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value)),
    ]));
    if(!mounted||type==null)return;
    final initial=type=='String'?'أحمد':type=='int'?'0':'false';
    final value=await _requestText(title:'القيمة الابتدائية',initialValue:initial,label:'قيمة $type',confirmLabel:'إنشاء');
    if(!mounted||value==null)return;
    if((type=='int'&&int.tryParse(value)==null)||(type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));
      return;
    }
    _snapshot();
    setState(()=>variables.add(_VisualVariable(name,type,value)));
  }
  Future<void> _editVariable(_VisualVariable variable) async {
    final name=await _requestText(title:'تعديل المتغير',initialValue:variable.name,label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>!identical(item,variable)&&item.name==name))return;
    final value=await _requestText(title:'قيمة المتغير',initialValue:variable.value,label:variable.type,confirmLabel:'حفظ');
    if(!mounted||value==null)return;
    if((variable.type=='int'&&int.tryParse(value)==null)||(variable.type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));
      return;
    }
    _snapshot();
    setState((){variable.name=name;variable.value=value;});
  }
  void _deleteVariable(_VisualVariable variable){
    _snapshot();
    setState((){
      variables.remove(variable);
      for(final node in _walkNodes(pages.expand((page)=>page.nodes))){
        if(node.textVariable==variable.name)node.textVariable=null;
        if(node.visibilityVariable==variable.name)node.visibilityVariable=null;
      }
      for(final node in _walkNodes(nodes)){
        if(node.textVariable==variable.name)node.textVariable=null;
        if(node.visibilityVariable==variable.name)node.visibilityVariable=null;
      }
      _syncActivePage();
    });
  }
  Future<void> _appendVariableAction(_VisualVariable variable) async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الحدث به.')));return;}
    final fallback=variable.type=='int'?'${variable.name} + 1':variable.type=='bool'?'!${variable.name}' : "'${variable.value}'";
    final expression=await _requestText(title:'تعديل المتغير من الحدث',initialValue:fallback,label:'تعبير Dart',confirmLabel:'إضافة إلى $_activeEventName');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _commitVisualBlock(pageId:activePageId,nodeId:node.id,eventName:_activeEventName,block:{
      'id':'variable-${node.id}-${DateTime.now().microsecondsSinceEpoch}',
      'type':'setVariable',
      'inputs':{'name':variable.name,'expression':expression.trim()},
    });
  }
  Future<void> _showVariablesManager() async {
    await showModalBottomSheet<void>(
      context:context,isScrollControlled:true,backgroundColor:bg,useSafeArea:true,
      builder:(sheetContext)=>StatefulBuilder(builder:(context,refresh)=>SizedBox(
        height:MediaQuery.sizeOf(context).height*.68,
        child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
          Row(children:[const Expanded(child:Text('المتغيرات والحالة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800,fontSize:16))),IconButton(onPressed:()=>Navigator.pop(sheetContext),icon:const Icon(Icons.close,color:Colors.white70))]),
          const Text('String · int · bool — التغييرات تُحفظ مع التصميم وتُولد كحالة Flutter.',style:TextStyle(color:Colors.white54,fontSize:11)),
          const SizedBox(height:8),
          Align(alignment:AlignmentDirectional.centerEnd,child:FilledButton.icon(onPressed:()async{await _createVariable();refresh((){});},icon:const Icon(Icons.add,size:17),label:const Text('متغير جديد'))),
          const SizedBox(height:8),
          Expanded(child:variables.isEmpty?const Center(child:Text('لا توجد متغيرات بعد. أنشئ counter أو isLoading أو userName.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54))):ListView.separated(
            itemCount:variables.length,separatorBuilder:(_,__)=>const Divider(color:Colors.white12),
            itemBuilder:(context,index){
              final variable=variables[index];
              return ListTile(
                dense:true,leading:Icon(variable.type=='bool'?Icons.toggle_on:variable.type=='int'?Icons.numbers:Icons.text_fields,color:cyan),
                title:Text(variable.name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                subtitle:Text('${variable.type} = ${variable.value}',style:const TextStyle(color:Colors.white60,fontSize:11)),
                trailing:Wrap(spacing:0,children:[
                  IconButton(tooltip:'ربط بحدث',onPressed:()=>_appendVariableAction(variable),icon:const Icon(Icons.bolt,color:cyan,size:19)),
                  IconButton(tooltip:'تعديل',onPressed:()async{await _editVariable(variable);refresh((){});},icon:const Icon(Icons.edit_outlined,color:Colors.white70,size:18)),
                  IconButton(tooltip:'حذف',onPressed:(){_deleteVariable(variable);refresh((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:18)),
                ]),
              );
            },
          )),
        ])),
      )),
    );
  }
  void _insertReadyTemplate(String key){
    final specs=switch(key){
      'login'=><(String,String)>[('heading','تسجيل الدخول'),('input','البريد الإلكتروني'),('input','كلمة المرور'),('button','دخول')],
      'product'=><(String,String)>[('image',''),('heading','اسم المنتج'),('text','وصف المنتج والسعر'),('button','أضف إلى السلة')],
      'navigation'=><(String,String)>[('nav','الرئيسية|بحث|المفضلة|حسابي')],
      _=><(String,String)>[('heading','مرحباً، أحمد'),('text','مصمم واجهات ومطور تطبيقات'),('button','تعديل الملف')],
    };
    _snapshot();
    final parent=_addModel('column',key=='login'?'نموذج تسجيل دخول':key=='product'?'بطاقة منتج':key=='navigation'?'شريط تنقل سفلي':'ترويسة ملف شخصي');
    parent.padding=14;
    for(final spec in specs){
      final child=_addModel(spec.$1,spec.$2);
      if(spec.$1=='image')child.height=110;
      parent.children.add(child);
    }
    setState((){nodes.add(parent);selectedId=parent.id;selectedIds.clear();_syncActivePage();});
  }
  Future<void> _showIconPicker() async {
    const choices=<String,IconData>{
      'home':Icons.home,'person':Icons.person,'search':Icons.search,'settings':Icons.settings,
      'favorite':Icons.favorite,'shopping_cart':Icons.shopping_cart,'menu':Icons.menu,'star':Icons.star,
      'email':Icons.email,'lock':Icons.lock,'visibility':Icons.visibility,'phone':Icons.phone,
      'add':Icons.add,'delete':Icons.delete,'edit':Icons.edit,'notifications':Icons.notifications,
      'camera_alt':Icons.camera_alt,'image':Icons.image,'check':Icons.check,'arrow_back':Icons.arrow_back,
      'work':Icons.work,'calendar_today':Icons.calendar_today,'location_on':Icons.location_on,
      'language':Icons.language,'account_circle':Icons.account_circle,'payment':Icons.payment,
      'cloud':Icons.cloud,'wifi':Icons.wifi,'menu_book':Icons.menu_book,'shopping_bag':Icons.shopping_bag,
      'cupertino_home':CupertinoIcons.home,'cupertino_person':CupertinoIcons.person,'cupertino_search':CupertinoIcons.search,
      'cupertino_heart':CupertinoIcons.heart,'cupertino_settings':CupertinoIcons.settings,'cupertino_cart':CupertinoIcons.cart,
    };
    String query='';
    final chosen=await showDialog<String>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(context,refresh)=>AlertDialog(
      backgroundColor:panel,title:const Text('الأيقونات والصور',style:TextStyle(color:Colors.white)),
      content:SizedBox(width:420,height:MediaQuery.sizeOf(context).height*.55,child:Column(children:[
        TextField(onChanged:(value)=>refresh(()=>query=value),style:const TextStyle(color:Colors.white),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن أيقونة Material أو Cupertino')),
        const SizedBox(height:8),
        Expanded(child:Builder(builder:(context){
          final names=choices.keys.where((name)=>name.contains(query.toLowerCase())).toList();
          return GridView.builder(gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:4,mainAxisSpacing:6,crossAxisSpacing:6),itemCount:names.length,itemBuilder:(context,index){
            final name=names[index];
            return InkWell(onTap:()=>Navigator.pop(dialogContext,name),borderRadius:BorderRadius.circular(9),child:Container(decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(9)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(choices[name],color:cyan,size:22),const SizedBox(height:4),Text(name,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:9))])));
          });
        })),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء'))],
    )));
    if(!mounted||chosen==null||selected==null)return;
    _snapshot();
    setState((){selected!.iconName=chosen;selected!.events['__boundIcon']='true';});
  }
  Future<void> _pickImageForSelected() async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الصورة به.')));return;}
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final bytes=result.files.first.bytes;
    if(bytes==null||bytes.isEmpty||bytes.length>3*1024*1024)return;
    final ext=result.files.first.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':'png';
    _snapshot();
    setState(()=>node.assetImage='data:image/$mime;base64,${base64Encode(bytes)}');
    _syncActivePage();
  }

  Widget _ideModeSwitcher()=>Container(
    height:46,
    padding:const EdgeInsets.all(4),
    decoration:BoxDecoration(color:const Color(0xFF111827),borderRadius:BorderRadius.circular(13),border:Border.all(color:const Color(0x2638BDF8))),
    child:Row(children:[
      _modeButton('محرر الأكواد',Icons.code_rounded,false,onTap:widget.onExitToCode),
      _modeButton('التصميم المرئي',Icons.dashboard_customize_rounded,true,onTap:null),
      _modeButton('المعاينة',Icons.preview_rounded,false,onTap:widget.onPreview),
      _modeButton('الطرفية',Icons.terminal_rounded,false,onTap:widget.onTerminal),
    ]),
  );
  Widget _modeButton(String label,IconData icon,bool selected,{VoidCallback? onTap})=>Expanded(
    child:Padding(
      padding:const EdgeInsets.symmetric(horizontal:2),
      child:Material(
        color:selected?const Color(0xFF0066FF).withValues(alpha:.22):Colors.transparent,
        borderRadius:BorderRadius.circular(9),
        child:InkWell(
          onTap:onTap,
          borderRadius:BorderRadius.circular(9),
          child:Padding(
            padding:const EdgeInsets.symmetric(vertical:7,horizontal:2),
            child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
              Icon(icon,size:14,color:selected?const Color(0xFF4D91FF):Colors.white60),
              const SizedBox(width:3),
              Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:8.5,fontWeight:selected?FontWeight.w800:FontWeight.w500,color:selected?Colors.white:Colors.white60))),
            ]),
          ),
        ),
      ),
    ),
  );

  Widget _panel(Widget child,{EdgeInsets padding=const EdgeInsets.all(12)})=>Container(padding:padding,decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(17),border:Border.all(color:const Color(0x2638BDF8))),child:child);
  void _applyTemplate(String key){
    if(key=='app_store'||key=='app_dashboard'){_applyMultiScreenTemplate(key);return;}
    _snapshot();
    final specs = key=='login'
      ? <List<String>>[['heading','تسجيل الدخول'],['text','مرحباً بعودتك، أدخل بياناتك للمتابعة'],['input','البريد الإلكتروني'],['input','كلمة المرور'],['button','تسجيل الدخول'],['text','ليس لديك حساب؟ أنشئ حساباً']]
      : key=='store'
      ? <List<String>>[['heading','متجري الإلكتروني'],['text','اكتشف أحدث المنتجات والعروض'],['image','https://picsum.photos/640/360'],['card','منتج مميز — أضف وصف المنتج والسعر'],['button','أضف إلى السلة']]
      : key=='dashboard'
      ? <List<String>>[['heading','لوحة التحكم'],['text','ملخص سريع لنشاطك اليوم'],['card','إجمالي الطلبات: 128'],['card','المبيعات هذا الشهر: 4,820'],['button','عرض التقارير']]
      : key=='profile'
      ? <List<String>>[['heading','الملف الشخصي'],['image','https://picsum.photos/300/300'],['text','الاسم الكامل'],['text','نبذة قصيرة عن المستخدم'],['button','تعديل الملف']]
      : key=='products'
      ? <List<String>>[['heading','منتجاتنا'],['text','اكتشف المنتجات الأكثر طلباً'],['image','https://picsum.photos/640/360'],['card','اسم المنتج — السعر'],['button','أضف إلى السلة'],['card','منتج آخر — السعر']]
      : key=='navigation'
      ? <List<String>>[['heading','الرئيسية'],['text','محتوى الشاشة'],['divider',''],['nav','الرئيسية|بحث|حسابي']]
      : <List<String>>[['heading','أنشئ شيئاً رائعاً'],['text','واجهة بسيطة لعرض فكرتك أو منتجك'],['image','https://picsum.photos/640/360'],['button','ابدأ الآن']];
    setState((){
      nodes..clear();
      for(final item in specs){nodes.add(_addModel(item[0],item[1]));}
      selectedId=nodes.isEmpty?null:nodes.first.id;
      screenTitle=key=='login'?'تسجيل الدخول':key=='store'?'المتجر':key=='dashboard'?'لوحة التحكم':key=='profile'?'الملف الشخصي':key=='products'?'المنتجات':key=='navigation'?'التنقل السفلي':'الصفحة الرئيسية';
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
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
    IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    OutlinedButton.icon(onPressed:_export,icon:const Icon(Icons.code,size:16),label:const Text('توليد الكود'),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,side:const BorderSide(color:violet))),
  ]));
  Widget _paletteItem(String kind,IconData icon,String label){
    final compact=MediaQuery.sizeOf(context).width<760;
    return Container(
      width:compact?double.infinity:132,
      decoration:BoxDecoration(
        color:const Color(0xFF24334A),
        borderRadius:BorderRadius.circular(10),
      ),
      child:Row(children:[
        Expanded(
          child:Material(
            color:Colors.transparent,
            borderRadius:BorderRadius.circular(10),
            child:InkWell(
              key:ValueKey('visual_builder_add_$kind'),
              borderRadius:BorderRadius.circular(10),
              onTap:()=>_addFromPalette(kind,compact,nestInSelection:true),
              child:Padding(
                padding:EdgeInsetsDirectional.fromSTEB(compact?5:9,compact?7:11,4,compact?7:11),
                child:Row(children:[
                  Icon(icon,size:compact?14:17,color:cyan),
                  SizedBox(width:compact?3:7),
                  Expanded(
                    child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:compact?9:11)),
                  ),
                  const Icon(Icons.add,color:Colors.white38,size:14),
                ]),
              ),
            ),
          ),
        ),
        Padding(
          padding:const EdgeInsetsDirectional.only(end:7),
          child:LongPressDraggable<String>(
            key:ValueKey('visual_builder_drag_$kind'),
            data:kind,
            feedback:Material(
              color:Colors.transparent,
              child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet),
            ),
            child:Tooltip(
              message:'اسحب لإضافة $label',
              child:const Icon(Icons.drag_indicator,color:Colors.white54,size:18),
            ),
          ),
        ),
      ]),
    );
  }
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('column',Icons.view_agenda,'عمود'),('row',Icons.view_week,'صف'),('container',Icons.crop_square,'حاوية'),('listView',Icons.list_alt,'قائمة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final visibleItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory)).toList();
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:visibleItems.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_mobile_tab_1'):null,
                label:Text(categories[i],style:const TextStyle(fontSize:10)),
                selected:_paletteCategory==i||(_paletteCategory<0&&i==0),
                onSelected:(_)=>setState(()=>_paletteCategory=i==0?-1:i),
                selectedColor:violet,
                backgroundColor:const Color(0xFF24334A),
                labelStyle:TextStyle(color:_paletteCategory==i?Colors.white:Colors.white70),
                visualDensity:VisualDensity.compact,
                materialTapTargetSize:MaterialTapTargetSize.shrinkWrap,
              ),
            ),
        ]),
      ),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:visibleItems.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(visibleItems[i].$1,visibleItems[i].$2,visibleItems[i].$3),
      )),
      const SizedBox(height:7),
      DragTarget<String>(
        onAcceptWithDetails:(details)=>_add(details.data),
        builder:(context,candidates,rejected)=>Container(
          width:double.infinity,
          padding:const EdgeInsets.symmetric(vertical:13,horizontal:8),
          decoration:BoxDecoration(
            color:candidates.isNotEmpty?const Color(0x220066FF):Colors.transparent,
            border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0xFF64748B),style:BorderStyle.solid),
            borderRadius:BorderRadius.circular(10),
          ),
          child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            Icon(Icons.add_circle_outline,color:candidates.isNotEmpty?cyan:Colors.white54,size:16),
            const SizedBox(width:6),
            const Flexible(child:Text('+ إضافة عنصر بالسحب والإفلات',textAlign:TextAlign.center,style:TextStyle(color:Colors.white70,fontSize:10))),
          ]),
        ),
      ),
    ]));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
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

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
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

  void _matchSelectedHeights(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final height=group.map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0)).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){for(final node in group){node.height=height;}});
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
    final copies=source.map(_cloneWithFreshIds).toList();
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
  }

  void _moveExistingNodeBefore(int movingId,int targetId){
    final source=_siblingsForNode(movingId);
    final targetSource=_siblingsForNode(targetId);
    if(source==null||!identical(source,targetSource)||movingId==targetId)return;
    final from=source.indexWhere((node)=>node.id==movingId);
    if(from<0)return;
    _snapshot();
    setState((){
      final moving=source.removeAt(from);
      final targetIndex=source.indexWhere((node)=>node.id==targetId);
      if(targetIndex>=0)source.insert(targetIndex,moving);
      else source.add(moving);
    });
  }
  Widget _previewNestedDropTarget(_Node child,List<_Node> siblings){
    return DragTarget<int>(
      onWillAcceptWithDetails:(details)=>details.data!=child.id&&identical(_siblingsForNode(details.data),siblings),
      onAcceptWithDetails:(details)=>_moveExistingNodeBefore(details.data,child.id),
      builder:(context,candidates,rejected)=>AnimatedContainer(
        duration:const Duration(milliseconds:100),
        decoration:BoxDecoration(border:Border(top:BorderSide(color:candidates.isNotEmpty?const Color(0xFF2563EB):Colors.transparent,width:candidates.isNotEmpty?3:0))),
        child:_previewTreeNode(child),
      ),
    );
  }
  Widget _previewTreeNode(_Node n,{int? index,bool root=false}){

    final active=n.id==selectedId||selectedIds.contains(n.id);
    Widget content;
    if(const {'column','row','container','card','listView','drawer'}.contains(n.kind)){
      final children=n.children;
      final empty=children.isEmpty;
      final rendered=empty
        ? <Widget>[Container(
            constraints:const BoxConstraints(minHeight:54,minWidth:70),
            alignment:Alignment.center,
            decoration:BoxDecoration(border:Border.all(color:const Color(0xFF60A5FA)),borderRadius:BorderRadius.circular(7),color:const Color(0xFFEFF6FF)),
            child:Text(n.kind=='drawer'?'قائمة جانبية':'أفلت عنصراً هنا',style:const TextStyle(color:Color(0xFF2563EB),fontSize:10)),
          )]
        : children.map((child)=>_previewNestedDropTarget(child,children)).toList();
      if(n.kind=='card'&&n.text.trim().isNotEmpty){
        rendered.insert(0,Text(n.text,style:TextStyle(color:Color(n.color),fontSize:n.size,fontFamily:n.fontFamily)));
      }
      content=DragTarget<int>(
        onWillAcceptWithDetails:(details)=>_canAcceptExistingNode(details.data,n),
        onAcceptWithDetails:(details)=>_moveExistingNodeInto(details.data,n),
        builder:(context,movingCandidates,movingRejected)=>DragTarget<String>(
          key:ValueKey('visual_builder_child_drop_${n.id}'),
          onWillAcceptWithDetails:(_)=>true,
          onAcceptWithDetails:(details)=>_addChild(n.id,details.data),
          builder:(context,candidates,rejected){
            final isHovering=candidates.isNotEmpty||movingCandidates.isNotEmpty;
            final border=isHovering?const Color(0xFF2563EB):const Color(0xFF93C5FD);
            final child=n.kind=='row'
              ? SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:rendered))
              : Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered);
            return AnimatedContainer(
              duration:const Duration(milliseconds:120),
              constraints:const BoxConstraints(minHeight:64,minWidth:84),
              width:n.width>0?n.width:null,
              padding:EdgeInsets.all(n.padding),
              decoration:BoxDecoration(
                color:n.kind=='container'||n.kind=='card'||n.kind=='drawer'?Color(n.background):const Color(0xFFF8FAFC),
                border:Border.all(color:border,width:isHovering?2.5:1),
                borderRadius:BorderRadius.circular(n.radius),
                boxShadow:isHovering?const [BoxShadow(color:Color(0x553B82F6),blurRadius:9,spreadRadius:1)]:const [],
              ),
              child:child,
            );
          },
        ),
      );
    }else{
      final c=Color(n.color);
      switch(n.kind){
        case 'heading':content=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'text':content=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'button':content=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'image':content=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
        case 'card':content=Container(padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'nav':content=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
        case 'input':content=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
        case 'icon':content=Icon(_iconData(n.iconName),color:c,size:32);break;
        case 'divider':content=const Divider();break;
        default:content=SizedBox(height:n.height>0?n.height:18);
      }
    }
    return Draggable<int>(
      data:n.id,
      maxSimultaneousDrags:1,
      feedback:Material(
        color:Colors.transparent,
        child:ConstrainedBox(
          constraints:const BoxConstraints(maxWidth:220),
          child:Opacity(
            opacity:.88,
            child:DecoratedBox(
              decoration:BoxDecoration(color:const Color(0xFFEFF6FF),border:Border.all(color:const Color(0xFF2563EB),width:2),borderRadius:BorderRadius.circular(9),boxShadow:const [BoxShadow(color:Color(0x553B82F6),blurRadius:12)]),
              child:Padding(padding:const EdgeInsets.all(10),child:Text(n.text.isEmpty?n.kind:n.text,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF1E3A8A),fontSize:12,fontWeight:FontWeight.w700))),
            ),
          ),
        ),
      ),
      child:GestureDetector(
        key:ValueKey('visual_builder_canvas_node_${n.kind}_${n.id}'),
        onLongPress:()=>_toggleGroupNode(n),
        onDoubleTap:()=>_editInlineText(n),
        onTap:()=>_selectNode(n),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(active)_canvasContextPill(n),
          Container(
            margin:EdgeInsets.symmetric(vertical:n.spacing,horizontal:n.marginHorizontal),
            padding:EdgeInsets.all(active?3:1),
            decoration:BoxDecoration(border:Border.all(color:active?violet:_showLayoutBounds&&const {'container','row','column','padding'}.contains(n.kind)?const Color(0xFF38BDF8):Colors.transparent,width:active?1.5:_showLayoutBounds&&const {'container','row','column','padding'}.contains(n.kind)?1:0),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),
            child:root
              ? Row(children:[
                  Expanded(child:Padding(
                    padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container'}.contains(n.kind)?0:n.padding),
                    child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:content)),
                  )),
                  if(index!=null)ReorderableDragStartListener(index:index,child:Tooltip(message:'اسحب لإعادة الترتيب',child:Icon(Icons.drag_indicator,color:active?violet:Colors.blueGrey,size:16))),
                ])
              : Padding(padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container'}.contains(n.kind)?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:null,height:n.height>0?n.height:null,child:content))),
          ),
        ]),
      ),
    );
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Row(children:[
      const Icon(Icons.phone_iphone,color:cyan,size:16),const SizedBox(width:6),
      const Expanded(child:Text('المعاينة الفورية',key:ValueKey('visual_builder_mobile_tab_0'),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
      PopupMenuButton<int>(tooltip:'الشاشات',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:17)),
    ])),
    _canvasMicroToolbar(),
    Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:2),child:Row(children:[Expanded(child:Text(screenTitle,style:const TextStyle(color:Colors.white54,fontSize:9))),Text('${devicePreset==0?360:devicePreset==1?412:768}px',style:const TextStyle(color:cyan,fontSize:9))])),
    Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:[
PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),
IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent,size:18)),
IconButton(tooltip:'إعادة تسمية الشاشة',onPressed:_rename,icon:const Icon(Icons.edit_outlined,color:cyan,size:18)),
PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan,size:17),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
IconButton(tooltip:'توليد الكود',onPressed:_showGeneratedCode,icon:const Icon(Icons.code,color:cyan,size:18)),
IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan,size:18)),
IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan,size:18)),
IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70,size:18)),
IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70,size:18)),
IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan,size:18)),
IconButton(tooltip:'تكرار العنصر المحدد',onPressed:selectedId==null?null:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,color:cyan,size:18)),
IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan,size:18)),
IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan,size:18)),
if(widget.embedded)IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan,size:18)),
if(widget.embedded)IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan,size:18)),
DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:10),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
IconButton(tooltip:'استيراد صورة / OCR',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan,size:18)),
PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'تصغير',onPressed:()=>setState(()=>_canvasZoom=(_canvasZoom-.1).clamp(.6,1.4)),icon:const Icon(Icons.zoom_out,color:Colors.white70,size:18)),Padding(padding:const EdgeInsets.symmetric(horizontal:2),child:Text('${(_canvasZoom*100).round()}%',style:const TextStyle(color:Colors.white54,fontSize:9))),IconButton(tooltip:'تكبير',onPressed:()=>setState(()=>_canvasZoom=(_canvasZoom+.1).clamp(.6,1.4)),icon:const Icon(Icons.zoom_in,color:Colors.white70,size:18)),IconButton(tooltip:'ملاءمة الشاشة',onPressed:()=>setState(()=>_canvasZoom=1),icon:const Icon(Icons.fit_screen,color:Colors.white70,size:18)),IconButton(tooltip:'عرض الكود الناتج',onPressed:_showGeneratedCode,icon:const Icon(Icons.code,color:cyan,size:18)),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18)),IconButton(tooltip:'حدود العناصر',onPressed:()=>setState(()=>_showLayoutBounds=!_showLayoutBounds),icon:Icon(Icons.border_outer,color:_showLayoutBounds?cyan:Colors.white38,size:18))])))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?360.0:devicePreset==1?412.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-8:(box.maxHeight-12).clamp(220.0,900.0);return Center(child:Transform.scale(scale:_canvasZoom,child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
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
              child:_previewTreeNode(nodes[index],index:index,root:true),
            ),
          if(nodes.isEmpty)
            const SizedBox(key:ValueKey('visual_builder_empty'),height:200,child:Center(child:Text('اسحب عنصراً إلى هنا'))),
        ],
      )))])
    ])))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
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
        OutlinedButton.icon(onPressed:_normalizeSelectedSpacing,icon:const Icon(Icons.space_bar,size:14),label:const Text('توزيع رأسي متساوٍ',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedWidths,icon:const Icon(Icons.width_wide,size:14),label:const Text('توحيد العرض',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_matchSelectedHeights,icon:const Icon(Icons.height,size:14),label:const Text('توحيد الارتفاع',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_duplicateSelected,icon:const Icon(Icons.control_point_duplicate,size:14),label:const Text('تكرار المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:_deleteSelectedGroup,icon:const Icon(Icons.delete_outline,size:14),label:const Text('حذف المجموعة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:const Color(0xFFF87171),visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:true),icon:const Icon(Icons.flip_to_front,size:14),label:const Text('رفع طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
        OutlinedButton.icon(onPressed:()=>_moveSelectedGroupLayer(forward:false),icon:const Icon(Icons.flip_to_back,size:14),label:const Text('خفض طبقة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:9,vertical:5))),
      ]),
      const Divider(color:Colors.white12,height:14),
    ]);
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),if(n!=null&&const {'column','row','container','card','listView','drawer'}.contains(n.kind))IconButton(tooltip:'إضافة عنصر داخل الحاوية',onPressed:()=>_chooseNestedChild(n.id),icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),_slider('الهامش الأفقي',n.marginHorizontal,0,32,(v)=>setState(()=>n.marginHorizontal=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(const {'button','card','container'}.contains(n.kind))... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v){_snapshot();setState(()=>n.background=v);},n.background)]]))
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

  VisualAstNode _toAstNode(_Node node) {
    final type = switch (node.kind) {
      'heading' || 'text' => VisualAstNodeType.text,
      'button' => VisualAstNodeType.button,
      'image' => VisualAstNodeType.image,
      'card' => VisualAstNodeType.card,
      'input' => VisualAstNodeType.textField,
      'icon' => VisualAstNodeType.icon,
      'divider' => VisualAstNodeType.divider,
      'spacer' => VisualAstNodeType.spacer,
      'row' => VisualAstNodeType.row,
      'column' => VisualAstNodeType.column,
      'listView' => VisualAstNodeType.listView,
      'container' => VisualAstNodeType.container,
      _ => VisualAstNodeType.custom,
    };
    final properties = <String, Object?>{
      'legacyKind': node.kind,
      'text': node.text,
      'color': node.color,
      'background': node.background,
      'size': node.size,
      'padding': node.padding,
      'radius': node.radius,
      'height': node.height,
      'width': node.width,
      'spacing': node.spacing,
      'marginHorizontal': node.marginHorizontal,
      'alignment': node.alignment,
      'fontFamily': node.fontFamily,
      'actionTargetPageId': node.actionTargetPageId,
    };
    return VisualAstNode(
      id: node.id.toString(),
      type: type,
      properties: properties,
      children: node.children.map(_toAstNode).toList(),
      events: <String>{
        ...node.events.keys.where((key)=>!key.startsWith('__visualBlocks_')),
        ...node.events.keys
            .where((key)=>key.startsWith('__visualBlocks_'))
            .map((key)=>key.substring('__visualBlocks_'.length)),
      }.map((eventName) {
        final blocks=<VisualAstBlock>[];
        final rawBlocks=_visualBlocks(node,eventName);
        for(final raw in rawBlocks){
          try{blocks.add(VisualAstBlock.fromJson(Map<String,Object?>.from(raw)));}catch(_){}
        }
        final source=node.events[eventName]?.trim()??'';
        if(source.isNotEmpty){
          blocks.add(VisualAstBlock(
            id:'source-${node.id}-$eventName',
            type:VisualAstBlockType.callFunction,
            inputs:{'source':source,'language':'dart'},
          ));
        }
        return VisualAstEvent(
          id:'event-${node.id}-$eventName',
          name:eventName,
          trigger:eventName,
          blocks:blocks,
        );
      }).toList(),
    );
  }

  Map<String, dynamic> _fromAstNode(VisualAstNode node) {
    final properties = Map<String, Object?>.from(node.properties);
    final events = <String, String>{};
    for (final event in node.events) {
      final sourceBlocks=event.blocks.where((block)=>block.type==VisualAstBlockType.callFunction);
      if(sourceBlocks.isNotEmpty){
        final source=sourceBlocks.first.inputs['source'];
        if(source is String)events[event.name]=source;
      }
      final visualBlocks=event.blocks.where((block)=>block.type!=VisualAstBlockType.callFunction).toList();
      if(visualBlocks.isNotEmpty){
        events['__visualBlocks_${event.name}']=jsonEncode(visualBlocks.map((block)=>block.toJson()).toList());
      }
    }
    return {
      'id': int.tryParse(node.id) ?? 0,
      'type': properties['legacyKind']?.toString() ?? switch (node.type) {
        VisualAstNodeType.text => 'text',
        VisualAstNodeType.button => 'button',
        VisualAstNodeType.image => 'image',
        VisualAstNodeType.icon => 'icon',
        VisualAstNodeType.card => 'card',
        VisualAstNodeType.textField => 'input',
        VisualAstNodeType.row => 'row',
        VisualAstNodeType.column => 'column',
        VisualAstNodeType.listView => 'listView',
        VisualAstNodeType.container => 'container',
        VisualAstNodeType.divider => 'divider',
        VisualAstNodeType.spacer => 'spacer',
        _ => 'container',
      },
      'properties': properties,
      'events': events,
      'children': node.children.map(_fromAstNode).toList(),
    };
  }

  VisualBuilderAst _buildAstDocument() {
    _syncActivePage();
    return VisualBuilderAst(
      id: 'bisho-visual-${pages.first.id}',
      name: screenTitle,
      target: language.toLowerCase(),
      screens: pages.map((page) => VisualAstScreen(
        id: page.id.toString(),
        name: page.title,
        initial: page.id == pages.first.id,
        nodes: page.nodes.map(_toAstNode).toList(),
      )).toList(),
    );
  }

  Future<void> _saveDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    _syncActivePage();
    final ast = _buildAstDocument();
    final astIssues = ast.validate();
    if (astIssues.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ بنية التصميم: ${astIssues.first}')),
        );
      }
      return;
    }
    await prefs.setString('bisho_visual_builder_draft',jsonEncode({
      'format':'bisho-visual-builder-draft',
      'schemaVersion':VisualBuilderAst.currentSchemaVersion,
      'ast':ast.toJson(),
      // Keep legacy fields for older installed app versions.
      'title':screenTitle,'target':target,'devicePreset':devicePreset,'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList()}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.map((item)=>item.toJson()).toList(),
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
      List<_Node> saved;
      List<_BuilderPage> savedPages;
      if (data['ast'] is Map) {
        final ast = VisualBuilderAst.fromJson(
          Map<String, Object?>.from(data['ast'] as Map),
        );
        final astIssues = ast.validate();
        if (astIssues.isNotEmpty) {
          throw FormatException('Invalid visual AST: ${astIssues.first}');
        }
        savedPages = ast.screens.map((page) => _BuilderPage(
          int.tryParse(page.id) ?? 0,
          page.name,
          page.nodes.map((node) => _Node.fromJson(_fromAstNode(node))).toList(),
        )).toList();
        saved = savedPages.first.nodes.map((node) => node.copy()).toList();
      } else {
        // Backward compatibility with drafts saved before the AST format.
        saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
        savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList());}).toList()??<_BuilderPage>[];
      }
      _snapshot();
      setState((){
        _propertyFieldRevision++;
        pages..clear()..addAll(savedPages);
        if(pages.isEmpty)pages.add(_BuilderPage(1,data['title']?.toString()??'شاشتي الجديدة',saved));
        activePageId=(data['activePageId'] as num?)?.toInt()??pages.first.id;
        if(!pages.any((p)=>p.id==activePageId))activePageId=pages.first.id;
        final active=pages.firstWhere((p)=>p.id==activePageId);
        nodes..clear()..addAll(active.nodes.map((n)=>n.copy()));
        final allNodeIds=pages.expand((p)=>_walkNodes(p.nodes)).map((n)=>n.id).toList();
        nextId=(allNodeIds.isEmpty?0:allNodeIds.reduce((a,b)=>a>b?a:b))+1;
        nextPageId=(pages.isEmpty?0:pages.map((p)=>p.id).reduce((a,b)=>a>b?a:b))+1;
        screenTitle=active.title;
        target=((data['target'] as num?)?.toInt()??0).clamp(0,5).toInt();
        devicePreset=((data['devicePreset'] as num?)?.toInt()??1).clamp(0,2).toInt();
        variables..clear()..addAll(((data['variables'] as List?)??const []).whereType<Map>().map((item)=>_VisualVariable.fromJson(Map<String,dynamic>.from(item))));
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
    all.add({'name':name,'nodes':chosen.map((n)=>n.toJson()).toList()});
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
        onPressed:()=>Navigator.pop(ctx,Map<String,dynamic>.from(entry as Map)),
        child:Text((entry as Map)['name']?.toString()??'مكوّن محفوظ'),
      )).toList(),
    ));
    if(!mounted||choice==null)return;
    final saved=(choice['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
    _snapshot();
    setState((){
      for(final old in saved){
        final clone=_cloneWithFreshIds(old);
        for(final nested in _walkNodes([clone])){
          if(nested.actionTargetPageId!=null&&!pages.any((page)=>page.id==nested.actionTargetPageId)){
            nested.actionTargetPageId=null;
          }
        }
        nodes.add(clone);
      }
      selectedId=nodes.isEmpty?null:nodes.last.id;
      selectedIds.clear();
    });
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
        if(n.kind=='button'||n.kind=='card'){n.background=pair.$1;n.color=pair.$2;}
        else if(n.kind=='heading'||n.kind=='text'){n.color=pair.$1;}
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
  Future<void> _showMobileDesignerPanel(String title, Widget child) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: bg,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .52,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
              IconButton(tooltip:'إغلاق اللوحة',onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close, color: Colors.white70)),
            ]),
            const Divider(color: Colors.white12, height: 1),
            const SizedBox(height: 8),
            Expanded(child: child),
          ]),
        ),
      ),
    );
  }

  Widget _mobileDesignerTopBar()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:7,vertical:3),
    decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
    child:ListView(scrollDirection:Axis.horizontal,children:[
      PopupMenuButton<int>(
        tooltip:'الشاشات',
        icon:const Icon(Icons.layers_outlined,color:cyan),
        onSelected:_openPage,
        itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList(),
      ),
      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),
      IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),
      IconButton(tooltip:'إعادة تسمية الشاشة',onPressed:_rename,icon:const Icon(Icons.edit_outlined,color:cyan)),
      PopupMenuButton<String>(
        tooltip:'قوالب جاهزة',
        icon:const Icon(Icons.auto_awesome,color:cyan),
        onSelected:_applyTemplate,
        itemBuilder:(_)=>const [
          PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),
          PopupMenuItem(value:'store',child:Text('متجر')),
          PopupMenuItem(value:'profile',child:Text('ملف شخصي')),
          PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),
          PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متعدد الشاشات')),
        ],
      ),
      DropdownButton<int>(
        value:target,dropdownColor:panel,underline:const SizedBox.shrink(),
        style:const TextStyle(color:Colors.white,fontSize:11),
        items:const [
          DropdownMenuItem(value:0,child:Text('Flutter')),
          DropdownMenuItem(value:1,child:Text('HTML')),
          DropdownMenuItem(value:2,child:Text('React')),
          DropdownMenuItem(value:3,child:Text('Vue')),
          DropdownMenuItem(value:4,child:Text('SwiftUI')),
          DropdownMenuItem(value:5,child:Text('Compose')),
        ],
        onChanged:(value)=>setState(()=>target=value??target),
      ),
      IconButton(tooltip:'استيراد صورة / OCR',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
      IconButton(tooltip:'حفظ كمكوّن',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
      IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
      IconButton(tooltip:'فحص التصميم',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan)),
    ]),
  );

  Widget _mobilePropertyBar(){
    final node=selected;
    if(node==null)return Container(
      height:48,alignment:Alignment.center,
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12)),
      child:const Text('اختر عنصراً لعرض خصائصه',style:TextStyle(color:Colors.white54,fontSize:11)),
    );
    Widget action(String label,IconData icon,VoidCallback onTap)=>Padding(
      padding:const EdgeInsetsDirectional.only(end:6),
      child:OutlinedButton(
        onPressed:onTap,
        style:OutlinedButton.styleFrom(
          foregroundColor:Colors.white,
          side:const BorderSide(color:Color(0x558B5CF6)),
          padding:const EdgeInsets.symmetric(horizontal:10,vertical:8),
          visualDensity:VisualDensity.compact,
        ),
        child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,size:15,color:cyan),const SizedBox(width:5),Text(label,style:const TextStyle(fontSize:10))]),
      ),
    );
    Future<void> editNumber(String label,double current,ValueChanged<double> apply) async {
      final value=await _requestText(title:label,initialValue:current.toString(),label:label,confirmLabel:'تطبيق');
      final parsed=double.tryParse(value??'');
      if(!mounted||parsed==null||!parsed.isFinite||parsed<0)return;
      _snapshot();setState(()=>apply(parsed));
    }
    return Container(
      height:50,
      padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:ListView(scrollDirection:Axis.horizontal,children:[
        action('النص',Icons.text_fields,()async{
          final value=await _requestText(title:'محتوى العنصر',initialValue:node.text,label:'النص',confirmLabel:'حفظ');
          if(!mounted||value==null)return;_snapshot();setState(()=>node.text=value);
        }),
        action('العرض',Icons.width_wide,()=>editNumber('العرض',node.width,(v)=>node.width=v)),
        action('الارتفاع',Icons.height,()=>editNumber('الارتفاع',node.height,(v)=>node.height=v)),
        action('Padding',Icons.padding,()=>editNumber('المسافة الداخلية',node.padding,(v)=>node.padding=v)),
        action('Margin V',Icons.space_bar,()=>editNumber('الهامش الرأسي',node.spacing,(v)=>node.spacing=v)),
        action('Margin H',Icons.swap_horiz,()=>editNumber('الهامش الأفقي',node.marginHorizontal,(v)=>node.marginHorizontal=v)),
        action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',_colors((v)=>setState(()=>node.color=v),node.color))),
        action('المحاذاة',Icons.align_horizontal_center,(){
          _showMobileDesignerPanel('محاذاة العنصر',Wrap(spacing:8,children:[
            for(final item in const [('تمدد','stretch'),('بداية','start'),('توسيط','center'),('نهاية','end')])
              OutlinedButton(onPressed:(){_snapshot();setState(()=>node.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1)),
          ]));
        }),
        action('الأحداث',Icons.bolt,()=>_showMobileDesignerPanel('أحداث العنصر',_eventEditor(node))),
      ]),
    );
  }

  String _visualBlocksKey(String eventName)=>'__visualBlocks_$eventName';
  List<Map<String,dynamic>> _visualBlocks(_Node node,String eventName){
    try{
      final decoded=jsonDecode(node.events[_visualBlocksKey(eventName)]??'[]');
      if(decoded is! List)return <Map<String,dynamic>>[];
      return decoded.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
    }catch(_){return <Map<String,dynamic>>[];}
  }
  bool _commitVisualBlock({
    required int pageId,
    required int nodeId,
    required String eventName,
    required Map<String,dynamic> block,
  }) {
    if(!mounted)return false;
    final isActive=activePageId==pageId;
    if(!pages.any((page)=>page.id==pageId))return false;

    // Snapshot first: it synchronizes the active editor tree into the page
    // model. Resolve the node only after that synchronization so the write
    // always targets the page's current canonical tree, never a stale widget
    // reference captured before an async configuration dialog.
    _snapshot();
    final pageIndex=pages.indexWhere((page)=>page.id==pageId);
    if(pageIndex<0)return false;
    final page=pages[pageIndex];
    final targetNode=isActive
      ? _findNodeById(nodeId)
      : _findNodeById(nodeId,page.nodes);
    if(targetNode==null)return false;

    final updated=_visualBlocks(targetNode,eventName)
      ..add(Map<String,dynamic>.from(block));
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(updated);

    // Active-page edits are committed to the live editor tree first, then
    // synchronized into the page snapshot. Inactive pages are updated in
    // their own stored tree. This avoids writing to a copied page node and
    // subsequently overwriting that write during export synchronization.
    if(isActive)_syncActivePage();
    setState((){});
    return true;
  }
  Future<void> _addVisualBlock(_Node node,String type,{String eventName='onPressed',VoidCallback? onCommitted}) async {
    // Keep stable identifiers, not a mutable node reference, across dialogs.
    // The active page/tree can be rebuilt while the user configures a block.
    final nodeId=node.id;
    final pageId=activePageId;
    final targetEvent=eventName;
    final block=<String,dynamic>{'id':'block-$nodeId-${DateTime.now().microsecondsSinceEpoch}','type':type,'inputs':<String,dynamic>{}};
    if(type=='showMessage'){
      final message=await _requestText(title:'كتلة عرض رسالة',initialValue:'تم بنجاح',label:'نص الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'message':message};
    }else if(type=='callFunction'){
      final name=await _requestText(title:'استدعاء دالة',initialValue:'refreshData',label:'اسم دالة Dart',confirmLabel:'التالي');
      if(!mounted||name==null||name.trim().isEmpty)return;
      final arguments=await _requestText(title:'وسائط الدالة',initialValue:'',label:'وسائط مفصولة بفواصل (اختياري)',confirmLabel:'إضافة');
      if(!mounted||arguments==null)return;
      block['inputs']={'name':name.trim(),'arguments':arguments.trim()};
    }else if(type=='showDialog'){
      final title=await _requestText(title:'عنوان مربع الحوار',initialValue:'تأكيد العملية',label:'العنوان',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final message=await _requestText(title:'محتوى مربع الحوار',initialValue:'هل تريد المتابعة؟',label:'الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'title':title,'message':message};
    }else if(type=='navigate'){
      final pageId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('انتقال إلى شاشة'),
        children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
      ));
      if(!mounted||pageId==null)return;
      block['inputs']={'screenId':pageId};
    }else if(type=='setVariable'){
      final name=await _requestText(title:'إنشاء متغير',initialValue:'counter',label:'اسم المتغير',confirmLabel:'التالي');
      if(!mounted||name==null||name.isEmpty)return;
      final expression=await _requestText(title:'قيمة المتغير',initialValue:'0',label:'قيمة Dart أو نص',confirmLabel:'إضافة');
      if(!mounted||expression==null)return;
      block['inputs']={'name':name,'expression':expression};
    }else if(type=='ifElse'){
      final conditionType=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'compare'),child:const Text('مقارنة قيمتين')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'logical'),child:const Text('شرط منطقي AND / OR')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'literal'),child:const Text('شرط مباشر true / false')),
        ],
      ));
      if(!mounted||conditionType==null)return;
      Map<String,dynamic> condition;
      if(conditionType=='compare'){
        final left=await _requestText(title:'القيمة الأولى',initialValue:'counter',label:'تعبير Dart',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('عامل المقارنة'),
          children:[for(final op in const ['==','!=','>','<','>=','<='])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,op),child:Text(op))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'القيمة الثانية',initialValue:'0',label:'تعبير Dart',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'compare','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='logical'){
        final left=await _requestText(title:'الشرط الأول',initialValue:'isLoggedIn',label:'تعبير Dart منطقي',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('العامل المنطقي'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'&&'),child:const Text('AND · &&')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'||'),child:const Text('OR · ||'))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'الشرط الثاني',initialValue:'hasPermission',label:'تعبير Dart منطقي',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'logical','inputs':{'left':left,'operator':operator,'right':right}};
      }else{
        final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('قيمة الشرط'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false'))],
        ));
        if(!mounted||value==null)return;
        condition={'id':'${block['id']}-condition','type':'literal','inputs':{'value':value}};
      }
      final message=await _requestText(title:'إجراء عند تحقق الشرط',initialValue:'الشرط تحقق',label:'رسالة فرع If',confirmLabel:'التالي');
      if(!mounted||message==null)return;
      final elseMessage=await _requestText(title:'إجراء فرع Else',initialValue:'',label:'اتركه فارغاً إذا لا تريد فرع Else',confirmLabel:'إضافة الشرط');
      if(!mounted||elseMessage==null)return;
      block['inputs']={'condition':condition};
      block['children']=[{'id':'${block['id']}-child','type':'showMessage','inputs':{'message':message}}];
      if(elseMessage.trim().isNotEmpty){
        block['inputs']['elseBlocks']=[{'id':'${block['id']}-else','type':'showMessage','inputs':{'message':elseMessage}}];
      }
    }else if(type=='loop'){
      final rawCount=await _requestText(title:'حلقة تكرار',initialValue:'3',label:'عدد التكرارات (0 - 10000)',confirmLabel:'التالي');
      if(!mounted||rawCount==null)return;
      final count=int.tryParse(rawCount);
      if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}
      final message=await _requestText(title:'محتوى الحلقة',initialValue:'التكرار يعمل',label:'رسالة داخل الحلقة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'count':count,'index':'index_${node.id}'};
      block['children']=[{'id':'${block['id']}-child','type':'showMessage','inputs':{'message':message}}];
    }else if(type=='httpRequest'){
      final url=await _requestText(title:'طلب HTTP',initialValue:'https://example.com/api',label:'رابط API',confirmLabel:'التالي');
      if(!mounted||url==null||url.isEmpty)return;
      final method=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('طريقة الطلب'),
        children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item),child:Text(item))],
      ));
      if(!mounted||method==null)return;
      String body='';
      if(method=='POST'||method=='PUT'){
        final value=await _requestText(title:'جسم الطلب',initialValue:'{}',label:'JSON أو نص الطلب',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        body=value;
      }
      block['inputs']={'url':url,'method':method,'body':body,'responseVariable':'response_${node.id}'};
    }else if(type=='setText'||type=='setColor'){
      final targets=_walkNodes(nodes).toList();
      if(targets.isEmpty)return;
      final targetId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر العنصر المستهدف'),
        children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList(),
      ));
      if(!mounted||targetId==null)return;
      if(type=='setText'){
        final value=await _requestText(title:'تغيير نص العنصر',initialValue:'نص جديد',label:'النص الجديد',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'targetNodeId':targetId,'text':value};
      }else{
        final property=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع اللون'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'text'),child:const Text('لون النص'))],
        ));
        if(!mounted||property==null)return;
        final color=await _requestText(title:'تغيير اللون',initialValue:'#2563EB',label:'HEX مثل #2563EB',confirmLabel:'إضافة');
        if(!mounted||color==null)return;
        block['inputs']={'targetNodeId':targetId,'property':property,'color':color};
      }
    }else if(type=='openUrl'){
      final url=await _requestText(title:'فتح رابط خارجي',initialValue:'https://example.com',label:'الرابط URL',confirmLabel:'إضافة');
      if(!mounted||url==null||url.isEmpty)return;
      block['inputs']={'url':url};
    }else if(type=='pickFile'){
      final variable=await _requestText(title:'اختيار ملف',initialValue:'selectedFilePath',label:'اسم متغير مسار الملف',confirmLabel:'إضافة');
      if(!mounted||variable==null||variable.isEmpty)return;
      block['inputs']={'variable':variable};
    }else if(type=='pickImage'){
      final source=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('مصدر الصورة'),
        children:[SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'camera'),child:const Text('الكاميرا')),SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'gallery'),child:const Text('المعرض'))],
      ));
      if(!mounted||source==null)return;
      final variable=await _requestText(title:'مسار الصورة',initialValue:'selectedImagePath',label:'اسم متغير مسار الصورة',confirmLabel:'إضافة');
      if(!mounted||variable==null||variable.isEmpty)return;
      block['inputs']={'source':source,'variable':variable};
    }else if(type=='playAudio'){
      final url=await _requestText(title:'تشغيل ملف صوتي',initialValue:'https://example.com/audio.mp3',label:'رابط الملف الصوتي',confirmLabel:'إضافة');
      if(!mounted||url==null||url.isEmpty)return;
      block['inputs']={'url':url};
    }else if(type=='hiveSave'||type=='hiveRead'){
      final box=await _requestText(title:'قاعدة Hive',initialValue:'app',label:'اسم صندوق التخزين',confirmLabel:'التالي');
      if(!mounted||box==null||box.isEmpty)return;
      final key=await _requestText(title:'مفتاح Hive',initialValue:'user_value',label:'المفتاح',confirmLabel:'التالي');
      if(!mounted||key==null||key.isEmpty)return;
      if(type=='hiveSave'){
        final value=await _requestText(title:'قيمة Hive',initialValue:'hello',label:'القيمة النصية',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'box':box,'key':key,'value':value};
      }else{
        final variable=await _requestText(title:'قراءة Hive',initialValue:'storedValue',label:'اسم المتغير الناتج',confirmLabel:'إضافة');
        if(!mounted||variable==null||variable.isEmpty)return;
        block['inputs']={'box':box,'key':key,'variable':variable};
      }
    }else if(type=='firebaseSignIn'){
      final inputNodes=_walkNodes(nodes).where((item)=>item.kind=='input').toList();
      if(inputNodes.length<2){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أضف حقلي إدخال للبريد وكلمة المرور أولاً.')));
        return;
      }
      final emailNodeId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل البريد الإلكتروني'),
        children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||emailNodeId==null)return;
      final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
      final passwordNodeId=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل كلمة المرور'),
        children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||passwordNodeId==null)return;
      block['inputs']={'emailNodeId':emailNodeId,'passwordNodeId':passwordNodeId};
    }else if(type=='firestoreWrite'||type=='firestoreRead'){
      final collection=await _requestText(title:'Firestore',initialValue:'users',label:'اسم المجموعة Collection',confirmLabel:'التالي');
      if(!mounted||collection==null||collection.isEmpty)return;
      final document=await _requestText(title:'مستند Firestore',initialValue:'user_1',label:'معرّف المستند Document ID',confirmLabel:'التالي');
      if(!mounted||document==null||document.isEmpty)return;
      if(type=='firestoreWrite'){
        final json=await _requestText(title:'بيانات المستند',initialValue:'{"name":"User"}',label:'كائن JSON صالح',confirmLabel:'إضافة');
        if(!mounted||json==null)return;
        block['inputs']={'collection':collection,'document':document,'json':json};
      }else{
        final variable=await _requestText(title:'قراءة المستند',initialValue:'userData',label:'اسم متغير البيانات',confirmLabel:'إضافة');
        if(!mounted||variable==null||variable.isEmpty)return;
        block['inputs']={'collection':collection,'document':document,'variable':variable};
      }
    }else if(type=='saveLocal'||type=='readLocal'){
      final key=await _requestText(title:type=='saveLocal'?'حفظ محلي':'قراءة محلية',initialValue:'user_value',label:'مفتاح التخزين',confirmLabel:'التالي');
      if(!mounted||key==null||key.isEmpty)return;
      if(type=='saveLocal'){
        final value=await _requestText(title:'قيمة التخزين',initialValue:'hello',label:'النص المراد حفظه',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'key':key,'value':value};
      }else{
        block['inputs']={'key':key,'variable':'saved_${node.id}'};
      }
    }
    final committed=_commitVisualBlock(
      pageId:pageId,
      nodeId:nodeId,
      eventName:targetEvent,
      block:block,
    );
    if(committed)onCommitted?.call();
  }
  Future<void> _editVisualBlock(_Node node,int index,{String eventName='onPressed'}) async {
    final blocks=_visualBlocks(node,eventName);
    if(index<0||index>=blocks.length)return;
    final original=Map<String,dynamic>.from(blocks[index]);
    final type=original['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((original['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String label,String key,{String fallback=''})=>
      _requestText(title:title,label:label,initialValue:inputs[key]?.toString()??fallback,confirmLabel:'حفظ التعديل');
    switch(type){
      case 'showMessage':
      case 'openUrl':
      case 'playAudio':
        final key=type=='showMessage'?'message':'url';
        final value=await ask(type=='showMessage'?'تعديل الرسالة':type=='openUrl'?'تعديل الرابط':'تعديل رابط الصوت',type=='showMessage'?'نص الرسالة':'URL',key,fallback:type=='showMessage'?'تم بنجاح':'https://example.com');
        if(!mounted||value==null)return;
        inputs[key]=value;
        break;
      case 'showDialog':
        final title=await ask('تعديل عنوان الحوار','العنوان','title',fallback:'تأكيد');
        if(!mounted||title==null)return;
        final message=await ask('تعديل محتوى الحوار','الرسالة','message',fallback:'هل تريد المتابعة؟');
        if(!mounted||message==null)return;
        inputs['title']=title;inputs['message']=message;
        break;
      case 'callFunction':
        final name=await ask('تعديل الدالة','اسم الدالة','name',fallback:'refreshData');
        if(!mounted||name==null||name.isEmpty)return;
        final args=await ask('تعديل وسائط الدالة','وسائط مفصولة بفواصل','arguments');
        if(!mounted||args==null)return;
        inputs['name']=name;inputs['arguments']=args;
        break;
      case 'setVariable':
        final name=await ask('تعديل المتغير','اسم المتغير','name',fallback:'counter');
        if(!mounted||name==null||name.isEmpty)return;
        final value=await ask('تعديل القيمة','تعبير Dart','expression',fallback:'0');
        if(!mounted||value==null)return;
        inputs['name']=name;inputs['expression']=value;
        break;
      case 'httpRequest':
        final url=await ask('تعديل طلب HTTP','رابط API','url',fallback:'https://example.com/api');
        if(!mounted||url==null||url.isEmpty)return;
        final method=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('طريقة الطلب'),
          children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item),child:Text(item))],
        ));
        if(!mounted||method==null)return;
        inputs['url']=url;inputs['method']=method;
        if(method=='POST'||method=='PUT'){
          final body=await ask('تعديل جسم الطلب','JSON أو نص','body',fallback:'{}');
          if(!mounted||body==null)return;
          inputs['body']=body;
        }
        break;
      case 'pickFile':
      case 'pickImage':
      case 'hiveRead':
        final key='variable';
        final value=await ask('تعديل اسم المتغير','اسم المتغير',key,fallback:'resultValue');
        if(!mounted||value==null||value.isEmpty)return;
        inputs[key]=value;
        break;
      case 'hiveSave':
        final box=await ask('تعديل صندوق Hive','اسم الصندوق','box',fallback:'app');
        if(!mounted||box==null||box.isEmpty)return;
        final key=await ask('تعديل مفتاح Hive','المفتاح','key',fallback:'value');
        if(!mounted||key==null||key.isEmpty)return;
        final value=await ask('تعديل قيمة Hive','القيمة','value');
        if(!mounted||value==null)return;
        inputs['box']=box;inputs['key']=key;inputs['value']=value;
        break;
      case 'firestoreWrite':
      case 'firestoreRead':
        final collection=await ask('تعديل مجموعة Firestore','Collection','collection',fallback:'users');
        if(!mounted||collection==null||collection.isEmpty)return;
        final document=await ask('تعديل المستند','Document ID','document',fallback:'user_1');
        if(!mounted||document==null||document.isEmpty)return;
        inputs['collection']=collection;inputs['document']=document;
        if(type=='firestoreWrite'){
          final json=await ask('تعديل بيانات Firestore','JSON','json',fallback:'{}');
          if(!mounted||json==null)return;
          inputs['json']=json;
        }else{
          final variable=await ask('تعديل متغير Firestore','اسم المتغير','variable',fallback:'documentData');
          if(!mounted||variable==null)return;
          inputs['variable']=variable;
        }
        break;
      default:
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تحرير هذه الكتلة يتم بحذفها وإضافتها من جديد حالياً.')));
        return;
    }
    _snapshot();
    blocks[index]={...original,'inputs':inputs};
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _removeVisualBlock(_Node node,int index,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    if(index<0||index>=blocks.length)return;
    _snapshot();
    blocks.removeAt(index);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _moveVisualBlock(_Node node,int index,int delta,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  void _reorderVisualBlock(_Node node,int oldIndex,int newIndex,{String eventName='onPressed'}){
    final blocks=_visualBlocks(node,eventName);
    if(oldIndex<0||oldIndex>=blocks.length)return;
    if(newIndex>oldIndex)newIndex--;
    if(newIndex<0||newIndex>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(oldIndex);
    blocks.insert(newIndex,moving);
    setState(()=>node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks));
  }
  String _visualBlockDart(Map<String,dynamic> block){
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    switch(block['type']){
      case 'showMessage':
        return "ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));";
      case 'navigate':
        final id=(inputs['screenId'] as num?)?.toInt();
        if(id==null||!pages.any((page)=>page.id==id))return '';
        return "Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen$id()));";
      default:return '';
    }
  }
  String _eventCallback(_Node node,String eventName,{String? argument}){
    final compiled=const VisualBlockDartCompiler().compile(
      _visualBlocks(node,eventName),
      validScreenIds:pages.map((page)=>page.id).toSet(),
    );
    final statements=<String>[];
    final source=node.events[eventName]?.trim()??'';
    if(source.isNotEmpty)statements.add(source);
    if(compiled.code.trim().isNotEmpty)statements.add(compiled.code);
    if(statements.isNotEmpty){
      final body=statements.join(' ');
      final signature=argument==null?'()':'($argument)';
      return compiled.isAsync?'$signature async { $body }':'$signature { $body }';
    }
    if(eventName=='onPressed'&&node.actionTargetPageId!=null)return '() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()))';
    return argument==null?'() {}':'($argument) {}';
  }
  String _buttonOnPressed(_Node node)=>_eventCallback(node,'onPressed');

  Widget _draggableBlockTool(String type, Widget child) => Draggable<String>(
    key: ValueKey('visual_builder_logic_tool_$type'),
    data: type,
    feedback: Material(
      color: Colors.transparent,
      elevation: 8,
      child: Opacity(opacity: .88, child: child),
    ),
    childWhenDragging: Opacity(opacity: .35, child: child),
    child: child,
  );

  Widget _eventEditor(_Node node)=>StatefulBuilder(
    builder:(context,refresh){
      // The bottom sheet may outlive the node instance captured when it opened.
      // Resolve the latest node by its stable id whenever the editor rebuilds.
      final editorNode=_findNodeById(node.id)??node;
      Future<void> addBlock(String type)=>_addVisualBlock(
        editorNode,type,eventName:_activeEventName,onCommitted:()=>refresh((){}),
      );
      return ListView(
    padding:const EdgeInsets.all(8),
    children:[
      const Text('الحدث المستهدف',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      DragTarget<String>(
        key: const ValueKey('visual_builder_logic_drop_zone'),
        onWillAccept:(type)=>type!=null,
        onAccept:(type){addBlock(type);},
        builder:(context,candidates,rejected)=>Container(
          constraints:const BoxConstraints(minHeight:64),
          margin:const EdgeInsets.symmetric(vertical:8),
          decoration:BoxDecoration(
            color:candidates.isNotEmpty?cyan.withOpacity(.12):const Color(0xFF172536),
            border:Border.all(color:candidates.isNotEmpty?cyan:Colors.white24,width:1.5),
            borderRadius:BorderRadius.circular(12),
          ),
          child:Padding(
            padding:const EdgeInsets.symmetric(horizontal:10,vertical:12),
            child:Wrap(
              alignment:WrapAlignment.center,
              crossAxisAlignment:WrapCrossAlignment.center,
              spacing:8,
              children:[
                Icon(Icons.add_circle_outline,color:candidates.isNotEmpty?cyan:Colors.white70,size:18),
                Text(candidates.isNotEmpty?'أفلت الكتلة هنا':'اسحب كتلة من الأدوات إلى هنا',
                  textAlign:TextAlign.center,
                  softWrap:true,
                  style:TextStyle(color:candidates.isNotEmpty?cyan:Colors.white70,fontSize:12,fontWeight:FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
      DropdownButton<String>(isExpanded:true,value:_activeEventName,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [
        DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
        DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
        DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة initState')),
        DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة dispose')),
      ],onChanged:(value){if(value!=null)setState(()=>_activeEventName=value);}),
      const SizedBox(height:6),
      TextFormField(
        key:ValueKey('event_${_activeEventName}_${editorNode.id}_$_propertyFieldRevision'),
        initialValue:editorNode.events[_activeEventName]??'',
        minLines:3,maxLines:7,
        style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:12),
        decoration:const InputDecoration(hintText:'// اكتب أوامر Dart التي تنفذ عند الضغط',border:OutlineInputBorder()),
        onChanged:(value){
          final eventKey='${editorNode.id}:$_activeEventName';
          if(_editingEventKey!=eventKey){
            _snapshot();
            _editingEventKey=eventKey;
          }
          setState(()=>editorNode.events[_activeEventName]=value);
        },
        onEditingComplete:()=>_editingEventKey=null,
        onFieldSubmitted:(_)=>_editingEventKey=null,
      ),
      if(_activeEventName=='onPressed'||_activeEventName=='onChanged') ...[
      const SizedBox(height:12),
      const Text('كتل مرئية — تُحفظ مع الحدث وتتحول إلى كود Flutter',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('showMessage', OutlinedButton.icon(onPressed:()=>addBlock('showMessage'),icon:const Icon(Icons.message_outlined,size:16),label:const Text('رسالة'))),
        _draggableBlockTool('showDialog', OutlinedButton.icon(onPressed:()=>addBlock('showDialog'),icon:const Icon(Icons.chat_bubble_outline,size:16),label:const Text('حوار'))),
        _draggableBlockTool('callFunction', OutlinedButton.icon(onPressed:()=>addBlock('callFunction'),icon:const Icon(Icons.functions,size:16),label:const Text('دالة'))),
        _draggableBlockTool('navigate', OutlinedButton.icon(onPressed:()=>addBlock('navigate'),icon:const Icon(Icons.navigation_outlined,size:16),label:const Text('انتقال'))),
        _draggableBlockTool('setVariable', OutlinedButton.icon(onPressed:()=>addBlock('setVariable'),icon:const Icon(Icons.data_object,size:16),label:const Text('متغير'))),
        _draggableBlockTool('ifElse', OutlinedButton.icon(onPressed:()=>addBlock('ifElse'),icon:const Icon(Icons.call_split,size:16),label:const Text('شرط'))),
        _draggableBlockTool('loop', OutlinedButton.icon(onPressed:()=>addBlock('loop'),icon:const Icon(Icons.repeat,size:16),label:const Text('تكرار'))),
        _draggableBlockTool('httpRequest', OutlinedButton.icon(onPressed:()=>addBlock('httpRequest'),icon:const Icon(Icons.cloud_outlined,size:16),label:const Text('HTTP'))),
        _draggableBlockTool('saveLocal', OutlinedButton.icon(onPressed:()=>addBlock('saveLocal'),icon:const Icon(Icons.save_outlined,size:16),label:const Text('حفظ'))),
        _draggableBlockTool('readLocal', OutlinedButton.icon(onPressed:()=>addBlock('readLocal'),icon:const Icon(Icons.folder_open,size:16),label:const Text('قراءة'))),
        _draggableBlockTool('setText', OutlinedButton.icon(onPressed:()=>addBlock('setText'),icon:const Icon(Icons.text_fields,size:16),label:const Text('تغيير نص'))),
        _draggableBlockTool('setColor', OutlinedButton.icon(onPressed:()=>addBlock('setColor'),icon:const Icon(Icons.palette_outlined,size:16),label:const Text('تغيير لون'))),
      ]),
      const SizedBox(height:8),
      const Text('التكاملات والخدمات',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('openUrl', OutlinedButton.icon(onPressed:()=>addBlock('openUrl'),icon:const Icon(Icons.open_in_new,size:16),label:const Text('رابط'))),
        _draggableBlockTool('pickFile', OutlinedButton.icon(onPressed:()=>addBlock('pickFile'),icon:const Icon(Icons.attach_file,size:16),label:const Text('ملف'))),
        _draggableBlockTool('pickImage', OutlinedButton.icon(onPressed:()=>addBlock('pickImage'),icon:const Icon(Icons.camera_alt_outlined,size:16),label:const Text('صورة/كاميرا'))),
        _draggableBlockTool('playAudio', OutlinedButton.icon(onPressed:()=>addBlock('playAudio'),icon:const Icon(Icons.volume_up_outlined,size:16),label:const Text('صوت'))),
        _draggableBlockTool('hiveSave', OutlinedButton.icon(onPressed:()=>addBlock('hiveSave'),icon:const Icon(Icons.storage,size:16),label:const Text('Hive حفظ'))),
        _draggableBlockTool('hiveRead', OutlinedButton.icon(onPressed:()=>addBlock('hiveRead'),icon:const Icon(Icons.storage_outlined,size:16),label:const Text('Hive قراءة'))),
        _draggableBlockTool('firebaseSignIn', OutlinedButton.icon(onPressed:()=>addBlock('firebaseSignIn'),icon:const Icon(Icons.verified_user_outlined,size:16),label:const Text('Firebase دخول'))),
        _draggableBlockTool('firestoreWrite', OutlinedButton.icon(onPressed:()=>addBlock('firestoreWrite'),icon:const Icon(Icons.cloud_upload_outlined,size:16),label:const Text('Firestore حفظ'))),
        _draggableBlockTool('firestoreRead', OutlinedButton.icon(onPressed:()=>addBlock('firestoreRead'),icon:const Icon(Icons.cloud_download_outlined,size:16),label:const Text('Firestore قراءة'))),
      ]),
      const SizedBox(height:8),
      DragTarget<String>(
        onWillAccept: (type) => type != null,
        onAccept: (type) { addBlock(type); },
        builder:(context,candidates,rejected)=>Container(
          decoration:BoxDecoration(
            border:Border.all(color:candidates.isNotEmpty?cyan:Colors.transparent,width:2),
            borderRadius:BorderRadius.circular(12),
          ),
          child:ConstrainedBox(
        constraints:const BoxConstraints(minHeight:72,maxHeight:260),
        child:ReorderableListView.builder(
          shrinkWrap:true,
          physics:const ClampingScrollPhysics(),
          itemCount:_visualBlocks(editorNode,_activeEventName).length,
          onReorder:(oldIndex,newIndex)=>_reorderVisualBlock(editorNode,oldIndex,newIndex,eventName:_activeEventName),
          itemBuilder:(context,index){
        final block=_visualBlocks(editorNode,_activeEventName)[index];
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        final type=block['type']?.toString()??'unknown';
        final matchingPages=pages.where((item)=>item.id==(inputs['screenId'] as num?)?.toInt());
        final page=matchingPages.isEmpty?null:matchingPages.first;
        final label=switch(type){
          'showMessage'=>'رسالة: ${inputs['message']??''}',
          'showDialog'=>'حوار: ${inputs['title']??''}',
          'callFunction'=>'استدعاء: ${inputs['name']??''}',
          'navigate'=>'انتقال إلى: ${page?.title??'شاشة غير موجودة'}',
          'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
          'ifElse'=>'إذا ${(inputs['condition'] is Map)?(inputs['condition'] as Map)['type']??'شرط':inputs['expression']??''}',
          'loop'=>'تكرار ${inputs['count']??0} مرة',
          'httpRequest'=>'طلب ${inputs['method']??'GET'}: ${inputs['url']??''}',
          'saveLocal'=>'حفظ: ${inputs['key']??''}',
          'readLocal'=>'قراءة: ${inputs['key']??''}',
          'setText'=>'تغيير النص للعنصر ${inputs['targetNodeId']??''}',
          'setColor'=>'تغيير اللون للعنصر ${inputs['targetNodeId']??''}',
          'openUrl'=>'فتح: ${inputs['url']??''}',
          'pickFile'=>'اختيار ملف → ${inputs['variable']??''}',
          'pickImage'=>'اختيار صورة من ${inputs['source']??''}',
          'playAudio'=>'تشغيل صوت: ${inputs['url']??''}',
          'hiveSave'=>'Hive حفظ: ${inputs['box']??''}/${inputs['key']??''}',
          'hiveRead'=>'Hive قراءة: ${inputs['box']??''}/${inputs['key']??''}',
          'firebaseSignIn'=>'Firebase دخول من حقلي ${inputs['emailNodeId']??''} و${inputs['passwordNodeId']??''}',
          'firestoreWrite'=>'Firestore حفظ: ${inputs['collection']??''}',
          'firestoreRead'=>'Firestore قراءة: ${inputs['collection']??''}',
          _=>'كتلة غير معروفة: $type',
        };
        return Card(key:ValueKey(block['id']??'block-$index'),color:const Color(0xFF1E293B),child:ListTile(
          dense:true,
          leading:Icon(switch(type){'showMessage'=>Icons.message_outlined,'showDialog'=>Icons.chat_bubble_outline,'callFunction'=>Icons.functions,'navigate'=>Icons.navigation_outlined,'setVariable'=>Icons.data_object,'ifElse'=>Icons.call_split,'loop'=>Icons.repeat,'httpRequest'=>Icons.cloud_outlined,'saveLocal'=>Icons.save_outlined,'readLocal'=>Icons.folder_open,'setText'=>Icons.text_fields,'setColor'=>Icons.palette_outlined,'openUrl'=>Icons.open_in_new,'pickFile'=>Icons.attach_file,'pickImage'=>Icons.camera_alt_outlined,'playAudio'=>Icons.volume_up_outlined,'hiveSave'=>Icons.storage,'hiveRead'=>Icons.storage_outlined,'firebaseSignIn'=>Icons.verified_user_outlined,'firestoreWrite'=>Icons.cloud_upload_outlined,'firestoreRead'=>Icons.cloud_download_outlined,_=>Icons.widgets_outlined},color:cyan),
          title:Text(label,style:const TextStyle(color:Colors.white,fontSize:12)),
          subtitle:Text('اضغط للتعديل · كتلة ${index+1} · $_activeEventName',style:const TextStyle(color:Colors.white54,fontSize:10)),
          onTap:()=>_editVisualBlock(editorNode,index,eventName:_activeEventName),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            IconButton(tooltip:'تحريك لأعلى',onPressed:index==0?null:()=>_moveVisualBlock(editorNode,index,-1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:18)),
            IconButton(tooltip:'تحريك لأسفل',onPressed:index==_visualBlocks(editorNode,_activeEventName).length-1?null:()=>_moveVisualBlock(editorNode,index,1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:18)),
            IconButton(tooltip:'حذف الكتلة',onPressed:()=>_removeVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:18)),
          ]),
        ));
          },
        ),
          ),
        ),
      ),
      ],
    ],
  );
    },
  );


  Widget _layerTree(){
    final all=_walkNodes(nodes).toList();
    if(all.isEmpty)return _panel(const Center(child:Text('لا توجد عناصر في هذه الشاشة',style:TextStyle(color:Colors.white54))));
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('طبقات الشاشة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Expanded(child:ListView.builder(
        key:const ValueKey('visual_builder_layer_tree_list'),
        itemCount:all.length,
        itemBuilder:(context,index){
          final node=all[index];
          final depth=_nodeDepth(node.id);
          final active=node.id==selectedId;
          return Padding(
            padding:EdgeInsetsDirectional.only(start:depth*13.0),
            child:Material(
              color:Colors.transparent,
              child:ListTile(
                key:ValueKey('visual_builder_layer_node_${node.id}'),
                dense:true,
                visualDensity:VisualDensity.compact,
                selected:active,
                selectedTileColor:const Color(0x330066FF),
                leading:Icon(_nodeIcon(node.kind),size:17,color:active?cyan:Colors.white54),
                title:Text(node.text.isEmpty?node.kind:node.text,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.white:Colors.white70,fontSize:11,fontWeight:active?FontWeight.w800:FontWeight.w500)),
                subtitle:Text(node.kind,style:const TextStyle(color:Colors.white38,fontSize:9)),
                onTap:(){_selectNode(node);if(Navigator.of(context).canPop())Navigator.pop(context);},
              ),
            ),
          );
        },
      )),
    ]));
  }
  int _nodeDepth(int id){
    int walk(Iterable<_Node> source,int depth){
      for(final node in source){
        if(node.id==id)return depth;
        final found=walk(node.children,depth+1);
        if(found>=0)return found;
      }
      return -1;
    }
    return walk(nodes,0).clamp(0,20).toInt();
  }
  IconData _iconData(String name)=>switch(name){'home'=>Icons.home,'person'=>Icons.person,'search'=>Icons.search,'settings'=>Icons.settings,'favorite'=>Icons.favorite,'shopping_cart'=>Icons.shopping_cart,'menu'=>Icons.menu,'star'=>Icons.star,'email'=>Icons.email,'lock'=>Icons.lock,'visibility'=>Icons.visibility,'phone'=>Icons.phone,'add'=>Icons.add,'delete'=>Icons.delete,'edit'=>Icons.edit,'notifications'=>Icons.notifications,'camera_alt'=>Icons.camera_alt,'image'=>Icons.image,'check'=>Icons.check,'arrow_back'=>Icons.arrow_back,_=>Icons.star};
  IconData _nodeIcon(String kind)=>switch(kind){
    'column'=>Icons.view_agenda,'row'=>Icons.view_week,
    'container'=>Icons.crop_square,'card'=>Icons.credit_card,
    'button'=>Icons.smart_button,'input'=>Icons.input,
    'image'=>Icons.image_outlined,'heading'=>Icons.title,'text'=>Icons.notes,
    'listView'=>Icons.list_alt,'nav'=>Icons.navigation_outlined,
    _=>Icons.widgets_outlined,
  };

  Widget _mobileWorkspaceBody(){
    switch(_mobileWorkspaceTab){
      case 1:return _palette();
      case 2:
        final node=selected;
        return node==null
          ?_panel(const Center(child:Text('اختر عنصراً من المعاينة لربط الأحداث به.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white70))))
          :_panel(_eventEditor(node));
      case 3:return _properties();
      case 4:return _layerTree();
      default:return Column(
        children:[
          Expanded(child:_canvas()),
          const SizedBox(height:6),
          _mobileInspector(),
        ],
      );
    }
  }

  Widget _mobileInspector(){
    final node=selected;
    return AnimatedContainer(
      duration:const Duration(milliseconds:180),
      curve:Curves.easeOut,
      height:_mobileInspectorExpanded?180:44,
      decoration:BoxDecoration(
        color:panel,
        borderRadius:BorderRadius.circular(13),
        border:Border.all(color:const Color(0x2638BDF8)),
      ),
      clipBehavior:Clip.antiAlias,
      child:Column(children:[
        SizedBox(
          height:40,
          child:Row(children:[
            const SizedBox(width:10),
            const Expanded(child:Text('لوحة الفحص',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800,fontSize:11))),
            if(_mobileInspectorExpanded) ...[
              for(final item in const [(0,'الخصائص',Icons.tune),(1,'الطبقات',Icons.layers),(2,'الأحداث',Icons.bolt)])
                Padding(
                  padding:const EdgeInsetsDirectional.only(start:3),
                  child:TextButton(
                    key:ValueKey('visual_builder_inspector_tab_${item.$1}'),
                    onPressed:()=>setState(()=>_mobileInspectorTab=item.$1),
                    style:TextButton.styleFrom(
                      foregroundColor:_mobileInspectorTab==item.$1?cyan:Colors.white60,
                      padding:const EdgeInsets.symmetric(horizontal:7),
                      minimumSize:const Size(0,30),
                      visualDensity:VisualDensity.compact,
                    ),
                    child:Text(item.$2,style:const TextStyle(fontSize:9)),
                  ),
                ),
            ],
            IconButton(
              key:const ValueKey('visual_builder_inspector_toggle'),
              tooltip:_mobileInspectorExpanded?'طي لوحة الفحص':'فتح لوحة الفحص',
              onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),
              icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:20),
            ),
          ]),
        ),
        if(_mobileInspectorExpanded)
          Expanded(
            child:Padding(
              padding:const EdgeInsets.fromLTRB(5,0,5,3),
              child:switch(_mobileInspectorTab){
                1=>_layerTree(),
                2=>node==null
                  ?_panel(const Center(child:Text('اختر عنصراً لإضافة حدث.',style:TextStyle(color:Colors.white60,fontSize:10))))
                  :_panel(_eventEditor(node)),
                _=>_properties(),
              },
            ),
          ),
      ]),
    );
  }

  Widget _mobileWorkspaceNavigation()=>Container(
    height:46,
    padding:const EdgeInsets.all(4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(13),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      for(final item in const [
        (0,'واجهة',Icons.dashboard_customize_outlined),
        (2,'أحداث',Icons.account_tree_outlined),
        (1,'مكونات',Icons.widgets_outlined),
      ])
        Expanded(child:Padding(
          padding:const EdgeInsets.symmetric(horizontal:2),
          child:Material(
            color:_mobileWorkspaceTab==item.$1?violet.withValues(alpha:.28):Colors.transparent,
            borderRadius:BorderRadius.circular(9),
            child:InkWell(
              key:ValueKey('visual_builder_mobile_tab_${item.$1}'),
              borderRadius:BorderRadius.circular(9),
              onTap:()=>setState(()=>_mobileWorkspaceTab=item.$1),
              child:Padding(
                padding:const EdgeInsets.symmetric(vertical:2,horizontal:1),
                child:Row(mainAxisAlignment:MainAxisAlignment.center,mainAxisSize:MainAxisSize.min,children:[
                  Icon(item.$3,size:13,color:_mobileWorkspaceTab==item.$1?cyan:Colors.white60),
                  const SizedBox(width:3),
                  Flexible(child:Text(item.$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:8,fontWeight:_mobileWorkspaceTab==item.$1?FontWeight.w800:FontWeight.w500,color:_mobileWorkspaceTab==item.$1?Colors.white:Colors.white60))),
                ]),
              ),
            ),
          ),
        )),
    ]),
  );

  Widget _mobilePrototypeFooter()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:5,vertical:4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      Expanded(child:_mobileAction(Icons.play_arrow_rounded,'تشغيل',()=>_export(onComplete:widget.onRun))),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.build_rounded,'بناء APK',()=>_export(onComplete:widget.onBuild))),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.ios_share_rounded,'تصدير',_export)),
    ]),
  );

  Widget _mobileAction(IconData icon, String label, VoidCallback onPressed) =>
    OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0x558B5CF6)),
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 5),
        visualDensity: VisualDensity.compact,
      ),
    );

  Future<void> _editCompactNumber(String label,double current,ValueChanged<double> apply) async {
    final value=await _requestText(title:label,initialValue:current.toString(),label:label,confirmLabel:'تطبيق');
    final parsed=double.tryParse(value??'');
    if(!mounted||parsed==null||!parsed.isFinite||parsed<0)return;
    _snapshot();
    setState(()=>apply(parsed));
  }

  Widget _compactInspector(){
    final node=selected;
    Widget action(String label,IconData icon,VoidCallback onTap)=>OutlinedButton.icon(
      onPressed:node==null?null:onTap,
      icon:Icon(icon,size:12),
      label:FittedBox(fit:BoxFit.scaleDown,child:Text(label,maxLines:1,softWrap:false,style:const TextStyle(fontSize:9))),
      style:OutlinedButton.styleFrom(
        foregroundColor:Colors.white,
        side:const BorderSide(color:Color(0x334D91FF)),
        padding:const EdgeInsets.symmetric(horizontal:2,vertical:1),
        minimumSize:const Size(0,25),
        visualDensity:VisualDensity.compact,
      ),
    );
    return Container(
      height:_mobileInspectorExpanded?126:30,
      padding:const EdgeInsets.fromLTRB(6,3,6,4),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:Column(children:[
        Row(children:[
          Expanded(child:GestureDetector(key:const ValueKey('visual_builder_inspector_tab_0'),onTap:()=>_showMobileDesignerPanel('خصائص العنصر',_properties()),child:const Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w800)))),
          if(_mobileInspectorExpanded&&node!=null)Text(node.kind,style:const TextStyle(color:cyan,fontSize:9)),
          if(_mobileInspectorExpanded)TextButton(key:const ValueKey('visual_builder_inspector_tab_1'),onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree()),style:TextButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:3),minimumSize:const Size(0,22),visualDensity:VisualDensity.compact),child:const Text('الطبقات',style:TextStyle(fontSize:8))),
          if(_mobileInspectorExpanded)KeyedSubtree(key:const ValueKey('visual_builder_mobile_tab_2'),child:TextButton(key:const ValueKey('visual_builder_inspector_tab_2'),onPressed:node==null?null:()=>_showMobileDesignerPanel('أحداث العنصر',_eventEditor(node)),style:TextButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:3),minimumSize:const Size(0,22),visualDensity:VisualDensity.compact),child:const Text('الأحداث',style:TextStyle(fontSize:8)))),
          IconButton(key:const ValueKey('visual_builder_inspector_toggle'),tooltip:_mobileInspectorExpanded?'طي الخصائص':'فتح الخصائص',onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:23,height:23),icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:17)),
        ]),
        if(_mobileInspectorExpanded)Expanded(child:GridView.count(
          crossAxisCount:3,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
          mainAxisSpacing:3,crossAxisSpacing:4,childAspectRatio:3.6,
          children:[
            action('العرض',Icons.width_wide,()=>_editCompactNumber('العرض',node!.width,(v)=>node.width=v)),
            action('الارتفاع',Icons.height,()=>_editCompactNumber('الارتفاع',node!.height,(v)=>node.height=v)),
            action('المحاذاة',Icons.align_horizontal_center,()=>_showMobileDesignerPanel('محاذاة العنصر',Wrap(spacing:5,children:[for(final item in const [('بداية','start'),('توسيط','center'),('نهاية','end'),('تمدد','stretch')])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1,style:const TextStyle(fontSize:10)))]))),
            action('الحشو',Icons.padding,()=>_editCompactNumber('الحشو',node!.padding,(v)=>node.padding=v)),
            action('الهامش',Icons.space_bar,()=>_editCompactNumber('الهامش',node!.spacing,(v)=>node.spacing=v)),
            action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',_colors((v)=>setState(()=>node!.color=v),node!.color))),
            action('الخط',Icons.text_fields,()=>_showMobileDesignerPanel('الخط العربي',Wrap(spacing:5,children:[for(final font in const ['Cairo','Tajawal','Almarai','Noto Naskh Arabic','Arial'])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.fontFamily=font);Navigator.pop(context);},child:Text(font,style:const TextStyle(fontSize:9)))]))),
          ],
        )),
      ]),
    );
  }

  Widget _workspaceLayout(BuildContext context,{required bool includeModeSwitcher})=>
    SafeArea(child:LayoutBuilder(builder:(context,c){
      return Padding(
        padding:const EdgeInsets.fromLTRB(5,4,5,5),
        child:Column(children:[
          if(includeModeSwitcher)...[_ideModeSwitcher(),const SizedBox(height:5)],
          Expanded(child:Row(
            textDirection:TextDirection.rtl,
            children:[
              Expanded(flex:68,child:KeyedSubtree(key:const ValueKey('visual_builder_phone_canvas'),child:_canvas())),
              const SizedBox(width:4),
              Expanded(flex:32,child:KeyedSubtree(key:const ValueKey('visual_builder_widget_palette'),child:_palette())),
            ],
          )),
          const SizedBox(height:5),
          _compactInspector(),
          const SizedBox(height:5),
          _mobilePrototypeFooter(),
        ]),
      );
    }));

  @override
  Widget build(BuildContext context){
    if(widget.embedded){
      return Directionality(
        textDirection:TextDirection.rtl,
        child:Container(color:bg,child:_workspaceLayout(context,includeModeSwitcher:false)),
      );
    }
    return Directionality(
      textDirection:TextDirection.rtl,
      child:Scaffold(
        backgroundColor:bg,
        appBar:AppBar(
          backgroundColor:const Color(0xFF111827),
          foregroundColor:Colors.white,
          title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),
          actions:[
            IconButton(tooltip:'اسم الشاشة',onPressed:_rename,icon:const Icon(Icons.edit)),
            IconButton(tooltip:'توليد الكود',onPressed:_export,icon:const Icon(Icons.code,color:cyan)),
            IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),
            IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,icon:const Icon(Icons.restore_rounded,color:cyan)),
          ],
        ),
        body:_workspaceLayout(context,includeModeSwitcher:true),
      ),
    );
  }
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


/// Owns the text controller for the full lifetime of the dialog route.
///
/// showDialog may complete before the reverse transition has removed its
/// overlay subtree. Keeping the controller in this State prevents the
/// TextFormField animation from listening to a controller disposed by the
/// caller while the dialog is still mounted.
class _VisualBuilderTextRequestDialog extends StatefulWidget {
  const _VisualBuilderTextRequestDialog({
    required this.title,
    required this.initialValue,
    required this.label,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
    this.hint,
  });

  final String title;
  final String initialValue;
  final String label;
  final String confirmLabel;
  final String? hint;
  final VoidCallback onCancel;
  final ValueChanged<String> onConfirm;

  @override
  State<_VisualBuilderTextRequestDialog> createState() =>
      _VisualBuilderTextRequestDialogState();
}

class _VisualBuilderTextRequestDialogState
    extends State<_VisualBuilderTextRequestDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextFormField(
          key: const ValueKey('visual_builder_request_text_field'),
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: widget.onCancel,
            child: const Text('إلغاء'),
          ),
          FilledButton(
            key: const ValueKey('visual_builder_request_text_confirm'),
            onPressed: () => widget.onConfirm(_controller.text),
            child: Text(widget.confirmLabel),
          ),
        ],
      );
}
