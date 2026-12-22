import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bisho_ide/features/visual_builder/visual_release_configuration.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bisho_ide/core/services/visual_builder_ast.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_event_codec.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_variable_cleanup.dart';
import 'package:bisho_ide/features/visual_builder/visual_data_binding_runtime.dart';
import 'package:bisho_ide/features/visual_builder/visual_preview_runtime.dart';
import 'package:bisho_ide/features/visual_builder/visual_ai_prompt_generator.dart';
import 'package:bisho_ide/features/visual_builder/visual_full_app_blueprint.dart';
import 'package:bisho_ide/features/visual_builder/visual_builder_component_library.dart';
import 'package:bisho_ide/core/services/visual_block_dart_compiler.dart';
import 'package:bisho_ide/features/visual_builder/visual_flutter_project_layout.dart';
import 'package:bisho_ide/features/visual_builder/visual_export_preflight.dart';
import 'package:bisho_ide/features/visual_builder/visual_app_runtime_source.dart';
import 'package:bisho_ide/features/visual_builder/visual_database_runtime.dart';
import 'package:bisho_ide/features/visual_builder/visual_api_client.dart';
import 'package:bisho_ide/features/visual_builder/visual_auth_runtime.dart';
import 'package:bisho_ide/features/visual_builder/visual_release_build_panel.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';
import 'package:url_launcher/url_launcher.dart';

class VisualBuilderExport {
  const VisualBuilderExport({required this.fileName, required this.language, required this.source, this.files=const {}, this.binaryFiles=const {}, this.releaseConfiguration, this.buildTarget});
  final String fileName;
  final String language;
  final String source;
  final Map<String,String> files;
  final Map<String,Uint8List> binaryFiles;
  final String buildTarget;
  final VisualReleaseConfiguration? releaseConfiguration;
  final VisualBuildTarget? buildTarget;
}

/// A JSON-tree node: each visual component owns its properties, events and children.
/// The reader accepts the previous flat format so existing saved projects remain compatible.
class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.width=0,this.spacing=6,this.marginHorizontal=0,this.alignment='stretch',this.fontFamily='Cairo',List<_Node>? children,Map<String,String>? events})
      : children=children??< _Node >[], events=events??<String,String>{};
  final int id;
  String kind;
  String text;
  int color, background;
  double size, padding, radius, height, width, spacing, marginHorizontal;
  String alignment;
  String fontFamily;
  String? textVariable, visibilityVariable, assetImage;
  String? sharedTextKey, sharedVisibilityKey, sharedValueKey;
  String authVisibility='all';
  String allowedRoles='';
  String iconName='star';
  int? actionTargetPageId;
  final List<_Node> children;
  final Map<String,String> events;
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,width:width,spacing:spacing,marginHorizontal:marginHorizontal,alignment:alignment,fontFamily:fontFamily,children:children.map((node)=>node.copy()).toList(),events:Map<String,String>.from(events))..textVariable=textVariable..visibilityVariable=visibilityVariable..sharedTextKey=sharedTextKey..sharedVisibilityKey=sharedVisibilityKey..sharedValueKey=sharedValueKey..authVisibility=authVisibility..allowedRoles=allowedRoles..assetImage=assetImage..iconName=iconName..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{
    'schemaVersion':1,'id':id,'type':kind,
    'properties':{'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'width':width,'spacing':spacing,'marginHorizontal':marginHorizontal,'alignment':alignment,'fontFamily':fontFamily,'textVariable':textVariable,'visibilityVariable':visibilityVariable,'sharedTextKey':sharedTextKey,'sharedVisibilityKey':sharedVisibilityKey,'sharedValueKey':sharedValueKey,'authVisibility':authVisibility,'allowedRoles':allowedRoles,'assetImage':assetImage,'iconName':iconName,'actionTargetPageId':actionTargetPageId},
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
    node.sharedTextKey=properties['sharedTextKey']?.toString();
    node.sharedVisibilityKey=properties['sharedVisibilityKey']?.toString();
    node.sharedValueKey=properties['sharedValueKey']?.toString();
    node.authVisibility=const {'all','loggedIn','guests'}.contains(properties['authVisibility'])?properties['authVisibility'].toString():'all';
    node.allowedRoles=properties['allowedRoles']?.toString()??'';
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
  _BuilderPage(this.id,this.title,this.nodes,{List<Map<String,String>>? routeParameters,this.accessLevel='public',this.requiredRole='',this.redirectScreenId})
      : routeParameters=routeParameters??<Map<String,String>>[];
  final int id;
  String title;
  List<_Node> nodes;
  List<Map<String,String>> routeParameters;
  String accessLevel;
  String requiredRole;
  int? redirectScreenId;
  Map<String,dynamic> toJson()=>{'id':id,'title':title,'nodes':nodes.map((n)=>n.toJson()).toList(),'routeParameters':routeParameters,'accessLevel':accessLevel,'requiredRole':requiredRole,'redirectScreenId':redirectScreenId};
}

class _BuilderSnapshot {
  _BuilderSnapshot({
    required this.pages, required this.activePageId, required this.nextPageId,
    required this.nextId, required this.selectedId, required this.selectedIds,
    required this.variables, required this.databaseSchema, required this.databaseRows,
    required this.authConfig,
  });
  final List<_BuilderPage> pages;
  final int activePageId, nextPageId, nextId;
  final int? selectedId;
  final Set<int> selectedIds;
  final List<_VisualVariable> variables;
  final VisualDatabaseSchema databaseSchema;
  final Map<String,List<Map<String,Object?>>> databaseRows;
  final VisualAuthConfig authConfig;
}

class VisualAppBuilderScreen extends StatefulWidget {
  const VisualAppBuilderScreen({super.key, this.initialTemplateKey, this.initialTarget=0, this.onExport, this.exportOnInit=false, this.onRun, this.onBuild, this.onPreview, this.onTerminal, this.onExitToCode, this.onSourceChanged, this.embedded=false, this.isActive=true});
  final String? initialTemplateKey;
  final int initialTarget;
  final bool embedded;
  final bool isActive;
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
  final ScrollController _canvasScrollController=ScrollController();
  final ScrollController _eventEditorScrollController=ScrollController();
  final pages=< _BuilderPage>[];
  int nextPageId=1, activePageId=1;
  final undoStack=<_BuilderSnapshot>[], redoStack=<_BuilderSnapshot>[];
  final variables=<_VisualVariable>[];
  VisualDatabaseSchema _databaseSchema=VisualDatabaseSchema();
  VisualDatabasePreviewEngine? _previewDatabase;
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
  String _paletteSearchQuery='';
  int _mobileWorkspaceTab=0;
  int _mobileInspectorTab=0;
  bool _mobileInspectorExpanded=true;
  bool _mobileDesignerPanelOpen=false;
  bool _splitViewFullScreen=false;
  bool _splitShowPalette=true;
  bool _splitShowInspector=true;
  bool _splitShowEvents=true;
  bool _compactToolsExpanded=true;
  bool _variablesDialogOpen=false;
  VoidCallback? _eventEditorRefresh;
  ValueNotifier<int>? _mobilePanelRevision;
  BuildContext? _designerPanelContext;
  String? _inlineRequestTitle;
  String? _inlineRequestLabel;
  String? _inlineRequestHint;
  String? _inlineRequestConfirmLabel;
  String _inlineRequestInitialValue='';
  String _inlineRequestValue='';
  Completer<String?>? _inlineRequestCompleter;
  bool _showLayoutBounds=false;
  bool _livePreviewMode=false;
  final Map<String,Object?> _previewVariables=<String,Object?>{};
  final Map<String,Object?> _previewSharedState=<String,Object?>{};
  final Map<String,Object?> _previewRouteArguments=<String,Object?>{};
  final List<int> _previewNavigationStack=<int>[];
  String? _previewPendingNavigationMode;
  final Map<String,Object?> _previewDataContext=<String,Object?>{};
  final List<VisualMockEndpoint> _mockEndpoints=<VisualMockEndpoint>[];
  final List<VisualApiEndpoint> _apiEndpoints=<VisualApiEndpoint>[];
  VisualAuthConfig _authConfig=const VisualAuthConfig();
  VisualAuthEngine? _previewAuthEngine;
  VisualReleaseBuildConfig? _releaseConfig;
  static const _releaseStorage=FlutterSecureStorage();
  VisualReleaseConfiguration _releaseConfiguration=const VisualReleaseConfiguration();
  Uint8List? _releaseIconBytes;
  Uint8List? _releaseKeystoreBytes;
  String? _releaseKeystoreFileName;
  VisualMockApiResult? _lastMockApiResult;
  final Map<int,String> _previewTextOverrides=<int,String>{};
  final Map<int,int> _previewColorOverrides=<int,int>{};
  String? _previewNotice;
  final List<String> _previewActionLog=<String>[];
  final List<Map<String,Object?>> _previewDebugLogs=<Map<String,Object?>>[];
  final List<Map<String,Object?>> _previewApiLogs=<Map<String,Object?>>[];
  String _previewDebugFilter='All';
  int _previewDebugTab=0;
  final GlobalKey _canvasSurfaceKey=GlobalKey();
  final Map<int,GlobalKey> _nodeGuideKeys=<int,GlobalKey>{};
  List<double> _smartGuideXs=<double>[];
  List<double> _smartGuideYs=<double>[];
  int? _draggingGuideNodeId;
  double _canvasZoom=1;
  Timer? _sourceSyncTimer;
  bool _sourceSyncPending=false;
  String screenTitle='شاشتي الجديدة';
  _Node? get selected { for (final n in _walkNodes(nodes)) { if (n.id == selectedId) return n; } return null; }

  @override void setState(VoidCallback fn) {
    super.setState(fn);
    // Bottom-sheet inspectors live in a separate route subtree. Refresh that
    // subtree whenever editor state changes so sliders and fields reflect the
    // same live node model instead of retaining stale widget values.
    final panelRevision=_mobilePanelRevision;
    if(panelRevision!=null)panelRevision.value++;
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
    _canvasScrollController.dispose();
    _eventEditorScrollController.dispose();
    if(_previewAuthEngine!=null)unawaited(_previewAuthEngine!.dispose());
    super.dispose();}

  @override
  void didUpdateWidget(covariant VisualAppBuilderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      setState(() {
        _mobileWorkspaceTab = 0;
        _mobileInspectorExpanded = true;
        _mobileInspectorTab = 0;
      });
    }
  }

  @override void initState(){
    super.initState();
    _loadMockEndpoints();
    _loadRealApiEndpoints();
    _loadAuthConfiguration();
    _loadDatabaseSchema();
    _loadReleaseConfiguration();
    target=widget.initialTarget.clamp(0,5);
    nodes.addAll([_addModel('heading','مرحباً بك 👋',size:24),_addModel('text','سجّل الدخول إلى حسابك للمتابعة',color:0xFF64748B,size:13),_addModel('input','البريد الإلكتروني'),_addModel('input','كلمة المرور'),_addModel('button','ابدأ الآن',color:0xFFFFFFFF),_addModel('text','ليس لديك حساب؟ أنشئ حساباً',color:0xFF2563EB,size:11)]);
    for(final node in nodes){node.padding=6;}
    // Start with the first real canvas node selected so the inspector is
    // immediately usable and its actions are not rendered in a disabled state.
    selectedId=nodes.first.id;
    pages.add(_BuilderPage(nextPageId++,screenTitle,nodes.map((n)=>n.copy()).toList()));
    final template=widget.initialTemplateKey;
    if(template!=null){_applyTemplate(template);undoStack.clear();redoStack.clear();}
    if(widget.exportOnInit){WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_export();});}
  }
  void _syncActivePage(){final i=pages.indexWhere((p)=>p.id==activePageId);if(i>=0){pages[i].title=screenTitle;pages[i].nodes=nodes.map((n)=>n.copy()).toList();}}
  void _sanitizePageLinks(){final ids=pages.map((page)=>page.id).toSet();for(final page in pages){if(page.redirectScreenId!=null&&!ids.contains(page.redirectScreenId))page.redirectScreenId=null;for(final node in page.nodes){if(node.actionTargetPageId!=null&&!ids.contains(node.actionTargetPageId))node.actionTargetPageId=null;}}}
  List<_BuilderPage> _exportPages(){_syncActivePage();_sanitizePageLinks();return pages;}
  Future<void> _restorePreviewPageAccess() async {
    try{
      await _getPreviewAuthEngine();
      if(!mounted)return;
      final pageIndex=pages.indexWhere((item)=>item.id==activePageId);
      final page=pageIndex<0?null:pages[pageIndex];
      if(page!=null&&!_pageAccessAllowed(page)){
        final fallbackIndex=pages.indexWhere((item)=>item.id==page.redirectScreenId&&item.id!=page.id);
        final publicIndex=pages.indexWhere((item)=>item.accessLevel=='public'&&item.id!=page.id);
        final targetIndex=fallbackIndex>=0?fallbackIndex:publicIndex;
        if(targetIndex>=0)_openPage(pages[targetIndex].id);
        else setState(()=>_previewNotice='هذه الشاشة محمية ولا توجد شاشة عامة لإعادة التوجيه إليها.');
      }
    }catch(error){if(mounted)setState(()=>_previewNotice='تعذر استعادة جلسة المعاينة: $error');}
  }
  bool get _previewIsLoggedIn => _previewSharedState['currentUser.isLoggedIn']==true || _previewAuthEngine?.currentUser!=null;
  String _previewCurrentRole()=>(_previewSharedState['currentUser.role']??_previewAuthEngine?.currentUser?.role??'').toString().trim();
  void _enforceCurrentPreviewRoute(){
    final index=pages.indexWhere((page)=>page.id==activePageId);
    if(index<0)return;
    final page=pages[index];
    if(_pageAccessAllowed(page))return;
    final configured=page.redirectScreenId;
    var targetIndex=configured==null?-1:pages.indexWhere((item)=>item.id==configured&&item.id!=page.id);
    if(targetIndex<0||!_pageAccessAllowed(pages[targetIndex]))targetIndex=pages.indexWhere((item)=>item.accessLevel=='public'&&item.id!=page.id);
    if(targetIndex>=0){
      unawaited(_openPageAfterAuthRestore(pages[targetIndex].id));
    }else if(mounted){
      setState(()=>_previewNotice='انتهت صلاحية الوصول إلى هذه الشاشة، ولا توجد وجهة عامة.');
    }
  }
  bool _pageAccessAllowed(_BuilderPage page){
    if(page.accessLevel=='public')return true;
    if(!_previewIsLoggedIn)return false;
    if(page.accessLevel=='authenticated')return true;
    return page.requiredRole.trim().isNotEmpty&&_previewCurrentRole()==page.requiredRole.trim();
  }
  bool _nodeAccessAllowed(_Node node){
    if(!_livePreviewMode)return true;
    final loggedIn=_previewIsLoggedIn;
    if(node.authVisibility=='loggedIn'&&!loggedIn)return false;
    if(node.authVisibility=='guests'&&loggedIn)return false;
    final roles=node.allowedRoles.split(',').map((value)=>value.trim()).where((value)=>value.isNotEmpty).toSet();
    return roles.isEmpty||(loggedIn&&roles.contains(_previewCurrentRole()));
  }
  void _openPage(int id){if(_livePreviewMode){unawaited(_openPageAfterAuthRestore(id));return;}_openPageResolved(id);}
  Future<void> _openPageAfterAuthRestore(int id) async {await _getPreviewAuthEngine();if(!mounted)return;_openPageResolved(id);}
  void _openPageResolved(int id){
    if(id==activePageId)return;
    _sourceSyncPending=true;
    _syncActivePage();
    var targetIndex=pages.indexWhere((page)=>page.id==id);
    if(targetIndex<0)return;
    var target=pages[targetIndex];
    if(_livePreviewMode&&!_pageAccessAllowed(target)){
      final redirectId=target.redirectScreenId;
      var redirectIndex=redirectId==null?-1:pages.indexWhere((page)=>page.id==redirectId);
      if(redirectIndex<0||redirectId==target.id||!_pageAccessAllowed(pages[redirectIndex])){
        redirectIndex=pages.indexWhere((page)=>page.accessLevel=='public'&&page.id!=target.id);
      }
      if(redirectIndex<0){
        setState(()=>_previewNotice='ليس لديك صلاحية لفتح شاشة ${target.title}.');
        return;
      }
      targetIndex=redirectIndex;
      target=pages[targetIndex];
      _previewNotice='تم رفض الوصول وإعادة التوجيه إلى ${target.title}.';
    }
    setState((){
      activePageId=target.id;
      screenTitle=target.title;
      nodes..clear()..addAll(target.nodes.map((node)=>node.copy()));
      selectedId=nodes.isEmpty?null:nodes.first.id;
      selectedIds.clear();
    });
  }
  Future<void> _editActivePageAccess() async {
    _syncActivePage();
    final page=pages.firstWhere((item)=>item.id==activePageId);
    var level=page.accessLevel;
    var redirectId=page.redirectScreenId??0;
    final roleController=TextEditingController(text:page.requiredRole);
    try{
      await showDialog<void>(
        context:_designerPanelContext??context,
        builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
          backgroundColor:panel,
          title:Text('حماية الشاشة · ${page.title}',style:const TextStyle(color:Colors.white)),
          content:SizedBox(
            width:440,
            child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
              DropdownButtonFormField<String>(
                value:level,
                isExpanded:true,
                dropdownColor:panel,
                decoration:const InputDecoration(labelText:'مستوى الوصول'),
                items:const [
                  DropdownMenuItem(value:'public',child:Text('عام للجميع · Public')),
                  DropdownMenuItem(value:'authenticated',child:Text('المستخدمون المسجلون · Authenticated')),
                  DropdownMenuItem(value:'role',child:Text('دور محدد · Role-Specific')),
                ],
                onChanged:(value)=>refresh(()=>level=value??'public'),
              ),
              if(level=='role')TextField(
                controller:roleController,
                style:const TextStyle(color:Colors.white),
                decoration:const InputDecoration(labelText:'الدور المطلوب',hintText:'admin أو moderator'),
              ),
              const SizedBox(height:12),
              DropdownButtonFormField<int>(
                value:redirectId,
                dropdownColor:panel,
                isExpanded:true,
                decoration:const InputDecoration(labelText:'شاشة إعادة التوجيه عند رفض الوصول'),
                items:[
                  const DropdownMenuItem(value:0,child:Text('بدون إعادة توجيه')),
                  for(final item in pages)DropdownMenuItem(value:item.id,child:Text('${item.title} · #${item.id}')),
                ],
                onChanged:(value)=>refresh(()=>redirectId=value??0),
              ),
            ])),
          ),
          actions:[
            TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('إلغاء')),
            FilledButton(onPressed:(){
              final role=roleController.text.trim();
              if(level=='role'&&role.isEmpty){
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل الدور المطلوب مثل admin.')));
                return;
              }
              if(redirectId==page.id){
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يمكن توجيه الشاشة إلى نفسها.')));
                return;
              }
              _snapshot();
              setState((){
                page.accessLevel=level;
                page.requiredRole=level=='role'?role:'';
                page.redirectScreenId=redirectId==0?null:redirectId;
              });
              _syncActivePage();
              _emitGeneratedCode();
              Navigator.of(dialogContext).pop();
            },child:const Text('حفظ الحماية')),
          ],
        )),
      );
    }finally{roleController.dispose();}
  }
  Future<String?> _requestText({
    required String title,
    required String initialValue,
    required String label,
    required String confirmLabel,
    String? hint,
  }) async {
    if(!mounted)return null;
    // Always use a real dialog route for prompts. Rebuilding the mobile
    // bottom-sheet subtree while a nested branch editor is awaiting input can
    // detach its inline prompt card and leave the caller waiting without a
    // visible TextField. The dialog is pushed on the active panel's nearest
    // Navigator below, so it remains above the sheet and returns reliably.
    await Future<void>.delayed(Duration.zero);
    if(!mounted)return null;
    // Put prompts on the app Navigator, not inside the mobile bottom-sheet
    // Navigator. The sheet can rebuild or be detached while a nested event
    // editor awaits input; a root route remains mounted and discoverable.
    // Existing sheets/dialogs stay underneath and resume when this prompt pops.
    // Text prompts must live on the root Navigator. The compact inspector is
    // hosted in a modal sheet; using its route context can lose the prompt
    // when the sheet's StatefulBuilder refreshes after an AST block is added.
    return showDialog<String>(
      context:context,
      useRootNavigator:true,
      barrierDismissible:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(dialogContext)=>_VisualBuilderTextRequestDialog(
        title:title,
        initialValue:initialValue,
        label:label,
        confirmLabel:confirmLabel,
        hint:hint,
        onCancel:()=>Navigator.of(dialogContext,rootNavigator:true).pop(),
        onConfirm:(value)=>Navigator.of(dialogContext,rootNavigator:true).pop(value.trim()),
      ),
    );
  }

  Widget _inlineTextRequestCard(){
    final completer=_inlineRequestCompleter;
    if(completer==null)return const SizedBox.shrink();
    return Card(
      color:const Color(0xFF1E293B),
      margin:const EdgeInsets.only(bottom:8),
      child:Padding(
        padding:const EdgeInsets.all(12),
        child:Column(
          crossAxisAlignment:CrossAxisAlignment.stretch,
          children:[
            Text(_inlineRequestTitle??'',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w800,fontSize:13)),
            const SizedBox(height:8),
            TextFormField(
              key:const ValueKey('visual_builder_request_text_field'),
              initialValue:_inlineRequestInitialValue,
              autofocus:true,
              onChanged:(value)=>_inlineRequestValue=value,
              style:const TextStyle(color:Colors.white),
              decoration:InputDecoration(labelText:_inlineRequestLabel,hintText:_inlineRequestHint,labelStyle:const TextStyle(color:Colors.white70)),
            ),
            const SizedBox(height:8),
            Wrap(
              alignment:WrapAlignment.end,
              spacing:8,
              runSpacing:4,
              children:[
                TextButton(onPressed:()=>_finishInlineTextRequest(null),child:const Text('إلغاء')),
                FilledButton(
                  key:const ValueKey('visual_builder_request_text_confirm'),
                  onPressed:()=>_finishInlineTextRequest(_inlineRequestValue.trim()),
                  child:Text(_inlineRequestConfirmLabel??'تأكيد'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _finishInlineTextRequest(String? value){
    final completer=_inlineRequestCompleter;
    setState((){
      _inlineRequestTitle=null;
      _inlineRequestLabel=null;
      _inlineRequestHint=null;
      _inlineRequestConfirmLabel=null;
      _inlineRequestInitialValue='';
      _inlineRequestValue='';
      _inlineRequestCompleter=null;
    });
    _eventEditorRefresh?.call();
    if(completer!=null&&!completer.isCompleted)completer.complete(value);
  }

  Future<void> _createPage() async {final title=await _requestText(title:'إنشاء شاشة جديدة',initialValue:'شاشة ${pages.length+1}',label:'اسم الشاشة',confirmLabel:'إنشاء');if(!mounted||title==null||title.isEmpty)return;_snapshot();_syncActivePage();final p=_BuilderPage(nextPageId++,title,[]);setState((){pages.add(p);activePageId=p.id;screenTitle=p.title;nodes.clear();selectedId=null;selectedIds.clear();});}
  Future<void> _editActivePageRouteParameters() async {
    _syncActivePage();
    final page=pages.firstWhere((item)=>item.id==activePageId);
    final current=jsonEncode(page.routeParameters);
    final raw=await _requestText(title:'معاملات الشاشة المستقبِلة',initialValue:current=='[]'?'[{"name":"productId","type":"int","default":"0"}]':current,label:'JSON: name, type (String/int/double/bool/Object?) و default',hint:'مثال: [{"name":"productId","type":"int","default":"0"}]',confirmLabel:'حفظ المعاملات');
    if(!mounted||raw==null)return;
    try{
      final decoded=jsonDecode(raw.trim().isEmpty?'[]':raw);
      if(decoded is! List)throw const FormatException('يجب إدخال قائمة معاملات.');
      final parameters=<Map<String,String>>[];final names=<String>{};
      for(final item in decoded){
        if(item is! Map)throw const FormatException('كل معامل يجب أن يكون كائناً.');
        final name=item['name']?.toString().trim()??'';final type=item['type']?.toString().trim()??'String';final value=item['default']?.toString()??'';
        if(!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name)||!names.add(name)||const {'appState','routeArgs','key','runtimeType'}.contains(name))throw const FormatException('اسم المعامل غير صالح أو مكرر أو محجوز.');
        if(!const {'String','String?','int','int?','double','double?','bool','bool?','Object?'}.contains(type))throw FormatException('نوع غير مدعوم للمعامل $name.');
        if(type.startsWith('int')&&value.isNotEmpty&&int.tryParse(value)==null)throw FormatException('القيمة الافتراضية لـ $name يجب أن تكون int.');
        if(type.startsWith('double')&&value.isNotEmpty&&double.tryParse(value)==null)throw FormatException('القيمة الافتراضية لـ $name يجب أن تكون double.');
        if(type.startsWith('bool')&&value.isNotEmpty&&!const {'true','false'}.contains(value.toLowerCase()))throw FormatException('القيمة الافتراضية لـ $name يجب أن تكون true أو false.');
        parameters.add({'name':name,'type':type,'default':value});
      }
      _snapshot();setState(()=>page.routeParameters=parameters);_syncActivePage();_emitGeneratedCode();
    }catch(error){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر حفظ معاملات الشاشة: $error')));}
  }
  void _deletePage(){if(pages.length<=1){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('يجب الإبقاء على شاشة واحدة على الأقل.')));return;}_snapshot();_syncActivePage();final removedId=activePageId;final i=pages.indexWhere((p)=>p.id==removedId);for(final page in pages){if(page.redirectScreenId==removedId)page.redirectScreenId=null;for(final node in page.nodes){if(node.actionTargetPageId==removedId)node.actionTargetPageId=null;}}setState((){pages.removeAt(i);final p=pages[i.clamp(0,pages.length-1).toInt()];activePageId=p.id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();});}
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
    if(moving==null||!const {'column','row','container','card','listView','drawer','padding','center','expanded'}.contains(target.kind))return false;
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
    // Every nested branch owns independent block IDs. Clone the complete
    // legacy event-tree shape, not only the primary children list; otherwise
    // duplicating a block silently reuses IDs or drops Else If/async actions.
    Map<String,dynamic> cloneBlock(Map raw)=>_cloneVisualBlock(Map<String,dynamic>.from(raw));
    List<Map<String,dynamic>> cloneBlocks(Object? raw)=>raw is List
        ? raw.whereType<Map>().map(cloneBlock).toList()
        : <Map<String,dynamic>>[];
    final clone=Map<String,dynamic>.from(source);
    clone['id']='block-${nextId++}';
    if(clone['children'] is List)clone['children']=cloneBlocks(clone['children']);
    if(clone['next'] is Map)clone['next']=cloneBlock(clone['next'] as Map);
    final rawInputs=clone['inputs'];
    if(rawInputs is Map){
      final inputs=Map<String,dynamic>.from(rawInputs);
      if(inputs['condition'] is Map)inputs['condition']=cloneBlock(inputs['condition'] as Map);
      if(inputs['elseBlocks'] is List)inputs['elseBlocks']=cloneBlocks(inputs['elseBlocks']);
      clone['inputs']=inputs;
    }
    for(final key in const ['elseBlocks','catchBlocks','loadingBlocks','successBlocks','errorBlocks']){
      if(clone[key] is List)clone[key]=cloneBlocks(clone[key]);
    }
    final rawElseIf=clone['elseIf'];
    if(rawElseIf is List){
      clone['elseIf']=rawElseIf.whereType<Map>().map((rawBranch){
        final branch=Map<String,dynamic>.from(rawBranch);
        branch['id']='branch-${nextId++}';
        if(branch['condition'] is Map){
          branch['condition']=cloneBlock(branch['condition'] as Map);
        }
        if(branch['children'] is List)branch['children']=cloneBlocks(branch['children']);
        return branch;
      }).toList();
    }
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
    return _Node(nextId++,source.kind,source.text,color:source.color,background:source.background,size:source.size,padding:source.padding,radius:source.radius,height:source.height,width:source.width,spacing:source.spacing,marginHorizontal:source.marginHorizontal,alignment:source.alignment,fontFamily:source.fontFamily,children:source.children.map(_cloneWithFreshIds).toList(),events:events)..textVariable=source.textVariable..visibilityVariable=source.visibilityVariable..sharedTextKey=source.sharedTextKey..sharedVisibilityKey=source.sharedVisibilityKey..sharedValueKey=source.sharedValueKey..assetImage=source.assetImage..iconName=source.iconName..actionTargetPageId=source.actionTargetPageId;
  }
  List<_BuilderPage> _copyPages()=>pages.map((page)=>_BuilderPage(page.id,page.title,page.nodes.map((node)=>node.copy()).toList(),routeParameters:page.routeParameters.map((item)=>Map<String,String>.from(item)).toList(),accessLevel:page.accessLevel,requiredRole:page.requiredRole,redirectScreenId:page.redirectScreenId)).toList();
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
      databaseSchema:VisualDatabaseSchema.fromJson(_databaseSchema.toJson()),
      databaseRows:_previewDatabase?.snapshot()??<String,List<Map<String,Object?>>>{},
      authConfig:_authConfig,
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
    unawaited(_previewAuthEngine?.dispose()??Future<void>.value());
    _previewAuthEngine=null;
    setState((){
    _propertyFieldRevision++;
    pages..clear()..addAll(snapshot.pages.map((page)=>_BuilderPage(page.id,page.title,page.nodes.map((node)=>node.copy()).toList(),routeParameters:page.routeParameters.map((item)=>Map<String,String>.from(item)).toList(),accessLevel:page.accessLevel,requiredRole:page.requiredRole,redirectScreenId:page.redirectScreenId)));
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
    _databaseSchema=VisualDatabaseSchema.fromJson(snapshot.databaseSchema.toJson());
    _previewDatabase=VisualDatabasePreviewEngine(_databaseSchema);
    _previewDataContext.removeWhere((key,value)=>key.startsWith('database.')||key.startsWith('currentUser.'));
    _previewSharedState.removeWhere((key,value)=>key.startsWith('database.')||key.startsWith('currentUser.'));
    _authConfig=snapshot.authConfig;
    for(final entry in snapshot.databaseRows.entries){
      if(_databaseSchema.tables.any((table)=>table.name==entry.key)){
        for(final row in entry.value){unawaited(_previewDatabase!.insert(entry.key,row));}
        _previewDataContext['database.'+entry.key]=entry.value;
        _previewSharedState['database.'+entry.key]=entry.value;
      }
    }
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
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','checkbox':'اختيار','switch':'تفعيل','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':'','column':'','row':'','container':'','listView':'','drawer':'القائمة الجانبية'};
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
      context:_designerPanelContext??context,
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
    // The chooser is opened from the properties sheet. Close that parent
    // sheet as well, otherwise it remains above the workspace and blocks the
    // Run/Build/Export footer after the nested item has been inserted.
    if(mounted&&Navigator.of(context).canPop()){
      Navigator.of(context).pop();
    }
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
    final kind=switch(wrapper){'Row'=>'row','Column'=>'column','Expanded'=>'expanded','Padding'=>'padding','Center'=>'center',_=>'container'};
    final parent=_addModel(kind,'');
    if(wrapper=='Center'||wrapper=='Padding')parent.background=0xFFF8FAFC;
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
    return Material(color:const Color(0xFF17243A),elevation:5,borderRadius:BorderRadius.circular(18),child:Padding(padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:[
      PopupMenuButton<String>(tooltip:'تغليف بـ',icon:const Icon(Icons.wrap_text,color:Color(0xFF60A5FA),size:17),padding:EdgeInsets.zero,onSelected:_wrapSelected,itemBuilder:(_)=>const [PopupMenuItem(value:'Container',child:Text('Container')),PopupMenuItem(value:'Padding',child:Text('Padding')),PopupMenuItem(value:'Center',child:Text('Center')),PopupMenuItem(value:'Row',child:Text('Row')),PopupMenuItem(value:'Column',child:Text('Column')),PopupMenuItem(value:'Expanded',child:Text('Expanded'))]),
      IconButton(tooltip:'تحريك لأعلى',onPressed:index>0?()=>_move(-1):null,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white,size:17)),
      IconButton(tooltip:'تحريك لأسفل',onPressed:index>=0&&index<siblings.length-1?()=>_move(1):null,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white,size:17)),
      IconButton(tooltip:'تكرار',onPressed:_duplicateSelected,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.copy,color:Colors.white,size:15)),
      IconButton(tooltip:'حذف',onPressed:_delete,constraints:const BoxConstraints.tightFor(width:27,height:27),padding:EdgeInsets.zero,icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:15)),

    ]))));
  }

  Future<void> _openAiPromptPanel() async {
    final controller=TextEditingController();
    const examples=<String>[
      'أنشئ شاشة متجر إلكتروني تعرض قائمة منتجات مع زر إضافة للسلة',
      'أنشئ شاشة تسجيل دخول بالبريد الإلكتروني وكلمة المرور',
      'أنشئ صفحة ملف شخصي للمستخدم',
      'أنشئ لوحة إحصائيات تعرض المستخدمين والطلبات',
      'أنشئ قائمة مهام يومية مع أزرار إنجاز',
      'Create a product shop with a cart button',
      'متجر إلكتروني مع تسجيل دخول ومنتجات وسلة مشتريات ولوحة إدارة',
      'تطبيق إدارة مهام مع إضافة المهام وحذفها وتحديد المنجز',
    ];
    final description=await showModalBottomSheet<String>(
      context:_designerPanelContext??context,isScrollControlled:true,backgroundColor:panel,
      shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(22))),
      builder:(sheet)=>SafeArea(child:Padding(
        padding:EdgeInsets.fromLTRB(16,16,16,MediaQuery.viewInsetsOf(sheet).bottom+16),
        child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[const Icon(Icons.auto_awesome,color:Color(0xFF8B5CF6)),const SizedBox(width:8),const Expanded(child:Text('مولّد الواجهات بالذكاء الاصطناعي',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w800))),IconButton(onPressed:()=>Navigator.pop(sheet),icon:const Icon(Icons.close,color:Colors.white70))]),
          const Text('مهندس التطبيقات الذكي يحوّل وصفك إلى شاشات وبيانات وحسابات وأحداث AST، مع دعم توليد شاشة منفردة أيضاً.',style:TextStyle(color:Colors.white70,fontSize:12)),
          const SizedBox(height:12),
          TextField(controller:controller,maxLines:4,minLines:2,decoration:const InputDecoration(hintText:'مثال: متجر إلكتروني مع تسجيل دخول وسلة ولوحة إدارة...',filled:true,fillColor:Color(0xFF0B1120),border:OutlineInputBorder()),style:const TextStyle(color:Colors.white)),
          const SizedBox(height:10),const Text('أفكار جاهزة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
          LayoutBuilder(builder:(context,c)=>Wrap(spacing:6,runSpacing:6,children:[for(final example in examples)ActionChip(
            materialTapTargetSize:MaterialTapTargetSize.shrinkWrap,
            label:ConstrainedBox(constraints:BoxConstraints(maxWidth:(c.maxWidth-24).clamp(120.0,280.0)),child:Text(example,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11))),
            onPressed:(){controller.text=example;},
          )])),
          const SizedBox(height:12),
          const Text('يستخدم المحرك المحلي مخطط Project Blueprint JSON موحداً. يمكن تمرير مزود Cloud متوافق عند ربطه بإعدادات IDE.',style:TextStyle(color:Colors.white54,fontSize:11)),
          const SizedBox(height:8),
          FilledButton.icon(key:const ValueKey('visual_ai_generate'),onPressed:()=>Navigator.pop(sheet,controller.text.trim()),icon:const Icon(Icons.auto_awesome),label:const Text('تحليل وبناء مخطط التطبيق')),
        ])),
      )),
    );
    if(!mounted||description==null||description.trim().isEmpty)return;
    final singleScreen=description.trim().startsWith('أنشئ شاشة')||description.trim().toLowerCase().startsWith('create a screen');
    if(singleScreen){
      try{
        final generated=const VisualAiPromptToAstEngine().generate(description,firstId:nextId);
        _snapshot();
        final generatedNodes=generated.nodes.map((item)=>_Node.fromJson(item)).toList();
        final maxId=_walkNodes(generatedNodes).fold<int>(nextId-1,(max,node)=>max>node.id?max:node.id);
        setState((){
          _syncActivePage();
          final page=_BuilderPage(nextPageId++,generated.title,generatedNodes);
          pages.add(page);activePageId=page.id;screenTitle=page.title;
          nodes..clear()..addAll(page.nodes.map((node)=>node.copy()));
          nextId=maxId+1;
          for(final item in generated.variables){
            final name=item['name']?.toString()??'';
            if(name.isNotEmpty&&!variables.any((variable)=>variable.name==name)){
              variables.add(_VisualVariable(name,item['type']?.toString()??'String',item['value']?.toString()??''));
            }
          }
          selectedId=generatedNodes.isEmpty?null:generatedNodes.first.id;
          selectedIds.clear();_syncActivePage();_sourceSyncPending=true;
        });
        for(final raw in generated.mockEndpoints){await _persistMockEndpoint(VisualMockEndpoint.fromJson(raw));}
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم توليد الشاشة '+generated.title+'.')));
      }on FormatException catch(error){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error.message)));
      }
      return;
    }
    try{
      final blueprint=await const VisualFullAppBlueprintSynthesizer().generate(description,firstNodeId:nextId);
      if(!mounted)return;
      final replace=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
        backgroundColor:panel,title:Text('مخطط '+blueprint.title,style:const TextStyle(color:Colors.white)),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('الشاشات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.bold)),
          for(var i=0;i<blueprint.pages.length;i++)Padding(padding:const EdgeInsets.only(top:4),child:Text((i+1).toString()+'. '+blueprint.pages[i].title+' · '+(blueprint.pages[i].accessLevel=='role'?'صلاحية '+blueprint.pages[i].requiredRole:blueprint.pages[i].accessLevel=='authenticated'?'يتطلب تسجيل الدخول':'عامة'),style:const TextStyle(color:Colors.white70,fontSize:12))),
          const SizedBox(height:10),const Text('جداول قاعدة البيانات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.bold)),
          for(final table in blueprint.databaseSchema.tables)Padding(padding:const EdgeInsets.only(top:4),child:Text(table.name+': '+table.columns.map((column)=>column.name).join('، '),style:const TextStyle(color:Colors.white70,fontSize:12))),
          const SizedBox(height:10),
          Text('المصادقة: '+(blueprint.auth['enabled']==true?'مفعّلة · user/admin':'غير مطلوبة'),style:const TextStyle(color:Colors.white70,fontSize:12)),
          Text('متغيرات AST: '+blueprint.variables.length.toString()+' · السجلات الأولية: '+blueprint.seedData.values.fold<int>(0,(sum,rows)=>sum+rows.length).toString(),style:const TextStyle(color:Colors.white70,fontSize:12)),
          const SizedBox(height:8),const Text('الدمج يحتفظ بعملك الحالي ويمكن التراجع عنه.',style:TextStyle(color:Colors.white54,fontSize:11)),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialog,null),child:const Text('إلغاء')),
          OutlinedButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('دمج مع الحالي')),
          FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('إنشاء تطبيق جديد')),
        ],
      ));
      if(!mounted||replace==null)return;
      await _applyFullAppBlueprint(blueprint,replaceCurrent:replace);
    }on FormatException catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error.message)));
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر إنشاء التطبيق: '+error.toString())));
    }
  }

  Future<void> _applyFullAppBlueprint(VisualFullAppBlueprint blueprint,{required bool replaceCurrent}) async {
    final validation=blueprint.databaseSchema.validate();
    if(validation.isNotEmpty)throw FormatException(validation.first);
    _snapshot();
    await _previewAuthEngine?.dispose();
    _previewAuthEngine=null;
    final previousRows=replaceCurrent?<String,List<Map<String,Object?>>>{}:(_previewDatabase?.snapshot()??<String,List<Map<String,Object?>>>{});
    final existing=replaceCurrent?<VisualDatabaseTable>[]:_databaseSchema.tables.map((t)=>VisualDatabaseTable(name:t.name,columns:t.columns)).toList();
    final names=existing.map((t)=>t.name).toSet();
    final renames=<String,String>{};
    for(final table in blueprint.databaseSchema.tables){
      var name=table.name;var suffix=2;
      while(names.contains(name)){name=table.name+'_ai_'+suffix.toString();suffix++;}
      renames[table.name]=name;names.add(name);
    }
    final tables=<VisualDatabaseTable>[...existing];
    for(final table in blueprint.databaseSchema.tables){
      tables.add(VisualDatabaseTable(name:renames[table.name]!,columns:table.columns.map((c)=>VisualDatabaseColumn(
        name:c.name,type:c.type,primaryKey:c.primaryKey,autoIncrement:c.autoIncrement,notNull:c.notNull,defaultValue:c.defaultValue,
        referencesTable:c.referencesTable==null?null:(renames[c.referencesTable]??c.referencesTable),referencesColumn:c.referencesColumn,
      )).toList()));
    }
    final schema=VisualDatabaseSchema(tables:tables);
    final schemaErrors=schema.validate();if(schemaErrors.isNotEmpty)throw FormatException(schemaErrors.first);
    final firstPage=replaceCurrent?1:nextPageId;
    final pageIds=List<int>.generate(blueprint.pages.length,(i)=>firstPage+i);
    final newPages=< _BuilderPage >[];
    for(var i=0;i<blueprint.pages.length;i++){
      final source=blueprint.pages[i];
      final pageNodes=source.nodes.map((raw)=>_Node.fromJson(raw)).toList();
      for(final node in pageNodes){_remapBlueprintNavigation(node,pageIds,renames);}
      final redirect=source.redirectPageIndex;
      newPages.add(_BuilderPage(pageIds[i],source.title,pageNodes,accessLevel:source.accessLevel,requiredRole:source.requiredRole,
        redirectScreenId:redirect!=null&&redirect>=0&&redirect<pageIds.length?pageIds[redirect]:null));
    }
    final rows=<String,List<Map<String,Object?>>>{...previousRows};
    for(final entry in blueprint.seedData.entries){final target=renames[entry.key];if(target!=null)rows[target]=entry.value;}
    final database=VisualDatabasePreviewEngine(schema);
    for(final entry in rows.entries){for(final row in entry.value){await database.insert(entry.key,row);}}
    if(!mounted)return;
    setState((){
      if(replaceCurrent){pages.clear();variables.clear();_previewVariables.clear();_previewSharedState.clear();_previewRouteArguments.clear();nextPageId=1;}
      else{_syncActivePage();}
      pages.addAll(newPages);
      nextPageId=pages.fold<int>(1,(max,page)=>max>page.id?max:page.id)+1;
      activePageId=newPages.first.id;screenTitle=newPages.first.title;
      nodes..clear()..addAll(newPages.first.nodes.map((n)=>n.copy()));
      nextId=_walkNodes(newPages.expand((p)=>p.nodes).toList()).fold<int>(nextId,(max,n)=>max>n.id?max:n.id)+1;
      selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();
      for(final item in blueprint.variables){final name=item['name']?.toString()??'';if(name.isNotEmpty&&!variables.any((v)=>v.name==name)){variables.add(_VisualVariable(name,item['type']?.toString()??'String',item['value']?.toString()??''));}}
      _databaseSchema=schema;_previewDatabase=database;
      _authConfig=VisualAuthConfig.fromJson(Map<String,dynamic>.from(blueprint.auth));
      _previewDataContext.removeWhere((key,value)=>key.startsWith('database.')||key.startsWith('currentUser.'));
      _previewSharedState.removeWhere((key,value)=>key.startsWith('database.')||key.startsWith('currentUser.'));
      _sourceSyncPending=true;_syncActivePage();
    });
    for(final entry in database.snapshot().entries){_previewDataContext['database.'+entry.key]=entry.value;_previewSharedState['database.'+entry.key]=entry.value;}
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('visual_builder_database_schema_v1',jsonEncode(schema.toJson()));
    await prefs.setString('visual_builder_auth_config_v1',jsonEncode(_authConfig.toJson()));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم '+(replaceCurrent?'إنشاء ':'دمج ')+blueprint.title+': '+blueprint.pages.length.toString()+' شاشة و'+blueprint.databaseSchema.tables.length.toString()+' جدول. يمكنك التراجع.')));
  }

  void _remapBlueprintNavigation(_Node node,List<int> pageIds,Map<String,String> tableNames){
    if(node.kind=='listView'&&tableNames.containsKey(node.text)){node.text=tableNames[node.text]!;}
    if(node.textVariable!=null){
      for(final entry in tableNames.entries){if(node.textVariable=='database.'+entry.key)node.textVariable='database.'+entry.value;}
    }
    if(node.sharedValueKey!=null){
      for(final entry in tableNames.entries){if(node.sharedValueKey=='database.'+entry.key)node.sharedValueKey='database.'+entry.value;}
    }
    for(final entry in node.events.entries){
      if(!entry.key.startsWith('__visualBlocks_'))continue;
      try{
        final decoded=jsonDecode(entry.value);
        void visit(Object? raw){
          if(raw is! Map)return;
          final block=Map<String,dynamic>.from(raw);final inputs=block['inputs'];
          if(inputs is Map){
            if(block['type']=='navigate'){
              final target=(inputs['screenId'] as num?)?.toInt();
              if(target!=null&&target>=1&&target<=pageIds.length){inputs['screenId']=pageIds[target-1];}
            }
            final table=inputs['table']?.toString();
            if(table!=null&&tableNames.containsKey(table)){inputs['table']=tableNames[table];}
          }
          for(final key in ['children','successChildren','successBlocks','errorChildren','errorBlocks','loadingBlocks','elseChildren','elseBlocks']){final children=block[key];if(children is List){for(final child in children){visit(child);}}}
          visit(block['next']);
        }
        if(decoded is List){for(final block in decoded){visit(block);}node.events[entry.key]=jsonEncode(decoded);}
      }catch(_){}
    }
    for(final child in node.children){_remapBlueprintNavigation(child,pageIds,tableNames);}
  }

  Widget _canvasMicroToolbar()=>Container(
    height:48,
    margin:const EdgeInsets.symmetric(horizontal:7,vertical:3),
    padding:const EdgeInsets.symmetric(horizontal:5),
    decoration:BoxDecoration(
      color:const Color(0xFF151F32),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x334D91FF)),
    ),
    child:Row(children:[
      Expanded(
        child:SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          physics:const ClampingScrollPhysics(),
          child:Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.center,children:[
            PopupMenuButton<int>(tooltip:'مقاس الشاشة',padding:EdgeInsets.zero,position:PopupMenuPosition.under,offset:const Offset(0,4),icon:const Icon(Icons.devices_outlined,color:Colors.white70,size:18),initialValue:devicePreset,onSelected:(value){if(value!=devicePreset)setState(()=>devicePreset=value);},itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('Mobile Small · 360px')),PopupMenuItem(value:1,child:Text('Mobile Standard · 412px')),PopupMenuItem(value:2,child:Text('Tablet · 768px'))]),
            IconButton(tooltip:'مولّد الواجهات AI',onPressed:_openAiPromptPanel,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:38,height:40),icon:const Icon(Icons.auto_awesome,color:Color(0xFF8B5CF6),size:18)),
            IconButton(tooltip:'منشئ REST API',onPressed:_openVisualApiClient,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:38,height:40),icon:const Icon(Icons.cloud_sync,color:Color(0xFF10B981),size:18)),
            IconButton(tooltip:'الحسابات والمصادقة',onPressed:_showAuthWorkbench,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:38,height:40),icon:const Icon(Icons.verified_user_outlined,color:Color(0xFF8B5CF6),size:18)),
            IconButton(tooltip:'حدود العناصر',onPressed:()=>setState(()=>_showLayoutBounds=!_showLayoutBounds),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:38,height:40),icon:Icon(Icons.border_outer,color:_showLayoutBounds?cyan:Colors.white54,size:17)),
          ]),        ),      ),      IconButton(
        tooltip:'معاينة الكود',
        onPressed:_showGeneratedCode,
        padding:EdgeInsets.zero,
        constraints:const BoxConstraints.tightFor(width:38,height:40),
        icon:const Icon(Icons.code,color:cyan,size:18),
      ),
    ]),
  );


  Future<void> _loadAuthConfiguration() async {
    try {
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString('visual_builder_auth_config_v1');
      if(raw==null||raw.isEmpty)return;
      final decoded=jsonDecode(raw);      if(decoded is Map&&mounted)setState(()=>_authConfig=VisualAuthConfig.fromJson(Map<String,dynamic>.from(decoded)));
    } catch (_) {}
  }

  Future<void> _showAuthWorkbench() async {
    final base=TextEditingController(text:_authConfig.baseUrl);
    final signup=TextEditingController(text:_authConfig.signUpPath);    final signin=TextEditingController(text:_authConfig.signInPath);
    final reset=TextEditingController(text:_authConfig.resetPasswordPath);
    final email=TextEditingController(text:_authConfig.emailField);
    final username=TextEditingController(text:_authConfig.usernameField);
    final password=TextEditingController(text:_authConfig.passwordField);
    final token=TextEditingController(text:_authConfig.tokenField);
    final role=TextEditingController(text:_authConfig.roleField);
    final userId=TextEditingController(text:_authConfig.userIdField);
    final userPath=TextEditingController(text:_authConfig.userObjectPath);
    var provider=_authConfig.provider;
    try {
      await showDialog<void>(context:_designerPanelContext??context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
        backgroundColor:panel,
        title:const Text('الحسابات والمصادقة',style:TextStyle(color:Colors.white)),
        content:SizedBox(width:540,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('اختر مصدر الحسابات وحدد أسماء حقول REST عند استخدام API مخصص.',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(value:provider,dropdownColor:panel,decoration:const InputDecoration(labelText:'مزوّد المصادقة'),items:const [
            DropdownMenuItem(value:'local',child:Text('محلي — SQLite Users Table')),
            DropdownMenuItem(value:'api',child:Text('Custom REST Auth Endpoint')),
          ],onChanged:(value)=>refresh(()=>provider=value??'local')),
          if(provider=='api')...[
            TextField(controller:base,decoration:const InputDecoration(labelText:'Base URL · HTTPS')),
            TextField(controller:signup,decoration:const InputDecoration(labelText:'مسار التسجيل')),
            TextField(controller:signin,decoration:const InputDecoration(labelText:'مسار تسجيل الدخول')),
            TextField(controller:reset,decoration:const InputDecoration(labelText:'مسار استعادة كلمة المرور')),
            TextField(controller:userPath,decoration:const InputDecoration(labelText:'مسار كائن المستخدم داخل JSON (اختياري)')),
            const Divider(),
            TextField(controller:email,decoration:const InputDecoration(labelText:'حقل البريد الإلكتروني')),
            TextField(controller:username,decoration:const InputDecoration(labelText:'حقل اسم المستخدم')),
            TextField(controller:password,decoration:const InputDecoration(labelText:'حقل كلمة المرور')),
            TextField(controller:token,decoration:const InputDecoration(labelText:'حقل Token')),
            TextField(controller:role,decoration:const InputDecoration(labelText:'حقل Role')),
            TextField(controller:userId,decoration:const InputDecoration(labelText:'حقل User ID')),
          ],
          const SizedBox(height:10),
          const Align(alignment:AlignmentDirectional.centerStart,child:Text('حسابات المعاينة المحلية',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
          const Text('admin@example.com / admin123  ·  role: admin\nuser@example.com / user123  ·  role: user',style:TextStyle(color:Colors.white70,fontSize:12)),
          Align(alignment:AlignmentDirectional.centerStart,child:TextButton.icon(onPressed:()async{
            final engine=VisualAuthEngine(config:const VisualAuthConfig());
            await engine.initialize(seedPreviewUsers:true);
            await engine.dispose();
            if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content:Text('تم تجهيز حسابات المعاينة المحلية.')));
          },icon:const Icon(Icons.person_add_alt_1),label:const Text('تهيئة مستخدمي المعاينة'))),
        ]))),
        actions:[
          TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('إلغاء')),
          FilledButton(onPressed:()async{
            final config=VisualAuthConfig(provider:provider,baseUrl:base.text.trim(),signUpPath:signup.text.trim(),signInPath:signin.text.trim(),resetPasswordPath:reset.text.trim(),emailField:email.text.trim().isEmpty?'email':email.text.trim(),usernameField:username.text.trim().isEmpty?'username':username.text.trim(),passwordField:password.text.trim().isEmpty?'password':password.text.trim(),tokenField:token.text.trim().isEmpty?'token':token.text.trim(),roleField:role.text.trim().isEmpty?'role':role.text.trim(),userIdField:userId.text.trim().isEmpty?'id':userId.text.trim(),userObjectPath:userPath.text.trim());
            final prefs=await SharedPreferences.getInstance();
            await prefs.setString('visual_builder_auth_config_v1',jsonEncode(config.toJson()));
            if(mounted)setState(()=>_authConfig=config);
            await _previewAuthEngine?.dispose();
            _previewAuthEngine=null;
            if(dialogContext.mounted)Navigator.of(dialogContext).pop();
          },child:const Text('حفظ إعدادات المصادقة')),
        ],
      )));
    } finally {
      for(final controller in [base,signup,signin,reset,email,username,password,token,role,userId,userPath]){controller.dispose();}
    }
  }

  Future<VisualAuthEngine> _getPreviewAuthEngine() async {    final existing=_previewAuthEngine;
    if(existing!=null)return existing;
    final engine=VisualAuthEngine(config:_authConfig);
    await engine.initialize(seedPreviewUsers:!_authConfig.usesApi);
    _previewAuthEngine=engine;
    final session=engine.currentUser?.toJson()??<String,Object?>{'isLoggedIn':false,'id':null,'email':null,'role':null,'token':null,'username':null};
    for(final entry in session.entries){final key='currentUser.'+entry.key;_previewSharedState[key]=entry.value;_previewDataContext[key]=entry.value;}
    if(mounted)setState((){});
    return engine;
  }

  Future<void> _loadRealApiEndpoints() async {
    try {
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString('visual_builder_rest_endpoints_v1');
      if(raw==null||raw.isEmpty)return;
      final decoded=jsonDecode(raw);
      if(decoded is! List)return;
      final loaded=decoded.whereType<Map>().map((item)=>VisualApiEndpoint.fromJson(Map<String,dynamic>.from(item))).toList();
      if(mounted)setState((){_apiEndpoints..clear()..addAll(loaded);});
    } catch (_) {}
  }

  Future<void> _persistRealApiEndpoint(VisualApiEndpoint endpoint) async {
    endpoint.validate();
    final prefs=await SharedPreferences.getInstance();
    final updated=<VisualApiEndpoint>[..._apiEndpoints.where((item)=>item.id!=endpoint.id),endpoint];
    await prefs.setString('visual_builder_rest_endpoints_v1',jsonEncode(updated.map((item)=>item.toJson()).toList()));
    if(mounted)setState((){_apiEndpoints..clear()..addAll(updated);});
    _emitGeneratedCode();
  }

  Future<void> _openVisualApiClient() async {
    final id=TextEditingController(text:_apiEndpoints.isEmpty?'getProducts':_apiEndpoints.first.id);
    final name=TextEditingController(text:_apiEndpoints.isEmpty?'جلب المنتجات':_apiEndpoints.first.name);
    final url=TextEditingController(text:_apiEndpoints.isEmpty?'https://jsonplaceholder.typicode.com/posts':_apiEndpoints.first.url);
    final headers=TextEditingController(text:_apiEndpoints.isEmpty?'{"Accept":"application/json"}':_apiEndpoints.first.headersJson);
    final body=TextEditingController(text:_apiEndpoints.isEmpty?'{}':_apiEndpoints.first.bodyJson);
    final multipart=TextEditingController(text:_apiEndpoints.isEmpty?'{"fields":{"caption":"{{caption}}"},"files":{"image":"{{imagePath}}"}}':_apiEndpoints.first.multipartJson);
    var method=_apiEndpoints.isEmpty?'GET':_apiEndpoints.first.method;
    var contentType=_apiEndpoints.isEmpty?'json':_apiEndpoints.first.contentType;
    var timeout=20;
    VisualApiResponse? tested;
    String? testError;
    await showDialog<void>(context:_designerPanelContext??context,builder:(dialogContext)=>StatefulBuilder(builder:(ctx,refresh)=>Directionality(
      textDirection:TextDirection.rtl,
      child:AlertDialog(backgroundColor:panel,title:const Text('منشئ REST API والاتصالات',style:TextStyle(color:Colors.white)),
        content:SizedBox(width:620,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(_apiEndpoints.isNotEmpty)Wrap(spacing:5,children:[for(final endpoint in _apiEndpoints)ActionChip(label:Text(endpoint.name),onPressed:(){refresh((){id.text=endpoint.id;name.text=endpoint.name;url.text=endpoint.url;headers.text=endpoint.headersJson;body.text=endpoint.bodyJson;multipart.text=endpoint.multipartJson;method=endpoint.method;contentType=endpoint.contentType;tested=null;});})]),
          TextField(controller:id,decoration:const InputDecoration(labelText:'معرّف الطلب مثل getProducts')),
          TextField(controller:name,decoration:const InputDecoration(labelText:'اسم الطلب')),
          DropdownButtonFormField<String>(value:method,decoration:const InputDecoration(labelText:'HTTP Method'),items:const ['GET','POST','PUT','DELETE','PATCH'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>refresh(()=>method=v??'GET')),
          TextField(controller:url,decoration:const InputDecoration(labelText:'URL · يدعم {{productId}}')),
          TextField(controller:headers,maxLines:3,decoration:const InputDecoration(labelText:'Headers · JSON')),
          DropdownButtonFormField<String>(value:contentType,decoration:const InputDecoration(labelText:'نوع المحتوى'),items:const [
            DropdownMenuItem(value:'json',child:Text('JSON')),
            DropdownMenuItem(value:'multipart',child:Text('Multipart Form-Data')),
          ],onChanged:(v)=>refresh(()=>contentType=v??'json')),
          if(contentType=='json')
            TextField(controller:body,maxLines:5,decoration:const InputDecoration(labelText:'JSON Body · يدعم {{token}}'))
          else
            TextField(controller:multipart,maxLines:7,decoration:const InputDecoration(
              labelText:'Multipart Config · JSON',
              helperText:'{"fields":{"title":"{{title}}"},"files":{"photo":"{{photoPath}}"}}',
            )),
          if(contentType=='multipart')const Text('اربط مسار الملف بمتغير من الحالة المشتركة أو نتيجة كتلة اختيار ملف/صورة. لا تضع Content-Type يدوياً؛ سيُنشأ boundary تلقائياً.',style:TextStyle(color:Colors.white54,fontSize:11)),
          DropdownButtonFormField<int>(value:timeout,decoration:const InputDecoration(labelText:'مهلة الاتصال'),items:const [10,20,30,60,120].map((v)=>DropdownMenuItem(value:v,child:Text(v.toString()+' ثانية'))).toList(),onChanged:(v)=>refresh(()=>timeout=v??20)),
          if(tested!=null)Container(margin:const EdgeInsets.only(top:12),padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xFF0B1120),borderRadius:BorderRadius.circular(10)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('Status: '+tested!.statusCode.toString()+' · '+tested!.durationMs.toString()+' ms',style:TextStyle(color:tested!.isSuccess?const Color(0xFF10B981):Colors.orange,fontWeight:FontWeight.bold)),
            SelectableText(const JsonEncoder.withIndent('  ').convert(tested!.data??tested!.rawBody),style:const TextStyle(color:Colors.white70,fontSize:11)),
            if(tested!.errorMessage!=null)Text(tested!.errorMessage!,style:const TextStyle(color:Colors.orange)),
          ])),
          if(testError!=null)Text(testError!,style:const TextStyle(color:Colors.orange)),
        ]))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
          OutlinedButton(onPressed:()async{
            try{
              final endpoint=VisualApiEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':method,'url':url.text.trim(),'headersJson':headers.text,'bodyJson':body.text,'contentType':contentType,'multipartJson':multipart.text,'timeoutSeconds':timeout});
              final apiClient=VisualApiClient();
              try{final response=await apiClient.send(endpoint,variables:_previewVariables,state:_previewSharedState);refresh(()=>tested=response);}finally{apiClient.close();}
            }catch(error){refresh(()=>testError=error.toString());}
          },child:const Text('اختبار الطلب الحقيقي')),
          FilledButton(onPressed:()async{
            try{
              final endpoint=VisualApiEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':method,'url':url.text.trim(),'headersJson':headers.text,'bodyJson':body.text,'contentType':contentType,'multipartJson':multipart.text,'timeoutSeconds':timeout});
              await _persistRealApiEndpoint(endpoint);
              refresh(()=>testError=null);
              if(dialogContext.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ REST Endpoint محلياً.')));
            }catch(error){refresh(()=>testError=error.toString());}
          },child:const Text('حفظ الطلب')),
        ],
      ),
    )));
  }

  Future<void> _loadDatabaseSchema() async {
    final prefs=await SharedPreferences.getInstance();
    final raw=prefs.getString('visual_builder_database_schema_v1');
    if(raw==null||raw.isEmpty)return;
    try{
      final value=jsonDecode(raw);
      if(value is! Map)return;
      final schema=VisualDatabaseSchema.fromJson(Map<String,Object?>.from(value));
      final issues=schema.validate();if(issues.isNotEmpty)throw FormatException(issues.first);
      if(mounted)setState((){_databaseSchema=schema;_previewDatabase=VisualDatabasePreviewEngine(schema);});
    }catch(error){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Database schema: '+error.toString())));}
  }

  Future<void> _saveDatabaseSchema(VisualDatabaseSchema schema) async {
    final issues=schema.validate();if(issues.isNotEmpty)throw FormatException(issues.first);
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('visual_builder_database_schema_v1',jsonEncode(schema.toJson()));
    if(!mounted)return;
    setState((){_databaseSchema=schema;_previewDatabase=VisualDatabasePreviewEngine(schema);});
    _emitGeneratedCode();
  }

  Future<void> _openDatabaseDesigner() async {
    final tables=_databaseSchema.tables.map((t)=>VisualDatabaseTable(name:t.name,columns:[...t.columns])).toList();
    await showDialog<void>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(ctx,refresh)=>Directionality(
      textDirection:TextDirection.rtl,
      child:AlertDialog(backgroundColor:panel,title:const Text('منشئ قاعدة البيانات المحلية',style:TextStyle(color:Colors.white)),
        content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          for(var i=0;i<tables.length;i++)ExpansionTile(
            title:Text(tables[i].name,style:const TextStyle(color:Colors.white)),
            subtitle:Text(tables[i].columns.length.toString()+' columns',style:const TextStyle(color:Colors.white54)),
            children:[
              for(final col in tables[i].columns)ListTile(dense:true,title:Text(col.name,style:const TextStyle(color:Colors.white)),subtitle:Text(col.sqlType+(col.primaryKey?' · PK':'')+(col.autoIncrement?' · AI':'')+(col.notNull?' · NOT NULL':'')+(col.referencesTable==null?'':' · FK '+col.referencesTable!+'.'+col.referencesColumn!),style:const TextStyle(color:Colors.white54,fontSize:10)),trailing:IconButton(icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171)),onPressed:()=>refresh(()=>tables[i].columns.remove(col)))),
              TextButton.icon(onPressed:()async{
                final name=await _requestText(title:'إضافة عمود',initialValue:'name',label:'اسم العمود',confirmLabel:'التالي');
                if(!mounted||name==null||!VisualDatabaseSchema.isIdentifier(name.trim()))return;
                final type=await showDialog<VisualDatabaseColumnType>(context:_designerPanelContext??context,useRootNavigator:false,builder:(c)=>SimpleDialog(title:const Text('نوع العمود'),children:VisualDatabaseColumnType.values.map((v)=>SimpleDialogOption(onPressed:()=>Navigator.of(c).pop(v),child:Text(v.name.toUpperCase()))).toList()));
                if(!mounted||type==null)return;
                var primaryKey=false,autoIncrement=false,notNull=false;
                final flags=await showDialog<List<bool>>(context:_designerPanelContext??context,useRootNavigator:false,builder:(c)=>StatefulBuilder(builder:(c,setFlags)=>AlertDialog(
                  title:const Text('خصائص العمود'),
                  content:Column(mainAxisSize:MainAxisSize.min,children:[
                    CheckboxListTile(value:primaryKey,title:const Text('Primary Key'),onChanged:(v)=>setFlags(()=>primaryKey=v??false)),
                    CheckboxListTile(value:autoIncrement,title:const Text('Auto Increment'),onChanged:(v)=>setFlags(()=>autoIncrement=v??false)),
                    CheckboxListTile(value:notNull,title:const Text('Not Null'),onChanged:(v)=>setFlags(()=>notNull=v??false)),
                  ]),
                  actions:[TextButton(onPressed:()=>Navigator.of(c).pop([primaryKey,autoIncrement,notNull]),child:const Text('حفظ'))],
                )));
                if(!mounted||flags==null)return;
                final def=await _requestText(title:'Default Value',initialValue:'',label:'قيمة افتراضية (اختياري)',confirmLabel:'التالي');
                if(!mounted||def==null)return;
                final fk=await _requestText(title:'Foreign Key',initialValue:'',label:'اختياري: products.id',confirmLabel:'إضافة');
                if(!mounted||fk==null)return;
                final parts=fk.trim().split('.');
                if(fk.trim().isNotEmpty&&(parts.length!=2||!VisualDatabaseSchema.isIdentifier(parts[0])||!VisualDatabaseSchema.isIdentifier(parts[1]))){
                  if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('صيغة Foreign Key هي table.column')));
                  return;
                }
                refresh(()=>tables[i].columns.add(VisualDatabaseColumn(name:name.trim(),type:type,primaryKey:flags[0],autoIncrement:flags[1],notNull:flags[2],defaultValue:def.trim().isEmpty?null:def.trim(),referencesTable:parts.length==2?parts[0]:null,referencesColumn:parts.length==2?parts[1]:null)));
              },icon:const Icon(Icons.add,color:cyan),label:const Text('إضافة عمود')),
            ],
          ),
          OutlinedButton.icon(onPressed:()async{
            final name=await _requestText(title:'إنشاء جدول',initialValue:'products',label:'اسم الجدول',confirmLabel:'إنشاء');
            if(!mounted||name==null||!VisualDatabaseSchema.isIdentifier(name.trim())||tables.any((t)=>t.name==name.trim()))return;
            refresh(()=>tables.add(VisualDatabaseTable(name:name.trim())));
          },icon:const Icon(Icons.add,color:Color(0xFF10B981)),label:const Text('إنشاء جدول')),
          const Text('الأنواع: INTEGER / TEXT / REAL / BOOLEAN. Foreign Key بصيغة table.column.',style:TextStyle(color:Colors.white54,fontSize:11)),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('إلغاء')),FilledButton(onPressed:()async{try{await _saveDatabaseSchema(VisualDatabaseSchema(tables:tables));if(dialogContext.mounted)Navigator.of(dialogContext).pop();}catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text(e.toString())));}},child:const Text('حفظ المخطط'))],
      ),
    )));
  }

  Future<Object?> _executePreviewExternalOperation(String type,Map<String,dynamic> input,Map<String,Object?> variables) async {
    Object? resolveValue(Object? value){
      if(value is String){
        final trimmed=value.trim();
        if(variables.containsKey(trimmed))return variables[trimmed];
        if(trimmed.contains('.')){
          Object? current=variables;
          for(final part in trimmed.split('.')){
            if(current is Map){current=current[part];}
            else{current=null;break;}
          }
          if(current!=null)return current;
        }
        if(trimmed=='true')return true;
        if(trimmed=='false')return false;
        if(trimmed=='null')return null;
        return num.tryParse(trimmed)??value;
      }
      if(value is Map)return <String,Object?>{for(final entry in value.entries)entry.key.toString():resolveValue(entry.value)};
      if(value is List)return value.map(resolveValue).toList();
      return value;
    }
    Map<String,Object?> data(String key){
      final raw=input[key];
      final decoded=raw is Map?raw:jsonDecode(raw?.toString()??'{}');
      if(decoded is! Map)throw FormatException('Invalid '+key);
      return Map<String,Object?>.from(decoded.map((key,value)=>MapEntry(key.toString(),resolveValue(value))));
    }
    if(type=='callApi'){
      final endpointId=input['endpointId']?.toString()??'';
      VisualApiEndpoint? endpoint;
      for(final candidate in _apiEndpoints){if(candidate.id==endpointId){endpoint=candidate;break;}}
      final selectedEndpoint=endpoint;
      if(selectedEndpoint==null)throw StateError('REST Endpoint not found: '+endpointId);
      final loadingKey=input['loadingStateKey']?.toString()??'isLoading';
      final responseKey=input['responseStateKey']?.toString()??'apiResponse';
      final errorKey=input['errorStateKey']?.toString()??'apiError';
      final statusKey=input['statusStateKey']?.toString()??'apiStatus';
      _previewSharedState[loadingKey]=true;
      _previewDataContext[loadingKey]=true;
      if(mounted)setState(()=>_previewNotice='جار تنفيذ '+selectedEndpoint.name+'...');
      final client=VisualApiClient();
      try{
        final response=await client.send(selectedEndpoint,variables:variables,state:_previewSharedState);
        _previewApiLogs.insert(0,{'name':selectedEndpoint.name,'method':selectedEndpoint.method,'url':selectedEndpoint.url,'status':response.statusCode,'response':response.rawBody.isNotEmpty?response.rawBody:response.data,'error':response.errorMessage,'durationMs':response.durationMs,'timestamp':DateTime.now().toIso8601String()});
        if(_previewApiLogs.length>50)_previewApiLogs.removeLast();
        _recordPreviewDebug('Network',selectedEndpoint.method+' '+selectedEndpoint.name+' · HTTP '+response.statusCode.toString(),error:!response.isSuccess,blockType:'callApi',details:response.errorMessage??response.rawBody);
        _previewSharedState[loadingKey]=false;
        _previewSharedState[responseKey]=response.data;
        _previewSharedState[errorKey]=response.errorMessage??'';
        _previewSharedState[statusKey]=response.statusCode;
        _previewDataContext[loadingKey]=false;
        _previewDataContext[responseKey]=response.data;
        _previewDataContext[errorKey]=response.errorMessage??'';
        _previewDataContext[statusKey]=response.statusCode;
        if(response.data is Map)_previewDataContext.addAll(Map<String,Object?>.from(response.data as Map));
        if(response.data is List)_previewDataContext[responseKey]=response.data;
        if(mounted)setState(()=>_previewNotice=response.isSuccess
          ?'نجح '+selectedEndpoint.name+' · '+response.statusCode.toString()+' · '+response.durationMs.toString()+' ms'
          :'فشل '+selectedEndpoint.name+' · '+response.statusCode.toString()+' · '+(response.errorMessage??''));
        return response.data;
      } finally {
        _previewSharedState[loadingKey]=false;
        _previewDataContext[loadingKey]=false;
        client.close();
      }
    }
    if(type=='pickFile'||type=='pickImage'||type=='capturePhoto'){
      final result=await FilePicker.platform.pickFiles(type:type=='pickFile'?FileType.any:FileType.image,allowMultiple:false,withData:false);
      if(result==null||result.files.isEmpty)return null;
      final selectedPath=result.files.first.path;
      if(selectedPath==null||selectedPath.isEmpty)throw StateError('تعذر الوصول إلى مسار الملف المحدد.');
      if(mounted)setState(()=>_previewNotice=type=='capturePhoto'?'محاكاة الكاميرا: تم اختيار صورة من ملفات الجهاز.':'تم اختيار الصورة وتحديث مسارها في المعاينة.');
      return selectedPath;
    }
    if(type=='getCurrentLocation'){
      final location=<String,double>{'latitude':12.7855,'longitude':45.0187,'accuracy':12.0};
      if(mounted)setState(()=>_previewNotice='موقع تجريبي · ${location['latitude']}, ${location['longitude']} · دقة ${location['accuracy']} م');
      return location;
    }
    if(const {'showLocalNotification','scheduleNotification'}.contains(type)){
      final title=(resolveValue(input['title'])??'Bisho').toString();
      final body=(resolveValue(input['body'])??'').toString();
      final id=int.tryParse(input['id']?.toString()??'')??(_previewActionLog.length+1);
      final scheduled=type=='scheduleNotification';
      final delay=num.tryParse(input['delay']?.toString()??'5')??5;
      final unit=input['unit']?.toString()=='minutes'?'دقيقة':'ثانية';
      final message=scheduled?'⏰ تمت جدولة الإشعار #$id بعد $delay $unit · $title: $body':'🔔 إشعار محلي #$id · $title: $body';
      if(mounted)setState((){_previewNotice=message;_previewActionLog.insert(0,message);if(_previewActionLog.length>30)_previewActionLog.removeLast();});
      return true;
    }
    if(type=='shareText'||type=='shareFile'){
      final value=(resolveValue(type=='shareText'?input['text']:input['path'])??'').toString();
      if(mounted)setState(()=>_previewNotice=type=='shareText'?'محاكاة مشاركة النص: $value':'محاكاة مشاركة الملف: $value');
      return true;
    }
    if(type=='vibrate'){
      final duration=int.tryParse(input['durationMs']?.toString()??'0')??0;
      if(mounted)setState(()=>_previewNotice=duration>0?'محاكاة اهتزاز لمدة $duration ms':'محاكاة Haptic Feedback · Medium Impact');
      return true;
    }
    if(type=='callPhone'||type=='launchAction'){
      final action=input['action']?.toString()??'';
      final phone=(resolveValue(input['phone'])??'').toString();
      final target=type=='callPhone'?'tel:$phone':action=='whatsapp'?'https://wa.me/${phone.replaceAll(RegExp(r'[^0-9]'), '')}':action=='email'?'mailto:${(resolveValue(input['url'])??'').toString()}':(resolveValue(input['url'])??'').toString();
      final uri=Uri.tryParse(target);
      if(uri==null||!const {'http','https','tel','mailto'}.contains(uri.scheme.toLowerCase()))throw FormatException('نوع الإجراء أو الرابط غير آمن.');
      if(mounted)setState(()=>_previewNotice='محاكاة فتح إجراء خارجي: $target');
      return true;
    }
    if(type=='copyToClipboard'){
      final value=(resolveValue(input['text'])??'').toString();
      if(mounted)setState(()=>_previewNotice='محاكاة النسخ إلى الحافظة: $value');
      return true;
    }
    if(type=='openMapCoordinates'){
      final latitude=double.tryParse(input['latitude']?.toString()??'');
      final longitude=double.tryParse(input['longitude']?.toString()??'');
      if(latitude==null||longitude==null||latitude < -90||latitude > 90||longitude < -180||longitude > 180)throw FormatException('إحداثيات الخرائط غير صالحة.');
      final uri=Uri.https('www.google.com','/maps/search/',{'api':'1','query':'$latitude,$longitude'});
      if(mounted)setState(()=>_previewNotice='محاكاة فتح الخرائط للإحداثيات $latitude, $longitude');
      return true;
    }
    if(const {'dbInsert','dbQuery','dbUpdate','dbDelete'}.contains(type)){
      final engine=_previewDatabase;
      if(engine==null)throw StateError('أنشئ مخطط قاعدة البيانات أولاً.');
      final table=input['table']?.toString().trim()??'';
      Object? result;
      switch(type){
        case 'dbInsert':result=await engine.insert(table,data('values'));break;
        case 'dbQuery':result=await engine.query(table,where:data('where'),orderBy:(input['orderBy']?.toString().isEmpty??true)?null:input['orderBy'].toString(),descending:input['descending']==true||input['descending']?.toString()=='true');break;
        case 'dbUpdate':result=await engine.update(table,data('values'),where:data('where'));break;
        case 'dbDelete':result=await engine.delete(table,where:data('where'));break;
      }
      final rows=type=='dbQuery'&&result is List
        ? result.whereType<Map>().map((row)=>Map<String,Object?>.from(row)).toList()
        : engine.snapshot()[table]??<Map<String,Object?>>[];
      _recordPreviewDebug('Database',type+' · '+table,blockType:type,details:jsonEncode(rows));
      if(mounted)setState((){
        _previewDataContext['database.$table.rows']=rows;
        _previewDataContext['database.$table']=rows;
        _previewSharedState['database.$table']=rows;
        final stateKey=input['stateKey']?.toString().trim()??'';
        if(stateKey.isNotEmpty){_previewSharedState[stateKey]=rows;_previewDataContext[stateKey]=rows;}
      });
      return result;
    }
    if(type=='saveLocal'||type=='readLocal'){
      final key=input['key']?.toString().trim()??'';
      if(key.isEmpty)throw const FormatException('كتلة التخزين المحلي تحتاج إلى مفتاح.');
      final prefs=await SharedPreferences.getInstance();
      final storageKey='visual_builder_preview_storage_'+key;
      if(type=='readLocal')return prefs.get(storageKey);
      final value=resolveValue(input['value']);
      final valueType=input['valueType']?.toString()??'auto';
      final success=switch(valueType){
        'int'=>await prefs.setInt(storageKey,value is num?value.toInt():int.parse(value.toString())),
        'double'=>await prefs.setDouble(storageKey,value is num?value.toDouble():double.parse(value.toString())),
        'bool'=>await prefs.setBool(storageKey,value==true||value.toString().toLowerCase()=='true'),
        'string'=>await prefs.setString(storageKey,value?.toString()??''),
        _=>value is bool?await prefs.setBool(storageKey,value):value is int?await prefs.setInt(storageKey,value):value is double?await prefs.setDouble(storageKey,value):await prefs.setString(storageKey,value?.toString()??''),
      };
      return success;
    }
    if(const {'authSignUp','authSignIn','authSignOut','authResetPassword'}.contains(type)){
      final engine=await _getPreviewAuthEngine();
      final identity=(resolveValue(input['identity']??input['email'])??'').toString();
      final secret=(resolveValue(input['password'])??'').toString();
      if(type=='authSignUp'){
        await engine.signUp(email:identity,password:secret,username:(resolveValue(input['username'])??'').toString(),role:(input['role']?.toString()??'user'));
      }else if(type=='authSignIn'){
        await engine.signIn(identity:identity,password:secret);
      }else if(type=='authResetPassword'){
        await engine.resetPassword(identity:identity,newPassword:secret);
      }else{
        await engine.signOut();
      }
      final user=engine.currentUser?.toJson()??<String,Object?>{'isLoggedIn':false,'id':null,'email':null,'role':null,'token':null,'username':null};
      for(final entry in user.entries){
        final key='currentUser.'+entry.key;
        variables[key]=entry.value;
        _previewSharedState[key]=entry.value;
        _previewDataContext[key]=entry.value;
      }
      if(mounted)setState(()=>_previewNotice=type=='authSignOut'?'تم تسجيل الخروج':(engine.currentUser==null?'لم يتم تسجيل الدخول':'تم تحديث جلسة '+(engine.currentUser?.role??'')));
      return user;
    }
    throw UnsupportedError('عملية غير مدعومة في المعاينة: '+type);
  }

  void _move(int delta){if(selectedId==null)return;final siblings=_siblingsForNode(selectedId!);if(siblings==null)return;final i=siblings.indexWhere((node)=>node.id==selectedId);if(i<0||i+delta<0||i+delta>=siblings.length)return;_snapshot();setState((){final node=siblings.removeAt(i);siblings.insert(i+delta,node);});}
  String get language=>const ['Dart','HTML','JavaScript','Vue','Swift','Kotlin'][target.clamp(0,5).toInt()];
  String get fileName=>const ['lib/main.dart','index.html','src/App.jsx','src/App.vue','Sources/VisualApp/VisualScreen.swift','app/src/main/java/com/example/visualapp/VisualScreen.kt'][target.clamp(0,5).toInt()];
  String _hex(int c)=>'#'+(c&0xFFFFFF).toRadixString(16).padLeft(6,'0');
  String _esc(String s)=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;');
  String _dEsc(String s){
    // Convert user-entered escape sequences to their intended control characters,
    // then escape the result for a Dart single-quoted string.
    final normalized=s.replaceAll(r'\n','\n').replaceAll(r'\r','\r').replaceAll(r'\t','\t');
    return normalized.replaceAll('\\','\\\\').replaceAll("'", "\\'").replaceAll(r'$', r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n');
  }
  String _swiftEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');
  String _kotlinEsc(String s)=>s.replaceAll('\\','\\\\').replaceAll('"',r'\"').replaceAll(r'$',r'\$').replaceAll('\r',r'\r').replaceAll('\n',r'\n').replaceAll('\t',r'\t');

  bool _containsAwaitVisualBlock(List<Map<String,dynamic>> blocks){
    for(final block in blocks){
      if(block['type']=='await')return true;
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      for(final raw in <dynamic>[
        block['children'],inputs['elseBlocks'],block['catchBlocks'],
        block['loadingBlocks'],block['successBlocks'],block['errorBlocks'],
      ]){
        if(raw is List){
          final nested=raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
          if(_containsAwaitVisualBlock(nested))return true;
        }
      }
      final elseIf=block['elseIf'];
      if(elseIf is List){
        for(final rawBranch in elseIf.whereType<Map>()){
          final children=(rawBranch['children'] as List?)?.whereType<Map>()
              .map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
          if(_containsAwaitVisualBlock(children))return true;
        }
      }
    }
    return false;
  }

  String _flutterIconExpression(String name)=>name.startsWith('cupertino_')?'CupertinoIcons.${name.substring(10)}':'Icons.$name';
  _Node _listBoundNode(_Node source,String itemVariable){
    final copy=source.copy();
    final pattern=RegExp(r'\{\{item\.([A-Za-z_][A-Za-z0-9_]*)\}\}');
    final matches=pattern.allMatches(source.text).toList();
    if(matches.isNotEmpty){
      final parts=<String>[];var offset=0;
      for(final match in matches){
        if(match.start>offset)parts.add("'"+_dEsc(source.text.substring(offset,match.start))+"'");
        parts.add("($itemVariable[${jsonEncode(match.group(1))}]?.toString() ?? '')");
        offset=match.end;
      }
      if(offset<source.text.length)parts.add("'"+_dEsc(source.text.substring(offset))+"'");
      copy.textVariable=parts.isEmpty?"''":parts.join(' + ');
    }
    copy.children..clear()..addAll(source.children.map((child)=>_listBoundNode(child,itemVariable)));
    return copy;
  }
  String _flutterNode(_Node n){
    final child=n.events['__boundIcon']=='true'&&n.kind!='icon'?"Row(mainAxisSize: MainAxisSize.min, children: [Icon(${_flutterIconExpression(n.iconName)}), ${_flutterNodeRaw(n)}])":_flutterNodeRaw(n);
    final withImage=n.assetImage==null?child:"Stack(children: [Positioned.fill(child: Image.memory(base64Decode('${n.assetImage!.split(',').last}'), fit: BoxFit.cover)), $child])";
    final sized=n.height>0?"SizedBox(height: ${n.height}, child: $withImage)":withImage;
    final hasTapEvent=(n.events['onPressed']?.trim().isNotEmpty??false)||_visualBlocks(n,'onPressed').isNotEmpty;
    final interactive=hasTapEvent&&!const {'button','input'}.contains(n.kind)
      ?"GestureDetector(behavior: HitTestBehavior.opaque, onTap: ${_eventCallback(n,'onPressed')}, child: $sized)"
      :sized;
    final authConditions=<String>[];
    if(n.authVisibility=='loggedIn')authConditions.add('widget.appState.isAuthenticated');
    if(n.authVisibility=='guests')authConditions.add('!widget.appState.isAuthenticated');
    final roles=n.allowedRoles.split(',').map((value)=>value.trim()).where((value)=>value.isNotEmpty).toSet().toList();
    if(roles.isNotEmpty)authConditions.add("widget.appState.hasAnyRole(const <String>[${roles.map((role)=>"'"+_dEsc(role)+"'").join(', ')}])");
    final accessExpression=<String>[n.visibilityVariable??'true',...authConditions].join(' && ');
    final visibility=n.sharedVisibilityKey;
    if(visibility!=null&&visibility.trim().isNotEmpty){final key=_dEsc(visibility);return "      ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('$key', fallback: true), builder: (context, value, child) => Visibility(visible: (value is bool ? value : true) && ($accessExpression), child: $interactive)),";}
    return "      Visibility(visible: $accessExpression, child: $interactive),";
  }
  String _flutterNodeRaw(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=_dEsc(n.fontFamily);
    final navItems=n.text.split('|').asMap().entries.map((entry){
      final page=entry.key<pages.length?pages[entry.key]:null;
      final action=page==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${page.id}(appState: widget.appState)))';
      return "TextButton(onPressed: $action, child: Text('${_dEsc(entry.value)}'))";
    }).join(', ');
    switch(n.kind){
      case 'expanded': return "      Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\\n')} ])),";
      case 'padding': return "      Padding(padding: EdgeInsets.all($p), child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\\n')} ])),";
      case 'center': return "      Center(child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\\n')} ])),";
      case 'drawer': return "      Drawer(child: SafeArea(child: ListView(children: [${n.children.isEmpty?"const ListTile(title: Text('القائمة الجانبية'))":n.children.map(_flutterNode).join('\n')} ]))),";
      case 'listView':
      case 'gridView': {
        final source=n.text.trim().replaceAll('{{','').replaceAll('}}','');
        if(source.isEmpty){
          final children=n.children.map(_flutterNode).join('\\n');
          return n.kind=='gridView'
            ? "      Padding(padding: EdgeInsets.all($p), child: GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, children: [$children ])),"
            : "      Padding(padding: EdgeInsets.all($p), child: ListView(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), children: [$children ])),";
        }
        final safeId=n.id.abs();
        final items='_visualItems$safeId';
        final item='_visualItem$safeId';
        final children=n.children.map((child)=>_flutterNode(_listBoundNode(child,item))).join('\\n');
        final builder=n.kind=='gridView'
          ? "GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 6, crossAxisSpacing: 6), itemCount: $items.length, itemBuilder: (context, index) { final $item = $items[index] is Map ? Map<String, Object?>.from($items[index] as Map) : <String, Object?>{'value': $items[index]}; return Column(mainAxisSize: MainAxisSize.min, children: [$children ]); })"
          : "ListView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), itemCount: $items.length, itemBuilder: (context, index) { final $item = $items[index] is Map ? Map<String, Object?>.from($items[index] as Map) : <String, Object?>{'value': $items[index]}; return Column(mainAxisSize: MainAxisSize.min, children: [$children ]); })";
        return "      Padding(padding: EdgeInsets.all($p), child: ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('${_dEsc(source)}', fallback: const <Object?>[]), builder: (context, value, child) { final $items = value is List ? value : const <Object?>[]; return $builder; })),";
      }
      case 'column': return "      Padding(padding: EdgeInsets.all($p), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\n')} ])),";

      case 'row': return "      Padding(padding: EdgeInsets.all($p), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisSize: MainAxisSize.min, children: [${n.children.map(_flutterNode).join('\n')} ]))),";

      case 'container': return "      Container(width: ${n.width>0?n.width:'double.infinity'}, constraints: const BoxConstraints(minHeight: 64), padding: EdgeInsets.all($p), decoration: BoxDecoration(color: _visualBackgroundColors[${n.id}] ?? Color($b), border: Border.all(color: (_visualBackgroundColors[${n.id}] ?? Color($b)).withValues(alpha: .75)), borderRadius: BorderRadius.circular($r)), child: Column(mainAxisSize: MainAxisSize.min, children: [${n.children.isEmpty?"const Text('أفلت عنصراً هنا')":n.children.map(_flutterNode).join('\n')} ])),";

      case 'heading':
      case 'text': {
        final fallback=n.textVariable??"'$t'";
        final style="TextStyle(fontSize: $sz, fontWeight: ${n.kind=='heading'?'FontWeight.w800':'FontWeight.normal'}, color: _visualTextColors[${n.id}] ?? Color($c), ${n.kind=='text'?'height: 1.6,':''}fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])";
        final key=n.sharedTextKey;
        final label=key==null||key.trim().isEmpty ? "Text(_visualText[${n.id}] ?? $fallback, style: $style)" : "ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('${_dEsc(key)}', fallback: $fallback), builder: (context, value, child) => Text(value?.toString() ?? $fallback, style: $style))";
        return "      Padding(padding: EdgeInsets.all($p), child: $label),";
      }
      case 'button': {
        final fallback=n.textVariable??"'$t'";
        final key=n.sharedTextKey;
        final label=key==null||key.trim().isEmpty ? "Text(_visualText[${n.id}] ?? $fallback, style: TextStyle(fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))" : "ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('${_dEsc(key)}', fallback: $fallback), builder: (context, value, child) => Text(value?.toString() ?? $fallback, style: TextStyle(fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))";
        return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${_buttonOnPressed(n)}, style: FilledButton.styleFrom(backgroundColor: _visualBackgroundColors[${n.id}] ?? Color($b), foregroundColor: _visualTextColors[${n.id}] ?? Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: $label)),";
      }
      case 'checkbox':
      case 'switch': {
        final key=n.sharedValueKey;
        if(key==null||key.trim().isEmpty)return "      ListTile(title: Text('$t'), trailing: const Icon(Icons.link_off, color: Colors.orange)),";
        final escaped=_dEsc(key);
        final control=n.kind=='checkbox' ? "Checkbox(value: value is bool ? value : false, onChanged: (next) { if(next!=null) widget.appState.write('$escaped', next); })" : "Switch(value: value is bool ? value : false, onChanged: (next) => widget.appState.write('$escaped', next))";
        return "      ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('$escaped', fallback: false), builder: (context, value, child) => ListTile(title: Text('$t'), trailing: $control)),";
      }

      case 'image': {
        final fallback=n.textVariable??"'$t'";
        final key=n.sharedTextKey;
        final image="source.startsWith('data:image/') ? Image.memory(base64Decode(source.substring(source.indexOf(',') + 1)), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover) : (source.startsWith('http://') || source.startsWith('https://') ? Image.network(source, height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover) : Image.file(File(source), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover))";
        if(key==null||key.trim().isEmpty){
          final source=n.text.startsWith('data:image/')?"'${_dEsc(n.text)}'":fallback;
          return "      Builder(builder: (context) { final source = $source; return ClipRRect(borderRadius: BorderRadius.circular($r), child: $image); }),";
        }
        final escaped=_dEsc(key);
        return "      ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('$escaped', fallback: $fallback), builder: (context, value, child) { final source=value?.toString() ?? $fallback; return ClipRRect(borderRadius: BorderRadius.circular($r), child: $image); }),";
      }
      case 'card': {
        final cardChildren=<String>[];
        if(n.text.trim().isNotEmpty){
          final fallback=n.textVariable??"'$t'";
          final key=n.sharedTextKey;
          if(key==null||key.trim().isEmpty){cardChildren.add("Text(_visualText[${n.id}] ?? $fallback, style: TextStyle(fontSize: $sz, color: _visualTextColors[${n.id}] ?? Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])),");}
          else{cardChildren.add("ValueListenableBuilder<Object?>(valueListenable: widget.appState.listenable('${_dEsc(key)}', fallback: $fallback), builder: (context, value, child) => Text(value?.toString() ?? $fallback, style: TextStyle(fontSize: $sz, color: _visualTextColors[${n.id}] ?? Color($c), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),");}
        }
        cardChildren.addAll(n.children.map(_flutterNode));
        final cardBody=cardChildren.isEmpty?'const SizedBox.shrink()':'Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [${cardChildren.join('\n')}])';
        return "      Card(margin: EdgeInsets.zero, elevation: 0, color: _visualBackgroundColors[${n.id}] ?? Color($b), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r)), child: Padding(padding: EdgeInsets.all($p), child: $cardBody)),";
      }
      case 'input':{
        final callback=_eventCallback(n,'onChanged',argument:'value');
        final callbackCompilation=_compileVisualBlockTree(
          _visualBlocks(n,'onChanged'),
          validScreenIds:pages.map((page)=>page.id).toSet(),
          validNodeIds:_walkNodes(pages.expand((page)=>page.nodes)).map((item)=>item.id).toSet(),
          validVariableNames:variables.map((item)=>item.name).toSet(),
        );
        // Use the AST compiler's async metadata as the source of truth. A
        // nested Await must make both the input handler and callback async.
        final rawEventBlocks=n.events[_visualBlocksKey('onChanged')]??'';
        final isAsync=callbackCompilation.isAsync
          ||_containsAwaitVisualBlock(_visualBlocks(n,'onChanged'))
          ||callback.contains(' async {')
          ||RegExp(r'\bawait\b').hasMatch(callback)
          ||RegExp(r'"type"\s*:\s*"await"').hasMatch(rawEventBlocks);
        final sharedKey=n.sharedValueKey;
        final field=sharedKey==null||sharedKey.trim().isEmpty
          ? "TextField(obscureText: '$t'.toLowerCase().contains('password') || '$t'.contains('كلمة المرور'), onChanged: (value)${isAsync?' async ':''}{ _visualInputValues[${n.id}]=value; ${isAsync?'await ':''}($callback)(value); }, decoration: InputDecoration(hintText: '$t', border: OutlineInputBorder(borderRadius: BorderRadius.circular($r))))"
          : "VisualSharedTextField(appState: widget.appState, stateKey: '${_dEsc(sharedKey)}', initialValue: '', obscureText: '$t'.toLowerCase().contains('password') || '$t'.contains('كلمة المرور'), decoration: InputDecoration(hintText: '$t', border: OutlineInputBorder(borderRadius: BorderRadius.circular($r))), onChanged: (value)${isAsync?' async ':''}{ _visualInputValues[${n.id}]=value; ${isAsync?'await ':''}($callback)(value); })";
        return "      Padding(padding: EdgeInsets.all($p), child: $field),";
      }
      case 'icon':return "      Icon(${_flutterIconExpression(n.iconName)}, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  bool _hasUnsafeVisualDisposeBlock(List<Map<String,dynamic>> blocks) {
    for(final block in blocks) {
      if(block['type']!='callFunction')return true;
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      if(_hasUnsafeVisualDisposeBlock(children))return true;
      final branches=(block['elseIf'] as List?)?.whereType<Map>()??const <Map>[];
      for(final branch in branches){
        final nested=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        if(_hasUnsafeVisualDisposeBlock(nested))return true;
      }
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      for(final rawBranch in [
        inputs['elseBlocks'], block['catchBlocks'], block['loadingBlocks'], block['successBlocks'],
        block['errorBlocks'],
      ]){
        final nested=(rawBranch as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        if(_hasUnsafeVisualDisposeBlock(nested))return true;
      }
    }
    return false;
  }

  VisualBlockCompileResult _compileVisualBlockTree(
    List<Map<String,dynamic>> blocks, {
    required Set<int> validScreenIds,
    Set<int>? validNodeIds,
    Set<String>? validVariableNames,
    int loopDepth=0,
  }) {
    final imports=<String>{};
    final diagnostics=<String>[];
    final output=<String>[];
    var isAsync=false;
    String conditionExpression(dynamic raw) {
      if(raw is! Map)return raw?.toString()??'false';
      final value=Map<String,dynamic>.from(raw);
      final inputs=Map<String,dynamic>.from((value['inputs'] as Map?)??const {});
      switch(value['type']) {
        case 'literal': return inputs['value']==true?'true':'false';
        case 'compare':
          final op=inputs['operator']?.toString()??'==';
          if(!const {'==','!=','>','<','>=','<='}.contains(op)){diagnostics.add('عامل مقارنة غير مدعوم: $op');return 'false';}
          final left=inputs['left'] is Map?conditionExpression(inputs['left']):inputs['left']?.toString()??'false';
          final right=inputs['right'] is Map?conditionExpression(inputs['right']):inputs['right']?.toString()??'false';
          return '($left $op $right)';
        case 'logical':
          final op=inputs['operator']?.toString()??'&&';
          if(op!='&&'&&op!='||'){diagnostics.add('عامل منطقي غير مدعوم: $op');return 'false';}
          final left=inputs['left'] is Map?conditionExpression(inputs['left']):inputs['left']?.toString()??'false';
          final right=inputs['right'] is Map?conditionExpression(inputs['right']):inputs['right']?.toString()??'false';
          return '($left $op $right)';
        case 'condition':
          final expression=inputs['expression']?.toString().trim()??'';
          if(expression.isEmpty){diagnostics.add('التعبير الشرطي فارغ.');return 'false';}
          return expression;
        case 'expression':
          final expression=inputs['value']?.toString().trim()??'';
          if(expression.isEmpty){diagnostics.add('التعبير الشرطي فارغ.');return 'false';}
          return expression;
        default: diagnostics.add('نوع شرط غير معروف: ${value['type']}');return 'false';
      }
    }
    bool validIdentifier(String? value) {
      if(value==null||RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').matchAsPrefix(value)?.end!=value.length)return false;
      const reserved=<String>{'assert','break','case','catch','class','const','continue','default','do','else','enum','extends','false','final','finally','for','if','in','is','new','null','rethrow','return','super','switch','this','throw','true','try','var','void','while','with','yield','await','async','import','library','part','typedef','operator','factory','get','set','static','abstract','external','extension','implements','mixin','required'};
      return !reserved.contains(value);
    }
    void appendLegacy(Map<String,dynamic> block) {
      final result=const VisualBlockDartCompiler().compile(
        [block],
        validScreenIds:validScreenIds,
        validNodeIds:validNodeIds,
        validVariableNames:validVariableNames,
      );
      if(result.code.isNotEmpty)output.add(result.code);
      imports.addAll(result.imports);
      diagnostics.addAll(result.diagnostics);
      isAsync=isAsync||result.isAsync;
    }
    void visit(List<Map<String,dynamic>> items,int depth) {
      for(final block in items) {
        final type=block['type']?.toString()??'';
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        List<Map<String,dynamic>> list(dynamic raw,[String label='children']) {
          if(raw==null)return <Map<String,dynamic>>[];
          if(raw is! List){diagnostics.add('بنية $label يجب أن تكون قائمة كتل.');return <Map<String,dynamic>>[];}
          final result=<Map<String,dynamic>>[];
          for(final item in raw){
            if(item is! Map){diagnostics.add('تحتوي $label على كتلة غير صالحة.');continue;}
            result.add(Map<String,dynamic>.from(item));
          }
          return result;
        }
        final children=list(block['children'],'children');
        switch(type) {
          case 'ifElse':
            final condition=inputs['condition'];
            final rawExpression=inputs['expression']?.toString().trim()??'';
            if(condition==null&&rawExpression.isEmpty)diagnostics.add('كتلة If تحتاج شرطاً صالحاً.');
            final expression=condition is Map?conditionExpression(Map<String,dynamic>.from(condition)):condition?.toString().trim().isNotEmpty==true?condition.toString().trim():rawExpression.isEmpty?'false':rawExpression;
            output.add('if ($expression) {');
            visit(children,depth);
            for(final rawBranch in list(block['elseIf'],'Else If')) {
              final branch=Map<String,dynamic>.from(rawBranch);
              if(branch['condition']==null||(branch['condition'] is String&&(branch['condition'] as String).trim().isEmpty))diagnostics.add('فرع Else If يحتاج شرطاً صالحاً.');
              output.add('} else if (${conditionExpression(branch['condition'])}) {');
              visit(list(branch['children'],'Else If children'),depth);
            }
            final elseBlocks=list(inputs['elseBlocks'],'Else blocks');
            if(elseBlocks.isNotEmpty){output.add('} else {');visit(elseBlocks,depth);}
            output.add('}');
            break;
          case 'for':
            final initializer=inputs['initializer']?.toString().trim()??'';
            final condition=inputs['condition']?.toString().trim()??'';
            final update=inputs['update']?.toString().trim()??'';
            if(initializer.isEmpty||condition.isEmpty||update.isEmpty){diagnostics.add('حلقة For تحتاج التهيئة والشرط والتحديث.');break;}
            output.add('for ($initializer; $condition; $update) {');
            visit(children,depth+1);
            output.add('}');
            break;
          case 'while':
            final condition=inputs['condition']?.toString().trim()??'';
            if(condition.isEmpty){diagnostics.add('حلقة While تحتاج شرطاً.');break;}
            output.add('while ($condition) {');
            visit(children,depth+1);
            output.add('}');
            break;
          case 'forEach':
            final item=inputs['item']?.toString()??'item';
            final iterable=inputs['iterable']?.toString().trim()??'';
            if(!validIdentifier(item)||iterable.isEmpty){diagnostics.add('حلقة ForEach تحتاج اسم عنصر وقائمة صالحين.');break;}
            output.add('for (final $item in ($iterable)) {');
            visit(children,depth+1);
            output.add('}');
            break;
          case 'loop':
            final count=(inputs['count'] as num?)?.toInt();
            if(count==null||count<0||count>10000){diagnostics.add('عدد التكرارات يجب أن يكون بين 0 و10000.');break;}
            final index=inputs['index']?.toString()??'visualIndex';
            if(!validIdentifier(index)){diagnostics.add('اسم متغير الحلقة غير صالح.');break;}
            output.add('for (var $index = 0; $index < $count; $index++) {');
            visit(children,depth+1);
            output.add('}');
            break;
          case 'tryCatch':
            final errorName=inputs['errorVariable']?.toString()??'error';
            if(!validIdentifier(errorName)){diagnostics.add('اسم متغير الخطأ غير صالح.');break;}
            output.add('try {');
            visit(children,depth);
            output.add('} catch ($errorName) {');
            visit(list(block['catchBlocks'],'Catch blocks'),depth);
            output.add('}');
            break;
          case 'await':
            final expression=inputs['expression']?.toString().trim()??'';
            if(expression.isEmpty){diagnostics.add('كتلة Await تحتاج تعبيراً.');break;}
            final loadingBlocks=list(block['loadingBlocks'],'Await loading blocks');
            final successBlocks=list(block['successBlocks'],'Await success blocks');
            final errorBlocks=list(block['errorBlocks'],'Await error blocks');
            if(errorBlocks.isNotEmpty){
              visit(loadingBlocks,depth);
              output.add('try {');
              output.add('await $expression;');
              visit(successBlocks,depth);
              output.add('} catch (error) {');
              visit(errorBlocks,depth);
              output.add('}');
            }else{
              visit(loadingBlocks,depth);
              output.add('await $expression;');
              visit(successBlocks,depth);
            }
            isAsync=true;
            break;
          case 'break':
          case 'continue':
            if(depth<=loopDepth){diagnostics.add('كتلة $type يجب أن تكون داخل حلقة تكرار.');break;}
            output.add('$type;');
            break;
          default:
            appendLegacy(block);
        }
      }
    }
    visit(blocks,loopDepth);
    return VisualBlockCompileResult(
      code:output.join('\n'),
      imports:Set.unmodifiable(imports),
      isAsync:isAsync,
      diagnostics:List.unmodifiable(diagnostics),
    );
  }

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
      for(final entry in node.events.entries.where((entry)=>entry.key.startsWith('__visualBlocks_'))){
        try{if(jsonDecode(entry.value) is! List)blockDiagnostics.add('بنية الأحداث المحفوظة غير صالحة: ${entry.key}');}
        catch(_){blockDiagnostics.add('تعذر قراءة الأحداث المحفوظة: ${entry.key}');}
      }
      for(final eventName in eventNames){
        final compiled=_compileVisualBlockTree(
          _visualBlocks(node,eventName),
          validScreenIds:validScreenIds,
          validNodeIds:validNodeIds,
          validVariableNames:variables.map((item)=>item.name).toSet(),
        );
        if(eventName=='onDispose'&&_hasUnsafeVisualDisposeBlock(_visualBlocks(node,eventName))){
          blockDiagnostics.add('حدث onDispose يقبل استدعاءات دوال التنظيف المتزامنة فقط.');
        }
        if(eventName=='onDispose'&&RegExp(r'\bawait\b').hasMatch(node.events[eventName]??'')){
          blockDiagnostics.add('كود onDispose يجب أن يكون متزامناً ولا يقبل await.');
        }
        blockImports.addAll(compiled.imports);
        for(final diagnostic in compiled.diagnostics){
          blockDiagnostics.add('العنصر ${node.text.isEmpty?node.kind:node.text} · $eventName: $diagnostic');
        }
      }
    }
    if(blockDiagnostics.isNotEmpty){
      throw ArgumentError('تعذر توليد كود آمن للكتل المرئية:\n${blockDiagnostics.join('\n')}');
    }
    final hasDatabase=_databaseSchema.tables.isNotEmpty;
    final databaseIssues=_databaseSchema.validate();
    if(databaseIssues.isNotEmpty)throw ArgumentError('Invalid database schema: '+databaseIssues.first);
    final databaseSource=hasDatabase?const VisualDatabaseFlutterGenerator().generate(_databaseSchema):'';
    final databaseImports=hasDatabase?"import 'package:sqflite/sqflite.dart';\nimport 'package:path/path.dart';":'';
    final extraImports=[
      "import 'dart:io';",
      blockImports.map((value)=>"import '$value';").join('\n'),
      databaseImports,
    ].where((value)=>value.isNotEmpty).join('\n');
    final usesHive=blockImports.contains('package:hive_flutter/hive_flutter.dart');
    final usesFirebase=blockImports.contains('package:firebase_core/firebase_core.dart');
    final usesAudio=blockImports.contains('package:audioplayers/audioplayers.dart');
    final initialization=<String>[
      if(hasDatabase)'await VisualLocalDatabase.instance.database;',
      if(usesHive)'await Hive.initFlutter();',
      if(usesFirebase)'await Firebase.initializeApp();',
    ].join('\n  ');
    final audioState=usesAudio?'final Map<String, AudioPlayer> _visualAudioPlayers = {};':'';
    final audioCleanup=usesAudio?'for(final player in _visualAudioPlayers.values){ player.dispose(); }':'';
    final screenCode=all.map((page){
      final initCodeRaw=_walkNodes(page.nodes).map((node)=>node.events['onInit']?.trim()??'').where((code)=>code.isNotEmpty).join('\n    ');
      final initCodeIsAsync=RegExp(r'\bawait\b').hasMatch(initCodeRaw);
      final initCode=initCodeIsAsync?'':initCodeRaw;
      final initVisualCompilations=_walkNodes(page.nodes).map((node)=>_compileVisualBlockTree(
        _visualBlocks(node,'onInit'),
        validScreenIds:validScreenIds,
        validNodeIds:validNodeIds,
        validVariableNames:variables.map((item)=>item.name).toSet(),
      )).toList();
      final initVisualCode=initVisualCompilations.map((result)=>result.code).where((code)=>code.trim().isNotEmpty).join('\n      ');
      final initVisualIsAsync=initVisualCompilations.any((result)=>result.isAsync&&result.code.trim().isNotEmpty);
      final initPostFrameCode=[if(initCodeIsAsync)initCodeRaw,if(initVisualCode.trim().isNotEmpty)initVisualCode].join('\n      ');
      final initPostFrameIsAsync=initCodeIsAsync||initVisualIsAsync;
      final initVisualRunner=initPostFrameCode.isEmpty?'':'WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted) return; () ${initPostFrameIsAsync?'async ':''}{\n      $initPostFrameCode\n    }(); });';
      final disposeCode=_walkNodes(page.nodes).map((node)=>node.events['onDispose']?.trim()??'').where((code)=>code.isNotEmpty).join('\n    ');
      final disposeVisualCompilations=_walkNodes(page.nodes).map((node)=>_compileVisualBlockTree(
        _visualBlocks(node,'onDispose'),
        validScreenIds:validScreenIds,
        validNodeIds:validNodeIds,
        validVariableNames:variables.map((item)=>item.name).toSet(),
      )).toList();
      final disposeVisualCode=disposeVisualCompilations.map((result)=>result.code).where((code)=>code.trim().isNotEmpty).join('\n    ');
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
      }).join('\n');
      final sharedStateSync=variables.map((item){
        final name=item.name;
        final type=item.type=='int'?'int':item.type=='bool'?'bool':'String';
        final fallback=item.type=='int'?'${int.tryParse(item.value)??0}':item.type=='bool'?'${item.value.toLowerCase()=='true'}':"'${_dEsc(item.value)}'";
        return "    $name = widget.appState.read<$type>('$name', $fallback);";
      }).join('\n');
      final body=page.nodes.where((n)=>n.kind!='drawer').map((n){
        final margin=n.marginHorizontal==0
            ?'EdgeInsets.symmetric(vertical: ${n.spacing})'
            :'EdgeInsets.symmetric(vertical: ${n.spacing}, horizontal: ${n.marginHorizontal})';
        return "      Padding(padding: $margin, child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, height: ${n.height>0?n.height.toString():'null'}, child: ${_flutterNode(n)}))),";
      }).join('\n');
      final title=_dEsc(page.title);
      final routeFields=page.routeParameters.map((p)=>'  final ${p['type']} ${p['name']};').join('\n');
      final routeParams=page.routeParameters.map((p){
        final type=p['type']!;
        final parameterType=type.endsWith('?')?type:'$type?';
        return '$parameterType ${p['name']}';
      }).join(', ');
      final routeInitializers=page.routeParameters.map((p){
        final name=p['name']!;final type=p['type']!;final base=type.replaceAll('?','');final raw=p['default']??'';
        final fallback=type.endsWith('?')&&raw.isEmpty?'null':base=='String'?"'${_dEsc(raw)}'":base=='int'?' ${int.tryParse(raw)??0}':base=='double'?' ${double.tryParse(raw)??0.0}':base=='bool'?' ${raw.toLowerCase()=='true'}':'null';
        final fromRoute=base=='int'?"(routeArgs['$name'] is num ? (routeArgs['$name'] as num).toInt() : $fallback)":base=='double'?"(routeArgs['$name'] is num ? (routeArgs['$name'] as num).toDouble() : $fallback)":base=='bool'?"(routeArgs['$name'] is bool ? routeArgs['$name'] as bool : $fallback)":base=='String'?"(routeArgs['$name'] is String ? routeArgs['$name'] as String : $fallback)":"(routeArgs['$name'] ?? $fallback)";
        return "$name = $name ?? $fromRoute";
      }).join(', ');
      final redirectCandidates=all.where((item)=>item.id==page.redirectScreenId&&item.id!=page.id).toList();
      final redirectPage=redirectCandidates.isNotEmpty?redirectCandidates.first:all.firstWhere((item)=>item.accessLevel=='public',orElse:()=>all.first);
      final publicFallback=all.firstWhere((item)=>item.accessLevel=='public',orElse:()=>all.first);
      String accessExpressionFor(_BuilderPage candidate)=>"widget.appState.canAccess(accessLevel: '${candidate.accessLevel}', requiredRole: '${_dEsc(candidate.requiredRole)}')";
      final redirectAccessExpression=accessExpressionFor(redirectPage);
      final redirectDestination="($redirectAccessExpression ? VisualScreen${redirectPage.id}(appState: widget.appState) : VisualScreen${publicFallback.id}(appState: widget.appState))";
      final routeGuardRunner=page.accessLevel=='public'?'':'_redirectIfUnauthorized();';
      final routeParamSuffix=routeParams.isEmpty?'':', $routeParams';
      final initializerSuffix=routeInitializers.isEmpty?'':' : $routeInitializers';
      final constPrefix=routeInitializers.isEmpty?'const ':'';
      return '''class VisualScreen${page.id} extends StatefulWidget {
  ${constPrefix}VisualScreen${page.id}({super.key, required this.appState, this.routeArgs = const <String, Object?>{}$routeParamSuffix})$initializerSuffix;
  final VisualAppState appState;
  final Map<String, Object?> routeArgs;
$routeFields
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  bool _visualRouteRedirectScheduled = false;
  void _redirectIfUnauthorized() {
    if (!mounted || widget.appState.canAccess(accessLevel: '${page.accessLevel}', requiredRole: '${_dEsc(page.requiredRole)}') || _visualRouteRedirectScheduled) return;
    _visualRouteRedirectScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.appState.restoreAuthSession();
      if (!mounted) return;
      if (widget.appState.canAccess(accessLevel: '${page.accessLevel}', requiredRole: '${_dEsc(page.requiredRole)}')) {
        _visualRouteRedirectScheduled = false;
        return;
      }
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => $redirectDestination));
    });
  }
  void _onVisualAppStateChanged() {
    if (!mounted) return;
    setState(() {\n$sharedStateSync\n    });
    _redirectIfUnauthorized();
  }
  final Map<int, String> _visualText = {};
  final Map<int, String> _visualInputValues = {};
  final Map<int, Color> _visualTextColors = {};
  final Map<int, Color> _visualBackgroundColors = {};
$variableDeclarations
  $audioState
  @override void initState() {
    super.initState();
    widget.appState.addListener(_onVisualAppStateChanged);\n    $sharedStateSync
    $routeGuardRunner
    $initCode
    $initVisualRunner
  }
  @override void dispose() {
    widget.appState.removeListener(_onVisualAppStateChanged);
    $disposeCode
    $disposeVisualCode    $audioCleanup
    super.dispose();  }
  @override Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('$title')),
    $drawerCode
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [$body
    ])))),
  ));
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'visual_app_runtime.dart';
$extraImports
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  $initialization
  runApp(const VisualApp());
}
$databaseSource
class VisualApp extends StatefulWidget {  const VisualApp({super.key});
  @override State<VisualApp> createState() => _VisualAppState();
}
class _VisualAppState extends State<VisualApp> {
  final VisualAppState appState = VisualAppState();
  @override void initState() { super.initState(); appState.restoreAuthSession(); }
  @override void dispose() { appState.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => MaterialApp(    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB), fontFamily: 'Cairo'),
    home: VisualScreen${all.first.id}(appState: appState),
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
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';  }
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
    final children=n.children.map((child)=>_swiftTreeNode(child,exportPages:exportPages)).toList();
    if(n.kind=='card'&&n.text.trim().isNotEmpty){
      children.insert(0,'Text("$t").font(.custom("Cairo", size: ${n.size})).foregroundColor(Color(hex: "$fg"))');
    }
    final childBody=children.isEmpty ? 'Text("اسحب عنصراً هنا").foregroundColor(.secondary)' : children.join('\n');
    final stack=n.kind=='row' ? 'HStack(alignment: .center, spacing: ${n.spacing}) { $childBody }' : 'VStack(alignment: .leading, spacing: ${n.spacing}) { $childBody }';
    switch(n.kind){
      case 'row': return '$stack.padding(${n.padding})';
      case 'container':
      case 'card': return '$stack.padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg").opacity(0.10)).overlay(RoundedRectangle(cornerRadius: ${n.radius}).stroke(Color(hex: "$bg").opacity(0.75), lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
      case 'listView': return 'ScrollView { $stack.padding(${n.padding}) }';
      case 'drawer':
      case 'column':
      case 'padding': return '$stack.padding(${n.padding})';
      case 'center': return '$stack.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)';
      case 'expanded': return '$stack.frame(maxHeight: .infinity)';
      case 'heading': return 'Text("$t").font(.system(size: ${n.size}, weight: .bold)).foregroundColor(Color(hex: "$fg")).padding(${n.padding})';
      case 'text': return 'Text("$t").foregroundColor(Color(hex: "$fg")).padding(${n.padding})';
      case 'button':
        final destinations=exportPages.where((page)=>page.id==n.actionTargetPageId).toList();
        return destinations.isEmpty ? 'Button("$t") {}.buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).padding(${n.padding})' : 'NavigationLink("$t", destination: VisualScreen${destinations.first.id}()).buttonStyle(.borderedProminent).tint(Color(hex: "$bg")).padding(${n.padding})';
      case 'input': return 'TextField("$t", text: .constant("")).textFieldStyle(.roundedBorder).padding(${n.padding})';
      case 'divider': return 'Divider().padding(.vertical, ${n.spacing})';
      case 'spacer': return 'Color.clear.frame(height: 18)';
      default: return 'Text("$t").padding(${n.padding}).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: "$bg").opacity(0.12))';
    }
  }

  String _composeTreeNode(_Node n,{required List<_BuilderPage> exportPages}){
    final t=_kotlinEsc(n.text);
    final fg='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
    final bg='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
    final children=n.children.map((child)=>_composeTreeNode(child,exportPages:exportPages)).toList();
    if(n.kind=='card'&&n.text.trim().isNotEmpty){
      children.insert(0,'Text("$t", color = Color($fg), fontSize = ${n.size}.sp, fontFamily = FontFamily(Font(R.font.cairo)))');
    }
    final childBody=children.isEmpty ? 'Text("اسحب عنصراً هنا", color = Color(0xFF64748B))' : children.join('\n');
    final stack=n.kind=='row' ? 'Row(horizontalArrangement = Arrangement.spacedBy(${n.spacing}.dp), verticalAlignment = Alignment.CenterVertically) { $childBody }' : 'Column(verticalArrangement = Arrangement.spacedBy(${n.spacing}.dp), horizontalAlignment = Alignment.Start) { $childBody }';
    switch(n.kind){
      case 'row': return 'Row(modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), horizontalArrangement = Arrangement.spacedBy(${n.spacing}.dp), verticalAlignment = Alignment.CenterVertically) { $childBody }';
      case 'container':
      case 'card': return 'Card(modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), shape = RoundedCornerShape(${n.radius}.dp), colors = CardDefaults.cardColors(containerColor = Color($bg).copy(alpha = 0.10f))) { $stack }';
      case 'listView': return 'Column(modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), verticalArrangement = Arrangement.spacedBy(${n.spacing}.dp)) { $childBody }';
      case 'drawer':
      case 'column':
      case 'padding': return 'Column(modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), verticalArrangement = Arrangement.spacedBy(${n.spacing}.dp)) { $childBody }';
      case 'center': return 'Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { $stack }';
      case 'expanded': return 'Column(modifier = Modifier.fillMaxHeight().padding(${n.padding}.dp), verticalArrangement = Arrangement.spacedBy(${n.spacing}.dp)) { $childBody }';
      case 'heading': return 'Text("$t", modifier = Modifier.padding(${n.padding}.dp), style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold, color = Color($fg)))';
      case 'text': return 'Text("$t", modifier = Modifier.padding(${n.padding}.dp), style = TextStyle(fontSize = ${n.size}.sp, color = Color($fg)))';
      case 'button':
        final destinations=exportPages.where((page)=>page.id==n.actionTargetPageId).toList();
        final action=destinations.isEmpty?'':'activeScreen = ${destinations.first.id}';
        return 'Button(onClick = { $action }, modifier = Modifier.padding(${n.padding}.dp)) { Text("$t") }';
      case 'input': return 'OutlinedTextField(value = "", onValueChange = { }, label = { Text("$t") })';
      case 'divider': return 'HorizontalDivider(modifier = Modifier.padding(vertical = ${n.spacing}.dp))';
      case 'spacer': return 'Spacer(modifier = Modifier.height(18.dp))';
      default: return 'Text("$t", modifier = Modifier.fillMaxWidth().padding(${n.padding}.dp), color = Color($fg))';
    }
  }
  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=_walkNodes(page.nodes).where((n)=>n.kind=='input').map((n)=>'    @State private var input${n.id} = ""').join('\n');
      final body=page.nodes.map((n){
        if(const {'column','row','container','card','listView','drawer','padding','center','expanded'}.contains(n.kind)) return '            '+_swiftTreeNode(n,exportPages:all);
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
        if(const {'column','row','container','card','listView','drawer','padding','center','expanded'}.contains(n.kind)) return '            '+_composeTreeNode(n,exportPages:all);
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
  String _generate(){
    final hasVisualEvents=_walkNodes(_exportPages().expand((page)=>page.nodes)).any((node){
      return node.events.entries.any((entry){
        if(entry.key.startsWith('__visualBlocks_')){
          try{final decoded=jsonDecode(entry.value);return decoded is! List||decoded.isNotEmpty;}catch(_){return true;}
        }
        return !entry.key.startsWith('__')&&entry.value.trim().isNotEmpty;
      });
    });
    if(target!=0&&hasVisualEvents){
      throw ArgumentError('تصدير الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث عند التصدير.');
    }
    return switch(target){0=>_flutterCode(),1=>_htmlCode(),2=>_reactCode(),3=>_vueCode(),4=>_swiftCode(),_=>_composeCode()};
  }
  Map<String,String> _projectFiles(){
    final source=_generate();
    final generatedDependencies=<String>[
      if(source.contains("package:url_launcher/"))'  url_launcher: ^6.3.2',
      if(source.contains("package:file_picker/"))'  file_picker: ^10.3.3',
      if(source.contains("package:image_picker/"))'  image_picker: ^1.1.2',
      if(source.contains("package:geolocator/"))'  geolocator: ^13.0.2',
      if(source.contains("package:flutter_local_notifications/"))'  flutter_local_notifications: ^19.2.1',
      if(source.contains("package:timezone/"))'  timezone: ^0.10.1',
      if(source.contains("package:share_plus/"))'  share_plus: ^10.1.4',
      if(source.contains("package:vibration/"))'  vibration: ^3.1.3',
      if(source.contains("package:audioplayers/"))'  audioplayers: ^6.1.0',
      if(source.contains("package:hive_flutter/"))'  hive_flutter: ^1.1.0',
      if(source.contains("package:firebase_core/"))'  firebase_core: ^3.8.1',
      if(source.contains("package:firebase_auth/"))'  firebase_auth: ^5.3.4',
      if(source.contains("package:cloud_firestore/"))'  cloud_firestore: ^5.5.1',
      if(source.contains('package:sqflite/'))'  sqflite: ^2.4.2',
      if(source.contains("package:path/path.dart"))'  path: ^1.9.1',
      if(source.contains('package:crypto/'))'  crypto: ^3.0.6',
    ].join('\n');
    final firebaseSetup=source.contains('package:firebase_core/')
        ?'\nFirebase setup: configure your own Firebase project, add google-services.json and the Google Services Gradle plugin for Android, or GoogleService-Info.plist for iOS. The generated entry point calls Firebase.initializeApp() and reads the native platform configuration.\n'
        :'';
    final usesCamera=source.contains('ImageSource.camera');
    final usesGallery=source.contains('ImageSource.gallery');
    final cameraSetup=usesCamera
        ?'\nCamera permission is injected into AndroidManifest.xml when a camera block is used.\n'
        :'';
    final androidPermissions=<String>[
      if(source.contains('package:http/'))'    <uses-permission android:name="android.permission.INTERNET"/>',
      if(usesCamera)'    <uses-permission android:name="android.permission.CAMERA"/>',
      if(usesGallery)'    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES"/>',
      if(source.contains('package:geolocator/'))'    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>',
      if(source.contains('package:geolocator/'))'    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>',
      if(source.contains('package:flutter_local_notifications/'))'    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>',
      if(source.contains('package:flutter_local_notifications/')||source.contains('package:vibration/'))'    <uses-permission android:name="android.permission.VIBRATE"/>',
    ].join('\n');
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
  flutter_secure_storage: ^9.2.4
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
        ...const VisualFlutterProjectLayout().split(
          source,
          _exportPages().map((page) => page.id).toList(),
        ),
        'lib/visual_app_runtime.dart': VisualAppRuntimeSource.generatedSource,
        'android/app/src/main/AndroidManifest.xml': '''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
$androidPermissions
    <application android:label="visual_app">
        <activity android:name=".MainActivity" android:exported="true" android:launchMode="singleTop" android:theme="@style/LaunchTheme" android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode" android:hardwareAccelerated="true" android:windowSoftInputMode="adjustResize">
            <meta-data android:name="io.flutter.embedding.android.NormalTheme" android:resource="@style/NormalTheme"/>
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
        <meta-data android:name="flutterEmbedding" android:value="2"/>
    </application>
</manifest>
''',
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
    if(pages.any((page)=>page.accessLevel!='public')&&!pages.any((page)=>page.accessLevel=='public')){
      issues.add('أضف شاشة عامة واحدة على الأقل لتكون وجهة آمنة عند رفض الوصول.');
    }
    for(final page in pages){
      if(page.accessLevel=='role'&&page.requiredRole.trim().isEmpty){
        issues.add('الشاشة "${page.title}" تتطلب دوراً محدداً لكن قيمة Role فارغة.');
      }
      if(page.redirectScreenId==page.id){
        issues.add('شاشة إعادة التوجيه للشاشة "${page.title}" لا يمكن أن تشير إلى نفسها.');
      }
      if(page.redirectScreenId!=null&&!pageIds.contains(page.redirectScreenId)){
        issues.add('شاشة إعادة التوجيه للشاشة "${page.title}" غير موجودة.');
      }
    }
    final validPageIds=pageIds.toSet();
    if(target!=0){
      final hasFlutterOnlyBindings=variables.isNotEmpty||pages.any((page)=>_walkNodes(page.nodes).any((node)=>
        node.textVariable!=null||
        node.visibilityVariable!=null||
        node.sharedTextKey!=null||
        node.sharedVisibilityKey!=null||
        node.sharedValueKey!=null||
        node.events.keys.any((key)=>key.startsWith('__visualBlocks_'))||
        node.events.keys.any((key)=>key=='onPressed'||key=='onChanged'||key=='onInit'||key=='onDispose'),
      ));
      if(hasFlutterOnlyBindings){
        issues.add('لا يمكن تصدير هذا التصميم إلى ${language} بأمان بعد: متغيرات الحالة وربط النص/الظهور وكتل الأحداث ما زالت مرتبطة بمولد Flutter فقط. اختر Flutter أو أزل هذه الروابط قبل التصدير حتى لا تُفقد الوظائف بصمت.');
      }
    }
    final variableByName=<String,_VisualVariable>{};
    for(final variable in variables){
      if(!_validVariableName(variable.name)){
        issues.add('اسم المتغير "${variable.name}" غير صالح في Dart.');
      }
      if(variableByName.containsKey(variable.name)){
        issues.add('اسم المتغير "${variable.name}" مكرر.');
      }else{
        variableByName[variable.name]=variable;
      }
      if(!const {'String','int','bool'}.contains(variable.type)){
        issues.add('نوع المتغير "${variable.name}" غير مدعوم.');
      }else if(variable.type=='int'&&int.tryParse(variable.value)==null){
        issues.add('قيمة المتغير "${variable.name}" لا تطابق int.');
      }else if(variable.type=='bool'&&!const ['true','false'].contains(variable.value.toLowerCase())){
        issues.add('قيمة المتغير "${variable.name}" لا تطابق bool.');
      }
    }
    final nodeIds=<int>{};
    for(final page in pages) {
      for(final node in _walkNodes(page.nodes)) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
      }
    }
    for(final page in pages) {
      for(final node in _walkNodes(page.nodes)) {
        if(!const {'heading','text','button','card','input','image','icon','nav','divider','spacer','column','row','container','listView','expanded','padding','center'}.contains(node.kind)) {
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
        if(node.textVariable!=null){
          final binding=variableByName[node.textVariable];
          if(binding==null){
            issues.add('العنصر "${node.text}" مرتبط بمتغير نصي غير موجود: ${node.textVariable}.');
          }else if(binding.type!='String'){
            issues.add('العنصر "${node.text}" يحتاج متغير String وليس ${binding.type}.');
          }
        }
        if(node.visibilityVariable!=null){
          final binding=variableByName[node.visibilityVariable];
          if(binding==null){
            issues.add('العنصر "${node.text}" مرتبط بمتغير ظهور غير موجود: ${node.visibilityVariable}.');
          }else if(binding.type!='bool'){
            issues.add('متغير إظهار العنصر "${node.text}" يجب أن يكون bool.');
          }
        }
        if(node.assetImage!=null&&node.assetImage!.startsWith('data:image/')){
          try{
            final encoded=node.assetImage!.split(',').last;
            if(encoded.isEmpty||base64Decode(encoded).isEmpty){
              issues.add('بيانات الصورة المرتبطة بالعنصر "${node.text}" فارغة.');
            }
          }catch(_){
            issues.add('بيانات الصورة المرتبطة بالعنصر "${node.text}" تالفة.');
          }
        }
        final dimensions=<double>[node.size,node.padding,node.spacing,node.radius,node.width,node.height];
        if(dimensions.any((value)=>!value.isFinite||value<0)) {
          issues.add('توجد قيمة حجم أو مسافة غير صالحة في "${page.title}".');
        }
        final eventNames=<String>{
          ...node.events.keys.where((key)=>!key.startsWith('__visualBlocks_')),
          ...node.events.keys
              .where((key)=>key.startsWith('__visualBlocks_'))
              .map((key)=>key.substring('__visualBlocks_'.length)),
        };
        for(final eventName in eventNames){
          final eventBlocks=_visualBlocks(node,eventName);
          final compiled=_compileVisualBlockTree(
            eventBlocks,
            validScreenIds:validPageIds,
            validNodeIds:nodeIds,
            validVariableNames:variables.map((item)=>item.name).toSet(),
          );
          for(final diagnostic in compiled.diagnostics){
            issues.add('حدث $eventName للعنصر "${node.text}" في "${page.title}": $diagnostic');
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
      context:_designerPanelContext??context,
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


  Future<void> _loadReleaseConfiguration() async {
    try {
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString('visual_builder_release_config_v1');
      final icon=prefs.getString('visual_builder_release_icon_v1');
      if(!mounted)return;
      setState((){
        if(raw!=null&&raw.isNotEmpty)_releaseConfiguration=VisualReleaseConfiguration.fromJson(jsonDecode(raw));
        if(icon!=null&&icon.isNotEmpty)_releaseIconBytes=base64Decode(icon);
      });
    }catch(_){}
  }

  Future<void> _pickReleaseAsset({required bool icon}) async {
    final result=await FilePicker.platform.pickFiles(type:icon?FileType.image:FileType.custom,allowedExtensions:icon?null:const ['jks','keystore'],allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final file=result.files.first,bytes=file.bytes;
    if(bytes==null||bytes.isEmpty||bytes.length>(icon?4:16)*1024*1024){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(icon?'حجم الأيقونة يجب ألا يتجاوز 4MB.':'حجم Keystore يجب ألا يتجاوز 16MB.')));return;}
    setState((){if(icon){_releaseIconBytes=bytes;}else{_releaseKeystoreBytes=bytes;_releaseKeystoreFileName=file.name;}});
  }

  Future<void> _showReleaseConfiguration({bool startBuild=false}) async {
    if(startBuild&&target!=0)setState(()=>target=0);
    final appName=TextEditingController(text:_releaseConfiguration.appName);
    final packageName=TextEditingController(text:_releaseConfiguration.applicationId);
    final versionName=TextEditingController(text:_releaseConfiguration.versionName);
    final versionCode=TextEditingController(text:_releaseConfiguration.versionCode.toString());
    final storePassword=TextEditingController(text:await _releaseStorage.read(key:'visual_release_store_password')??'');
    final keyAlias=TextEditingController(text:await _releaseStorage.read(key:'visual_release_key_alias')??'');
    final keyPassword=TextEditingController(text:await _releaseStorage.read(key:'visual_release_key_password')??'');
    var selectedTarget=_releaseConfiguration.target;
    var signingEnabled=_releaseKeystoreBytes!=null||_releaseConfiguration.keystoreFileName.isNotEmpty;
    var iconLabel=_releaseIconBytes==null?'اختيار أيقونة':'تم اختيار الأيقونة';
    var keyLabel=_releaseKeystoreFileName??_releaseConfiguration.keystoreFileName;
    var formError='';
    final saved=await showDialog<bool>(context:_designerPanelContext??context,useRootNavigator:false,
      builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,setDialogState){
        final width=MediaQuery.sizeOf(dialogContext).width;
        Widget field(String label,TextEditingController controller,{bool secret=false,TextInputType? keyboardType})=>Padding(padding:const EdgeInsets.only(bottom:9),child:TextField(controller:controller,obscureText:secret,keyboardType:keyboardType,style:const TextStyle(color:Colors.white,fontSize:13),decoration:InputDecoration(labelText:label,labelStyle:const TextStyle(color:Colors.white70,fontSize:12),filled:true,fillColor:bg,border:OutlineInputBorder(borderRadius:BorderRadius.circular(10)),isDense:true)));
        return AlertDialog(backgroundColor:panel,
          title:const Row(children:[Icon(Icons.rocket_launch_rounded,color:cyan),SizedBox(width:8),Expanded(child:Text('إعدادات البناء والإصدار',style:TextStyle(color:Colors.white,fontSize:16)))]),
          content:SizedBox(width:width>600?520:double.maxFinite,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('هوية التطبيق',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),const SizedBox(height:9),
            field('اسم التطبيق · App Name',appName),field('معرّف الحزمة · Application ID',packageName),field('Version Name',versionName),field('Version Code',versionCode,keyboardType:TextInputType.number),
            Wrap(spacing:8,runSpacing:8,children:[
              OutlinedButton.icon(onPressed:()async{await _pickReleaseAsset(icon:true);setDialogState(()=>iconLabel=_releaseIconBytes==null?'اختيار أيقونة':'تم اختيار الأيقونة');},icon:const Icon(Icons.image_outlined),label:Text(iconLabel)),
              OutlinedButton.icon(onPressed:()async{await _pickReleaseAsset(icon:false);setDialogState(()=>keyLabel=_releaseKeystoreFileName??'لم يتم الاختيار');},icon:const Icon(Icons.key_rounded),label:Text(keyLabel.isEmpty?'اختيار Keystore':keyLabel,maxLines:1,overflow:TextOverflow.ellipsis)),
            ]),
            const Divider(color:Color(0x33475A78),height:24),const Text('نوع المخرج',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),const SizedBox(height:8),
            DropdownButtonFormField<VisualBuildTarget>(value:selectedTarget,dropdownColor:panel,decoration:const InputDecoration(filled:true,fillColor:bg,border:OutlineInputBorder(),isDense:true),items:const [
              DropdownMenuItem(value:VisualBuildTarget.debugApk,child:Text('Debug APK')),
              DropdownMenuItem(value:VisualBuildTarget.releaseApk,child:Text('Release APK')),
              DropdownMenuItem(value:VisualBuildTarget.androidAppBundle,child:Text('Android App Bundle (AAB)')),
              DropdownMenuItem(value:VisualBuildTarget.flutterProject,child:Text('Flutter Project · مجلد قابل للتعديل')),
            ],onChanged:(value){if(value!=null)setDialogState(()=>selectedTarget=value);}),
            const Divider(color:Color(0x33475A78),height:24),
            Row(children:[const Expanded(child:Text('توقيع Release',style:TextStyle(color:cyan,fontWeight:FontWeight.w800))),Switch(value:signingEnabled,onChanged:(value)=>setDialogState(()=>signingEnabled=value),activeColor:cyan)]),
            if(signingEnabled)...[field('Store Password',storePassword,secret:true),field('Key Alias',keyAlias),field('Key Password',keyPassword,secret:true)] else const Text('سيُستخدم توقيع Debug الافتراضي للتجربة فقط.',style:TextStyle(color:Colors.orangeAccent,fontSize:11)),
            if(formError.isNotEmpty)Padding(padding:const EdgeInsets.only(top:8),child:Text(formError,style:const TextStyle(color:Colors.redAccent,fontSize:12))),
          ]))),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('إلغاء')),
            FilledButton(onPressed:()async{
              final code=int.tryParse(versionCode.text.trim());
              final candidate=VisualReleaseConfiguration(appName:appName.text.trim(),applicationId:packageName.text.trim(),versionName:versionName.text.trim(),versionCode:code??0,target:selectedTarget,keystoreFileName:signingEnabled?(_releaseKeystoreFileName??_releaseConfiguration.keystoreFileName):'');
              final errors=candidate.validate();
              if(errors.isNotEmpty){setDialogState(()=>formError=errors.join('\n'));return;}
              if(signingEnabled&&((_releaseKeystoreBytes==null&&_releaseConfiguration.keystoreFileName.isEmpty)||storePassword.text.isEmpty||keyAlias.text.isEmpty||keyPassword.text.isEmpty)){setDialogState(()=>formError='أكمل بيانات التوقيع واختر ملف Keystore.');return;}
              final prefs=await SharedPreferences.getInstance();
              await prefs.setString('visual_builder_release_config_v1',jsonEncode(candidate.toJson()));
              if(_releaseIconBytes!=null)await prefs.setString('visual_builder_release_icon_v1',base64Encode(_releaseIconBytes!));
              await _releaseStorage.write(key:'visual_release_store_password',value:signingEnabled?storePassword.text:'');
              await _releaseStorage.write(key:'visual_release_key_alias',value:signingEnabled?keyAlias.text:'');
              await _releaseStorage.write(key:'visual_release_key_password',value:signingEnabled?keyPassword.text:'');
              if(!mounted)return;setState(()=>_releaseConfiguration=candidate);Navigator.pop(dialogContext,true);
            },child:const Text('حفظ الإعدادات')),
          ],
        );
      }),
    );
    appName.dispose();packageName.dispose();versionName.dispose();versionCode.dispose();storePassword.dispose();keyAlias.dispose();keyPassword.dispose();
    if(saved==true&&mounted){if(startBuild){await _runReleasePreflight();}else{await _export();}}
  }

  Future<VisualReleasePreflightReport> _createReleasePreflightReport() async {
    final items=<VisualReleasePreflightItem>[];
    final configErrors=_releaseConfiguration.validate();
    items.add(VisualReleasePreflightItem('هوية التطبيق والإصدار',configErrors.isEmpty,configErrors.isEmpty?'اسم الحزمة والإصدار صالحان.':configErrors.join(' ')));
    final all=_exportPages(),ids=_exportPages().map((page)=>page.id).toSet();
    items.add(VisualReleasePreflightItem('شاشة البداية Initial Route',all.isNotEmpty,all.isNotEmpty?'الشاشة الأولى هي نقطة الدخول.':'لا توجد شاشة بداية.'));
    final graph=<int,Set<int>>{for(final page in all)page.id:<int>{}};
    final linkErrors=<String>[];
    for(final page in all){
      if(page.redirectScreenId!=null){if(!ids.contains(page.redirectScreenId))linkErrors.add('وجهة إعادة توجيه غير صالحة في '+page.title);else graph[page.id]!.add(page.redirectScreenId!);}
      for(final node in _walkNodes(page.nodes)){if(node.actionTargetPageId!=null){if(!ids.contains(node.actionTargetPageId))linkErrors.add('زر يشير إلى شاشة محذوفة في '+page.title);else graph[page.id]!.add(node.actionTargetPageId!);}}
    }
    final reached=<int>{};
    if(all.isNotEmpty){final pending=<int>[all.first.id];while(pending.isNotEmpty){final id=pending.removeLast();if(!reached.add(id))continue;pending.addAll(graph[id]??const <int>{});}}
    final isolated=ids.difference(reached),linksOk=linkErrors.isEmpty&&isolated.isEmpty;
    items.add(VisualReleasePreflightItem('روابط التنقل والشاشات المعزولة',linksOk,linksOk?'كل الشاشات قابلة للوصول.':linkErrors.join(' ')+(isolated.isEmpty?'':' شاشات معزولة: '+isolated.join(', '))));
    final dbErrors=_databaseSchema.validate();
    items.add(VisualReleasePreflightItem('مخطط SQLite',dbErrors.isEmpty,dbErrors.isEmpty?'الجداول والأعمدة والمفاتيح الخارجية سليمة.':dbErrors.join(' ')));
    final apiErrors=<String>[];
    for(final endpoint in _apiEndpoints){try{endpoint.validate();}catch(error){apiErrors.add(endpoint.name+': '+error.toString());}}
    items.add(VisualReleasePreflightItem('طلبات REST API',apiErrors.isEmpty,apiErrors.isEmpty?'كل نقاط API صالحة.':apiErrors.join(' ')));
    final source=_flutterCode(),generated=_projectFiles(),pubspec=generated['pubspec.yaml']??'',manifest=generated['android/app/src/main/AndroidManifest.xml']??'';
    final missingDeps=<String>[
      if(source.contains('package:sqflite/')&&!pubspec.contains('sqflite:'))'sqflite',
      if(source.contains('package:http/')&&!pubspec.contains('http:'))'http',
      if(source.contains('package:path/path.dart')&&!pubspec.contains('path:'))'path',
    ];
    final missingPermissions=<String>[
      if((_apiEndpoints.isNotEmpty||source.contains('package:http/'))&&!manifest.contains('android.permission.INTERNET'))'INTERNET',
      if(source.contains('ImageSource.camera')&&!manifest.contains('android.permission.CAMERA'))'CAMERA',
      if(source.contains('ImageSource.gallery')&&!manifest.contains('android.permission.READ_MEDIA_IMAGES'))'READ_MEDIA_IMAGES',
    ];
    final depsOk=missingDeps.isEmpty&&missingPermissions.isEmpty;
    items.add(VisualReleasePreflightItem('الحزم والأذونات',depsOk,depsOk?'pubspec وManifest يحتويان المتطلبات المكتشفة.':'حزم ناقصة: '+missingDeps.join(', ')+'؛ أذونات ناقصة: '+missingPermissions.join(', ')));
    final designErrors=_designIssues();
    items.add(VisualReleasePreflightItem('سلامة التصميم والتحليل الأولي',designErrors.isEmpty,designErrors.isEmpty?'لا توجد أخطاء تصميم معروفة.':designErrors.join(' ')));
    return VisualReleasePreflightReport(List.unmodifiable(items));
  }

  Future<void> _runReleasePreflight() async {
    final report=await _createReleasePreflightReport();if(!mounted)return;
    await showDialog<void>(context:_designerPanelContext??context,builder:(dialogContext)=>AlertDialog(backgroundColor:panel,
      title:Row(children:[Icon(report.isReady?Icons.verified_rounded:Icons.warning_amber_rounded,color:report.isReady?Colors.green:Colors.redAccent),const SizedBox(width:8),Expanded(child:Text('فحص ما قبل البناء · '+report.passedCount.toString()+'/'+report.items.length.toString(),style:const TextStyle(color:Colors.white,fontSize:15)))]),
      content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        for(final item in report.items)ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Icon(item.passed?Icons.check_circle:Icons.cancel,color:item.passed?Colors.green:Colors.redAccent),title:Text(item.label,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700,fontSize:12)),subtitle:Text(item.detail,style:const TextStyle(color:Colors.white70,fontSize:11))),
      ]))),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
        if(report.isReady&&_releaseConfiguration.target==VisualBuildTarget.flutterProject)FilledButton(onPressed:(){Navigator.pop(dialogContext);_export();},child:const Text('تصدير المشروع')),
        if(report.isReady&&_releaseConfiguration.target!=VisualBuildTarget.flutterProject)FilledButton(onPressed:(){Navigator.pop(dialogContext);_export(onComplete:widget.onBuild);},child:const Text('إرسال إلى محرك البناء')),
      ],
    ));
  }

  Map<String,String> _applyReleaseFiles(Map<String,String> original) {
    final files=Map<String,String>.from(original);
    final version=_releaseConfiguration.versionName+'+'+_releaseConfiguration.versionCode.toString();
    var pubspec=files['pubspec.yaml']??'';
    pubspec=pubspec.replaceFirst(RegExp(r'^version:.*
    0=>'assets/fonts/Cairo.ttf',
    1=>'fonts/Cairo.ttf',
    2||3=>'public/fonts/Cairo.ttf',
    4=>'Sources/VisualApp/Resources/Cairo.ttf',
    _=>'app/src/main/res/font/cairo.ttf',
  };

  List<({String title,bool passed,String detail})> _releasePreflightChecks(){
    _syncActivePage();
    final out=<({String title,bool passed,String detail})>[];
    final ids=pages.map((p)=>p.id).toSet();
    final okStart=pages.isNotEmpty&&pages.first.nodes.isNotEmpty&&ids.contains(activePageId);
    out.add((title:'Initial Route',passed:okStart,detail:okStart?'شاشة البداية موجودة.':'أضف شاشة بداية غير فارغة.'));
    final graph=<int,Set<int>>{for(final p in pages)p.id:<int>{}};
    for(final p in pages){
      if(p.redirectScreenId!=null&&ids.contains(p.redirectScreenId))graph[p.id]!.add(p.redirectScreenId!);
      for(final n in _walkNodes(p.nodes)){
        if(n.actionTargetPageId!=null&&ids.contains(n.actionTargetPageId))graph[p.id]!.add(n.actionTargetPageId!);
        for(final raw in n.events.values){for(final m in RegExp(r'["\x27]?screenId["\x27]?\s*:\s*["\x27]?(\d+)').allMatches(raw)){final id=int.tryParse(m.group(1)??'');if(id!=null&&ids.contains(id))graph[p.id]!.add(id);}}
      }
    }
    final reached=<int>{};if(pages.isNotEmpty){final q=<int>[pages.first.id];while(q.isNotEmpty){final id=q.removeAt(0);if(reached.add(id))q.addAll(graph[id]??const <int>{});}}
    final isolated=ids.difference(reached);
    out.add((title:'روابط التنقل والشاشات',passed:isolated.isEmpty,detail:isolated.isEmpty?'كل الشاشات متصلة.':'شاشات غير قابلة للوصول: '+isolated.join(', ')));
    final db=_databaseSchema.validate();out.add((title:'مخطط SQLite',passed:db.isEmpty,detail:db.isEmpty?'الجداول والأعمدة والعلاقات سليمة.':db.take(3).join(' | ')));
    final api=<String>[];for(final e in _apiEndpoints){try{e.validate();}catch(x){api.add(e.name+': '+x.toString());}}
    out.add((title:'طلبات REST API',passed:api.isEmpty,detail:api.isEmpty?'كل نقاط API صالحة.':api.take(3).join(' | ')));
    var dependencies=false,permissions=false;
    try{
      final generated=_projectFiles(),pub=generated['pubspec.yaml']??'',manifest=generated['android/app/src/main/AndroidManifest.xml']??'',code=_flutterCode();
      final needed=<String>[if(code.contains('package:http/'))'http:',if(code.contains('package:sqflite/'))'sqflite:',if(code.contains('package:path/path.dart'))'path:',if(code.contains('package:url_launcher/'))'url_launcher:',if(code.contains('package:file_picker/'))'file_picker:',if(code.contains('package:image_picker/'))'image_picker:',if(code.contains('package:geolocator/'))'geolocator:',if(code.contains('package:firebase_core/'))'firebase_core:'];
      dependencies=needed.every(pub.contains);
      permissions=(!code.contains('ImageSource.camera')||manifest.contains('android.permission.CAMERA'))&&(!code.contains('ImageSource.gallery')||manifest.contains('android.permission.READ_MEDIA_IMAGES'))&&(!code.contains('package:geolocator/')||manifest.contains('android.permission.ACCESS_FINE_LOCATION'))&&(!code.contains('package:http/')||manifest.contains('android.permission.INTERNET'));
    }catch(_){}
    out.add((title:'الحزم والأذونات',passed:dependencies&&permissions,detail:dependencies&&permissions?'الحزم والأذونات موجودة في ملفات التصدير.':'اعتماد أو إذن مطلوب غير موجود.'));
    final design=_designIssues();out.add((title:'سلامة التصميم وAST',passed:design.isEmpty,detail:design.isEmpty?'لا توجد مراجع مكسورة.':design.take(3).join(' | ')));
    return out;
  }

  Future<void> _showReleaseBuildPanel()async{
    await showDialog<void>(context:_designerPanelContext??context,useRootNavigator:false,builder:(dialogContext)=>VisualReleaseBuildPanel(
      initial:_releaseConfig,preflightChecks:_releasePreflightChecks(),
      onSave:(c){setState(()=>_releaseConfig=c);Navigator.of(dialogContext,rootNavigator:false).pop();ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حُفظت إعدادات الإصدار؛ لم يبدأ البناء.')));},
    ));
  }

  void _applyReleaseConfiguration(Map<String,String> files,Map<String,Uint8List> binaries,VisualReleaseBuildConfig c){
    final version=c.versionName+'+'+c.versionCode.toString();
    final pub=files['pubspec.yaml'];if(pub!=null)files['pubspec.yaml']=pub.replaceFirst(RegExp(r'^version:\s*.*
    try {
    // Never create a project archive when the design validator has found
    // broken references, unsupported bindings, or empty screens.
    if(_designIssues().isNotEmpty){
      await _showDesignReport();
      return;
    }
    final fontData=await rootBundle.load('assets/fonts/Cairo.ttf');
    final licenseData=await rootBundle.load('assets/fonts/OFL.txt');
    final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
    final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
    final generatedFiles=_projectFiles();
    final files=target==0?_applyReleaseFiles(generatedFiles):generatedFiles;
    final binaryFiles=<String,Uint8List>{
      _exportedFontPath:fontBytes,
      'LICENSES/Cairo-OFL.txt':licenseBytes,
      if(target==0&&_releaseIconBytes!=null)'android/app/src/main/res/drawable-nodpi/bisho_app_icon.png':_releaseIconBytes!,
      if(target==0&&_releaseKeystoreBytes!=null)'android/app/release-key.jks':_releaseKeystoreBytes!,
    };
    final result=VisualBuilderExport(
      fileName:fileName,
      language:language,
      source:target==0?_generate():files[fileName]??_generate(),
      files:files,
      binaryFiles:binaryFiles,
      releaseConfiguration:target==0?_releaseConfiguration:null,
      buildTarget:target==0?_releaseConfiguration.target:null,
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
      _syncActivePage();
      // Code Preview must use the complete Flutter project generator so
      // async input callbacks, lifecycle runners and variable state are
      // identical to the source that is exported and built.
      final source=target==0?_flutterCode():_generate();
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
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
              TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:source)),child:const Text('نسخ الكود')),
              TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
            ],
          ),
        ),
      );
    } catch(error) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عرض الكود: $error')));
    }
  }


  bool _validVariableName(String value)=>VisualExportPreflight.isValidDartIdentifier(value);
  Future<void> _createVariable({VoidCallback? onChanged}) async {
    final name=await _requestText(title:'متغير جديد',initialValue:'userName',label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>item.name==name)){
      if(mounted&&name!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));
      return;
    }
    final type=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,animationStyle:AnimationStyle.noAnimation,builder:(ctx)=>SimpleDialog(title:const Text('نوع المتغير'),children:[for(final value in const ['String','int','bool'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx,rootNavigator:false).pop(value),child:Text(value))]));
    if(!mounted||type==null)return;
    final initial=type=='String'?'أحمد':type=='int'?'0':'false';
    final value=await _requestText(title:'القيمة الابتدائية',initialValue:initial,label:type,confirmLabel:'إنشاء');
    if(!mounted||value==null)return;
    if((type=='int'&&int.tryParse(value)==null)||(type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));return;}
    // Keep a distinct final confirmation after validating the initial value.
    // This makes the create operation explicit and prevents a valid value entry
    // from committing a variable before the user confirms the summary.
    final confirmed=await showDialog<bool>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(dialogContext)=>AlertDialog(
        title:const Text('تأكيد إنشاء المتغير'),
        content:Column(
          mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,
          children:[
            Text(name,style:const TextStyle(fontWeight:FontWeight.w800)),
            const SizedBox(height:6),
            Text('$type = $value'),
            const SizedBox(height:8),
            const Text('هل تريد إنشاء هذا المتغير؟'),
          ],
        ),
        actions:[
          TextButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(false),
            child:const Text('إلغاء'),
          ),
          FilledButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(true),
            child:const Text('إنشاء'),
          ),
        ],
      ),
    );
    if(!mounted||confirmed!=true)return;
    _snapshot();
    setState(()=>variables.add(_VisualVariable(name,type,value)));
    onChanged?.call();
  }
  Future<void> _editVariable(_VisualVariable variable) async {
    final name=await _requestText(title:'تعديل المتغير',initialValue:variable.name,label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>!identical(item,variable)&&item.name==name))return;    final value=await _requestText(title:'قيمة المتغير',initialValue:variable.value,label:variable.type,confirmLabel:'حفظ');
    if(!mounted||value==null)return;
    if((variable.type=='int'&&int.tryParse(value)==null)||(variable.type=='bool'&&!const ['true','false'].contains(value.toLowerCase())))return;    final previousName=variable.name;
    _snapshot();
    _syncActivePage();    for(final node in _walkNodes(pages.expand((page)=>page.nodes))){
      if(node.textVariable==previousName)node.textVariable=name;
      if(node.visibilityVariable==previousName)node.visibilityVariable=name;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{final blocks=(jsonDecode(node.events[key]!) as List).whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();for(final block in blocks){final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});if(inputs['name']==previousName){inputs['name']=name;block['inputs']=inputs;}}node.events[key]=jsonEncode(blocks);}catch(_){}
      }
    }
    setState((){variable.name=name;variable.value=value;_syncActivePage();});
  }
  void _cleanVariableBindingsInNodes(Iterable<_Node> source,String name){
    for(final node in _walkNodes(source)){
      if(node.textVariable==name)node.textVariable=null;
      if(node.visibilityVariable==name)node.visibilityVariable=null;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{
          node.events[key]=VisualBuilderVariableCleanup.cleanEventJson(node.events[key]!,name);
        }catch(_){          // Discard only the malformed event payload; keep the rest of the node.
          node.events.remove(key);
        }
      }
    }
  }
  void _deleteVariable(_VisualVariable variable){    final name=variable.name;
    _snapshot();
    setState((){
      variables.remove(variable);
      // Pages hold snapshots while "nodes" is the live active-page model.
      // Clean both before syncing, otherwise the final sync could restore stale
      // references from the active page and reintroduce the deleted variable.
      for(final page in pages){
        _cleanVariableBindingsInNodes(page.nodes,name);
      }
      _cleanVariableBindingsInNodes(nodes,name);
      _syncActivePage();
    });
  }
  Future<void> _appendVariableAction(_VisualVariable variable) async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الحدث به.')));return;}
    final fallback=variable.type=='int'?'${variable.name} + 1':variable.type=='bool'?'!${variable.name}' : "'${variable.value}'";
    final expression=await _requestText(title:'تعديل المتغير من الحدث',initialValue:fallback,label:'تعبير Dart',confirmLabel:'إضافة');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _commitVisualBlock(pageId:activePageId,nodeId:node.id,eventName:_activeEventName,block:{'id':'variable-${node.id}-${DateTime.now().microsecondsSinceEpoch}','type':'setVariable','inputs':{'name':variable.name,'expression':expression.trim(),'state':true}});
  }
  Future<void> _showVariablesManager() async {
    if(_variablesDialogOpen)return;
    _variablesDialogOpen=true;
    try{
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(dialogContext,refresh)=>AlertDialog(
            title:const Text('المتغيرات والحالة'),
            content:SizedBox(
              width:420,
              height:MediaQuery.sizeOf(dialogContext).height*.55,
              child:_variablesManagerPanel(onChanged:()=>refresh((){})),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(),
                child:const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    }finally{
      _variablesDialogOpen=false;
    }
  }

  Widget _variablesManagerPanel({VoidCallback? onChanged})=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,
    children:[
      const Text('String · int · bool — الحالة تُولد داخل StatefulWidget.',style:TextStyle(color:Colors.white54,fontSize:11)),
      Align(
        alignment:AlignmentDirectional.centerEnd,
        child:FilledButton.icon(
          onPressed:()=>_createVariable(onChanged:onChanged),
          icon:const Icon(Icons.add),
          label:const Text('متغير جديد'),        ),
      ),
      Expanded(
        child:variables.isEmpty
          ?const Center(child:Text('لا توجد متغيرات بعد.',style:TextStyle(color:Colors.white54)))
          :ListView.builder(
            itemCount:variables.length,
            itemBuilder:(context,index){
              final variable=variables[index];
              return ListTile(
                dense:true,
                title:Text(variable.name,style:const TextStyle(color:Colors.white)),
                subtitle:Text('${variable.type} = ${variable.value}',style:const TextStyle(color:Colors.white60)),
                leading:Icon(variable.type=='bool'?Icons.toggle_on:variable.type=='int'?Icons.numbers:Icons.text_fields,color:cyan),
                trailing:Wrap(children:[
                  IconButton(tooltip:'إضافة حدث',onPressed:()=>_appendVariableAction(variable),icon:const Icon(Icons.bolt,color:cyan)),
                  IconButton(tooltip:'تعديل',onPressed:()=>_editVariable(variable),icon:const Icon(Icons.edit,color:Colors.white70)),
                  IconButton(tooltip:'حذف',onPressed:()=>_deleteVariable(variable),icon:const Icon(Icons.delete,color:Colors.redAccent)),
                ]),
              );
            },
          ),
      ),
    ],
  );

  void _insertReadyTemplate(String key){
    final templates=<String,(String,List<(String,String)>)>{
      'login':('نموذج تسجيل دخول',<(String,String)>[('heading','تسجيل الدخول'),('input','البريد الإلكتروني'),('input','كلمة المرور'),('button','دخول')]),
      'product':('بطاقة منتج',<(String,String)>[('image',''),('heading','اسم المنتج'),('text','وصف المنتج والسعر'),('button','أضف إلى السلة')]),
      'navigation':('شريط تنقل سفلي',<(String,String)>[('nav','الرئيسية|بحث|المفضلة|حسابي')]),
      'profile':('ترويسة ملف شخصي',<(String,String)>[('heading','مرحباً، أحمد'),('text','مصمم واجهات ومطور تطبيقات'),('button','تعديل الملف')]),
      'search':('نموذج بحث',<(String,String)>[('heading','اعثر على ما تبحث عنه'),('input','ابحث عن منتج أو خدمة'),('button','بحث')]),
      'checkout':('نموذج إتمام الطلب',<(String,String)>[('heading','إتمام الطلب'),('input','الاسم الكامل'),('input','رقم الهاتف'),('input','عنوان التوصيل'),('button','تأكيد الطلب')]),
      'contact':('نموذج تواصل',<(String,String)>[('heading','تواصل معنا'),('input','الاسم'),('input','البريد الإلكتروني'),('input','رسالتك'),('button','إرسال الرسالة')]),
      'empty':('حالة فارغة',<(String,String)>[('icon',''),('heading','لا توجد بيانات بعد'),('text','ستظهر العناصر هنا عند إضافتها.'),('button','إضافة عنصر')]),
      'stats':('بطاقات إحصائية',<(String,String)>[('heading','ملخص الأداء'),('card','إجمالي المبيعات · 12,450'),('card','الطلبات الجديدة · 28'),('card','العملاء · 164')]),
    };
    final template=templates[key]??templates['profile']!;
    _snapshot();
    final parent=_addModel('column',template.$1);
    parent.padding=14;
    parent.spacing=10;
    for(final spec in template.$2){
      final child=_addModel(spec.$1,spec.$2);
      child.padding=6;
      if(spec.$1=='image')child.height=110;
      parent.children.add(child);
    }
    setState(() { nodes.add(parent); selectedId=parent.id; selectedIds.clear(); _syncActivePage(); });
    // Newly inserted templates are appended to the canvas tree. Bring them
    // into view so users immediately see and can edit the inserted controls.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!mounted||!_canvasScrollController.hasClients)return;
      final position=_canvasScrollController.position;
      _canvasScrollController.animateTo(
        position.maxScrollExtent,
        duration:const Duration(milliseconds:220),
        curve:Curves.easeOutCubic,
      );
    });
  }
  Future<void> _showIconPicker() async {
    const choices=<String,IconData>{
      'home':Icons.home,'person':Icons.person,'search':Icons.search,'settings':Icons.settings,
      'favorite':Icons.favorite,'shopping_cart':Icons.shopping_cart,'menu':Icons.menu,'star':Icons.star,
      'email':Icons.email,'lock':Icons.lock,'visibility':Icons.visibility,'phone':Icons.phone,
      'add':Icons.add,'delete':Icons.delete,'edit':Icons.edit,'notifications':Icons.notifications,
      'camera_alt':Icons.camera_alt,'image':Icons.image,'check':Icons.check,'arrow_back':Icons.arrow_back,
      'cupertino_home':CupertinoIcons.home,'cupertino_person':CupertinoIcons.person,
      'cupertino_search':CupertinoIcons.search,'cupertino_heart':CupertinoIcons.heart,
      'cupertino_settings':CupertinoIcons.settings,
    };
    String query='';
    final chosen=await showDialog<String>(
      context:_designerPanelContext??context,
      builder:(dialogContext)=>StatefulBuilder(
        builder:(context,refresh)=>AlertDialog(
          backgroundColor:panel,
          title:const Text('الأيقونات والصور',style:TextStyle(color:Colors.white)),
          content:SizedBox(
            width:420,
            height:MediaQuery.sizeOf(context).height*.55,
            child:Column(children:[
              TextField(
                onChanged:(value)=>refresh(()=>query=value),
                style:const TextStyle(color:Colors.white),
                decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن Material أو Cupertino'),
              ),
              Expanded(child:Builder(builder:(context){
                final names=choices.keys.where((name)=>name.contains(query.toLowerCase())).toList();
                return GridView.builder(
                  gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:4),
                  itemCount:names.length,
                  itemBuilder:(context,index){
                    final name=names[index];
                    return InkWell(
                      onTap:()=>Navigator.pop(dialogContext,name),
                      child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                        Icon(choices[name],color:cyan),
                        Text(name,style:const TextStyle(color:Colors.white70,fontSize:9)),
                      ]),
                    );
                  },
                );
              })),
            ]),
          ),
          actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء'))],
        ),
      ),
    );
    if(!mounted||chosen==null||selected==null)return;
    _snapshot();
    setState((){selected!.iconName=chosen;selected!.events['__boundIcon']='true';});
  }
  Future<void> _pickImageForSelected() async {
    final node=selected;if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً.')));return;}
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final bytes=result.files.first.bytes;if(bytes==null||bytes.isEmpty||bytes.length>3*1024*1024)return;
    final ext=result.files.first.extension?.toLowerCase()??'png';final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':'png';
    _snapshot();setState(()=>node.assetImage='data:image/$mime;base64,${base64Encode(bytes)}');_syncActivePage();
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
    final libraryTemplate = VisualBuilderComponentLibrary.template(key);
    if (libraryTemplate != null) {
      _snapshot();
      final component = VisualBuilderComponentLibrary.decodeComponent(jsonEncode({
        'format': VisualBuilderComponentLibrary.format,
        'schemaVersion': VisualBuilderComponentLibrary.schemaVersion,
        'id': 'template-' + key,
        'name': libraryTemplate['title'].toString(),
        'description': libraryTemplate['description'].toString(),
        'nodes': libraryTemplate['nodes'],
        'variables': <dynamic>[],
      }));
      final instance = VisualBuilderComponentLibrary.instantiate(
        component,
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes.map((node) => _Node.fromJson(node)).toList();
      setState(() {
        nodes..clear()..addAll(imported);
        nextId = instance.nextNodeId;
        selectedId = imported.isEmpty ? null : imported.first.id;
        selectedIds.clear();
        screenTitle = libraryTemplate['title'].toString();
        _previewVariables.clear();
        _previewTextOverrides.clear();
        _previewColorOverrides.clear();
        _previewNotice = null;
      });
      _syncActivePage();
      return;
    }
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
  String _variableValue(String? name,String fallback){if(name!=null&&_previewVariables.containsKey(name))return _previewVariables[name]?.toString()??'';for(final item in variables){if(item.name==name)return item.value;}if(fallback.contains('{{'))return const VisualDataBindingResolver().interpolate(fallback,_previewDataContext);return fallback;}
  String _previewNodeText(_Node node){final key=node.sharedTextKey;if(key!=null&&key.trim().isNotEmpty&&_previewSharedState.containsKey(key)){return _previewSharedState[key]?.toString()??_variableValue(node.textVariable,node.text);}return _variableValue(node.textVariable,node.text);}
  bool _previewNodeVisible(_Node node){if(!_nodeAccessAllowed(node))return false;final key=node.sharedVisibilityKey;if(key!=null&&key.trim().isNotEmpty){final value=_previewSharedState[key];return value is bool?value:true;}return _variableVisible(node.visibilityVariable);}
  bool _previewNodeValue(_Node node){final key=node.sharedValueKey;if(key==null||key.trim().isEmpty)return false;final value=_previewSharedState[key];return value is bool?value:false;}
  bool _variableVisible(String? name){if(name==null)return true;return _variableValue(name,'false').toLowerCase()=='true';}
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('listView',Icons.list_alt,'قائمة'),('gridView',Icons.grid_view,'شبكة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('checkbox',Icons.check_box_outlined,'مربع اختيار'),('switch',Icons.toggle_on_outlined,'مفتاح تبديل'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','checkbox','switch','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','gridView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final categoryItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory));
    final normalizedQuery=_paletteSearchQuery.trim().toLowerCase();
    final visibleItems=categoryItems.where((item)=>normalizedQuery.isEmpty||
      item.$1.toLowerCase().contains(normalizedQuery)||item.$3.toLowerCase().contains(normalizedQuery)).toList();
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
    return _panel(SingleChildScrollView(
      padding:const EdgeInsets.only(bottom:72),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
       const Text('عناصر التخطيط السريعة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:4,runSpacing:4,children:[
         _paletteItem('container',Icons.crop_square,'حاوية'),
         _paletteItem('column',Icons.view_agenda,'عمود'),
         _paletteItem('row',Icons.view_week,'صف'),
       ]),
       const SizedBox(height:6),
       Row(children:[
         Expanded(child:OutlinedButton.icon(onPressed:_showIconPicker,icon:const Icon(Icons.apps,size:13),label:const Text('الأيقونات',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
         const SizedBox(width:4),
         Expanded(child:OutlinedButton.icon(onPressed:_pickImageForSelected,icon:const Icon(Icons.image_outlined,size:13),label:const Text('ربط صورة',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
       ]),
       const SizedBox(height:8),
       const Text('قوالب جاهزة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:3,runSpacing:3,children:[for(final item in const [('checkout','إتمام الطلب'),('search','نموذج بحث'),('login','نموذج تسجيل دخول'),('product','بطاقة منتج'),('navigation','شريط تنقل سفلي'),('profile','ترويسة ملف شخصي'),('contact','نموذج تواصل'),('empty','حالة فارغة'),('stats','بطاقات إحصائية')])OutlinedButton(key:ValueKey('visual_builder_template_${item.$1}'),onPressed:()=>_insertReadyTemplate(item.$1),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:5,vertical:3),visualDensity:VisualDensity.compact),child:Text(item.$2,style:const TextStyle(fontSize:9)))]),
       const SizedBox(height:6),


      const Divider(color:Colors.white12,height:10),
      Wrap(spacing:3,runSpacing:3,children:[
        Tooltip(message:'حفظ كمكوّن قابل لإعادة الاستخدام',child:OutlinedButton.icon(onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,size:13),label:const Text('حفظ مكوّن',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
        Tooltip(message:'إدراج مكوّن محفوظ',child:OutlinedButton.icon(onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,size:13),label:const Text('مكوّن محفوظ',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
      ]),
      const Divider(color:Colors.white12,height:10),
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      TextField(
        key:const ValueKey('visual_builder_palette_search'),
        onChanged:(value)=>setState(()=>_paletteSearchQuery=value),
        style:const TextStyle(color:Colors.white,fontSize:12),
        decoration:InputDecoration(
          hintText:'ابحث عن عنصر… مثل زر أو صورة',
          hintStyle:const TextStyle(color:Colors.white38,fontSize:11),
          prefixIcon:const Icon(Icons.search,color:cyan,size:18),
          suffixIcon:_paletteSearchQuery.isEmpty?null:IconButton(
            tooltip:'مسح البحث',
            onPressed:()=>setState(()=>_paletteSearchQuery=''),
            icon:const Icon(Icons.close,color:Colors.white54,size:16),
          ),
          filled:true,
          fillColor:bg,
          isDense:true,
          contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
          border:OutlineInputBorder(borderRadius:BorderRadius.circular(10),borderSide:BorderSide.none),
        ),
      ),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_palette_category_1'):null,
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
      if(visibleItems.isEmpty)
        const Padding(
          padding:EdgeInsets.symmetric(vertical:18,horizontal:8),
          child:Text('لا توجد عناصر مطابقة. جرّب كلمة بحث أخرى أو غيّر التصنيف.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:11)),
        )
      else
        Column(children:[
          for(final item in visibleItems)
            Padding(
              padding:const EdgeInsets.only(bottom:7),
              child:_paletteItem(item.$1,item.$2,item.$3),
            ),
        ]),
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
    ]),
    ));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>_walkNodes(nodes).where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}_syncActivePage();});
  }

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}_syncActivePage();});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}_syncActivePage();});
  }

  void _matchSelectedHeights(){
    // Resolve selection against the live tree immediately before mutation.
    // This avoids applying stale node references when the active page has
    // just been restored or synchronized from its persisted page snapshot.
    final selectedNodeIds=<int>{
      ...selectedIds,
      if(selectedId!=null) selectedId!,
    };
    final group=_walkNodes(nodes)
        .where((node)=>selectedNodeIds.contains(node.id))
        .toList(growable:false);
    if(group.length<2)return;
    final height=group
        .map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0))
        .reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){
      for(final node in group){
        node.height=height;
      }
    });
    // Persist a deep copy only after the live nodes have been updated.
    _syncActivePage();
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
      _syncActivePage();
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
      _syncActivePage();
    });
  }

  void _duplicateSelected(){
    final chosen=selectedIds.isNotEmpty?nodes.where((node)=>selectedIds.contains(node.id)).toList():< _Node >[];
    final siblings=selectedId==null?nodes:(_siblingsForNode(selectedId!)??nodes);
    final source=chosen.isNotEmpty?chosen:(selectedId==null?<_Node>[]:siblings.where((node)=>node.id==selectedId).toList());
    if(source.isEmpty)return;
    final lastIndex=siblings.indexWhere((node)=>node.id==source.last.id);
    if(lastIndex<0)return;
    _snapshot();
    final copies=source.map(_cloneWithFreshIds).toList();
    setState((){
      siblings.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
      _syncActivePage();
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
  Object? _evaluatePreviewExpression(String expression,Map<String,Object?> variables){
    try{
      return VisualPreviewRuntime().execute(
        [{'type':'setVariable','inputs':{'name':'__preview_value','expression':expression}}],
        initialVariables:variables,
      ).variables['__preview_value'];
    }catch(_){return expression;}
  }

  List<Map<String,dynamic>> _prepareLivePreviewBlocks(List<Map<String,dynamic>> source){
    final output=<Map<String,dynamic>>[];
    for(final raw in source){
      final block=Map<String,dynamic>.from(raw);
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      if(type=='writeAppState'){
        final key=inputs['key']?.toString().trim()??'';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']='__bisho_shared_$key'
            ..['expression']=inputs['expression']??'null';
        }
      }else if(type=='readAppState'||type=='readRouteArgument'){
        final key=inputs['key']?.toString().trim()??'';
        final variable=inputs['variable']?.toString().trim()??'value';
        final prefix=type=='readAppState'?'__bisho_shared_':'__bisho_route_';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']=variable
            ..['expression']='$prefix$key';
        }
      }else if(type=='navigate'){
        final mode=inputs['navigationMode']?.toString()??'push';
        _previewPendingNavigationMode=mode;
        if(mode=='pop')inputs['screenId']=_previewNavigationStack.isEmpty?null:_previewNavigationStack.last;
        final rawArgs=inputs['arguments'];
        if(rawArgs is Map){
          output.add({
            'type':'setVariable',
            'inputs':{
              'name':'__bisho_route_arguments',
              'expression':{'type':'literal','inputs':{'value':Map<String,dynamic>.from(rawArgs)}},
            },
          });
        }
        block['inputs']=inputs;
      }
      if(inputs['elseBlocks'] is List)inputs['elseBlocks']=_prepareLivePreviewBlocks(_asPreviewBlockList(inputs['elseBlocks']));
      block['inputs']=inputs;
      for(final key in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[key] is List)block[key]=_prepareLivePreviewBlocks(_asPreviewBlockList(block[key]));
      }
      if(block['next'] is Map)block['next']=_prepareLivePreviewBlocks([Map<String,dynamic>.from(block['next'] as Map)]).first;
      output.add(block);
    }
    return output;
  }

  List<Map<String,dynamic>> _asPreviewBlockList(Object? raw)=>raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];

  void _seedPreviewRouteFallbacks(List<Map<String,dynamic>> blocks,Map<String,Object?> initial){
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final key=inputs['key']?.toString().trim()??'';
      if(type=='readAppState'&&key.isNotEmpty){
        final name='__bisho_shared_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }else if(type=='readRouteArgument'&&key.isNotEmpty){
        final name='__bisho_route_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }
      for(final branch in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[branch] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(block[branch]),initial);
      }
      if(inputs['elseBlocks'] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(inputs['elseBlocks']),initial);
      if(block['next'] is Map)_seedPreviewRouteFallbacks([Map<String,dynamic>.from(block['next'] as Map)],initial);
    }
  }

  void _recordPreviewDebug(String category,String message,{bool error=false,String? blockType,int? elementId,Object? details}) {
    final currentPage=pages.where((page)=>page.id==activePageId).toList();
    _previewDebugLogs.insert(0,{'time':DateTime.now().toIso8601String(),'category':category,'message':message,'error':error,'screen':currentPage.isEmpty?screenTitle:currentPage.first.title,'element':elementId==null?null:'#$elementId','block':blockType,if(details!=null)'details':details});
    if(_previewDebugLogs.length>500)_previewDebugLogs.removeLast();
    if(mounted)setState((){});
  }
  void _mutatePreviewDebugValue(String scope,String key,Object? value) {
    if(!mounted)return;
    setState((){
      switch(scope){
        case 'shared':
          _previewSharedState[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'event':
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'route':
          _previewRouteArguments[key]=value;
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          _previewDataContext['__bisho_route_$key']=value;
          break;
      }
    });
    _recordPreviewDebug('State','تعديل مباشر · $scope.$key',details:jsonEncode(value));
  }
  Object? _parsePreviewDebugValue(String raw) {
    final value=raw.trim();if(value.isEmpty)return '';
    try{return jsonDecode(value);}catch(_){}
    if(value=='true')return true;if(value=='false')return false;if(value=='null')return null;
    return num.tryParse(value)??raw;
  }
  Future<void> _showLiveDebugger() async {
    if(!_livePreviewMode){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('شغّل المعاينة الحية أولاً.')));return;}
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:panel,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(20))),builder:(sheetContext)=>StatefulBuilder(builder:(context,refresh)=>SizedBox(height:MediaQuery.sizeOf(context).height*.84,child:Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
      Row(children:[const Icon(Icons.bug_report_outlined,color:cyan),const SizedBox(width:8),const Expanded(child:Text('مصحح التشغيل المباشر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900))),IconButton(tooltip:'مسح السجل',onPressed:(){setState((){_previewDebugLogs.clear();_previewApiLogs.clear();});refresh((){});},icon:const Icon(Icons.delete_sweep_outlined,color:Colors.white70)),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white70))]),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final item in const [(0,'الحالة والمتغيرات'),(1,'سجل التنفيذ'),(2,'قاعدة البيانات'),(3,'الشبكة API')])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(label:Text(item.$2),selected:_previewDebugTab==item.$1,onSelected:(_){setState(()=>_previewDebugTab=item.$1);refresh((){});},selectedColor:cyan))])),
      const Divider(color:Color(0x33475570)),
      Expanded(child:Builder(builder:(context){
        if(_previewDebugTab==0){
          Widget valueEditor(String scope,String key,Object? value){
            return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[
              Expanded(flex:4,child:Text(key,style:const TextStyle(color:Colors.white70,fontSize:11),overflow:TextOverflow.ellipsis)),
              Expanded(flex:6,child:TextFormField(
                key:ValueKey('debug_${scope}_${key}_${value}'),
                initialValue:jsonEncode(value),
                style:const TextStyle(color:Colors.white,fontSize:11),
                decoration:const InputDecoration(isDense:true,filled:true,fillColor:bg,border:OutlineInputBorder()),
                onFieldSubmitted:(raw){_mutatePreviewDebugValue(scope,key,_parsePreviewDebugValue(raw));refresh((){});},
              )),
            ]));
          }
          return ListView(children:[
            const Text('VisualAppState · تعديل فوري',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800)),
            if(_previewSharedState.isEmpty)const Text('لا توجد قيم حالة مشتركة بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewSharedState.entries)valueEditor('shared',entry.key,entry.value),
            const SizedBox(height:10),const Text('Event Variables · متغيرات الحدث',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewVariables.isEmpty)const Text('لا توجد متغيرات حدث بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewVariables.entries)valueEditor('event',entry.key,entry.value),
            const SizedBox(height:10),const Text('Route Arguments · وسائط التنقل',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewRouteArguments.isEmpty)const Text('لا توجد وسائط تنقل بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewRouteArguments.entries)valueEditor('route',entry.key,entry.value),
            const Padding(padding:EdgeInsets.only(top:8),child:Text('اكتب قيمة JSON ثم اضغط Enter لتحديث المعاينة مباشرة.',style:TextStyle(color:Colors.white38,fontSize:10))),
          ]);
        }
        if(_previewDebugTab==1){
          final logs=_previewDebugLogs.where((e)=>_previewDebugFilter=='All'||(_previewDebugFilter=='Errors'&&e['error']==true)||(_previewDebugFilter=='Network'&&e['category']=='Network')||(_previewDebugFilter=='Database'&&e['category']=='Database')).toList();
          return Column(children:[
            Wrap(spacing:4,children:[for(final filter in const ['All','Errors','Network','Database'])ChoiceChip(label:Text(filter),selected:_previewDebugFilter==filter,onSelected:(_){setState(()=>_previewDebugFilter=filter);refresh((){});})]),
            Expanded(child:logs.isEmpty?const Center(child:Text('لا توجد سجلات.',style:TextStyle(color:Colors.white54))):ListView.builder(itemCount:logs.length,itemBuilder:(context,index){final e=logs[index],failed=e['error']==true;return Container(margin:const EdgeInsets.symmetric(vertical:3),padding:const EdgeInsets.all(8),decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:failed?const Color(0x99EF4444):const Color(0x33475570))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Text(e['category'].toString(),style:TextStyle(color:failed?const Color(0xFFF87171):cyan,fontSize:10,fontWeight:FontWeight.bold)),const Spacer(),Text(e['time'].toString().substring(11,19),style:const TextStyle(color:Colors.white38,fontSize:9))]),Text(e['message'].toString(),style:TextStyle(color:failed?const Color(0xFFFCA5A5):Colors.white,fontSize:11)),Text([e['screen'],e['element'],e['block']].where((v)=>v!=null).join(' · '),style:const TextStyle(color:Colors.white38,fontSize:9)),if(e['details']!=null)Text(e['details'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9))]));})),
          ]);
        }
        if(_previewDebugTab==2){
          final engine=_previewDatabase;
          final snapshot=engine?.snapshot()??<String,List<Map<String,Object?>>>{};
          return ListView(children:[
            Row(children:[
              const Expanded(child:Text('Live DB Inspector · قاعدة بيانات المعاينة',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800))),
              IconButton(tooltip:'تحديث الجداول والسجلات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
            ]),
            const Text('المحرك الحالي محاكي SQLite داخل الذاكرة؛ يعرض سجلات عمليات المعاينة الحالية.',style:TextStyle(color:Colors.white54,fontSize:10)),
            if(_databaseSchema.tables.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد جداول. أنشئ مخطط قاعدة البيانات أولاً.',style:TextStyle(color:Colors.white54))),
            for(final definition in _databaseSchema.tables)
              Builder(builder:(_){
                final rows=snapshot[definition.name]??<Map<String,Object?>>[];
                final columns=definition.columns.map((column)=>column.name).toList();
                return ExpansionTile(
                  key:PageStorageKey<String>('debug_db_${definition.name}'),
                  title:Text(definition.name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('${rows.length} سجل · ${columns.length} عمود',style:const TextStyle(color:Colors.white54,fontSize:10)),
                  children:[
                    Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
                      onPressed:engine==null?null:(){
                        final removed=engine.clearTable(definition.name);
                        setState((){
                          _previewDataContext['database.${definition.name}.rows']=<Map<String,Object?>>[];
                          if(_previewSharedState.containsKey('database.${definition.name}.rows'))_previewSharedState['database.${definition.name}.rows']=<Map<String,Object?>>[];
                        });
                        _recordPreviewDebug('Database','Clear Table · ${definition.name}',details:'تم حذف $removed سجل من محرك المعاينة.');
                        refresh((){});
                      },
                      icon:const Icon(Icons.delete_sweep_outlined,color:Color(0xFFF87171),size:17),
                      label:const Text('تفريغ الجدول'),
                    )),
                    if(rows.isEmpty)const Padding(padding:EdgeInsets.all(10),child:Text('الجدول فارغ.',style:TextStyle(color:Colors.white38,fontSize:10))),
                    if(rows.isNotEmpty&&columns.isNotEmpty)SingleChildScrollView(
                      scrollDirection:Axis.horizontal,
                      child:DataTable(
                        headingRowHeight:36,dataRowMinHeight:32,dataRowMaxHeight:56,
                        columns:[for(final column in columns)DataColumn(label:Text(column,style:const TextStyle(color:cyan,fontSize:10)))],
                        rows:[for(final row in rows)DataRow(cells:[for(final column in columns)DataCell(ConstrainedBox(constraints:const BoxConstraints(maxWidth:180),child:Text(jsonEncode(row[column]),style:const TextStyle(color:Colors.white70,fontSize:10),overflow:TextOverflow.ellipsis)))])],
                      ),
                    ),
                  ],
                );
              }),
          ]);
        }
        return ListView(children:[
          Row(children:[
            const Expanded(child:Text('Live Network / API Inspector · سجل REST',style:TextStyle(color:cyan,fontWeight:FontWeight.w800))),
            IconButton(tooltip:'تحديث سجل الطلبات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
          ]),
          if(_previewApiLogs.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد طلبات REST منفذة في هذه المعاينة بعد.',style:TextStyle(color:Colors.white54,fontSize:11))),
          for(final e in _previewApiLogs)Container(
            margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
            decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:e['error']!=null?const Color(0x667F1D1D):const Color(0x33475570))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Wrap(spacing:8,runSpacing:4,children:[
                Text(e['method'].toString(),style:const TextStyle(color:cyan,fontWeight:FontWeight.w900,fontSize:11)),
                Text('HTTP ${e['status']}',style:TextStyle(color:e['error']!=null?const Color(0xFFF87171):const Color(0xFF10B981),fontWeight:FontWeight.bold,fontSize:11)),
                Text('${e['durationMs']??0} ms',style:const TextStyle(color:Colors.white54,fontSize:10)),
              ]),
              Text(e['name'].toString(),style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700)),
              SelectableText(e['url'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9)),
              const SizedBox(height:5),
              const Text('Response Body',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.bold)),
              SelectableText(e['response'] is String?e['response'].toString():const JsonEncoder.withIndent('  ').convert(e['response']),style:const TextStyle(color:Colors.white70,fontSize:10)),
              if(e['error']!=null&&e['error'].toString().isNotEmpty)Padding(padding:const EdgeInsets.only(top:5),child:Text('Error: ${e['error']}',style:const TextStyle(color:Color(0xFFF87171),fontSize:10))),
            ]),
          ),
        ]);
      })),
    ]))))));
  }

  Future<void> _runLiveEvent(_Node node) async {
    if(!_livePreviewMode)return;
    try{
      final initial=<String,Object?>{for(final variable in variables)variable.name:(variable.value=='true'?true:variable.value=='false'?false:num.tryParse(variable.value)??variable.value)}..addAll(_previewVariables);
      for(final entry in _previewSharedState.entries){
        initial[entry.key]=entry.value;
        initial['__bisho_shared_${entry.key}']=entry.value;
      }
      for(final entry in _previewRouteArguments.entries){
        initial['__bisho_route_${entry.key}']=entry.value;
      }
      _seedPreviewRouteFallbacks(_visualBlocks(node,'onPressed'),initial);
      _previewPendingNavigationMode=null;
      final endpoints=<String,VisualMockEndpoint>{for(final endpoint in _mockEndpoints)endpoint.id:endpoint};
      _recordPreviewDebug('Trace','بدء onPressed',elementId:node.id,blockType:'event');
      final execution=await VisualMockApiAstExecutor().execute(
        _prepareLivePreviewBlocks(_visualBlocks(node,'onPressed')),
        endpoints:endpoints,
        onTrace:(block,step)=>_recordPreviewDebug('Trace','الخطوة $step · ${block['type']??'unknown'} · ${block['id']??'بدون معرّف'}',elementId:node.id,blockType:block['type']?.toString()),
        onError:(block,step,error)=>_recordPreviewDebug('Errors','فشل تنفيذ الخطوة $step · ${block['type']??'unknown'} · ${error.toString()}',error:true,elementId:node.id,blockType:block['type']?.toString(),details:'Block ID: ${block['id']??'unknown'} · Inputs: ${jsonEncode(block['inputs']??{})}'),
        onExternalOperation:(type,inputs,values)=>_executePreviewExternalOperation(type,inputs,values),
        initialVariables:initial,
        onState:(endpointId,response){
          if(!mounted)return;
          setState((){
            _lastMockApiResult=response;
            if(response.state==VisualMockApiState.loading){
              _previewNotice='جار تحميل بيانات '+endpointId+'...';
            }else if(response.isSuccess){
              if(response.data is Map)_previewDataContext.addAll(Map<String,Object?>.from(response.data as Map));
              _previewNotice='نجح الطلب '+response.statusCode.toString()+' · '+endpointId;
            }else{
              _previewNotice='خطأ '+response.statusCode.toString()+': '+(response.errorMessage??'');
            }
          });
        },
      );
      if(!mounted)return;
      final result=execution.runtimeResult;
      final sharedUpdates=<String,Object?>{};
      for(final entry in result.variables.entries){
        if(entry.key.startsWith('__bisho_shared_'))sharedUpdates[entry.key.substring('__bisho_shared_'.length)]=entry.value;
      }
      final rawRouteArguments=result.variables['__bisho_route_arguments'];
      final nextRouteArguments=<String,Object?>{};
      if(rawRouteArguments is Map){
        for(final entry in rawRouteArguments.entries){
          final value=entry.value;
          if(value is Map&&value[r'$state'] is String){
            final key=value[r'$state'].toString();
            nextRouteArguments[entry.key.toString()]=result.variables['__bisho_shared_$key']??sharedUpdates[key]??_previewSharedState[key];
          }else if(value is Map&&value[r'$expression'] is String){
            nextRouteArguments[entry.key.toString()]=_evaluatePreviewExpression(value[r'$expression'].toString(),result.variables);
          }else{
            nextRouteArguments[entry.key.toString()]=value;
          }
        }
      }
      final cleanVariables=<String,Object?>{
        for(final entry in result.variables.entries)
          if(!entry.key.startsWith('__bisho_')&&entry.key!='__bisho_route_arguments')entry.key:entry.value,
      };
      setState((){
        _previewVariables..clear()..addAll(cleanVariables)..addAll(nextRouteArguments);
        _previewSharedState.addAll(sharedUpdates);
        _previewDataContext..addAll(cleanVariables)..addAll(sharedUpdates)..addAll(nextRouteArguments);
        if(rawRouteArguments is Map)_previewRouteArguments..clear()..addAll(nextRouteArguments);
        _previewTextOverrides.addAll(result.textUpdates);
        _previewColorOverrides.addAll(result.colorUpdates);
        if(execution.apiResults.isEmpty){
          _previewNotice=result.messages.isEmpty?'تم تنفيذ '+result.steps.toString()+' خطوة آمنة.':result.messages.join(' · ');
        }else if(result.messages.isNotEmpty){
          _previewNotice=result.messages.join(' · ');
        }
      });
      _recordPreviewDebug('Trace','اكتمل الحدث · ${result.steps} خطوة',elementId:node.id,blockType:'event');
      _enforceCurrentPreviewRoute();
      final target=result.navigationTarget;
      if(target!=null&&pages.any((page)=>page.id==target)){
        switch(_previewPendingNavigationMode){
          case 'push':_previewNavigationStack.add(activePageId);break;
          case 'replace':break;
          case 'clearStack':_previewNavigationStack.clear();break;
          case 'pop':if(_previewNavigationStack.isNotEmpty)_previewNavigationStack.removeLast();break;
        }
        _openPage(target);
      }
    }catch(error){_recordPreviewDebug('Errors','تعذر تنفيذ المعاينة: '+error.toString(),error:true,elementId:node.id,blockType:'event');if(mounted)setState(()=>_previewNotice='تعذر تنفيذ المعاينة: '+error.toString());}
  }
  Future<void> _loadMockEndpoints() async {
    try {
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString('visual_builder_mock_endpoints_v1');      if(raw==null||raw.isEmpty)return;
      final decoded=jsonDecode(raw);
      if(decoded is! List)return;
      final loaded=decoded.whereType<Map>().map((item)=>VisualMockEndpoint.fromJson(Map<String,dynamic>.from(item))).toList();      if(mounted)setState((){_mockEndpoints..clear()..addAll(loaded);});    } catch (_) {}
  }

  Future<void> _persistMockEndpoint(VisualMockEndpoint endpoint) async {
    final prefs=await SharedPreferences.getInstance();
    final updated=<VisualMockEndpoint>[..._mockEndpoints.where((item)=>item.id!=endpoint.id),endpoint];
    await prefs.setString('visual_builder_mock_endpoints_v1',jsonEncode(updated.map((item)=>item.toJson()).toList()));
    if(mounted)setState((){_mockEndpoints..clear()..addAll(updated);});
  }

  List<_Node> _buildBoundListChildren(_Node listNode) {
    final items=const VisualDataBindingResolver().expandList(_previewDataContext,listNode.text).take(50).toList();
    final result=< _Node >[];
    for(var itemIndex=0;itemIndex<items.length;itemIndex++){
      var sequence=0;
      _Node clone(_Node source){        final id=-((listNode.id.abs()+1)*100000+(itemIndex+1)*1000+(sequence++));
        final copy=_Node(id,source.kind,
          const VisualDataBindingResolver().interpolate(source.text,_previewDataContext,scope:{'item':items[itemIndex]}),
          color:source.color,background:source.background,size:source.size,padding:source.padding,
          radius:source.radius,height:source.height,width:source.width,spacing:source.spacing,
          marginHorizontal:source.marginHorizontal,alignment:source.alignment,fontFamily:source.fontFamily,          children:source.children.map(clone).toList(),events:Map<String,String>.from(source.events));
        copy.textVariable=null;copy.visibilityVariable=source.visibilityVariable;
        copy.assetImage=source.assetImage;copy.iconName=source.iconName;
        return copy;
      }
      for(final template in listNode.children){result.add(clone(template));}
    }
    return result;
  }

  Future<void> _showDataApiWorkbench() async {
    final id=TextEditingController(text:_mockEndpoints.isEmpty?'users':_mockEndpoints.first.id);
    final name=TextEditingController(text:_mockEndpoints.isEmpty?'مستخدمون':_mockEndpoints.first.name);
    final path=TextEditingController(text:_mockEndpoints.isEmpty?'/users':_mockEndpoints.first.path);
    final delay=TextEditingController(text:_mockEndpoints.isEmpty?'300':_mockEndpoints.first.delayMs.toString());
    final json=TextEditingController(text:_mockEndpoints.isEmpty?'{"user":{"name":"سارة","email":"sara@example.com"},"products":[{"name":"قلم","price":5},{"name":"دفتر","price":12}]}':_mockEndpoints.first.successJson);
    final error=TextEditingController(text:_mockEndpoints.isEmpty?'تعذر تحميل البيانات':_mockEndpoints.first.errorMessage);
    final binding=TextEditingController(text:'user.name');
    var errorStatus=500;
    try {
      await showDialog<void>(context:_designerPanelContext??context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
        backgroundColor:panel,
        title:const Text('محاكي API وربط البيانات',style:TextStyle(color:Colors.white)),
        content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('محاكاة محلية بالكامل — لا يوجد اتصال إنترنت.',style:TextStyle(color:Colors.white70)),
          if(_mockEndpoints.isNotEmpty)Wrap(spacing:6,children:_mockEndpoints.map((endpoint)=>ActionChip(label:Text(endpoint.name),onPressed:(){refresh((){id.text=endpoint.id;name.text=endpoint.name;path.text=endpoint.path;delay.text=endpoint.delayMs.toString();json.text=endpoint.successJson;error.text=endpoint.errorMessage;errorStatus=endpoint.errorStatus;});})).toList()),
          TextField(controller:id,decoration:const InputDecoration(labelText:'معرف نقطة الاتصال')),
          TextField(controller:name,decoration:const InputDecoration(labelText:'الاسم')),
          TextField(controller:path,decoration:const InputDecoration(labelText:'المسار المحلي مثل /users')),
          TextField(controller:delay,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'تأخير التحميل (ms)')),
          TextField(controller:json,maxLines:4,decoration:const InputDecoration(labelText:'Success 200 · JSON')),
          Align(alignment:AlignmentDirectional.centerStart,child:Wrap(spacing:8,children:[ChoiceChip(label:const Text('400'),selected:errorStatus==400,onSelected:(_)=>refresh(()=>errorStatus=400)),ChoiceChip(label:const Text('500'),selected:errorStatus==500,onSelected:(_)=>refresh(()=>errorStatus=500))])),
          TextField(controller:error,decoration:const InputDecoration(labelText:'رسالة الخطأ')),
          const Divider(height:22),
          const Text('ربط العنصر المحدد بمسار JSON',style:TextStyle(color:Colors.white)),
          TextField(controller:binding,decoration:const InputDecoration(labelText:'user.name أو products أو user.avatar')),
          Wrap(spacing:6,children:[
            TextButton(key:const ValueKey('visual_bind_selected_text'),onPressed:selected==null?null:(){
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState(()=>selected!.text='{{'+pathValue+'}}');_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط النص')),
            TextButton(key:const ValueKey('visual_bind_selected_image'),onPressed:selected==null?null:(){
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState(()=>selected!.text='{{'+pathValue+'}}');_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط رابط الصورة')),
            TextButton(key:const ValueKey('visual_bind_selected_list'),onPressed:selected==null?null:(){
              final node=selected!;
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState((){
                if(!const {'listView','gridView'}.contains(node.kind))node.kind='listView';node.text='{{'+pathValue+'}}';
                if(node.children.isEmpty)node.children.add(_Node(nextId++,'text','{{item.name}}'));
              });_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط قائمة')),
          ]),
          Wrap(spacing:6,children:[
            FilledButton(key:const ValueKey('visual_mock_api_save_endpoint'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                await _persistMockEndpoint(endpoint);
                if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content:Text('تم حفظ نقطة الاتصال محلياً.')));
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('تعذر الحفظ: '+e.toString())));}            },child:const Text('حفظ')),
            OutlinedButton(key:const ValueKey('visual_mock_api_test_success'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                final result=await VisualMockApiSimulator().execute(endpoint,succeed:true,onLoading:(value){if(mounted){setState(()=>_lastMockApiResult=value);refresh((){});}});
                if(!mounted)return;
                setState((){
                  _lastMockApiResult=result;
                  if(result.data is Map)_previewDataContext.addAll(Map<String,Object?>.from(result.data as Map));
                  _previewNotice='نجح Mock API: '+result.statusCode.toString();
                });
                refresh((){});
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('خطأ المحاكاة: '+e.toString())));}
            },child:const Text('اختبار نجاح')),
            OutlinedButton(key:const ValueKey('visual_mock_api_test_error'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                final result=await VisualMockApiSimulator().execute(endpoint,succeed:false,onLoading:(value){if(mounted){setState(()=>_lastMockApiResult=value);refresh((){});}});
                if(!mounted)return;
                setState(()=>_lastMockApiResult=result);
                refresh((){});
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('خطأ المحاكاة: '+e.toString())));}
            },child:const Text('اختبار خطأ')),
          ]),
          if(_lastMockApiResult!=null)Text(
            _lastMockApiResult!.state==VisualMockApiState.loading?'Loading...':
            _lastMockApiResult!.isSuccess?'Success '+_lastMockApiResult!.statusCode.toString():
            'Error '+_lastMockApiResult!.statusCode.toString()+': '+(_lastMockApiResult!.errorMessage??''),
            style:const TextStyle(color:Color(0xFF10B981)),
          ),
          const Text('استخدم {{user.name}} للنصوص و{{products}} للقوائم. أضف كتلة Mock API إلى حدث الزر لتشغيل فروع AST.',style:TextStyle(color:Colors.white54,fontSize:11)),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      )));
    }finally{
      // showDialog completes when pop starts; let the reverse transition detach
      // its TextFields before disposing their controllers.
      await Future<void>.delayed(const Duration(milliseconds:300));
      id.dispose();name.dispose();path.dispose();delay.dispose();json.dispose();error.dispose();binding.dispose();
    }
  }

  void _updateSmartGuides(Offset globalPosition){
    final object=_canvasSurfaceKey.currentContext?.findRenderObject();if(object is! RenderBox||!object.hasSize)return;
    final local=object.globalToLocal(globalPosition),size=object.size;final xs=<double>[],ys=<double>[];final cx=size.width/2,cy=size.height/2;
    if((local.dx-cx).abs()<9)xs.add(cx);if((local.dy-cy).abs()<9)ys.add(cy);
    for(final entry in _nodeGuideKeys.entries){if(entry.key==_draggingGuideNodeId)continue;final target=entry.value.currentContext?.findRenderObject();if(target is! RenderBox||!target.hasSize)continue;final origin=object.globalToLocal(target.localToGlobal(Offset.zero));final center=origin+Offset(target.size.width/2,target.size.height/2);final xCandidates=<double>[origin.dx,center.dx,origin.dx+target.size.width];final yCandidates=<double>[origin.dy,center.dy,origin.dy+target.size.height];for(final x in xCandidates){if((local.dx-x).abs()<8)xs.add(x);}for(final y in yCandidates){if((local.dy-y).abs()<8)ys.add(y);}}
    final nextX=xs.toSet().toList()..sort(),nextY=ys.toSet().toList()..sort();if(mounted&&(nextX.toString()!=_smartGuideXs.toString()||nextY.toString()!=_smartGuideYs.toString()))setState((){_smartGuideXs=nextX;_smartGuideYs=nextY;});
  }
  void _clearSmartGuides(){if(mounted)setState((){_smartGuideXs=<double>[];_smartGuideYs=<double>[];_draggingGuideNodeId=null;});}

  Widget _previewTreeNode(_Node n,{int? index,bool root=false}){

    final active=n.id==selectedId||selectedIds.contains(n.id);
    final c=Color(n.color);
    Widget content;
    if(const {'column','row','container','card','listView','gridView','drawer','expanded','padding','center'}.contains(n.kind)){
      final children=(n.kind=='listView'||n.kind=='gridView')&&n.text.contains('{{')?_buildBoundListChildren(n):n.children;
      final empty=children.isEmpty;
      final rendered=empty
        ? <Widget>[Container(
            constraints:const BoxConstraints(minHeight:54,minWidth:70),
            alignment:Alignment.center,
            decoration:BoxDecoration(border:Border.all(color:const Color(0xFF60A5FA)),borderRadius:BorderRadius.circular(7),color:const Color(0xFFEFF6FF)),
            child:Text(n.kind=='drawer'?'قائمة جانبية':'أفلت عنصراً هنا',style:const TextStyle(color:Color(0xFF2563EB),fontSize:10)),
          )]
        : children.map((child)=>_previewNestedDropTarget(child,children)).toList();
      if(n.text.trim().isNotEmpty){
        rendered.insert(0,Padding(
          padding:const EdgeInsets.only(bottom:4),
          child:Text(
            _previewNodeText(n),
            style:TextStyle(color:Color(n.color),fontSize:n.size,fontWeight:FontWeight.w700,fontFamily:n.fontFamily),
          ),
        ));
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
              : n.kind=='gridView'
                ? GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,children:rendered)
                : n.height>0&&const {'container','card','drawer'}.contains(n.kind)
                ? SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered))
                : Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered);
            return SizedBox(
              width:n.width>0?n.width:null,
              child:AnimatedContainer(
              duration:const Duration(milliseconds:120),
              constraints:const BoxConstraints(minHeight:64,minWidth:84),
              padding:EdgeInsets.all(n.padding),
              alignment:n.kind=='center'?Alignment.center:null,
              decoration:BoxDecoration(
                color:n.kind=='container'||n.kind=='card'||n.kind=='drawer'?Color(n.background):const Color(0xFFF8FAFC),
                border:Border.all(color:border,width:isHovering?2.5:1),
                borderRadius:BorderRadius.circular(n.radius),
                boxShadow:isHovering?const [BoxShadow(color:Color(0x553B82F6),blurRadius:9,spreadRadius:1)]:const [],
              ),
              child:child,
              ),
            );
          },
        ),
      );
    }else{
      switch(n.kind){
        case 'heading':content=Text(_previewTextOverrides[n.id]??_previewNodeText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:Color(_previewColorOverrides[n.id]??n.color),fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'text':content=Text(_previewTextOverrides[n.id]??_previewNodeText(n),style:TextStyle(fontSize:n.size,color:Color(_previewColorOverrides[n.id]??n.color),height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'button':content=FilledButton(onPressed:()=>_livePreviewMode?_runLiveEvent(n):n.actionTargetPageId==null?null:_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),visualDensity:VisualDensity.compact,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_previewNodeText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'image':{
          final source=_previewNodeText(n);
          final isDataImage=source.startsWith('data:image/');
          final boundRemote=n.text.contains('{{')&&source.startsWith('http');
          final isLocalFile=source.isNotEmpty&&!isDataImage&&!source.startsWith('http://')&&!source.startsWith('https://')&&!boundRemote;
          final double imageHeight=n.height==0?160.0:n.height;
          content=ClipRRect(
            borderRadius:BorderRadius.circular(n.radius),
            child:isDataImage
              ?Image.memory(base64Decode(source.substring(source.indexOf(',')+1)),height:imageHeight,width:double.infinity,fit:BoxFit.cover)
              :boundRemote
                ?const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))
                :isLocalFile
                  ?Image.file(File(source),height:imageHeight,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35))))
                  :Image.network(source,height:imageHeight,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))),
          );
          break;
        }
        case 'card':content=Container(padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:Color(_previewColorOverrides[n.id]??n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(_previewNodeText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'nav':content=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
        case 'checkbox':{final key=n.sharedValueKey?.trim()??'';content=CheckboxListTile(value:_previewNodeValue(n),onChanged:!_livePreviewMode||key.isEmpty?null:(value){if(value!=null)setState(()=>_previewSharedState[key]=value);},title:Text(n.text));break;}
        case 'switch':{final key=n.sharedValueKey?.trim()??'';content=SwitchListTile(value:_previewNodeValue(n),onChanged:!_livePreviewMode||key.isEmpty?null:(value)=>setState(()=>_previewSharedState[key]=value),title:Text(n.text));break;}
        case 'input':{final key=n.sharedValueKey?.trim()??'';content=TextField(
           enabled:true,
           onTap:()=>_selectNode(n),
           onChanged:(value){_previewTextOverrides[n.id]=value;if(_livePreviewMode&&key.isNotEmpty)setState(()=>_previewSharedState[key]=value);},
           decoration:InputDecoration(isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:8),hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))),
         );break;}
case 'icon':content=Icon(_iconData(n.iconName),color:c,size:32);break;
        case 'divider':content=const Divider();break;
        default:content=SizedBox(height:n.height>0?n.height:18);
      }
    }
    if(n.events['__boundIcon']=='true')content=Row(mainAxisSize:MainAxisSize.min,children:[Icon(_iconData(n.iconName),color:c,size:20),const SizedBox(width:5),Flexible(child:content)]);
    if(n.assetImage!=null){final imageBytes=base64Decode(n.assetImage!.split(',').last);content=Stack(alignment:Alignment.center,children:[Positioned.fill(child:Image.memory(imageBytes,fit:BoxFit.cover)),content]);}
    return Visibility(visible:_previewNodeVisible(n),child:Draggable<int>(
      data:n.id,
      maxSimultaneousDrags:_livePreviewMode?0:1,
      onDragStarted:()=>setState(()=>_draggingGuideNodeId=n.id),
      onDragUpdate:(details)=>_updateSmartGuides(details.globalPosition),
      onDragEnd:(_)=>_clearSmartGuides(),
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
        onLongPress:_livePreviewMode?null:()=>_toggleGroupNode(n),
        onDoubleTap:_livePreviewMode?null:()=>_editInlineText(n),
        onTap:_livePreviewMode?null:()=>_selectNode(n),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(active&&root)_canvasContextPill(n),
          Container(
            key:_nodeGuideKeys.putIfAbsent(n.id,()=>GlobalKey()),
            margin:EdgeInsets.symmetric(vertical:n.spacing,horizontal:n.marginHorizontal),
            padding:EdgeInsets.all(active?3:1),
            decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:active?1.5:0),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),
            child:CustomPaint(
              foregroundPainter:_showLayoutBounds&&const {'container','row','column','padding','center','expanded','card','nav'}.contains(n.kind)?const _DashedBorderPainter(Color(0xFF38BDF8)):null,
              child:root
                ? Row(children:[
                    Expanded(child:Padding(
                      padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container','padding','center','expanded'}.contains(n.kind)?0:n.padding),
                      child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:content)),
                    )),
                    if(index!=null)ReorderableDragStartListener(index:index,child:Tooltip(message:'اسحب لإعادة الترتيب',child:Icon(Icons.drag_indicator,color:active?violet:Colors.blueGrey,size:16))),
                  ])
                : Padding(padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container','padding','center','expanded'}.contains(n.kind)?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:null,height:n.height>0?n.height:null,child:content))),
            ),
          ),
        ]),
      ),
    ));
  }
  void _handleCanvasMenuAction(String action){
    if(action.startsWith('template:')){_applyTemplate(action.substring(9));return;}
    if(action.startsWith('target:')){final value=int.tryParse(action.substring(7));if(value!=null)setState(()=>target=value.clamp(0,5));return;}
    if(action.startsWith('palette:')){_applyPalette(action.substring(8));return;}
    switch(action){
      case 'rename':_rename();break;
      case 'deletePage':_deletePage();break;
      case 'importImage':_pickImage();break;
      case 'sketch':_openSketchImporter();break;
      case 'duplicate':_duplicateSelected();break;
      case 'saveWidget':_saveAsCustomWidget();break;
      case 'loadWidget':_loadCustomWidget();break;
      case 'designReport':_showDesignReport();break;
      case 'database':_openDatabaseDesigner();break;
      case 'saveDesign':_saveDesign();break;
      case 'restoreDesign':_loadDesign();break;
      case 'export':_showGeneratedCode();break;
    }
  }
  Widget _canvas({bool showSavedComponentActions=true})=>DragTarget<String>(key:const ValueKey('visual_builder_canvas_surface'),onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(mainAxisSize:MainAxisSize.max,children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:[
      const Icon(Icons.phone_iphone,color:cyan,size:16),const SizedBox(width:6),
      SizedBox(width:84,child:Text(_livePreviewMode?'وضع التشغيل':'المعاينة الفورية',key:const ValueKey('visual_builder_canvas_title'),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_livePreviewMode?const Color(0xFF10B981):Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
      IconButton(key:const ValueKey('visual_builder_live_preview_toggle'),tooltip:_livePreviewMode?'إيقاف المعاينة':'تشغيل المعاينة الحية',onPressed:(){if(_livePreviewMode){setState(()=>_livePreviewMode=false);}else{setState(()=>_livePreviewMode=true);unawaited(_restorePreviewPageAccess());}},icon:Icon(_livePreviewMode?Icons.edit_outlined:Icons.play_circle_fill,color:_livePreviewMode?const Color(0xFF10B981):cyan,size:18)),
      if(_livePreviewMode)IconButton(key:const ValueKey('visual_builder_live_debugger'),tooltip:'مصحح التشغيل المباشر',onPressed:_showLiveDebugger,icon:const Icon(Icons.bug_report_outlined,color:Color(0xFF10B981),size:18)),
      PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
      IconButton(key:const ValueKey('visual_builder_screen_access'),tooltip:'حماية الشاشة والصلاحيات',onPressed:_editActivePageAccess,icon:const Icon(Icons.admin_panel_settings_outlined,color:cyan,size:17)),
      if(showSavedComponentActions)IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan,size:17)),
      if(!widget.embedded&&showSavedComponentActions)IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan,size:17)),
      IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan,size:17)),
      IconButton(key:const ValueKey('visual_builder_create_page'),tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:17)),
      IconButton(key:const ValueKey('visual_builder_route_parameters'),tooltip:'تعريف معاملات الشاشة المستقبِلة',onPressed:_editActivePageRouteParameters,icon:const Icon(Icons.input_rounded,color:cyan,size:17)),
      PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan,size:17),onSelected:_applyTemplate,itemBuilder:(_)=>const [
        PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),
        PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),
        PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),
        PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),
        PopupMenuItem(value:'profile',child:Text('ملف شخصي')),
        PopupMenuItem(value:'products',child:Text('قائمة منتجات')),
        PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),
        PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),
        PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات')),
      ]),
      DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:10),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Compose'))],onChanged:(value)=>setState(()=>target=value??target)),
    ]))),
    if(!_livePreviewMode)_canvasMicroToolbar(),
    if(_livePreviewMode)Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:3),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_previewNotice??'وضع التشغيل: الأزرار تنفذ أحداث AST وتحدّث الحالة.',style:const TextStyle(color:Color(0xFF10B981),fontSize:9),maxLines:2,overflow:TextOverflow.ellipsis),if(_previewActionLog.isNotEmpty)SizedBox(height:22,child:ListView(scrollDirection:Axis.horizontal,children:[for(final item in _previewActionLog.take(8))Padding(padding:const EdgeInsetsDirectional.only(end:8),child:Chip(label:Text(item,style:const TextStyle(fontSize:8)),visualDensity:VisualDensity.compact,backgroundColor:const Color(0xFF26334D)))])),if(_previewVariables.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final entry in _previewVariables.entries)Padding(padding:const EdgeInsetsDirectional.only(end:8),child:Text('${entry.key} = ${entry.value}',style:const TextStyle(color:Colors.white70,fontSize:9)))]))])),
    Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:2),child:Row(children:[Expanded(child:Text(screenTitle,style:const TextStyle(color:Colors.white54,fontSize:9))),Text('${devicePreset==0?360:devicePreset==1?412:768}px',style:const TextStyle(color:cyan,fontSize:9))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?360.0:devicePreset==1?412.0:768.0;final availableWidth=(box.maxWidth-22).clamp(1.0,desiredWidth).toDouble();final w=tablet?(box.maxWidth-16).clamp(1.0,768.0).toDouble():availableWidth;final h=(box.maxHeight-(tablet?8:12)).clamp(1.0,900.0);return Center(child:Transform.scale(scale:_canvasZoom,child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(key:_canvasSurfaceKey,color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const SizedBox(width:4),Expanded(child:Text(screenTitle,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:9,color:Colors.blueGrey)))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(8,4,8,6),
        // Keep the small visual tree eagerly mounted so off-screen phone
        // widgets remain discoverable and selectable; scrolling stays bounded.
        cacheExtent:8000,
        key:const ValueKey('visual_builder_canvas_nodes'),
        scrollController:_canvasScrollController,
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
      ))) ]),
      Positioned.fill(child:IgnorePointer(child:CustomPaint(key:const ValueKey('visual_builder_smart_guides_layer'),painter:_SmartGuidePainter(_smartGuideXs,_smartGuideYs)))),
    ])))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9))),if(selectedIds.length>1&&!_splitShowInspector)Padding(padding:const EdgeInsets.only(bottom:5),child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',key:const ValueKey('visual_builder_group_selection_status'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(key:ValueKey('visual_builder_slider_$label'),value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change,onChangeEnd:(_)=>_syncActivePage())]);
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

  Widget _properties({bool showInspectorNavigation=true,bool scrollable=false,bool showNodeActions=true}){final n=selected;final content=Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),if(showNodeActions&&n!=null&&const {'column','row','container','card','listView','drawer'}.contains(n.kind))IconButton(tooltip:'إضافة عنصر داخل الحاوية',onPressed:()=>_chooseNestedChild(n.id),icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),if(showNodeActions)IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),if(showNodeActions)IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),if(showNodeActions)IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),if(showInspectorNavigation&&_mobileInspectorTab==0)Padding(padding:const EdgeInsets.only(top:4,bottom:6),child:Row(children:[Expanded(child:TextButton(key:const ValueKey('visual_builder_properties_navigation_tab_0'),onPressed:()=>setState(()=>_mobileInspectorTab=0),child:const Text('الخصائص',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_1'),onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),child:const Text('الطبقات',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_2'),onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(_findNodeById(selectedId??n!.id)??n!)),child:const Text('الأحداث',style:TextStyle(fontSize:9))))])),
    if(selectedIds.length>1)Padding(padding:const EdgeInsets.only(bottom:6),child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',key:const ValueKey('visual_builder_group_selection_status'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9))),
    if(n==null)const Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11)))
    else ListView(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);_syncActivePage();},onEditingComplete:(){_editingNodeId=null;_syncActivePage();},onFieldSubmitted:(_){_editingNodeId=null;_syncActivePage();}),Row(children:[Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.textVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('ربط النص بمتغير'),items:[const DropdownMenuItem<String?>(value:null,child:Text('نص ثابت')),for(final variable in variables.where((item)=>item.type=='String'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.textVariable=value);})),const SizedBox(width:8),Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.visibilityVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('الظهور'),items:[const DropdownMenuItem<String?>(value:null,child:Text('ظاهر دائماً')),for(final variable in variables.where((item)=>item.type=='bool'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.visibilityVariable=value);} ))]),const SizedBox(height:8),
       const Divider(color:Colors.white12,height:18),
       const Text('الصلاحيات والرؤية',style:TextStyle(color:cyan,fontSize:11,fontWeight:FontWeight.w800)),
       DropdownButtonFormField<String>(
         key:ValueKey('visual_builder_widget_auth_visibility_${n.id}'),
         value:n.authVisibility,
         isExpanded:true,
         dropdownColor:panel,
         decoration:const InputDecoration(labelText:'من يمكنه رؤية العنصر؟'),
         selectedItemBuilder:(context)=>const [
           Text('الجميع',maxLines:1,overflow:TextOverflow.ellipsis),
           Text('المسجلون فقط',maxLines:1,overflow:TextOverflow.ellipsis),
           Text('الزوار فقط',maxLines:1,overflow:TextOverflow.ellipsis),
         ],
         items:const [
           DropdownMenuItem(value:'all',child:Text('الجميع',maxLines:1,overflow:TextOverflow.ellipsis)),
           DropdownMenuItem(value:'loggedIn',child:Text('المستخدمون المسجلون فقط',maxLines:1,overflow:TextOverflow.ellipsis)),
           DropdownMenuItem(value:'guests',child:Text('الزوار فقط',maxLines:1,overflow:TextOverflow.ellipsis)),
         ],
         onChanged:(value){if(value==null)return;_snapshot();setState(()=>n.authVisibility=value);_syncActivePage();},
       ),
       TextFormField(
         key:ValueKey('visual_builder_widget_allowed_roles_${n.id}'),
         initialValue:n.allowedRoles,
         style:const TextStyle(color:Colors.white,fontSize:11),
         decoration:const InputDecoration(labelText:'الأدوار المسموح لها (افصل بفاصلة)',hintText:'admin, moderator · فارغ للجميع'),
         onChanged:(value){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}n.allowedRoles=value;_syncActivePage();},
         onEditingComplete:()=>_syncActivePage(),
       ),
       if(const {'heading','text','button','card','image'}.contains(n.kind))TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_text_key'),initialValue:n.sharedTextKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح النص من الحالة المشتركة',hintText:'مثلاً cartTitle',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedTextKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_visibility_key'),initialValue:n.sharedVisibilityKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح الظهور من الحالة المشتركة',hintText:'مثلاً isVisible',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedVisibilityKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       if(const {'checkbox','switch','input'}.contains(n.kind))TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_value_key'),initialValue:n.sharedValueKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح القيمة المشتركة',hintText:'مثلاً isLoggedIn',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedValueKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       _slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),_slider('الهامش الأفقي',n.marginHorizontal,0,32,(v)=>setState(()=>n.marginHorizontal=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(const {'button','card','container'}.contains(n.kind))... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v){_snapshot();setState(()=>n.background=v);},n.background)]])
  ]);return _panel(scrollable?ListView(shrinkWrap:true,children:[content]):content);}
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
    final convert=await showDialog<bool>(context:_designerPanelContext??context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.of(ctx).pop(true),child:const Text('استخراج النصوص OCR'))],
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
      'textVariable':node.textVariable,
      'visibilityVariable':node.visibilityVariable,
      'assetImage':node.assetImage,
      'iconName':node.iconName,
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
          // Normalize every legacy branch key before AST parsing. Invalid
          // structures propagate to _saveDesign instead of being dropped.
          blocks.add(VisualBuilderEventCodec.legacyBlockToAst(raw));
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
      // Raw Dart entered in the legacy code field is encoded as a dedicated
      // callFunction source record. A real visual callFunction has name and
      // arguments instead; treating every callFunction as source used to
      // silently erase those visual actions on save/restore.
      final sourceBlocks=event.blocks.where((block)=>
        block.type==VisualAstBlockType.callFunction &&
        block.inputs['source'] is String &&
        block.inputs['language']=='dart',
      ).toList();
      if(sourceBlocks.isNotEmpty){
        events[event.name]=sourceBlocks.first.inputs['source'] as String;
      }
      final visualBlocks=event.blocks.where((block)=>!sourceBlocks.contains(block)).toList();
      if(visualBlocks.isNotEmpty){
        events['__visualBlocks_${event.name}']=jsonEncode(
          visualBlocks.map(VisualBuilderEventCodec.astBlockToLegacyJson).toList(),
        );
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
    late final VisualBuilderAst ast;
    try {
      ast = _buildAstDocument();
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ الأحداث دون فقدان بيانات: ${error.message}')),
        );
      }
      return;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تجهيز التصميم للحفظ: $error')),
        );
      }
      return;
    }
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
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList(),'routeParameters':p.routeParameters}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.map((item)=>item.toJson()).toList(),
      'databaseSchema':_databaseSchema.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content:Text('تم حفظ التصميم محلياً على الجهاز.'),
      behavior:SnackBarBehavior.floating,
      margin:EdgeInsets.fromLTRB(12,0,12,64),
      duration:Duration(seconds:2),
    ));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      if(data['databaseSchema'] is Map){final schema=VisualDatabaseSchema.fromJson(Map<String,Object?>.from(data['databaseSchema'] as Map));await _saveDatabaseSchema(schema);}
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
        final savedParameterPages=(data['pages'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        savedPages = ast.screens.map((page) {
          final pageId=int.tryParse(page.id)??0;
          final legacy=savedParameterPages.firstWhere((item)=>(item['id'] as num?)?.toInt()==pageId,orElse:()=> <String,dynamic>{});
          final parameters=(legacy['routeParameters'] as List?)?.whereType<Map>().map((item)=>Map<String,String>.from(item.map((key,value)=>MapEntry(key.toString(),value.toString())))).toList()??<Map<String,String>>[];
          return _BuilderPage(pageId,page.name,page.nodes.map((node)=>_Node.fromJson(_fromAstNode(node))).toList(),routeParameters:parameters);
        }).toList();
        saved = savedPages.first.nodes.map((node) => node.copy()).toList();
      } else {
        // Backward compatibility with drafts saved before the AST format.
        saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
        savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList(),routeParameters:((p['routeParameters'] as List?)??const []).whereType<Map>().map((item)=>Map<String,String>.from(item.map((key,value)=>MapEntry(key.toString(),value.toString())))).toList());}).toList()??<_BuilderPage>[];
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

  List<_Node> _selectedComponentRoots() {
    final wanted = selectedIds.isNotEmpty
        ? Set<int>.from(selectedIds)
        : (selectedId == null ? <int>{} : <int>{selectedId!});
    if (wanted.isEmpty) return <_Node>[];
    _Node? prune(_Node node) {
      if (wanted.contains(node.id)) return node.copy();
      final nested = node.children.map(prune).whereType<_Node>().toList();
      if (nested.isEmpty) return null;
      final copy = node.copy();
      copy.children..clear()..addAll(nested);
      return copy;
    }
    return nodes.map(prune).whereType<_Node>().toList();
  }

  Future<void> _saveAsCustomWidget() async {
    final chosen = _selectedComponentRoots();
    if (chosen.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حدد عنصراً أو مجموعة عناصر أولاً.')),
      );
      return;
    }
    final name = await _requestText(
      title: 'حفظ كمكوّن مخصص بصيغة JSON',
      initialValue: '',
      label: 'اسم المكوّن',
      hint: 'بطاقة المنتج أو الشريط العلوي',
      confirmLabel: 'حفظ',
    );
    if (!mounted || name == null || name.trim().isEmpty) return;
    try {
      final encoded = VisualBuilderComponentLibrary.encodeComponent(
        name: name,
        nodes: chosen.map((node) => node.toJson()).toList(),
        variables: variables.map((item) => item.toJson()).toList(),
        description: 'Reusable Bisho Visual Designer component',
      );
      final prefs = await SharedPreferences.getInstance();
      final all = VisualBuilderComponentLibrary.readStored(
        prefs.getString(VisualBuilderComponentLibrary.storageKey),
        legacyJson: prefs.getString(VisualBuilderComponentLibrary.legacyStorageKey),
      );
      all.add(VisualBuilderComponentLibrary.decodeComponent(encoded));
      await prefs.setString(
        VisualBuilderComponentLibrary.storageKey,
        VisualBuilderComponentLibrary.writeStored(all),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ "$name" كملف مكوّن JSON مستقل.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ المكوّن: $error')),
        );
      }
    }
  }

  Future<void> _loadCustomWidget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = VisualBuilderComponentLibrary.readStored(
        prefs.getString(VisualBuilderComponentLibrary.storageKey),
        legacyJson: prefs.getString(VisualBuilderComponentLibrary.legacyStorageKey),
      );
      if (all.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('لم تحفظ أي مكوّن بعد.')),
          );
        }
        return;
      }
      final choice = await showDialog<int>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('مكتبة المكونات المخصصة'),
          children: [
            for (var index = 0; index < all.length; index++)
              SimpleDialogOption(
                key: ValueKey('visual_saved_component_$index'),
                onPressed: () => Navigator.pop(dialogContext, index),
                child: Text(all[index]['name']?.toString() ?? 'مكوّن محفوظ'),
              ),
          ],
        ),
      );
      if (!mounted || choice == null || choice < 0 || choice >= all.length) return;
      final instance = VisualBuilderComponentLibrary.instantiate(
        all[choice],
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes
          .map((node) => _Node.fromJson(node))
          .toList();
      _snapshot();
      setState(() {
        nodes.addAll(imported);
        nextId = instance.nextNodeId;
        for (final raw in instance.variables) {
          final variable = _VisualVariable.fromJson(raw);
          if (!variables.any((item) => item.name == variable.name)) {
            variables.add(variable);
          }
        }
        selectedId = imported.isEmpty ? selectedId : imported.last.id;
        selectedIds.clear();
        _syncActivePage();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إدراج المكوّن بمعرفات جديدة وفريدة.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل المكوّن: $error')),
        );
      }
    }
  }

  Future<void> _showTemplateGallery() async {
    final templates = VisualBuilderComponentLibrary.templates;
    final selectedKey = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        final columns = width >= 760 ? 3 : 2;
        return Dialog(
          backgroundColor: panel,
          insetPadding: const EdgeInsets.all(14),
          child: SizedBox(
            width: width >= 760 ? 760 : width - 28,
            height: MediaQuery.sizeOf(dialogContext).height * .72,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(children: [
                    const Expanded(
                      child: Text(
                        'معرض القوالب الجاهزة',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close, color: Colors.white70),
                    ),
                  ]),
                  const Text(
                    'قوالب مرنة قابلة للتعديل، مع أحداث AST تعمل في المعاينة الحية.',
                    style: TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: GridView.builder(
                      key: const ValueKey('visual_template_gallery_grid'),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: columns == 3 ? 1.25 : 1.0,
                      ),
                      itemCount: templates.length,
                      itemBuilder: (context, index) {
                        final item = templates[index];
                        final key = item['key'].toString();
                        return Material(
                          color: const Color(0xFF202D43),
                          borderRadius: BorderRadius.circular(13),
                          child: InkWell(
                            key: ValueKey('visual_template_$key'),
                            borderRadius: BorderRadius.circular(13),
                            onTap: () => Navigator.pop(dialogContext, key),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.dashboard_customize_outlined, color: cyan, size: 20),
                                  const Spacer(),
                                  Text(
                                    item['title'].toString(),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    item['description'].toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white60, fontSize: 9),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || selectedKey == null) return;
    _applyTemplate(selectedKey);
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
    final result=await showDialog<List<List<Offset>>>(context:_designerPanelContext??context,builder:(dialogContext){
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
        actions:[          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],      ));
    });    if(!mounted||result==null||result.isEmpty)return;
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
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  Future<void> _showMobileDesignerPanel(String title, Widget Function() buildChild) async {
    final screenHeight=MediaQuery.sizeOf(context).height;
    final previousPanelContext=_designerPanelContext;
    final previousPanelRevision=_mobilePanelRevision;
    final wasPanelOpen=_mobileDesignerPanelOpen;
    final panelRevision=ValueNotifier<int>(0);
    _mobilePanelRevision=panelRevision;
    if(mounted)setState(()=>_mobileDesignerPanelOpen=true);
    try{
      await showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        useRootNavigator:false,
        backgroundColor:bg,
        useSafeArea:true,
        barrierColor:Colors.black54,
        builder:(sheetContext){
          _designerPanelContext=sheetContext;
          return ValueListenableBuilder<int>(
          valueListenable:panelRevision,
          builder:(context,revision,_)=>SizedBox(
            height:(screenHeight-8).clamp(300.0,screenHeight),
            child:DraggableScrollableSheet(
              expand:false,
              initialChildSize:.97,
              minChildSize:.55,
              maxChildSize:.99,
              builder:(sheetContext,scrollController)=>Padding(
                padding:const EdgeInsets.fromLTRB(10,8,10,10),
                child:Column(children:[
                  Row(children:[
                    Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:13,fontWeight:FontWeight.w800))),
                    PopupMenuButton<String>(
                      tooltip:'أدوات المصمم',
                      icon:const Icon(Icons.more_horiz,color:cyan),
                      onSelected:_handleCanvasMenuAction,
                      itemBuilder:(_)=>const [
                        PopupMenuItem(value:'rename',child:Text('إعادة تسمية الشاشة')),
                        PopupMenuItem(value:'deletePage',child:Text('حذف الشاشة الحالية')),
                        PopupMenuDivider(),
                        PopupMenuItem(value:'saveWidget',child:Text('حفظ كمكوّن قابل لإعادة الاستخدام')),
                        PopupMenuItem(value:'loadWidget',child:Text('إدراج مكوّن محفوظ')),
                        PopupMenuItem(value:'saveDesign',child:Text('حفظ التصميم')),
                        PopupMenuItem(value:'restoreDesign',child:Text('استعادة التصميم')),
                        PopupMenuItem(value:'export',child:Text('معاينة الكود')),
                      ],
                    ),
                    IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),
                    IconButton(
                      tooltip:'إغلاق اللوحة',
                      onPressed:()=>Navigator.of(sheetContext).pop(),
                      icon:const Icon(Icons.close,color:Colors.white70),
                    ),
                  ]),
                  const Divider(color:Colors.white12,height:1),
                  SizedBox(                    height:42,
                    child:ListView(scrollDirection:Axis.horizontal,children:[
                      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),
                      IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),
                      IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
                      IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
                      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
                      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
                    ]),
                  ),
                  const SizedBox(height:5),
                  Expanded(child:PrimaryScrollController(controller:scrollController,child:buildChild())),
                ]),
              ),
            ),
          ),
          );
        },
      );
    }finally{
      if(_inlineRequestCompleter!=null)_finishInlineTextRequest(null);
      _eventEditorRefresh=null;
      _designerPanelContext=previousPanelContext;
      _mobilePanelRevision=previousPanelRevision;
      panelRevision.dispose();
      if(mounted)setState(()=>_mobileDesignerPanelOpen=wasPanelOpen);
    }
  }





  String _visualBlocksKey(String eventName)=>'__visualBlocks_$eventName';
  _Node _currentVisualNode(_Node fallback)=>_findNodeById(fallback.id)??fallback;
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
    // The event sheet belongs to the currently selected canvas element.
    // Prefer that live selection after async dialogs, then fall back to the
    // originally captured id if the selection has not changed.
    var targetNode=isActive
      ? _findNodeById(nodeId)
      : _findNodeById(nodeId,page.nodes);

    // The compact inspector can outlive a canvas-tree refresh while its
    // bottom sheet remains open. If the active tree no longer contains the
    // selected node, recover the active tree from the synchronized page
    // snapshot before applying the edit; never silently discard the block.
    if(isActive&&targetNode==null){
      // Dialogs opened from the compact inspector can leave the callback with
      // an obsolete node id after a page/tree replacement. Prefer the current
      // selection when it still exists in the synchronized page snapshot.
      final recoveryId=selectedId;
      final storedNode=_findNodeById(nodeId,page.nodes);
      final selectedStoredNode=recoveryId==null?null:_findNodeById(recoveryId,page.nodes);
      final resolvedId=selectedStoredNode!=null?recoveryId:(storedNode!=null?nodeId:null);
      if(resolvedId!=null){
        nodes
          ..clear()
          ..addAll(page.nodes.map((item)=>item.copy()));
        selectedId=resolvedId;
        targetNode=_findNodeById(resolvedId);
      }
    }
    if(targetNode==null){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('تعذر حفظ الكتلة: لم يعد العنصر المستهدف موجوداً في الشاشة الحالية. أعد تحديد العنصر وحاول مجدداً.')),
      );
      return false;
    }

    final updated=_visualBlocks(targetNode,eventName)
      ..add(Map<String,dynamic>.from(block));
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(updated);

    // Active-page edits are committed to the live editor tree first, then
    // synchronized into the page snapshot. Inactive pages are updated in
    // their own stored tree. This avoids writing to a copied page node and
    // subsequently overwriting that write during export synchronization.
    if(isActive)_syncActivePage();
    setState((){});
    // The mobile editor lives in a modal route with its own subtree. Refresh
    // that route explicitly after committing so newly added blocks and their
    // branch controls appear immediately instead of waiting for a reopen.
    return true;
  }
  Future<void> _addVisualBlock(_Node node,String type,{String eventName='onPressed',VoidCallback? onCommitted,int? nestedParentIndex,String nestedBranch='children',int nestedBranchIndex=0}) async {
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
    }else if(const {'authSignUp','authSignIn','authSignOut','authResetPassword'}.contains(type)){
      if(type=='authSignOut'){
        block['inputs']=<String,dynamic>{};
      }else{
        final identity=await _requestText(title:'هوية المستخدم',initialValue:'email',label:'اسم متغير البريد/اسم المستخدم أو قيمة ثابتة',confirmLabel:'التالي');
        if(!mounted||identity==null)return;
        final secret=await _requestText(title:'كلمة المرور',initialValue:'password',label:'اسم متغير كلمة المرور أو قيمة ثابتة',confirmLabel:'التالي');
        if(!mounted||secret==null)return;
        final inputs=<String,dynamic>{'identity':identity.trim(),'password':secret.trim()};
        if(type=='authSignUp'){
          final name=await _requestText(title:'اسم المستخدم',initialValue:'username',label:'اسم متغير اسم المستخدم أو قيمة ثابتة',confirmLabel:'التالي');
          if(!mounted||name==null)return;
          inputs['username']=name.trim();
          inputs['role']=await _requestText(title:'دور الحساب',initialValue:'user',label:'Role مثل admin أو user',confirmLabel:'إضافة')??'user';
        }
        block['inputs']=inputs;
      }
    }else if(type=='showLocalNotification'||type=='scheduleNotification'){
      final title=await _requestText(title:'عنوان الإشعار',initialValue:'تنبيه',label:'العنوان أو اسم متغير',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final body=await _requestText(title:'محتوى الإشعار',initialValue:'لديك تحديث جديد',label:'النص أو اسم متغير',confirmLabel:'التالي');
      if(!mounted||body==null)return;
      final inputs=<String,dynamic>{'title':title.trim(),'body':body.trim()};
      final id=await _requestText(title:'معرّف الإشعار (اختياري)',initialValue:'1',label:'عدد صحيح',confirmLabel:'التالي');
      if(!mounted||id==null)return;
      if(id.trim().isNotEmpty){final parsed=int.tryParse(id.trim());if(parsed==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('المعرّف يجب أن يكون رقماً صحيحاً.')));return;}inputs['id']=parsed;}
      if(type=='scheduleNotification'){
        final delay=await _requestText(title:'مدة الجدولة',initialValue:'5',label:'عدد موجب',confirmLabel:'التالي');
        if(!mounted||delay==null||num.tryParse(delay)==null||num.parse(delay)<=0)return;
        final unit=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('وحدة المدة'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('seconds'),child:const Text('ثوانٍ')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('minutes'),child:const Text('دقائق'))]));
        if(!mounted||unit==null)return;inputs['delay']=num.parse(delay);inputs['unit']=unit;
      }
      final variable=await _requestText(title:'متغير نتيجة الإشعار',initialValue:'notificationResult',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState',initialValue:variable,label:'مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      inputs['variable']=variable.trim();inputs['stateKey']=stateKey.trim().isEmpty?variable.trim():stateKey.trim();block['inputs']=inputs;
    }else if(type=='shareText'||type=='shareFile'||type=='copyToClipboard'){
      final key=type=='shareFile'?'path':'text';
      final value=await _requestText(title:type=='shareText'?'مشاركة نص':type=='shareFile'?'مشاركة ملف':'نسخ إلى الحافظة',initialValue:type=='shareFile'?'filePath':'Hello from Bisho',label:'قيمة ثابتة أو اسم متغير',confirmLabel:'إضافة');
      if(!mounted||value==null||value.trim().isEmpty)return;block['inputs']={key:value.trim()};
    }else if(type=='vibrate'){
      final duration=await _requestText(title:'الاهتزاز',initialValue:'0',label:'المدة بالمللي ثانية؛ 0 = Medium Haptic',confirmLabel:'إضافة');
      if(!mounted||duration==null||int.tryParse(duration)==null||int.parse(duration)<0||int.parse(duration)>10000)return;block['inputs']={'durationMs':int.parse(duration)};
    }else if(type=='callPhone'){
      final phone=await _requestText(title:'اتصال هاتفي',initialValue:'+967',label:'رقم الهاتف',confirmLabel:'إضافة');
      if(!mounted||phone==null||phone.trim().isEmpty)return;block['inputs']={'phone':phone.trim()};
    }else if(type=='launchAction'){
      final action=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('الإجراء الخارجي'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('url'),child:const Text('رابط HTTPS')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('whatsapp'),child:const Text('WhatsApp')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('email'),child:const Text('بريد إلكتروني'))]));
      if(!mounted||action==null)return;
      if(action=='whatsapp'){final phone=await _requestText(title:'WhatsApp',initialValue:'9677XXXXXXXX',label:'رقم مع رمز الدولة',confirmLabel:'إضافة');if(!mounted||phone==null||phone.trim().isEmpty)return;block['inputs']={'action':action,'phone':phone.trim()};}
      else{final url=await _requestText(title:action=='email'?'البريد الإلكتروني':'فتح رابط',initialValue:action=='email'?'user@example.com':'https://example.com',label:action=='email'?'عنوان البريد':'رابط HTTPS',confirmLabel:'إضافة');if(!mounted||url==null||url.trim().isEmpty)return;block['inputs']={'action':action,'url':url.trim()};}
    }else if(type=='showDialog'){
      final title=await _requestText(title:'عنوان مربع الحوار',initialValue:'تأكيد العملية',label:'العنوان',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final message=await _requestText(title:'محتوى مربع الحوار',initialValue:'هل تريد المتابعة؟',label:'الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'title':title,'message':message};
    }else if(type=='navigate'){
      final mode=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع التنقل'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('push'),child:const Text('فتح شاشة جديدة')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('replace'),child:const Text('استبدال الشاشة الحالية')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('clearStack'),child:const Text('فتح الشاشة ومسح سجل التنقل')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('pop'),child:const Text('العودة للشاشة السابقة')),
        ],
      ));
      if(!mounted||mode==null)return;
      if(mode=='pop'){
        block['inputs']={'navigationMode':'pop'};
      }else{
        final targetPageId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('انتقال إلى شاشة'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||targetPageId==null)return;
        final rawArgs=await _requestText(title:'وسائط الشاشة',initialValue:'{}',label:'وسائط JSON: قيم ثابتة أو \$state أو \$expression',hint:r'{"productId":{"$state":"productId"}} أو {"total":{"$expression":"cartCount + 1"}}',confirmLabel:'إضافة');
        if(!mounted||rawArgs==null)return;
        Map<String,dynamic> routeArgs;
        try{
          final decoded=jsonDecode(rawArgs.trim().isEmpty?'{}':rawArgs);
          if(decoded is! Map)throw const FormatException('يجب إدخال كائن JSON.');
          routeArgs=Map<String,dynamic>.from(decoded);
        }catch(_){
          if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('وسائط الشاشة يجب أن تكون كائن JSON صالحاً.')));
          return;
        }
        block['inputs']={'screenId':targetPageId,'navigationMode':mode,'arguments':routeArgs};
      }
    }else if(type=='readRouteArgument'){
      final key=await _requestText(title:'قراءة وسيط الشاشة',initialValue:'productId',label:'مفتاح الوسيط',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'اسم المتغير المستقبِل',initialValue:'routeValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final fallback=await _requestText(title:'قيمة افتراضية (اختياري)',initialValue:'',label:'تعبير Dart يُستخدم عند غياب الوسيط',confirmLabel:'إضافة');
      if(!mounted||fallback==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'fallback':fallback.trim()};
    }else if(type=='readAppState'){
      final key=await _requestText(title:'قراءة حالة التطبيق المشتركة',initialValue:'cartCount',label:'مفتاح الحالة المشتركة',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'اسم المتغير المستقبِل',initialValue:'sharedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final fallback=await _requestText(title:'قيمة افتراضية (اختياري)',initialValue:'null',label:'تعبير Dart عند عدم وجود قيمة',confirmLabel:'إضافة');
      if(!mounted||fallback==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'fallback':fallback.trim().isEmpty?'null':fallback.trim()};
    }else if(type=='writeAppState'){
      final key=await _requestText(title:'كتابة حالة التطبيق المشتركة',initialValue:'cartCount',label:'مفتاح الحالة المشتركة',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final value=await _requestText(title:'قيمة الحالة المشتركة',initialValue:'0',label:'تعبير Dart للقيمة مثل cartCount + 1 أو "تم"',confirmLabel:'إضافة');
      if(!mounted||value==null||value.trim().isEmpty)return;
      block['inputs']={'key':key.trim(),'expression':value.trim()};

    }else if(const {'dbInsert','dbQuery','dbUpdate','dbDelete'}.contains(type)){
      final table=await _requestText(title:'عملية قاعدة البيانات',initialValue:_databaseSchema.tables.isEmpty?'products':_databaseSchema.tables.first.name,label:'اسم الجدول',confirmLabel:'التالي');
      if(!mounted||table==null||!_databaseSchema.tables.any((t)=>t.name==table.trim()))return;
      final inputs=<String,dynamic>{'table':table.trim()};
      if(type=='dbInsert'||type=='dbUpdate'){
        final values=await _requestText(title:'بيانات السجل',initialValue:'{}',label:'كائن JSON للأعمدة والقيم',confirmLabel:'التالي');
        if(!mounted||values==null)return;try{if(jsonDecode(values) is! Map)throw const FormatException();}catch(_){return;}inputs['values']=values;
      }
      if(type!='dbInsert'){
        final where=await _requestText(title:'شرط Where',initialValue:'{}',label:'كائن JSON للتصفية',confirmLabel:'التالي');
        if(!mounted||where==null)return;try{if(jsonDecode(where) is! Map)throw const FormatException();}catch(_){return;}inputs['where']=where;
      }
      if(type=='dbQuery'){final order=await _requestText(title:'ترتيب النتائج',initialValue:'id',label:'عمود الترتيب (اختياري)',confirmLabel:'التالي');if(!mounted||order==null)return;inputs['orderBy']=order.trim();final direction=await _requestText(title:'اتجاه الترتيب',initialValue:'asc',label:'اكتب asc تصاعدي أو desc تنازلي',confirmLabel:'إضافة');if(!mounted||direction==null)return;final normalizedDirection=direction.trim().toLowerCase();if(!const {'asc','desc'}.contains(normalizedDirection))return;inputs['descending']=normalizedDirection=='desc';}
      final variable=await _requestText(title:'متغير نتيجة العملية',initialValue:type=='dbQuery'?'records':'affectedRows',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;inputs['variable']=variable.trim();
      final stateKey=await _requestText(title:'ربط نتائج الجدول بالحالة المشتركة',initialValue:table.trim(),label:'مفتاح القائمة في VisualAppState (اختياري)',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      if(stateKey.trim().isNotEmpty)inputs['stateKey']=stateKey.trim();
      block['inputs']=inputs;
    }else if(type=='saveLocal'){
      final key=await _requestText(title:'حفظ إعداد محلي',initialValue:'app_language',label:'مفتاح التخزين الدائم',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final value=await _requestText(title:'قيمة الإعداد',initialValue:'ar',label:'القيمة المراد حفظها',confirmLabel:'التالي');
      if(!mounted||value==null)return;
      final valueType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع القيمة'),
        children:[for(final option in const [('string','نص'),('int','عدد صحيح'),('double','عدد عشري'),('bool','منطقي')])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.$1),child:Text(option.$2))],
      ));
      if(!mounted||valueType==null)return;
      block['inputs']={'key':key.trim(),'value':value,'valueType':valueType};
    }else if(type=='readLocal'){
      final key=await _requestText(title:'قراءة إعداد محلي',initialValue:'app_language',label:'مفتاح التخزين الدائم',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'متغير القيمة المسترجعة',initialValue:'savedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final valueType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع القيمة المخزنة'),
        children:[for(final option in const [('string','نص'),('int','عدد صحيح'),('double','عدد عشري'),('bool','منطقي'),('auto','تلقائي')])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.$1),child:Text(option.$2))],
      ));
      if(!mounted||valueType==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'valueType':valueType};
    }else if(type=='setVariable'){
      final name=await _requestText(title:'إنشاء متغير',initialValue:'counter',label:'اسم المتغير',confirmLabel:'التالي');
      if(!mounted||name==null||name.isEmpty)return;
      final expression=await _requestText(title:'قيمة المتغير',initialValue:'0',label:'قيمة Dart أو نص',confirmLabel:'إضافة');
      if(!mounted||expression==null)return;
      block['inputs']={'name':name,'expression':expression,'state':variables.any((item)=>item.name==name)};
    }else if(type=='ifElse'){
      final conditionType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('compare'),child:const Text('مقارنة قيمتين')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('logical'),child:const Text('شرط منطقي AND / OR')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('literal'),child:const Text('شرط مباشر true / false')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('expression'),child:const Text('تعبير منطقي مباشر')),
        ],
      ));
      if(!mounted||conditionType==null)return;
      Map<String,dynamic> condition;
      if(conditionType=='compare'){
        final left=await _requestText(title:'القيمة الأولى',initialValue:'counter',label:'تعبير Dart',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('عامل المقارنة'),
          children:[for(final op in const ['==','!=','>','<','>=','<='])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(op),child:Text(op))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'القيمة الثانية',initialValue:'0',label:'تعبير Dart',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'compare','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='logical'){
        final left=await _requestText(title:'الشرط الأول',initialValue:'isLoggedIn',label:'تعبير Dart منطقي',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('العامل المنطقي'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('&&'),child:const Text('AND · &&')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('||'),child:const Text('OR · ||'))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'الشرط الثاني',initialValue:'hasPermission',label:'تعبير Dart منطقي',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'logical','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='literal'){
        final value=await showDialog<bool>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('قيمة الشرط'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(true),child:const Text('صحيح · true')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('خطأ · false'))],
        ));
        if(!mounted||value==null)return;
        condition={'id':'${block['id']}-condition','type':'literal','inputs':{'value':value}};
      }else{
        final expression=await _requestText(title:'التعبير المنطقي',initialValue:'isLoggedIn && hasPermission',label:'تعبير Dart يُرجع bool',confirmLabel:'إضافة الشرط');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'condition','inputs':{'expression':expression}};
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
    }else if(type=='for'){
      final initializer=await _requestText(title:'تهيئة حلقة For',initialValue:'var i = 0',label:'تعريف المتغير',confirmLabel:'التالي');
      if(!mounted||initializer==null||initializer.trim().isEmpty)return;
      final condition=await _requestText(title:'شرط حلقة For',initialValue:'i < 10',label:'شرط الاستمرار',confirmLabel:'التالي');
      if(!mounted||condition==null||condition.trim().isEmpty)return;
      final update=await _requestText(title:'تحديث حلقة For',initialValue:'i++',label:'تعبير التحديث',confirmLabel:'إضافة');
      if(!mounted||update==null||update.trim().isEmpty)return;
      block['inputs']={'initializer':initializer,'condition':condition,'update':update};
    }else if(type=='while'){
      final condition=await _requestText(title:'شرط حلقة While',initialValue:'isRunning',label:'تعبير منطقي Dart',confirmLabel:'إضافة');
      if(!mounted||condition==null||condition.trim().isEmpty)return;
      block['inputs']={'condition':condition};
    }else if(type=='forEach'){
      final item=await _requestText(title:'متغير ForEach',initialValue:'item',label:'اسم متغير العنصر',confirmLabel:'التالي');
      if(!mounted||item==null||item.trim().isEmpty)return;
      final iterable=await _requestText(title:'قائمة ForEach',initialValue:'items',label:'تعبير Iterable Dart',confirmLabel:'إضافة');
      if(!mounted||iterable==null||iterable.trim().isEmpty)return;
      block['inputs']={'item':item.trim(),'iterable':iterable};
    }else if(type=='tryCatch'){
      final errorVariable=await _requestText(title:'معالجة الأخطاء',initialValue:'error',label:'اسم متغير الخطأ',confirmLabel:'إضافة');
      if(!mounted||errorVariable==null||errorVariable.trim().isEmpty)return;
      block['inputs']={'errorVariable':errorVariable.trim()};
      block['children']=<Map<String,dynamic>>[];
      block['catchBlocks']=<Map<String,dynamic>>[];
    }else if(type=='extractJsonField'){
      final sourceVariable=await _requestText(title:'مصدر JSON',initialValue:'apiResponse',label:'اسم متغير الاستجابة أو المصدر',confirmLabel:'التالي');
      if(!mounted||sourceVariable==null||sourceVariable.trim().isEmpty)return;
      final path=await _requestText(title:'مسار JSON',initialValue:'data.user.name',label:'مثال: data.user.name أو items[0].price أو results',confirmLabel:'التالي');
      if(!mounted||path==null||path.trim().isEmpty)return;
      final variable=await _requestText(title:'متغير النتيجة',initialValue:'extractedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final stateKey=await _requestText(title:'حفظ في VisualAppState',initialValue:variable.trim(),label:'مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null||stateKey.trim().isEmpty)return;
      block['type']='extractJsonField';
      block['inputs']={'sourceVariable':sourceVariable.trim(),'path':path.trim(),'variable':variable.trim(),'stateKey':stateKey.trim()};
    }else if(type=='callApi'){
      if(_apiEndpoints.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أنشئ REST Endpoint أولاً من زر السحابة في شريط المصمم.')));
        return;
      }
      final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر REST Endpoint'),
        children:_apiEndpoints.map((endpoint)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(endpoint.id),
          child:Text(endpoint.name+' · '+endpoint.method+' '+endpoint.url),
        )).toList(),
      ));
      if(!mounted||endpointId==null)return;
      final resultVariable=await _requestText(title:'متغير بيانات الاستجابة',initialValue:'apiResponse',label:'اسم متغير JSON (Map/List)',confirmLabel:'التالي');
      if(!mounted||resultVariable==null||resultVariable.trim().isEmpty)return;
      final loadingKey=await _requestText(title:'حالة التحميل',initialValue:'isLoading',label:'مفتاح VisualAppState',confirmLabel:'التالي');
      if(!mounted||loadingKey==null||loadingKey.trim().isEmpty)return;
      final responseKey=await _requestText(title:'بيانات الاستجابة',initialValue:resultVariable.trim(),label:'مفتاح VisualAppState',confirmLabel:'التالي');
      if(!mounted||responseKey==null||responseKey.trim().isEmpty)return;
      final errorKey=await _requestText(title:'رسالة الخطأ',initialValue:'apiError',label:'مفتاح VisualAppState',confirmLabel:'إضافة');
      if(!mounted||errorKey==null||errorKey.trim().isEmpty)return;
      block['type']='callApi';
      final configuredEndpoint=_apiEndpoints.firstWhere((item)=>item.id==endpointId);
      block['inputs']={'endpointId':endpointId,'method':configuredEndpoint.method,'url':configuredEndpoint.url,'headers':configuredEndpoint.headersJson,'body':configuredEndpoint.bodyJson,'contentType':configuredEndpoint.contentType,'multipartJson':configuredEndpoint.multipartJson,'timeoutSeconds':configuredEndpoint.timeoutSeconds,'responseVariable':resultVariable.trim(),'loadingStateKey':loadingKey.trim(),'responseStateKey':responseKey.trim(),'errorStateKey':errorKey.trim(),'statusStateKey':'apiStatus'};
      block['successChildren']=<Map<String,dynamic>>[];
      block['errorChildren']=<Map<String,dynamic>>[];
    }else if(type=='mockApiRequest'){
      if(_mockEndpoints.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أنشئ نقطة اتصال وهمية أولاً من أداة API أعلى المصمم.')));
        return;
      }
      final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر Mock Endpoint'),
        children:_mockEndpoints.map((endpoint)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(endpoint.id),
          child:Text(endpoint.name+' · '+endpoint.method+' '+endpoint.path),
        )).toList(),
      ));
      if(!mounted||endpointId==null)return;
      final endpoint=_mockEndpoints.firstWhere((item)=>item.id==endpointId);
      final resultVariable=await _requestText(title:'متغير الاستجابة',initialValue:'apiResponse',label:'اسم متغير JSON',confirmLabel:'التالي');
      if(!mounted||resultVariable==null||resultVariable.trim().isEmpty)return;
      final errorVariable=await _requestText(title:'متغير الخطأ',initialValue:'apiError',label:'اسم متغير رسالة الخطأ',confirmLabel:'إضافة');
      if(!mounted||errorVariable==null||errorVariable.trim().isEmpty)return;
      final state=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('حالة الاستجابة في المعاينة'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('success'),child:const Text('Success 200')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('error'),child:const Text('Error')),
        ],
      ));
      if(!mounted||state==null)return;
      block['type']='await';
      block['inputs']={'endpointId':endpointId,'endpointName':endpoint.name,'expression':'Future<void>.value()','resultVariable':resultVariable.trim(),'errorVariable':errorVariable.trim(),'mockState':state};
      block['loadingBlocks']=[{'id':block['id'].toString()+'-loading','type':'showMessage','inputs':{'message':'جار تحميل البيانات...'}}];
      block['successBlocks']=<Map<String,dynamic>>[];
      block['errorBlocks']=<Map<String,dynamic>>[];
    }else if(type=='await'){
      final expression=await _requestText(title:'انتظار Async / Await',initialValue:'Future<void>.delayed(const Duration(milliseconds: 300))',label:'تعبير Dart قابل للانتظار',confirmLabel:'إضافة');
      if(!mounted||expression==null||expression.trim().isEmpty)return;
      block['inputs']={'expression':expression};
    }else if(type=='break'||type=='continue'){
      block['inputs']=<String,dynamic>{};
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
      final method=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('طريقة الطلب'),
        children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item),child:Text(item))],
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
      final targetId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر العنصر المستهدف'),
        children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList(),
      ));
      if(!mounted||targetId==null)return;
      if(type=='setText'){
        final value=await _requestText(title:'تغيير نص العنصر',initialValue:'نص جديد',label:'النص الجديد',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'targetNodeId':targetId,'text':value};
      }else{
        final property=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع اللون'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('text'),child:const Text('لون النص'))],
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
    }else if(type=='pickImage'||type=='capturePhoto'){
      final variable=await _requestText(title:type=='capturePhoto'?'التقاط صورة بالكاميرا':'اختيار صورة من المعرض',initialValue:type=='capturePhoto'?'capturedPhotoPath':'selectedImagePath',label:'اسم متغير مسار الصورة',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState (اختياري)',initialValue:variable,label:'اسم مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      block['inputs']={'source':type=='capturePhoto'?'camera':'gallery','variable':variable,'stateKey':stateKey.trim().isEmpty?variable:stateKey.trim()};
    }else if(type=='getCurrentLocation'){
      final variable=await _requestText(title:'جلب الموقع الحالي',initialValue:'currentLocation',label:'اسم متغير كائن الموقع',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState',initialValue:variable,label:'اسم مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      block['inputs']={'variable':variable,'stateKey':stateKey.trim().isEmpty?variable:stateKey.trim()};
    }else if(type=='openMapCoordinates'){
      final latitude=await _requestText(title:'فتح الموقع في الخرائط',initialValue:'12.7855',label:'Latitude',confirmLabel:'التالي');
      if(!mounted||latitude==null)return;
      final longitude=await _requestText(title:'إحداثيات الخرائط',initialValue:'45.0187',label:'Longitude',confirmLabel:'إضافة');
      if(!mounted||longitude==null)return;
      block['inputs']={'latitude':latitude,'longitude':longitude};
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
      final emailNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل البريد الإلكتروني'),
        children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||emailNodeId==null)return;
      final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
      final passwordNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل كلمة المرور'),
        children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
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
    if(nestedParentIndex!=null){
      if(!mounted||activePageId!=pageId||!pages.any((page)=>page.id==pageId))return;
      _snapshot();
      final currentNode=_findNodeById(nodeId);
      if(currentNode==null){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('تعذر إضافة الإجراء المتداخل: لم يعد العنصر المستهدف موجوداً في الشاشة الحالية.')),
        );
        return;
      }
      final blocks=_visualBlocks(currentNode,targetEvent);
      if(nestedParentIndex<0||nestedParentIndex>=blocks.length)return;
      final root=Map<String,dynamic>.from(blocks[nestedParentIndex]);
      final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
      final elseIfBranches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      dynamic raw;
      if(nestedBranch=='else'){raw=inputs['elseBlocks'];}
      else if(nestedBranch=='catch'){raw=root['catchBlocks'];}
      else if(nestedBranch=='loading'){raw=root['loadingBlocks'];}
      else if(nestedBranch=='success'){raw=root['successBlocks'];}
      else if(nestedBranch=='error'){raw=root['errorBlocks'];}
      else if(nestedBranch=='elseIf'){
        if(nestedBranchIndex<0||nestedBranchIndex>=elseIfBranches.length)return;
        raw=elseIfBranches[nestedBranchIndex]['children'];
      }else{raw=root['children'];}
      final nested=raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];
      nested.add(_cloneVisualBlock(block));
      if(nestedBranch=='else'){inputs['elseBlocks']=nested;root['inputs']=inputs;}
      else if(nestedBranch=='catch'){root['catchBlocks']=nested;}
      else if(nestedBranch=='loading'){root['loadingBlocks']=nested;}
      else if(nestedBranch=='success'){root['successBlocks']=nested;}
      else if(nestedBranch=='error'){root['errorBlocks']=nested;}
      else if(nestedBranch=='elseIf'){elseIfBranches[nestedBranchIndex]['children']=nested;root['elseIf']=elseIfBranches;}
      else{root['children']=nested;}
      blocks[nestedParentIndex]=root;
      currentNode.events[_visualBlocksKey(targetEvent)]=jsonEncode(blocks);
      _syncActivePage();
      setState((){});
      onCommitted?.call();
      return;
    }
    final committed=_commitVisualBlock(
      pageId:pageId,
      nodeId:nodeId,
      eventName:targetEvent,
      block:block,
    );
    if(committed)onCommitted?.call();
  }
  Future<void> _editVisualBlock(_Node node,int index,{String eventName='onPressed',Map<String,dynamic>? blockOverride,ValueChanged<Map<String,dynamic>>? onBlockSaved}) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockOverride==null&&(index<0||index>=blocks.length))return;
    final original=Map<String,dynamic>.from(blockOverride??blocks[index]);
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
      case 'readRouteArgument':
        final key=await ask('تعديل مفتاح الوسيط','مفتاح routeArgs','key',fallback:'productId');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final variable=await ask('تعديل المتغير المستقبِل','اسم متغير Dart','variable',fallback:'routeValue');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        final fallback=await ask('تعديل القيمة الافتراضية','تعبير Dart اختياري','fallback');
        if(!mounted||fallback==null)return;
        inputs['key']=key.trim();inputs['variable']=variable.trim();inputs['fallback']=fallback.trim();
        break;
      case 'readAppState':
        final key=await ask('تعديل مفتاح الحالة المشتركة','مفتاح VisualAppState','key',fallback:'cartCount');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final variable=await ask('تعديل المتغير المستقبِل','اسم متغير Dart','variable',fallback:'sharedValue');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        final fallback=await ask('تعديل القيمة الافتراضية','تعبير Dart عند غياب القيمة','fallback',fallback:'null');
        if(!mounted||fallback==null)return;
        inputs['key']=key.trim();inputs['variable']=variable.trim();inputs['fallback']=fallback.trim().isEmpty?'null':fallback.trim();
        break;
      case 'writeAppState':
        final key=await ask('تعديل مفتاح الحالة المشتركة','مفتاح VisualAppState','key',fallback:'cartCount');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final value=await ask('تعديل قيمة الحالة المشتركة','تعبير Dart للقيمة','expression',fallback:'0');
        if(!mounted||value==null||value.trim().isEmpty)return;
        inputs['key']=key.trim();inputs['expression']=value.trim();
        break;
      case 'setVariable':
        final name=await ask('تعديل المتغير','اسم المتغير','name',fallback:'counter');
        if(!mounted||name==null||name.isEmpty)return;
        final value=await ask('تعديل القيمة','تعبير Dart','expression',fallback:'0');
        if(!mounted||value==null)return;
        inputs['name']=name;inputs['expression']=value;inputs['state']=variables.any((item)=>item.name==name);
        break;
      case 'ifElse':
        final currentCondition=Map<String,dynamic>.from((inputs['condition'] as Map?)??const {});
        final currentConditionInputs=Map<String,dynamic>.from((currentCondition['inputs'] as Map?)??const {});
        var initialCondition=currentConditionInputs['expression']?.toString()??'true';
        if(currentCondition['type']=='compare'){initialCondition='${currentConditionInputs['left']??'false'} ${currentConditionInputs['operator']??'=='} ${currentConditionInputs['right']??'false'}';}
        else if(currentCondition['type']=='logical'){initialCondition='(${currentConditionInputs['left']??'false'}) ${currentConditionInputs['operator']??'&&'} (${currentConditionInputs['right']??'false'})';}
        else if(currentCondition['type']=='literal'){initialCondition=currentConditionInputs['value']==true?'true':'false';}
        final conditionExpression=await _requestText(title:'تعديل شرط If',initialValue:initialCondition,label:'تعبير Dart يُرجع bool',confirmLabel:'حفظ الشرط');
        if(!mounted||conditionExpression==null||conditionExpression.trim().isEmpty)return;
        inputs['condition']={'id':currentCondition['id']??'condition-${original['id']}','type':'condition','inputs':{'expression':conditionExpression}};
        break;
      case 'loop':
        final rawCount=await ask('تعديل عدد التكرارات','عدد صحيح من 0 إلى 10000','count',fallback:'3');
        if(!mounted||rawCount==null)return;
        final count=int.tryParse(rawCount);
        if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}
        inputs['count']=count;
        break;
      case 'navigate':
        final currentMode=inputs['navigationMode']?.toString()??'push';
        final mode=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع التنقل'),
          children:[
            for(final option in <MapEntry<String,String>>[
              const MapEntry('push','فتح شاشة جديدة'),
              const MapEntry('replace','استبدال الشاشة الحالية'),
              const MapEntry('clearStack','فتح الشاشة ومسح سجل التنقل'),
              const MapEntry('pop','العودة للشاشة السابقة'),
            ]) SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.key),child:Text(option.value+(currentMode==option.key?' ✓':''))),
          ],
        ));
        if(!mounted||mode==null)return;
        inputs['navigationMode']=mode;
        if(mode=='pop'){
          inputs.remove('screenId');
          inputs.remove('arguments');
        }else{
          final pageId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('انتقال إلى شاشة'),children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(page.id),child:Text(page.title))).toList()));
          if(!mounted||pageId==null)return;
          final rawArgs=await _requestText(title:'وسائط الشاشة',initialValue:jsonEncode(inputs['arguments']??<String,dynamic>{}),label:'وسائط JSON: ثابتة أو \$state أو \$expression',hint:r'{"productId":{"$state":"productId"}} أو {"total":{"$expression":"cartCount + 1"}}',confirmLabel:'حفظ');
          if(!mounted||rawArgs==null)return;
          try{
            final decoded=jsonDecode(rawArgs.trim().isEmpty?'{}':rawArgs);
            if(decoded is! Map)throw const FormatException('Expected JSON object.');
            inputs['arguments']=Map<String,dynamic>.from(decoded);
          }catch(_){
            if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('وسائط الشاشة يجب أن تكون كائن JSON صالحاً.')));
            return;
          }
          inputs['screenId']=pageId;
        }
        break;
      case 'setText':
      case 'setColor':
        final targets=_walkNodes(nodes).toList();
        if(targets.isEmpty)return;
        final targetId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر العنصر المستهدف'),children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList()));
        if(!mounted||targetId==null)return;
        inputs['targetNodeId']=targetId;
        if(type=='setText'){
          final value=await ask('تعديل نص العنصر','النص الجديد','text',fallback:'نص جديد');
          if(!mounted||value==null)return;
          inputs['text']=value;
        }else{
          final property=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('نوع اللون'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('text'),child:const Text('لون النص'))]));
          if(!mounted||property==null)return;
          final color=await ask('تعديل اللون','HEX مثل #2563EB','color',fallback:'#2563EB');
          if(!mounted||color==null)return;
          inputs['property']=property;inputs['color']=color;
        }
        break;
      case 'firebaseSignIn':
        final inputNodes=_walkNodes(nodes).where((item)=>item.kind=='input').toList();
        if(inputNodes.length<2){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أضف حقلي إدخال للبريد وكلمة المرور أولاً.')));return;}
        final emailNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر حقل البريد الإلكتروني'),children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList()));
        if(!mounted||emailNodeId==null)return;
        final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
        final passwordNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر حقل كلمة المرور'),children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList()));
        if(!mounted||passwordNodeId==null)return;
        inputs['emailNodeId']=emailNodeId;inputs['passwordNodeId']=passwordNodeId;
        break;
      case 'saveLocal':
      case 'readLocal':
        final key=await ask('تعديل مفتاح التخزين','مفتاح التخزين','key',fallback:'user_value');
        if(!mounted||key==null||key.trim().isEmpty)return;
        inputs['key']=key;
        if(type=='saveLocal'){
          final value=await ask('تعديل قيمة التخزين','القيمة النصية','value',fallback:'hello');
          if(!mounted||value==null)return;
          inputs['value']=value;
        }else{
          final variable=await ask('تعديل متغير القراءة','اسم المتغير','variable',fallback:'savedValue');
          if(!mounted||variable==null||variable.trim().isEmpty)return;
          inputs['variable']=variable;
        }
        break;
      case 'for':
        final initializer=await ask('تعديل تهيئة For','تعريف المتغير','initializer',fallback:'var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('تعديل شرط For','شرط الاستمرار','condition',fallback:'i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تعديل تحديث For','تعبير التحديث','update',fallback:'i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        inputs['initializer']=initializer;inputs['condition']=condition;inputs['update']=update;
        break;
      case 'while':
        final condition=await ask('تعديل شرط While','تعبير منطقي','condition',fallback:'isRunning');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        inputs['condition']=condition;
        break;
      case 'forEach':
        final item=await ask('تعديل متغير ForEach','اسم العنصر','item',fallback:'item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('تعديل قائمة ForEach','تعبير Iterable','iterable',fallback:'items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        inputs['item']=item.trim();inputs['iterable']=iterable;
        break;
      case 'tryCatch':
        final errorName=await ask('تعديل متغير الخطأ','اسم المتغير','errorVariable',fallback:'error');
        if(!mounted||errorName==null||errorName.trim().isEmpty)return;
        inputs['errorVariable']=errorName.trim();
        break;
      case 'await':
        if(inputs.containsKey('endpointId')){
          if(_mockEndpoints.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد نقاط اتصال وهمية محفوظة.')));return;}
          final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
            title:const Text('اختيار Mock Endpoint'),
            children:_mockEndpoints.map((endpoint)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(endpoint.id),child:Text(endpoint.name+' · '+endpoint.path))).toList(),
          ));
          if(!mounted||endpointId==null)return;
          final endpoint=_mockEndpoints.firstWhere((item)=>item.id==endpointId);
          inputs['endpointId']=endpointId;inputs['endpointName']=endpoint.name;
          final state=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
            title:const Text('حالة الاستجابة'),
            children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('success'),child:const Text('Success 200')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('error'),child:const Text('Error'))],
          ));
          if(!mounted||state==null)return;
          inputs['mockState']=state;
          break;
        }
        final expression=await ask('تعديل تعبير Await','تعبير قابل للانتظار','expression',fallback:'Future<void>.value()');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        inputs['expression']=expression;
        break;
      case 'break':
      case 'continue':
        return;
      case 'httpRequest':
        final url=await ask('تعديل طلب HTTP','رابط API','url',fallback:'https://example.com/api');
        if(!mounted||url==null||url.isEmpty)return;
        final method=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('طريقة الطلب'),
          children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item),child:Text(item))],
        ));
        if(!mounted||method==null)return;
        inputs['url']=url;inputs['method']=method;
        if(method=='POST'||method=='PUT'){
          final body=await ask('تعديل جسم الطلب','JSON أو نص','body',fallback:'{}');
          if(!mounted||body==null)return;
          inputs['body']=body;
        }
        break;
      case 'showLocalNotification':
      case 'scheduleNotification':
        final title=await ask('عنوان الإشعار','عنوان أو متغير','title',fallback:'تنبيه');
        if(!mounted||title==null)return;
        final body=await ask('نص الإشعار','نص أو متغير','body',fallback:'تحديث جديد');
        if(!mounted||body==null)return;
        inputs['title']=title;inputs['body']=body;
        if(type=='scheduleNotification'){
          final delay=await ask('مدة الجدولة','عدد الثواني أو الدقائق','delay',fallback:'5');
          if(!mounted||delay==null||num.tryParse(delay)==null||num.parse(delay)<=0)return;
          inputs['delay']=num.parse(delay);
        }
        break;
      case 'shareText':
      case 'copyToClipboard':
        final textValue=await ask('النص','نص أو اسم متغير','text',fallback:'Hello');
        if(!mounted||textValue==null)return;
        inputs['text']=textValue;
        break;
      case 'shareFile':
        final path=await ask('مسار الملف','مسار أو اسم متغير','path',fallback:'filePath');
        if(!mounted||path==null)return;
        inputs['path']=path;
        break;
      case 'callPhone':
        final phone=await ask('رقم الهاتف','رقم هاتف','phone',fallback:'+967');
        if(!mounted||phone==null)return;
        inputs['phone']=phone;
        break;
      case 'launchAction':
        final url=await ask('الرابط الخارجي','https:// أو mailto:','url',fallback:'https://example.com');
        if(!mounted||url==null)return;
        inputs['url']=url;
        break;
      case 'vibrate':
        final duration=await ask('مدة الاهتزاز','0 إلى 10000 ms','durationMs',fallback:'0');
        if(!mounted||duration==null||int.tryParse(duration)==null)return;
        inputs['durationMs']=int.parse(duration);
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
      default:        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تحرير هذه الكتلة يتم بحذفها وإضافتها من جديد حالياً.')));
        return;
    }    _snapshot();
    final currentNode=_currentVisualNode(node);
    if(onBlockSaved!=null){
      onBlockSaved({...original,'inputs':inputs});      _syncActivePage();
      setState((){});
      return;
    }
    final latestBlocks=_visualBlocks(currentNode,eventName);
    if(index<0||index>=latestBlocks.length)return;
    latestBlocks[index]={...latestBlocks[index],'inputs':inputs};
    setState(()=>currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latestBlocks));
  }
  Future<void> _appendNestedLoopBlock(_Node node,int blockIndex,{String eventName='onPressed'}) async {    final rawCount=await _requestText(title:'حلقة تكرار متداخلة',initialValue:'2',label:'عدد التكرارات من 0 إلى 10000',confirmLabel:'التالي');
    if(!mounted||rawCount==null)return;
    final count=int.tryParse(rawCount);
    if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}    final message=await _requestText(title:'إجراء الحلقة المتداخلة',initialValue:'تكرار داخلي',label:'رسالة داخل الحلقة',confirmLabel:'إضافة الحلقة');
    if(!mounted||message==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    final suffix=DateTime.now().microsecondsSinceEpoch;
    children.add({'id':'nested-${root['id']}-loop-$suffix','type':'loop','inputs':{'count':count,'index':'nestedIndex_$suffix'},'children':[{'id':'nested-$suffix-message','type':'showMessage','inputs':{'message':message}}]});
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _appendNestedLoopControl(_Node node,int blockIndex,String type,{String eventName='onPressed'}) async {
    if(type!='break'&&type!='continue')return;
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    children.add({'id':'nested-${root['id']}-${type}-${DateTime.now().microsecondsSinceEpoch}','type':type,'inputs':<String,dynamic>{}});
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _appendNestedIfElseBlock(_Node node,int blockIndex,{String eventName='onPressed'}) async {
    final expression=await _requestText(title:'شرط متداخل',initialValue:'isReady',label:'تعبير Dart يُرجع bool',confirmLabel:'التالي');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    final yesMessage=await _requestText(title:'إجراء فرع نعم',initialValue:'تم تحقق الشرط المتداخل',label:'رسالة فرع If',confirmLabel:'التالي');
    if(!mounted||yesMessage==null)return;
    final noMessage=await _requestText(title:'إجراء فرع لا',initialValue:'',label:'اتركه فارغاً إذا لا تريد Else',confirmLabel:'إضافة الشرط');
    if(!mounted||noMessage==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final nestedInputs=<String,dynamic>{'condition':{'id':'nested-condition','type':'condition','inputs':{'expression':expression}}};
    final nested=<String,dynamic>{'id':'nested-${root['id']}-if-${DateTime.now().microsecondsSinceEpoch}','type':'ifElse','inputs':nestedInputs,'children':[{'id':'nested-yes','type':'showMessage','inputs':{'message':yesMessage}}]};
    if(noMessage.trim().isNotEmpty)nestedInputs['elseBlocks']=[{'id':'nested-no','type':'showMessage','inputs':{'message':noMessage}}];
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    children.add(nested);
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addVisualElseIfBranch(_Node node,int blockIndex,{String eventName='onPressed'}) async {
    final expression=await _requestText(title:'شرط فرع Else If',initialValue:'isAdmin',label:'تعبير Dart يُرجع bool',confirmLabel:'إضافة الفرع');
    if(!mounted||expression==null||expression.trim().isEmpty)return;    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({
      'id':'elseif-${root['id']}-${DateTime.now().microsecondsSinceEpoch}',
      'condition':{'id':'condition-${root['id']}-${branches.length}','type':'condition','inputs':{'expression':expression}},
      'children':<Map<String,dynamic>>[],
    });
    root['elseIf']=branches;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualElseIfBranch(_Node node,int blockIndex,int branchIndex,{String eventName='onPressed'}) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=branches.length)return;
    final branch=branches[branchIndex];
    final condition=Map<String,dynamic>.from((branch['condition'] as Map?)??const {});
    final conditionInputs=Map<String,dynamic>.from((condition['inputs'] as Map?)??const {});
    final expression=await _requestText(title:'تعديل شرط Else If',initialValue:conditionInputs['expression']?.toString()??'',label:'تعبير Dart يُرجع bool',confirmLabel:'حفظ الشرط');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final latest=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=latest.length)return;
    final latestRoot=Map<String,dynamic>.from(latest[blockIndex]);
    final latestBranches=(latestRoot['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=latestBranches.length)return;
    latestBranches[branchIndex]['condition']={'id':condition['id']??'condition-${latestRoot['id']}-$branchIndex','type':'condition','inputs':{'expression':expression}};
    latestRoot['elseIf']=latestBranches;
    latest[blockIndex]=latestRoot;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latest);
    _syncActivePage();
    setState((){});
  }

  void _removeVisualElseIfBranch(_Node node,int blockIndex,int branchIndex,{String eventName='onPressed'}) {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=branches.length)return;
    _snapshot();
    branches.removeAt(branchIndex);
    if(branches.isEmpty){root.remove('elseIf');}else{root['elseIf']=branches;}
    blocks[blockIndex]=root;
    node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _chooseNestedVisualBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
  }) async {
    const actions=<String,String>{
      'showMessage':'عرض رسالة','showDialog':'مربع حوار',
      'setVariable':'تعيين متغير','readRouteArgument':'قراءة وسيط شاشة','readAppState':'قراءة حالة مشتركة','writeAppState':'كتابة حالة مشتركة','callFunction':'استدعاء دالة',
      'navigate':'الانتقال إلى شاشة','setText':'تغيير نص عنصر',
      'setColor':'تغيير لون عنصر','httpRequest':'طلب HTTP / API',
      'mockApiRequest':'محاكاة API محلية','callApi':'استدعاء REST API فعلي','extractJsonField':'استخراج حقل JSON',
      'saveLocal':'حفظ محلي','readLocal':'قراءة محلية',
      'openUrl':'فتح رابط','showLocalNotification':'إرسال إشعار محلي','scheduleNotification':'جدولة إشعار',
      'shareText':'مشاركة نص','shareFile':'مشاركة ملف','vibrate':'اهتزاز / Haptic','callPhone':'اتصال هاتفي','launchAction':'إجراء خارجي','copyToClipboard':'نسخ إلى الحافظة',
      'pickFile':'اختيار ملف','pickImage':'اختيار صورة من المعرض',
      'capturePhoto':'التقاط صورة بالكاميرا','getCurrentLocation':'جلب الموقع الحالي',
      'openMapCoordinates':'فتح الإحداثيات في الخرائط','playAudio':'تشغيل صوت','hiveSave':'حفظ Hive','hiveRead':'قراءة Hive',
      'firebaseSignIn':'تسجيل دخول Firebase','firestoreWrite':'كتابة Firestore',
      'firestoreRead':'قراءة Firestore','await':'انتظار Async',
      'ifElse':'شرط If / Else','for':'حلقة For','while':'حلقة While',
      'forEach':'حلقة ForEach','loop':'حلقة تكرار',
      'tryCatch':'معالجة Try / Catch','break':'إيقاف الحلقة Break',
      'continue':'تخطي التكرار Continue',
    };

    // Else If uses one combined picker/editor so choosing an action never
    // removes the text field from the active dialog route.
    if(branch=='elseIf'){
      var selectedAction='showMessage';
      var message='تم تنفيذ الإجراء';
      final result=await showDialog<Map<String,String>>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(ctx,updateDialog)=>AlertDialog(
            title:const Text('إضافة إجراء لفرع Else If'),
            content:SizedBox(
              width:double.maxFinite,
              child:Column(
                mainAxisSize:MainAxisSize.min,
                crossAxisAlignment:CrossAxisAlignment.stretch,
                children:[
                  const Text('نوع الإجراء',style:TextStyle(fontWeight:FontWeight.w800)),
                  const SizedBox(height:6),
                  SizedBox(
                    height:190,
                    child:SingleChildScrollView(
                      child:Column(
                        mainAxisSize:MainAxisSize.min,
                        children:actions.entries.map((entry)=>ListTile(
                          dense:true,
                          selected:selectedAction==entry.key,
                          leading:Icon(
                            selectedAction==entry.key?Icons.radio_button_checked:Icons.radio_button_unchecked,
                            color:selectedAction==entry.key?cyan:Colors.white54,
                            size:19,
                          ),
                          title:Text(entry.value,style:TextStyle(
                            color:selectedAction==entry.key?cyan:null,
                            fontWeight:selectedAction==entry.key?FontWeight.w800:FontWeight.normal,
                          )),
                          onTap:()=>updateDialog(()=>selectedAction=entry.key),
                        )).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height:8),
                  TextFormField(
                    key:const ValueKey('visual_builder_request_text_field'),
                    initialValue:message,
                    autofocus:false,
                    onChanged:(value)=>message=value,
                    decoration:const InputDecoration(
                      labelText:'نص الرسالة',
                      hintText:'اكتب النص الذي سيظهر عند تنفيذ الفرع',
                      border:OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext).pop(),
                child:const Text('إلغاء'),
              ),
              FilledButton(
                key:const ValueKey('visual_builder_request_text_confirm'),
                onPressed:()=>Navigator.of(dialogContext).pop({
                  'type':selectedAction,
                  'message':message,
                }),
                child:const Text('إضافة الإجراء'),
              ),
            ],
          ),
        ),
      );
      if(!mounted||result==null)return;
      final selected=result['type']??'showMessage';
      if(selected!='showMessage'){
        await _addVisualBlock(
          node,selected,eventName:eventName,nestedParentIndex:blockIndex,
          nestedBranch:branch,nestedBranchIndex:branchIndex,
        );
        return;
      }

      final pageId=activePageId;
      final nodeId=node.id;
      _snapshot();
      final pageIndex=pages.indexWhere((page)=>page.id==pageId);
      if(pageIndex<0)return;
      final page=pages[pageIndex];
      final currentNode=activePageId==pageId
          ?_findNodeById(nodeId)
          :_findNodeById(nodeId,page.nodes);
      if(currentNode==null)return;
      final blocks=_visualBlocks(currentNode,eventName);
      if(blockIndex<0||blockIndex>=blocks.length)return;
      final root=Map<String,dynamic>.from(blocks[blockIndex]);
      final branches=(root['elseIf'] as List?)
          ?.whereType<Map>()
          .map((item)=>Map<String,dynamic>.from(item))
          .toList()??<Map<String,dynamic>>[];
      dynamic raw;
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
      final nested=raw is List
          ?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
          :<Map<String,dynamic>>[];
      nested.add({
        'id':'nested-${root['id']}-${DateTime.now().microsecondsSinceEpoch}',
        'type':'showMessage',
        'inputs':{'message':result['message']??''},
      });
      branches[branchIndex]['children']=nested;
      root['elseIf']=branches;
      blocks[blockIndex]=root;
      currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
      _syncActivePage();
      setState((){});
      return;
    }

    final selected=await showDialog<String>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(ctx)=>SimpleDialog(
        title:const Text('اختر إجراءً متداخلاً'),
        children:actions.entries.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(entry.key),
          child:Text(entry.value),
        )).toList(),
      ),
    );
    if(!mounted||selected==null)return;
    await _addVisualBlock(
      node,selected,eventName:eventName,nestedParentIndex:blockIndex,
      nestedBranch:branch,nestedBranchIndex:branchIndex,
    );
  }

  Future<void> _appendNestedMessageBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
  }) async {
    final message=await _requestText(
      title:branch=='else'?'إضافة إجراء لفرع لا':branch=='catch'||branch=='error'?'إضافة إجراء لمعالجة الخطأ':branch=='success'?'إضافة إجراء عند النجاح':branch=='elseIf'?'إضافة إجراء لفرع Else If':'إضافة إجراء داخل الكتلة',
      initialValue:'تم تنفيذ الإجراء',
      label:'نص الرسالة',
      confirmLabel:'إضافة الإجراء',
    );
    if(!mounted||message==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else'){raw=inputs['elseBlocks'];}
    else if(branch=='catch'){raw=root['catchBlocks'];}
    else if(branch=='loading'){raw=root['loadingBlocks'];}
    else if(branch=='success'){raw=root['successBlocks'];}
    else if(branch=='error'){raw=root['errorBlocks'];}
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    final nested=raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];
    nested.add({'id':'nested-${root['id']}-${DateTime.now().microsecondsSinceEpoch}','type':'showMessage','inputs':{'message':message}});
    if(branch=='else'){inputs['elseBlocks']=nested;root['inputs']=inputs;}
    else if(branch=='elseIf'){branches[branchIndex]['children']=nested;root['elseIf']=branches;}
    else if(branch=='catch'){root['catchBlocks']=nested;}
    else if(branch=='loading'){root['loadingBlocks']=nested;}
    else if(branch=='success'){root['successBlocks']=nested;}
    else if(branch=='error'){root['errorBlocks']=nested;}
    else{root['children']=nested;}
    // The action already captured its undo snapshot before mutation. A second
    // snapshot here records the same old state and creates a phantom undo step.
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editNestedMessageBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
    int childIndex=0,
  }) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else')raw=inputs['elseBlocks'];
    else if(branch=='catch')raw=root['catchBlocks'];
    else if(branch=='loading')raw=root['loadingBlocks'];
    else if(branch=='success')raw=root['successBlocks'];
    else if(branch=='error')raw=root['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    if(raw is! List||childIndex<0||childIndex>=raw.length||raw[childIndex] is! Map)return;
    final child=Map<String,dynamic>.from(raw[childIndex] as Map);
    final rootId=root['id']?.toString();
    final childId=child['id']?.toString();
    final pageId=activePageId;
    final nodeId=node.id;
    await _editVisualBlock(
      node,
      blockIndex,
      eventName:eventName,
      blockOverride:child,
      onBlockSaved:(updated){
        final pageIndex=pages.indexWhere((page)=>page.id==pageId);
        if(pageIndex<0)return;
        final page=pages[pageIndex];
        final currentNode=activePageId==pageId
          ?_findNodeById(nodeId)
          :_findNodeById(nodeId,page.nodes);
        if(currentNode==null)return;
        final latest=_visualBlocks(currentNode,eventName);
        final latestRootIndex=latest.indexWhere((item)=>item['id']?.toString()==rootId);
        if(latestRootIndex<0)return;
        final latestRoot=Map<String,dynamic>.from(latest[latestRootIndex]);
        final latestInputs=Map<String,dynamic>.from((latestRoot['inputs'] as Map?)??const {});
        final latestBranches=(latestRoot['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        dynamic latestRaw;
        if(branch=='else')latestRaw=latestInputs['elseBlocks'];
        else if(branch=='catch')latestRaw=latestRoot['catchBlocks'];
        else if(branch=='loading')latestRaw=latestRoot['loadingBlocks'];
        else if(branch=='success')latestRaw=latestRoot['successBlocks'];
        else if(branch=='error')latestRaw=latestRoot['errorBlocks'];
        else if(branch=='elseIf'){
          if(branchIndex<0||branchIndex>=latestBranches.length)return;
          latestRaw=latestBranches[branchIndex]['children'];
        }else{latestRaw=latestRoot['children'];}
        if(latestRaw is! List)return;
        final nested=latestRaw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
        if(nested.length!=latestRaw.length)return;
        final latestChildIndex=childId==null
            ?childIndex
            :nested.indexWhere((item)=>item['id']?.toString()==childId);
        if(latestChildIndex<0||latestChildIndex>=nested.length)return;
        nested[latestChildIndex]=updated;
        if(branch=='else'){latestInputs['elseBlocks']=nested;latestRoot['inputs']=latestInputs;}
        else if(branch=='catch'){latestRoot['catchBlocks']=nested;}
        else if(branch=='loading'){latestRoot['loadingBlocks']=nested;}
        else if(branch=='success'){latestRoot['successBlocks']=nested;}
        else if(branch=='error'){latestRoot['errorBlocks']=nested;}
        else if(branch=='elseIf'){latestBranches[branchIndex]['children']=nested;latestRoot['elseIf']=latestBranches;}
        else{latestRoot['children']=nested;}
        latest[latestRootIndex]=latestRoot;
        currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latest);
      },
    );
  }

  void _removeNestedVisualBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
    int childIndex=0,
  }) {
    // Snapshot synchronizes the active editor tree into its page. Never keep
    // block/list references acquired before that boundary: they may point at
    // the previous in-memory page copy.
    final pageId=activePageId;
    final nodeId=node.id;
    // Reject an invalid target before adding an undo entry. The preflight
    // references are read-only and are deliberately discarded after snapshot.
    final preflightBlocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=preflightBlocks.length)return;
    final preflightRoot=preflightBlocks[blockIndex];
    final preflightInputs=Map<String,dynamic>.from((preflightRoot['inputs'] as Map?)??const {});
    final preflightElseIf=(preflightRoot['elseIf'] as List?)??const [];
    dynamic preflightBranch;
    if(branch=='else')preflightBranch=preflightInputs['elseBlocks'];
    else if(branch=='catch')preflightBranch=preflightRoot['catchBlocks'];
    else if(branch=='loading')preflightBranch=preflightRoot['loadingBlocks'];
    else if(branch=='success')preflightBranch=preflightRoot['successBlocks'];
    else if(branch=='error')preflightBranch=preflightRoot['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=preflightElseIf.length)return;
      final entry=preflightElseIf[branchIndex];
      if(entry is! Map)return;
      preflightBranch=entry['children'];
    }else{preflightBranch=preflightRoot['children'];}
    if(preflightBranch is! List||childIndex<0||childIndex>=preflightBranch.length||preflightBranch[childIndex] is! Map)return;
    _snapshot();
    final pageIndex=pages.indexWhere((page)=>page.id==pageId);
    if(pageIndex<0)return;
    final page=pages[pageIndex];
    final targetNode=activePageId==pageId
        ?_findNodeById(nodeId)
        :_findNodeById(nodeId,page.nodes);
    if(targetNode==null)return;
    final blocks=_visualBlocks(targetNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else')raw=inputs['elseBlocks'];
    else if(branch=='catch')raw=root['catchBlocks'];
    else if(branch=='loading')raw=root['loadingBlocks'];
    else if(branch=='success')raw=root['successBlocks'];
    else if(branch=='error')raw=root['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    if(raw is! List||childIndex<0||childIndex>=raw.length)return;
    final nested=raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
    if(nested.length!=raw.length)return;
    nested.removeAt(childIndex);
    if(branch=='else'){
      if(nested.isEmpty){inputs.remove('elseBlocks');}else{inputs['elseBlocks']=nested;}
      root['inputs']=inputs;
    }else if(branch=='catch'){
      if(nested.isEmpty){root.remove('catchBlocks');}else{root['catchBlocks']=nested;}
    }else if(branch=='loading'){
      if(nested.isEmpty){root.remove('loadingBlocks');}else{root['loadingBlocks']=nested;}
    }else if(branch=='success'){
      if(nested.isEmpty){root.remove('successBlocks');}else{root['successBlocks']=nested;}
    }else if(branch=='error'){
      if(nested.isEmpty){root.remove('errorBlocks');}else{root['errorBlocks']=nested;}
    }else if(branch=='elseIf'){
      branches[branchIndex]['children']=nested;
      root['elseIf']=branches;
    }else{root['children']=nested;}
    blocks[blockIndex]=root;
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    if(activePageId==pageId)_syncActivePage();
    setState((){});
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


  String _eventCallback(_Node node,String eventName,{String? argument}){
    final compiled=_compileVisualBlockTree(
      _visualBlocks(node,eventName),
      validScreenIds:pages.map((page)=>page.id).toSet(),
      validNodeIds:_walkNodes(pages.expand((page)=>page.nodes)).map((item)=>item.id).toSet(),
      validVariableNames:variables.map((item)=>item.name).toSet(),
    );
    final statements=<String>[];
    final source=node.events[eventName]?.trim()??'';
    if(source.isNotEmpty)statements.add(source);
    if(compiled.code.trim().isNotEmpty)statements.add(compiled.code);
    if(statements.isNotEmpty){
      final body=statements.join(' ');
      final signature=argument==null?'()':'($argument)';
      final isAsync=compiled.isAsync||RegExp(r'\bawait\b').hasMatch(source)||RegExp(r'\bawait\b').hasMatch(compiled.code);
      return isAsync?'$signature async { $body }':'$signature { $body }';
    }
    if(eventName=='onPressed'&&node.actionTargetPageId!=null)return '() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}(appState: widget.appState)))';
    return argument==null?'() {}':'($argument) {}';
  }
  String _buttonOnPressed(_Node node)=>_eventCallback(node,'onPressed');

  Widget _draggableBlockTool(String type, Widget child) => LongPressDraggable<String>(
    key: ValueKey('visual_builder_logic_tool_$type'),
    delay:const Duration(milliseconds:200),
    data: type,
    feedback: Material(
      color: Colors.transparent,
      elevation: 8,
      child: Opacity(opacity: .88, child: child),
    ),
    childWhenDragging: Opacity(opacity: .35, child: child),
    child: child,
  );

  Widget _eventEditor(_Node node)=>StatefulBuilder(builder:(context,refresh){
      // Keep the inline request card in this route's own StatefulBuilder
      // subtree; parent-screen setState alone is not a reliable route refresh.
      _eventEditorRefresh=()=>refresh((){});
      // Resolve the current node on every local rebuild. The modal editor owns
      // its subtree, so commit completion must refresh this subtree directly.
      final editorNode=_findNodeById(selectedId??node.id)??_findNodeById(node.id)??node;
      Future<void> addBlock(String type)=>_addVisualBlock(
        editorNode,type,
        // Read the active event at the moment the user adds the block. This
        // avoids a stale StatefulBuilder closure writing Await to onPressed
        // after the dropdown has switched to onChanged.
        eventName:_activeEventName,
        onCommitted:(){
          refresh((){});
          // Keep the event tool palette at the top after insertion. Automatically
          // jumping to the last block hid the tools needed to add subsequent
          // loop/condition/async blocks on compact phone viewports.
        },
      );
      return SingleChildScrollView(
    key:const ValueKey('visual_builder_event_editor_list'),
    controller:_eventEditorScrollController,
    padding:const EdgeInsets.all(8),
    child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,
      children:[
      if(_inlineRequestCompleter!=null)_inlineTextRequestCard(),
      Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:4,children:[const Text('الحدث المستهدف',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),OutlinedButton.icon(onPressed:_showVariablesManager,icon:const Icon(Icons.data_object,size:15),label:const Text('المتغيرات والحالة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:7,vertical:3)))]),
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
      ],onChanged:(value){if(value!=null){setState(()=>_activeEventName=value);refresh((){});}}),
      const SizedBox(height:6),
      Text(_activeEventName=='onInit'?'كتل بدء الشاشة — تعمل بعد ظهور الواجهة':_activeEventName=='onDispose'?'تنظيف الشاشة — استخدم استدعاءات دوال متزامنة فقط':'كتل مرئية — تُحفظ مع الحدث وتتحول إلى كود Flutter',style:const TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
       Wrap(
         spacing:4,
         runSpacing:4,
         children:[
           for(final tool in const <(String,IconData,String)>[
             ('showMessage',Icons.message_outlined,'رسالة'),
             ('showDialog',Icons.chat_bubble_outline,'حوار'),
             ('callFunction',Icons.functions,'دالة'),
             ('navigate',Icons.navigation_outlined,'انتقال'),
             ('setVariable',Icons.data_object,'متغير'),
              ('readRouteArgument',Icons.input_rounded,'وسيط شاشة'),
              ('readAppState',Icons.cloud_download_outlined,'حالة مشتركة'),
              ('writeAppState',Icons.cloud_upload_outlined,'حفظ مشترك'),
             ('dbInsert',Icons.add_to_photos_outlined,'DB Insert'),
             ('dbQuery',Icons.table_view_outlined,'DB Query'),
             ('dbUpdate',Icons.edit_note_outlined,'DB Update'),
             ('dbDelete',Icons.delete_sweep_outlined,'DB Delete'),
             ('ifElse',Icons.call_split,'شرط'),
             ('loop',Icons.repeat,'تكرار'),
             ('for',Icons.loop,'For'),
             ('while',Icons.sync,'While'),
             ('forEach',Icons.list_alt,'ForEach'),
             ('tryCatch',Icons.bug_report_outlined,'Try/Catch'),
             ('await',Icons.hourglass_bottom,'Await'),
             ('mockApiRequest',Icons.api_outlined,'Mock API'),
             ('callApi',Icons.cloud_outlined,'Call API'),
             ('extractJsonField',Icons.data_object,'Extract JSON Field'),
             ('authSignUp',Icons.person_add_alt_1,'Auth Sign Up'),
             ('authSignIn',Icons.login,'Auth Sign In'),
             ('authSignOut',Icons.logout,'Auth Sign Out'),
             ('authResetPassword',Icons.lock_reset,'Auth Reset Password'),
             ('break',Icons.stop_circle_outlined,'Break'),
             ('continue',Icons.skip_next,'Continue'),
             ('httpRequest',Icons.cloud_outlined,'HTTP'),
             ('saveLocal',Icons.save_outlined,'حفظ'),
             ('readLocal',Icons.folder_open,'قراءة'),
             ('setText',Icons.text_fields,'تغيير نص'),
             ('setColor',Icons.palette_outlined,'تغيير لون'),
           ])
             _draggableBlockTool(
               tool.$1,
               OutlinedButton.icon(
                 onPressed:()=>addBlock(tool.$1),
                 icon:Icon(tool.$2,size:13),
                 label:Text(tool.$3,style:const TextStyle(fontSize:10)),
                 style:OutlinedButton.styleFrom(
                   foregroundColor:cyan,
                   padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),
                   minimumSize:const Size(0,30),
                   visualDensity:VisualDensity.compact,
                   tapTargetSize:MaterialTapTargetSize.shrinkWrap,
                 ),
               ),
             ),
         ],
       ),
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
      if(_activeEventName=='onPressed'||_activeEventName=='onChanged'||_activeEventName=='onInit'||_activeEventName=='onDispose') ...[
      const SizedBox(height:12),

      const SizedBox(height:8),
      const Text('التكاملات والخدمات',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('openUrl', OutlinedButton.icon(onPressed:()=>addBlock('openUrl'),icon:const Icon(Icons.open_in_new,size:16),label:const Text('رابط'))),
        _draggableBlockTool('showLocalNotification',OutlinedButton.icon(onPressed:()=>addBlock('showLocalNotification'),icon:const Icon(Icons.notifications_active_outlined,size:16),label:const Text('إشعار'))),
        _draggableBlockTool('scheduleNotification',OutlinedButton.icon(onPressed:()=>addBlock('scheduleNotification'),icon:const Icon(Icons.schedule,size:16),label:const Text('جدولة'))),
        _draggableBlockTool('shareText',OutlinedButton.icon(onPressed:()=>addBlock('shareText'),icon:const Icon(Icons.share_outlined,size:16),label:const Text('مشاركة نص'))),
        _draggableBlockTool('shareFile',OutlinedButton.icon(onPressed:()=>addBlock('shareFile'),icon:const Icon(Icons.ios_share,size:16),label:const Text('مشاركة ملف'))),
        _draggableBlockTool('vibrate',OutlinedButton.icon(onPressed:()=>addBlock('vibrate'),icon:const Icon(Icons.vibration,size:16),label:const Text('اهتزاز'))),
        _draggableBlockTool('callPhone',OutlinedButton.icon(onPressed:()=>addBlock('callPhone'),icon:const Icon(Icons.call_outlined,size:16),label:const Text('اتصال'))),
        _draggableBlockTool('launchAction',OutlinedButton.icon(onPressed:()=>addBlock('launchAction'),icon:const Icon(Icons.open_in_new_rounded,size:16),label:const Text('إجراء'))),
        _draggableBlockTool('copyToClipboard',OutlinedButton.icon(onPressed:()=>addBlock('copyToClipboard'),icon:const Icon(Icons.content_copy,size:16),label:const Text('نسخ'))),
        _draggableBlockTool('pickFile', OutlinedButton.icon(onPressed:()=>addBlock('pickFile'),icon:const Icon(Icons.attach_file,size:16),label:const Text('ملف'))),
        _draggableBlockTool('pickImage', OutlinedButton.icon(onPressed:()=>addBlock('pickImage'),icon:const Icon(Icons.photo_library_outlined,size:16),label:const Text('المعرض'))),
        _draggableBlockTool('capturePhoto', OutlinedButton.icon(onPressed:()=>addBlock('capturePhoto'),icon:const Icon(Icons.camera_alt_outlined,size:16),label:const Text('التقاط صورة'))),
        _draggableBlockTool('getCurrentLocation', OutlinedButton.icon(onPressed:()=>addBlock('getCurrentLocation'),icon:const Icon(Icons.my_location,size:16),label:const Text('GPS'))),
        _draggableBlockTool('openMapCoordinates', OutlinedButton.icon(onPressed:()=>addBlock('openMapCoordinates'),icon:const Icon(Icons.map_outlined,size:16),label:const Text('الخرائط'))),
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
        constraints:const BoxConstraints(minHeight:72),
        child:Column(
          mainAxisSize:MainAxisSize.min,
          children:[
          for(var index=0;index<_visualBlocks(editorNode,_activeEventName).length;index++)
            (() {
        final block=_visualBlocks(editorNode,_activeEventName)[index];
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        final type=block['type']?.toString()??'unknown';
        final nestedCount=(block['children'] is List?(block['children'] as List).length:0);
        final elseCount=(inputs['elseBlocks'] is List?(inputs['elseBlocks'] as List).length:0);
        final elseIfBranches=block['elseIf'] is List?(block['elseIf'] as List).whereType<Map>().toList():<Map>[];
        final catchCount=block['catchBlocks'] is List?(block['catchBlocks'] as List).length:0;
        final loadingCount=block['loadingBlocks'] is List?(block['loadingBlocks'] as List).length:0;
        final successCount=block['successBlocks'] is List?(block['successBlocks'] as List).length:0;
        final errorCount=block['errorBlocks'] is List?(block['errorBlocks'] as List).length:0;
        final nestedSummary=type=='ifElse'?' · نعم $nestedCount / لا $elseCount / Else If ${elseIfBranches.length}':type=='loop'||type=='for'||type=='while'||type=='forEach'?' · داخلها $nestedCount':type=='tryCatch'?' · Try $nestedCount / Catch $catchCount':type=='await'?' · تحميل $loadingCount / نجاح $successCount / خطأ $errorCount':'';
        final matchingPages=pages.where((item)=>item.id==(inputs['screenId'] as num?)?.toInt());
        final page=matchingPages.isEmpty?null:matchingPages.first;
        final label=switch(type){
          'showMessage'=>'رسالة: ${inputs['message']??''}',
          'showDialog'=>'حوار: ${inputs['title']??''}',
          'callFunction'=>'استدعاء: ${inputs['name']??''}',
          'navigate'=>'انتقال إلى: ${page?.title??'شاشة غير موجودة'}',
          'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
          'readRouteArgument'=>'قراءة ${inputs['key']??''} ← ${inputs['variable']??''}',
          'readAppState'=>'حالة مشتركة ${inputs['key']??''} ← ${inputs['variable']??''}',
          'writeAppState'=>'حفظ مشترك ${inputs['key']??''} = ${inputs['expression']??''}',
          'ifElse'=>'إذا ${(inputs['condition'] is Map)?(inputs['condition'] as Map)['type']??'شرط':inputs['expression']??''}',
          'loop'=>'تكرار ${inputs['count']??0} مرة',
          'for'=>'For: ${inputs['initializer']??''} · ${inputs['condition']??''}',
          'while'=>'While: ${inputs['condition']??''}',
          'forEach'=>'ForEach: ${inputs['item']??'item'} in ${inputs['iterable']??''}',
          'tryCatch'=>'معالجة الأخطاء: ${inputs['errorVariable']??'error'}',
          'await'=>inputs.containsKey('endpointId')?'Mock API: '+(inputs['endpointName']??inputs['endpointId']).toString():'انتظار: '+(inputs['expression']??'').toString(),
          'break'=>'إيقاف الحلقة Break',
          'continue'=>'تخطي التكرار Continue',
          'httpRequest'=>'طلب ${inputs['method']??'GET'}: ${inputs['url']??''}',
          'saveLocal'=>'حفظ: ${inputs['key']??''}',
          'readLocal'=>'قراءة: ${inputs['key']??''}',
          'setText'=>'تغيير النص للعنصر ${inputs['targetNodeId']??''}',
          'setColor'=>'تغيير اللون للعنصر ${inputs['targetNodeId']??''}',
          'openUrl'=>'فتح: ${inputs['url']??''}',
          'showLocalNotification'=>'إشعار: ${inputs['title']??''}',
          'scheduleNotification'=>'جدولة إشعار: ${inputs['delay']??''} ${inputs['unit']??'seconds'}',
          'shareText'=>'مشاركة نص: ${inputs['text']??''}',
          'shareFile'=>'مشاركة ملف: ${inputs['path']??''}',
          'vibrate'=>'اهتزاز: ${inputs['durationMs']??0} ms',
          'callPhone'=>'اتصال: ${inputs['phone']??''}',
          'launchAction'=>'إجراء: ${inputs['action']??''}',
          'copyToClipboard'=>'نسخ: ${inputs['text']??''}',
          'pickFile'=>'اختيار ملف → ${inputs['variable']??''}',
          'pickImage'=>'اختيار صورة من المعرض → ${inputs['variable']??''}',
          'capturePhoto'=>'التقاط صورة بالكاميرا → ${inputs['variable']??''}',
          'getCurrentLocation'=>'جلب الموقع → ${inputs['variable']??''}',
          'openMapCoordinates'=>'فتح الخرائط: ${inputs['latitude']??''}, ${inputs['longitude']??''}',
          'playAudio'=>'تشغيل صوت: ${inputs['url']??''}',
          'hiveSave'=>'Hive حفظ: ${inputs['box']??''}/${inputs['key']??''}',
          'hiveRead'=>'Hive قراءة: ${inputs['box']??''}/${inputs['key']??''}',
          'firebaseSignIn'=>'Firebase دخول من حقلي ${inputs['emailNodeId']??''} و${inputs['passwordNodeId']??''}',
          'firestoreWrite'=>'Firestore حفظ: ${inputs['collection']??''}',
          'firestoreRead'=>'Firestore قراءة: ${inputs['collection']??''}',
          _=>'كتلة غير معروفة: $type',
        };
        return Card(
          key:ValueKey(block['id']??'block-$index'),
          color:const Color(0xFF1E293B),
          child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,
            children:[
              InkWell(
                onTap:()=>_editVisualBlock(editorNode,index,eventName:_activeEventName),
                borderRadius:BorderRadius.circular(10),
                child:Padding(
                  padding:const EdgeInsetsDirectional.fromSTEB(12,10,8,4),
                  child:Row(children:[
                    Icon(switch(type){
                      'showMessage'=>Icons.message_outlined,
                      'showDialog'=>Icons.chat_bubble_outline,
                      'callFunction'=>Icons.functions,
                      'navigate'=>Icons.navigation_outlined,
                      'setVariable'=>Icons.data_object,
                       'readAppState'=>Icons.cloud_download_outlined,
                       'writeAppState'=>Icons.cloud_upload_outlined,
                      'ifElse'=>Icons.call_split,
                      'loop'=>Icons.repeat,
                      'for'=>Icons.loop,
                      'while'=>Icons.sync,
                      'forEach'=>Icons.list_alt,
                      'tryCatch'=>Icons.bug_report_outlined,
                      'await'=>Icons.api_outlined,
                      'break'=>Icons.stop_circle_outlined,
                      'continue'=>Icons.skip_next,
                      'httpRequest'=>Icons.cloud_outlined,
                      'saveLocal'=>Icons.save_outlined,
                      'readLocal'=>Icons.folder_open,
                      'setText'=>Icons.text_fields,
                      'setColor'=>Icons.palette_outlined,
                      'openUrl'=>Icons.open_in_new,
                      'showLocalNotification'=>Icons.notifications_active_outlined,
                      'scheduleNotification'=>Icons.schedule,
                      'shareText'=>Icons.share_outlined,
                      'shareFile'=>Icons.ios_share,
                      'vibrate'=>Icons.vibration,
                      'callPhone'=>Icons.call_outlined,
                      'launchAction'=>Icons.open_in_new_rounded,
                      'copyToClipboard'=>Icons.content_copy,
                      'pickFile'=>Icons.attach_file,
                      'pickImage'=>Icons.photo_library_outlined,
                      'capturePhoto'=>Icons.camera_alt_outlined,
                      'getCurrentLocation'=>Icons.my_location,
                      'openMapCoordinates'=>Icons.map_outlined,
                      'playAudio'=>Icons.volume_up_outlined,
                      'hiveSave'=>Icons.storage,
                      'hiveRead'=>Icons.storage_outlined,
                      'firebaseSignIn'=>Icons.verified_user_outlined,
                      'firestoreWrite'=>Icons.cloud_upload_outlined,
                      'firestoreRead'=>Icons.cloud_download_outlined,
                      _=>Icons.widgets_outlined,
                    },color:cyan),
                    const SizedBox(width:9),
                    Expanded(child:Column(
                      crossAxisAlignment:CrossAxisAlignment.start,
                      children:[
                        Text(label,style:const TextStyle(color:Colors.white,fontSize:12)),
                        const SizedBox(height:3),
                        Text('اضغط للتعديل · كتلة ${index+1} · $_activeEventName$nestedSummary',style:const TextStyle(color:Colors.white54,fontSize:10)),
                      ],
                    )),
                  ]),
                ),
              ),
              Padding(
                padding:const EdgeInsetsDirectional.fromSTEB(4,0,4,4),
                child:Wrap(
                  alignment:WrapAlignment.end,
                  spacing:0,
                  runSpacing:0,
                  children:[
                    IconButton(tooltip:'تحريك لأعلى',onPressed:index==0?null:()=>_moveVisualBlock(editorNode,index,-1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:18),visualDensity:VisualDensity.compact),
                    IconButton(tooltip:'تحريك لأسفل',onPressed:index==_visualBlocks(editorNode,_activeEventName).length-1?null:()=>_moveVisualBlock(editorNode,index,1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:18),visualDensity:VisualDensity.compact),
                    if(type=='ifElse') ...[
                      IconButton(tooltip:'إضافة إجراء لفرع نعم',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة شرط متداخل داخل نعم',onPressed:()=>_appendNestedIfElseBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.call_split,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة حلقة داخل فرع نعم',onPressed:()=>_appendNestedLoopBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.repeat,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء لفرع لا',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.alt_route,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة فرع Else If',onPressed:()=>_addVisualElseIfBranch(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.alt_route,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) ...[
                        IconButton(tooltip:'إضافة رسالة مباشرة لفرع Else If',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex),icon:const Icon(Icons.message_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'إضافة إجراء لفرع Else If',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex),icon:const Icon(Icons.add_circle_outline,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      ],
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editVisualElseIfBranch(editorNode,index,branchIndex,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeVisualElseIfBranch(editorNode,index,branchIndex,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++)
                        for(var childIndex=0;childIndex<((elseIfBranches[branchIndex]['children'] as List?)?.length??0);childIndex++)
                          IconButton(tooltip:childIndex==0?'تعديل إجراء Else If':'تعديل إجراء Else If ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++)
                        for(var childIndex=0;childIndex<((elseIfBranches[branchIndex]['children'] as List?)?.length??0);childIndex++)
                          IconButton(tooltip:childIndex==0?'حذف إجراء Else If':'حذف إجراء Else If ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء فرع نعم',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء فرع نعم ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء فرع نعم',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء فرع نعم ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                      if(elseCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء فرع لا',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.edit_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<elseCount;childIndex++) IconButton(tooltip:'تعديل إجراء فرع لا ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'else',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء فرع لا',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<elseCount;childIndex++) IconButton(tooltip:'حذف إجراء فرع لا ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                    ] else if(type=='tryCatch') ...[
                      IconButton(tooltip:'إضافة إجراء داخل Try',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'اختيار كتلة داخل Try',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.playlist_add,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) IconButton(tooltip:'تعديل إجراء Try',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء Try ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) IconButton(tooltip:'حذف إجراء Try',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء Try ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء إلى Catch',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.add_circle_outline,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'اختيار كتلة إلى Catch',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.playlist_add,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      if(catchCount>0) IconButton(tooltip:'تعديل إجراء Catch',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<catchCount;childIndex++) IconButton(tooltip:'تعديل إجراء Catch ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(catchCount>0) IconButton(tooltip:'حذف إجراء Catch',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<catchCount;childIndex++) IconButton(tooltip:'حذف إجراء Catch ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                    ] else if(type=='await') ...[
                      IconButton(tooltip:'إضافة إجراء أثناء التحميل',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.hourglass_top,color:Colors.amberAccent,size:18),visualDensity:VisualDensity.compact),
                      if(loadingCount>0) IconButton(tooltip:'تعديل إجراء التحميل',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.edit_outlined,color:Colors.amberAccent,size:17),visualDensity:VisualDensity.compact),
                      if(loadingCount>0) IconButton(tooltip:'حذف إجراء التحميل',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء عند النجاح',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.check_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء عند الخطأ',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.error_outline,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      if(successCount>0) IconButton(tooltip:'تعديل إجراء النجاح',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<successCount;childIndex++) IconButton(tooltip:'تعديل إجراء النجاح ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'success',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(successCount>0) IconButton(tooltip:'حذف إجراء النجاح',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<successCount;childIndex++) IconButton(tooltip:'حذف إجراء النجاح ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      if(errorCount>0) IconButton(tooltip:'تعديل إجراء الخطأ',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<errorCount;childIndex++) IconButton(tooltip:'تعديل إجراء الخطأ ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'error',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(errorCount>0) IconButton(tooltip:'حذف إجراء الخطأ',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<errorCount;childIndex++) IconButton(tooltip:'حذف إجراء الخطأ ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                    ] else if(type=='loop'||type=='for'||type=='while'||type=='forEach') ...[
                      IconButton(tooltip:'إضافة إجراء داخل التكرار',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة شرط متداخل',onPressed:()=>_appendNestedIfElseBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.call_split,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة حلقة متداخلة',onPressed:()=>_appendNestedLoopBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.repeat,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة Break داخل الحلقة',onPressed:()=>_appendNestedLoopControl(editorNode,index,'break',eventName:_activeEventName),icon:const Icon(Icons.stop_circle_outlined,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة Continue داخل الحلقة',onPressed:()=>_appendNestedLoopControl(editorNode,index,'continue',eventName:_activeEventName),icon:const Icon(Icons.skip_next,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء داخل التكرار',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء داخل التكرار ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء داخل التكرار',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء داخل التكرار ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                    ],
                    IconButton(tooltip:'حذف الكتلة',onPressed:()=>_removeVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:18),visualDensity:VisualDensity.compact),
                  ],
                ),
              ),
            ],
          ),
        );
            })(),
          ],
        ),
          ),
        ),
      ),
      ],
    ]),
  );
  });


  Widget _layerTree(){
    final all=_walkNodes(nodes).toList();
    if(all.isEmpty)return _panel(const Center(child:Text('لا توجد عناصر في هذه الشاشة',style:TextStyle(color:Colors.white54))));
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('عناصر الشاشة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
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
                subtitle:Text([node.kind,if(node.sharedTextKey!=null)'نص ↔ '+node.sharedTextKey!,if(node.sharedVisibilityKey!=null)'ظهور ↔ '+node.sharedVisibilityKey!,if(node.sharedValueKey!=null)'قيمة ↔ '+node.sharedValueKey!].join(' · '),maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.cyanAccent,fontSize:9)),
                onTap:(){_selectNode(node);if(_mobileDesignerPanelOpen&&Navigator.of(context).canPop())Navigator.pop(context);},
              ),
            ),          );
        },      )),
    ]));
  }
  int _nodeDepth(int id){
    int walk(Iterable<_Node> source,int depth){
      for(final node in source){        if(node.id==id)return depth;
        final found=walk(node.children,depth+1);
        if(found>=0)return found;
      }
      return -1;
    }
    return walk(nodes,0).clamp(0,20).toInt();  }
  IconData _iconData(String name)=>switch(name){
    'home'=>Icons.home,'person'=>Icons.person,'search'=>Icons.search,'settings'=>Icons.settings,    'favorite'=>Icons.favorite,'shopping_cart'=>Icons.shopping_cart,'menu'=>Icons.menu,'star'=>Icons.star,
    'email'=>Icons.email,'lock'=>Icons.lock,'visibility'=>Icons.visibility,'phone'=>Icons.phone,
    'add'=>Icons.add,'delete'=>Icons.delete,'edit'=>Icons.edit,'notifications'=>Icons.notifications,
    'camera_alt'=>Icons.camera_alt,'image'=>Icons.image,'check'=>Icons.check,'arrow_back'=>Icons.arrow_back,
    'cupertino_home'=>CupertinoIcons.home,'cupertino_person'=>CupertinoIcons.person,
    'cupertino_search'=>CupertinoIcons.search,'cupertino_heart'=>CupertinoIcons.heart,
    'cupertino_settings'=>CupertinoIcons.settings,
    _=>Icons.star,
  };
  IconData _nodeIcon(String kind)=>switch(kind){
    'column'=>Icons.view_agenda,'row'=>Icons.view_week,'center'=>Icons.center_focus_strong,'padding'=>Icons.padding,'expanded'=>Icons.expand,
    'container'=>Icons.crop_square,'card'=>Icons.credit_card,
    'button'=>Icons.smart_button,'input'=>Icons.input,'checkbox'=>Icons.check_box_outlined,'switch'=>Icons.toggle_on_outlined,
    'image'=>Icons.image_outlined,'heading'=>Icons.title,'text'=>Icons.notes,
    'listView'=>Icons.list_alt,'nav'=>Icons.navigation_outlined,
    _=>Icons.widgets_outlined,
  };







  Widget _designerHeader()=>Container(
    height:38,
    padding:const EdgeInsetsDirectional.only(start:4,end:7),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      IconButton(
        tooltip:'العودة إلى محرر الأكواد',
        onPressed:widget.onExitToCode,
        visualDensity:VisualDensity.compact,
        padding:EdgeInsets.zero,
        constraints:const BoxConstraints.tightFor(width:30,height:30),
        icon:const Icon(Icons.arrow_back_rounded,color:Colors.white70,size:18),
      ),
      const SizedBox(width:4),
      const Expanded(child:Text('مصمم التطبيقات',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),
      Text('${pages.length} شاشة',style:const TextStyle(color:Colors.white54,fontSize:9)),
      const SizedBox(width:4),
      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:28,height:30),icon:const Icon(Icons.undo_rounded,size:17,color:Colors.white70)),
      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:28,height:30),icon:const Icon(Icons.redo_rounded,size:17,color:Colors.white70)),
      IconButton(tooltip:'إعدادات البناء والإصدار',onPressed:_showReleaseBuildPanel,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:30,height:30),icon:const Icon(Icons.rocket_launch_rounded,size:17,color:Color(0xFF10B981))),
      IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:30,height:30),icon:const Icon(Icons.save_outlined,size:18,color:cyan)),
    ]),
  );

  Widget _mobilePrototypeFooter()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:5,vertical:4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),    ),
    child:Row(children:[
      Expanded(child:_mobileAction(Icons.play_arrow_rounded,'تشغيل',()=>_export(onComplete:widget.onRun),
        gradientColors:const [Color(0xFF087F5B),Color(0xFF10B981)])),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.build_rounded,'بناء / إصدار',()=>_showReleaseConfiguration(startBuild:true),
        gradientColors:const [Color(0xFF5426A8),Color(0xFF8B5CF6)])),
      const SizedBox(width:5),
      if(widget.embedded)Expanded(child:_mobileAction(Icons.ios_share_rounded,'تصدير',_export,
        key:const ValueKey('visual_builder_export_action'),
        gradientColors:const [Color(0xFF124C9C),Color(0xFF1677E8)])),
    ]),
  );

  Widget _mobileAction(IconData icon, String label, VoidCallback onPressed,{Key? key,List<Color> gradientColors=const [Color(0xFF25304B),Color(0xFF35265C)]}) =>
    Container(
      decoration:BoxDecoration(
        gradient:LinearGradient(colors:gradientColors),
        borderRadius:BorderRadius.circular(11),
        border:Border.all(color:Colors.white24),
        boxShadow:[BoxShadow(color:gradientColors.last.withOpacity(.22),blurRadius:9)],
      ),
      child:Material(
        color:Colors.transparent,
        child:InkWell(
          key:key,
          onTap:onPressed,
          borderRadius:BorderRadius.circular(11),
          child:Padding(
            padding:const EdgeInsets.symmetric(vertical:8,horizontal:5),
            child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
              Icon(icon,size:17,color:Colors.white),
              const SizedBox(width:4),
              Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
                style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
            ]),
          ),
        ),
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
    Widget action(String label,IconData icon,VoidCallback onTap,{Key? key})=>Tooltip(
      message:label,
      child:OutlinedButton.icon(
      key:key,
      onPressed:node==null?null:onTap,
      icon:Icon(icon,size:12),
      label:FittedBox(fit:BoxFit.scaleDown,child:Text(label,maxLines:1,softWrap:false,style:const TextStyle(fontSize:9))),
      style:OutlinedButton.styleFrom(
        foregroundColor:Colors.white,
        side:const BorderSide(color:Color(0x334D91FF)),
        padding:const EdgeInsets.symmetric(horizontal:2,vertical:1),
        minimumSize:const Size(0,26),
        tapTargetSize:MaterialTapTargetSize.shrinkWrap,
        visualDensity:VisualDensity.compact,
      ),
    ));
    return Container(
      height:_mobileInspectorExpanded?null:38.0,
      padding:const EdgeInsets.fromLTRB(6,2,6,2),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        GestureDetector(
          key:const ValueKey('visual_builder_mobile_sheet_handle'),
          behavior:HitTestBehavior.opaque,
          onTap:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
          onVerticalDragEnd:(_)=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
          child:Center(child:Container(
            width:34,height:4,margin:const EdgeInsets.only(bottom:3),
            decoration:BoxDecoration(color:Colors.white38,borderRadius:BorderRadius.circular(4)),
          )),
        ),
        Row(children:[
          Expanded(child:GestureDetector(key:const ValueKey('visual_builder_inspector_tab_0'),onTap:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),child:const Text('خصائص العنصر',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w800)))),
          if(_mobileInspectorExpanded)IconButton(key:const ValueKey('visual_builder_inspector_tab_1'),tooltip:'الطبقات',onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.account_tree_outlined,color:cyan,size:15)),
          if(_mobileInspectorExpanded)IconButton(key:const ValueKey('visual_builder_inspector_tab_2'),tooltip:'الأحداث',onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(node??nodes.first)),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.bolt_outlined,color:cyan,size:15)),
          IconButton(key:const ValueKey('visual_builder_inspector_toggle'),tooltip:_mobileInspectorExpanded?'طي الخصائص':'فتح الخصائص',onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:23,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:17)),
        ]),
        if(_mobileInspectorExpanded&&selectedIds.length>1&&!_mobileDesignerPanelOpen)SizedBox(height:34,child:Center(child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9)))),
        if(_mobileInspectorExpanded&&selectedIds.length<=1)SizedBox(
          height:34,
          child:SingleChildScrollView(
            scrollDirection:Axis.horizontal,
            child:Row(children:[
              if(node!=null&&const {'heading','text','button','card'}.contains(node.kind))...[
                action('تعديل مباشر',Icons.edit,()=>_editInlineText(node),key:const ValueKey('visual_builder_inline_edit')),
                const SizedBox(width:4),
              ],
              action('العرض',Icons.width_wide,()=>_editCompactNumber('العرض',node!.width,(v)=>node.width=v)),
              const SizedBox(width:4),
              action('الارتفاع',Icons.height,()=>_editCompactNumber('الارتفاع',node!.height,(v)=>node.height=v)),
              const SizedBox(width:4),
              action('المحاذاة',Icons.align_horizontal_center,()=>_showMobileDesignerPanel('محاذاة العنصر',()=>Wrap(spacing:5,children:[for(final item in const [('بداية','start'),('توسيط','center'),('نهاية','end'),('تمدد بعرض المساحة','stretch')])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1,style:const TextStyle(fontSize:10)))]))),
              const SizedBox(width:4),
              action('الحشو',Icons.padding,()=>_editCompactNumber('الحشو',node!.padding,(v)=>node.padding=v)),
              const SizedBox(width:4),
              action('الهامش',Icons.space_bar,()=>_editCompactNumber('الهامش',node!.spacing,(v)=>node.spacing=v)),
              const SizedBox(width:4),
              action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',()=>_colors((v)=>setState(()=>node.color=v),node!.color))),
              const SizedBox(width:4),
              action('الخط',Icons.text_fields,()=>_showMobileDesignerPanel('الخط العربي',()=>Wrap(spacing:5,children:[for(final font in const ['Cairo','Tajawal','Almarai','Noto Naskh Arabic','Arial'])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.fontFamily=font);Navigator.pop(context);},child:Text(font,style:const TextStyle(fontSize:9)))]))),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _splitPanel({required String title,required Widget child,required VoidCallback onClose,Widget? trailing,String closeTooltip='إغلاق اللوحة'}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: const Color(0xFF10162B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x6648DDF5), width: 1),
        boxShadow: const [BoxShadow(color: Color(0x1838BDF8), blurRadius: 14, spreadRadius: 1)],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 5, 5, 5),
          child: Row(children: [
            Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12))),
            if (trailing != null) trailing,
            IconButton(
              tooltip: closeTooltip, visualDensity: VisualDensity.compact,
              onPressed: onClose, icon: const Icon(Icons.keyboard_double_arrow_right, color: cyan, size: 18),
            ),
          ]),
        ),
        const Divider(height: 1, color: Color(0x3329D8F2)),
        Expanded(child: child),
      ]),
    );
  }

  Widget _splitTopBar({required bool compact}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 10, vertical: 4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF10172D), Color(0xFF21143C)]),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x665C4CCB)),
        boxShadow: const [BoxShadow(color: Color(0x1838DDF5), blurRadius: 12)],
      ),
      child: Row(children: [
        const Icon(Icons.auto_awesome_mosaic, color: Color(0xFF43DDF5), size: 20),
        const SizedBox(width: 6),
        Expanded(child: Text('Bisho IDE · مصمم التطبيقات',
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: compact ? 11 : 14))),
        if(!compact)Text('${pages.length} شاشة', style: const TextStyle(color: Colors.white60, fontSize: 10)),
        IconButton(
          tooltip:'تراجع',
          onPressed:undoStack.isEmpty?null:_undo,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.undo_rounded,color:Colors.white70,size:18),
        ),
        IconButton(
          tooltip:'إعادة',
          onPressed:redoStack.isEmpty?null:_redo,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.redo_rounded,color:Colors.white70,size:18),
        ),
        IconButton(
          tooltip:'حفظ',
          onPressed:_saveDesign,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.save_outlined,color:cyan,size:18),
        ),
        if(!compact)PopupMenuButton<int>(
          tooltip:'الشاشات',
          icon:const Icon(Icons.layers_outlined,color:Colors.white70),
          onSelected:_openPage,
          itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList(),
        ),
        if(!_mobileDesignerPanelOpen)PopupMenuButton<String>(
          tooltip:'أدوات المصمم',
          icon:const Icon(Icons.more_vert,color:Color(0xFFC4A7FF),size:18),
          onSelected: _handleCanvasMenuAction,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'rename', child: Text('إعادة تسمية الشاشة')),
            PopupMenuItem(value: 'deletePage', child: Text('حذف الشاشة الحالية')),
            PopupMenuItem(value: 'duplicate', child: Text('تكرار العنصر المحدد')),
            PopupMenuItem(value: 'importImage', child: Text('استيراد صورة')),
            PopupMenuItem(value: 'sketch', child: Text('تحويل الرسم إلى عناصر')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'saveWidget', child: Text('حفظ كمكوّن مخصص')),
            if (widget.embedded) PopupMenuItem(value: 'loadWidget', child: Text('إدراج مكوّن محفوظ')),
            PopupMenuItem(value: 'saveDesign', child: Text('حفظ التصميم')),
            PopupMenuItem(value: 'restoreDesign', child: Text('استعادة التصميم')),
            PopupMenuItem(value: 'designReport', child: Text('فحص التصميم')),
            PopupMenuItem(value: 'database', child: Text('قاعدة البيانات المحلية')),
            PopupMenuItem(value: 'export', child: Text('معاينة الكود')),
          ],
        ),
        IconButton(
          tooltip:_splitViewFullScreen?'استعادة اللوحات':'ملء الشاشة للمعاينة',
          onPressed:()=>setState((){
            _splitViewFullScreen=!_splitViewFullScreen;
            _mobileWorkspaceTab=0;
            _splitShowPalette=!_splitViewFullScreen;
            _splitShowInspector=!_splitViewFullScreen;
            _splitShowEvents=!_splitViewFullScreen;
          }),
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:Icon(_splitViewFullScreen?Icons.fullscreen_exit:Icons.fullscreen,color:const Color(0xFFC4A7FF),size:18),
        ),
      ]),
    );
  }

  Widget _splitTabBar({required bool compact}) {
    Widget tab(String label, IconData icon, int value) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: TextButton.icon(
          key: ValueKey('visual_builder_mobile_tab_$value'),
          onPressed: () {
            if (value == 2 && _eventEditorScrollController.hasClients) {
              _eventEditorScrollController.jumpTo(0);
            }
            setState(() {
              _mobileWorkspaceTab = value;
              _compactToolsExpanded = compact && value != 0;
            });
          },
          icon: Icon(icon, size: 15),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 10 : 11)),
          style: TextButton.styleFrom(
            foregroundColor: _mobileWorkspaceTab == value ? Colors.white : Colors.white60,
            backgroundColor: _mobileWorkspaceTab == value ? const Color(0xFF244C9B) : const Color(0xFF151D32),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: _mobileWorkspaceTab == value ? cyan : const Color(0x334A5A78))),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          ),
        ),
      ),
    );
    return Row(children: [
      tab('المعاينة', Icons.phone_android, 0),
      tab('المكونات', Icons.widgets_outlined, 1),
      tab('الأحداث', Icons.account_tree_outlined, 2),
    ]);
  }

  Widget _splitCanvasArea({required bool compact,required bool showEvents}) {
    return Column(children: [
      Expanded(
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Color(0xFF10172B), Color(0xFF1A103C)]),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x8847D9F4)),
            boxShadow: const [BoxShadow(color: Color(0x2238DDF5), blurRadius: 18)],
          ),
          padding: EdgeInsets.all(compact ? 3 : 8),
          child: KeyedSubtree(key: const ValueKey('visual_builder_phone_canvas'), child: _canvas(showSavedComponentActions: compact)),
        ),
      ),
      if (showEvents && !_splitViewFullScreen) ...[
        const SizedBox(height: 7),
        AnimatedContainer(
          key: const ValueKey('visual_builder_desktop_events'),
          duration: const Duration(milliseconds: 220),
          height: _splitShowEvents ? (compact ? 150 : 205) : 38,
          decoration: BoxDecoration(
            color: const Color(0xFF10172B),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x775C4CCB)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            SizedBox(height: 36, child: Row(children: [
              const SizedBox(width: 10),
              const Expanded(child: Text('الأحداث والكتل المرئية', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11))),
              IconButton(
                tooltip: _splitShowEvents ? 'طي الأحداث' : 'فتح الأحداث',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _splitShowEvents = !_splitShowEvents),
                icon: Icon(_splitShowEvents ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up, color: cyan),
              ),
            ])),
            if (_splitShowEvents) Expanded(child: selected == null
              ? const Center(child: Text('حدد عنصراً لعرض أحداثه', style: TextStyle(color: Colors.white54)))
              : KeyedSubtree(key: const ValueKey('visual_builder_split_events'), child: _eventEditor(selected!))),
          ]),
        ),
      ],
    ]);
  }

  Widget _workspaceLayout(BuildContext context,{required bool includeModeSwitcher}) =>
    SafeArea(child: LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final wide = width >= 1120;
      final medium = width >= 760 && width < 1120;
      final compact = !wide && !medium;
      final shortViewport = constraints.maxHeight < 700;
      final padding = compact ? 5.0 : 9.0;

      Widget palettePanel() => _splitPanel(
        title: 'مكتبة المكونات',
        closeTooltip: 'إغلاق مكتبة المكونات',
        onClose: () => setState(() => _splitShowPalette = false),
        trailing: IconButton(tooltip: 'حفظ مكوّن', onPressed: _saveAsCustomWidget,
          icon: const Icon(Icons.widgets_outlined, color: Color(0xFFC4A7FF), size: 18)),
        child: KeyedSubtree(key: const ValueKey('visual_builder_widget_palette'), child: _palette()),
      );
      Widget inspectorPanel() => _splitPanel(
        title: 'الخصائص وشجرة الواجهات',
        onClose: () => setState(() => _splitShowInspector = false),
        child: DefaultTabController(length: 2, child: Column(children: [
          const TabBar(
            indicatorColor: Color(0xFF43DDF5),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white54,
            tabs: [
              Tab(
                key: const ValueKey('visual_builder_inspector_tab_0'),
                text: 'الخصائص',
              ),
              Tab(
                key: const ValueKey('visual_builder_desktop_layers'),
                text: 'الطبقات',
              ),
            ],
          ),
          Expanded(child: TabBarView(children: [
            KeyedSubtree(key: const ValueKey('visual_builder_desktop_properties'), child: _properties(showInspectorNavigation:false,scrollable:true)),
            _layerTree(),
          ])),
        ])),
      );

      Widget compactToolsPanel() => _splitPanel(
        title: _mobileWorkspaceTab == 1 ? 'المكونات' : _mobileWorkspaceTab == 2 ? 'الأحداث' : 'الخصائص',
        closeTooltip: 'طي لوحة الأدوات',
        onClose: () => setState(() => _compactToolsExpanded = false),
        child:Column(children:[
          if (_mobileWorkspaceTab != 0)
            SizedBox(height:38,child:Row(children:[
              Expanded(child:Text(_mobileWorkspaceTab == 1 ? 'اختيار المكونات' : 'محرر الأحداث',style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
              IconButton(tooltip:'طي لوحة الأدوات',visualDensity:VisualDensity.compact,onPressed:()=>setState(()=>_compactToolsExpanded=false),icon:const Icon(Icons.keyboard_double_arrow_right,color:cyan,size:18)),
            ]))
          else
            _compactInspector(),
          SizedBox(height:34,child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            IconButton(key:const ValueKey('visual_builder_template_gallery'),tooltip:'معرض القوالب الجاهزة',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showTemplateGallery,icon:const Icon(Icons.grid_view_rounded,color:cyan,size:18)),
            IconButton(key:const ValueKey('visual_builder_data_api'),tooltip:'ربط البيانات ومحاكي API',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showDataApiWorkbench,icon:const Icon(Icons.api_rounded,color:cyan,size:18)),
          ])),
          Expanded(child:_mobileWorkspaceTab == 1
            ? KeyedSubtree(key: const ValueKey('visual_builder_widget_palette'), child: _palette())
            : _mobileWorkspaceTab == 2
              ? (selected == null
                  ? const Center(child: Text('اختر عنصراً لربط الأحداث به.', style: TextStyle(color: Colors.white70)))
                  : KeyedSubtree(key: const ValueKey('visual_builder_compact_events'), child: _eventEditor(selected!)))
              : const Center(child:Text('حدد عنصراً من المعاينة، ثم افتح الخصائص لإجراء التعديلات.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:10)))),
        ]),
      );

      Widget compactToolRail() => Container(
        width: 42,
        decoration: BoxDecoration(
          color: const Color(0xFF10162B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x6648DDF5)),
        ),
        child: Column(children: [
          IconButton(
            tooltip: 'فتح لوحة الأدوات',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _compactToolsExpanded = true),
            icon: const Icon(Icons.keyboard_double_arrow_left, color: cyan, size: 19),
          ),
          const Divider(height: 1, color: Color(0x3348DDF5)),
          IconButton(
            key:const ValueKey('visual_builder_compact_palette_rail'),
            tooltip:'المكونات',
            visualDensity:VisualDensity.compact,
            onPressed:()=>setState(()=>_mobileWorkspaceTab=1),
            icon:Icon(Icons.widgets_outlined,size:18,color:_mobileWorkspaceTab==1?cyan:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_0'),
            tooltip:'الخصائص',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
            icon:const Icon(Icons.tune,size:18,color:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_1'),
            tooltip:'الطبقات',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),
            icon:const Icon(Icons.layers_outlined,size:18,color:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_2'),
            tooltip:'الأحداث',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(selected??nodes.first)),
            icon:const Icon(Icons.account_tree_outlined,size:18,color:Colors.white60),
          ),
        ]),
      );

      return Padding(
        padding: EdgeInsets.all(padding),
        child: Column(children: [
          if (widget.embedded) ...[_designerHeader(), const SizedBox(height: 6)],
          _splitTopBar(compact: compact),
          const SizedBox(height: 6),
          if (includeModeSwitcher) ...[_ideModeSwitcher(), const SizedBox(height: 5)],
          if (wide && !_splitViewFullScreen) ...[
            Expanded(key: const ValueKey('visual_builder_adaptive_desktop'), child: Row(
              textDirection: TextDirection.rtl,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_splitShowInspector) Expanded(flex: 25, child: inspectorPanel()),
                if (_splitShowInspector) const SizedBox(width: 7),
                Expanded(flex: 52, child: _splitCanvasArea(compact: false, showEvents: true)),
                if (_splitShowPalette) const SizedBox(width: 7),
                if (_splitShowPalette) Expanded(flex: 23, child: palettePanel()),
                if (!_splitShowPalette || !_splitShowInspector) ...[
                  const SizedBox(width: 4),
                  SizedBox(width: 42, child: Column(children: [
                    if (!_splitShowPalette) IconButton(tooltip: 'فتح المكونات', onPressed: () => setState(() => _splitShowPalette = true), icon: const Icon(Icons.widgets, color: cyan)),
                    if (!_splitShowInspector) IconButton(key: const ValueKey('visual_builder_inspector_tab_0'), tooltip: 'فتح الخصائص', onPressed: () => setState(() => _splitShowInspector = true), icon: const Icon(Icons.tune, color: cyan)),
                  ])),
                ],
              ],
            )),
          ] else if (medium && !_splitViewFullScreen) ...[
            Expanded(key: const ValueKey('visual_builder_adaptive_tablet'), child: Row(textDirection: TextDirection.rtl, children: [
              Expanded(flex: 58, child: _splitCanvasArea(compact: shortViewport, showEvents: !shortViewport)),
              const SizedBox(width: 7),
              Expanded(flex: 42, child: _mobileWorkspaceTab == 1 ? palettePanel() : inspectorPanel()),
            ])),
            const SizedBox(height: 5),
            _splitTabBar(compact: false),
          ] else if (compact) ...[
            Expanded(
              key: const ValueKey('visual_builder_adaptive_mobile'),
              child: LayoutBuilder(builder: (context, mobileConstraints) {
                final toolsWidth = (mobileConstraints.maxWidth * .44).clamp(150.0, 190.0);
                return Row(
                  textDirection: TextDirection.rtl,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _splitCanvasArea(compact: true, showEvents: false),
                    ),
                    const SizedBox(width: 6),
                    if (_compactToolsExpanded)
                      SizedBox(width: toolsWidth, child: compactToolsPanel())
                    else
                      SizedBox(width: 46, child: compactToolRail()),
                  ],
                );
              }),
            ),
            if (!_splitViewFullScreen) ...[
              const SizedBox(height: 5),
              _splitTabBar(compact: true),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  IconButton(
                    key: const ValueKey('visual_builder_mobile_add'),
                    tooltip: 'إضافة مكوّن',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _mobileWorkspaceTab = 1;
                      _compactToolsExpanded = true;
                    }),
                    icon: const Icon(Icons.add_box_outlined, color: cyan),
                  ),
                  IconButton(
                    key: const ValueKey('visual_builder_mobile_events'),
                    tooltip: 'الأحداث',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      if (_eventEditorScrollController.hasClients) {
                        _eventEditorScrollController.jumpTo(0);
                      }
                      setState(() {
                        _mobileWorkspaceTab = 2;
                        _compactToolsExpanded = true;
                      });
                    },
                    icon: const Icon(Icons.account_tree_outlined, color: cyan),
                  ),
                ]),
              ),
            ],
          ] else ...[
            Expanded(child: _splitCanvasArea(compact: false, showEvents: true)),
          ],
          if ((wide || medium) && !_splitViewFullScreen) ...[
            const SizedBox(height: 5),
            Row(children: [
              if (!_splitShowPalette) TextButton.icon(onPressed: () => setState(() => _splitShowPalette = true), icon: const Icon(Icons.widgets, size: 15), label: const Text('المكونات')),
              if (!_splitShowInspector) TextButton.icon(onPressed: () => setState(() => _splitShowInspector = true), icon: const Icon(Icons.tune, size: 15), label: const Text('الخصائص')),
            ]),
          ],
          const SizedBox(height: 6),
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
        resizeToAvoidBottomInset:false,
        backgroundColor:bg,
        appBar:AppBar(
          backgroundColor:const Color(0xFF111827),
          foregroundColor:Colors.white,
          title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),
          actions:[
            if(!_mobileDesignerPanelOpen)TextButton(
              key:const ValueKey('visual_builder_export_action'),
              onPressed:()=>target==0?_showReleaseConfiguration():_export(),
              style:TextButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:5),minimumSize:const Size(0,32),visualDensity:VisualDensity.compact),
              child:const Text('تصدير',style:TextStyle(fontSize:11)),
            ),
            IconButton(tooltip:'إعدادات البناء والإصدار',onPressed:_showReleaseBuildPanel,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.rocket_launch_rounded,color:Color(0xFF10B981))),
            IconButton(tooltip:'اسم الشاشة',onPressed:_rename,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.edit)),
            IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.save_outlined,color:cyan)),
            IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.restore_rounded,color:cyan)),
          ],
        ),
        body:_workspaceLayout(context,includeModeSwitcher:true),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter(this.color);
  final Color color;
  final double radius=9;
  @override
  void paint(Canvas canvas,Size size){
    final paint=Paint()..color=color..style=PaintingStyle.stroke..strokeWidth=1;
    final path=Path()..addRRect(RRect.fromRectAndRadius(Offset.zero&size,Radius.circular(radius)));
    for(final metric in path.computeMetrics()){
      for(double distance=0;distance<metric.length;distance+=10){
        final end=distance+6<metric.length?distance+6:metric.length;
        canvas.drawPath(metric.extractPath(distance,end),paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate)=>oldDelegate.color!=color||oldDelegate.radius!=radius;
}

class _SmartGuidePainter extends CustomPainter{
  _SmartGuidePainter(this.vertical,this.horizontal);
  final List<double> vertical,horizontal;
  @override void paint(Canvas canvas,Size size){final paint=Paint()..color=const Color(0xFF00A6FF)..strokeWidth=1.2;for(final x in vertical){canvas.drawLine(Offset(x,0),Offset(x,size.height),paint);}for(final y in horizontal){canvas.drawLine(Offset(0,y),Offset(size.width,y),paint);}}
  @override bool shouldRepaint(covariant _SmartGuidePainter old)=>old.vertical.toString()!=vertical.toString()||old.horizontal.toString()!=horizontal.toString();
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
        scrollable: true,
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
},multiLine:true),'version: '+version);
    files['pubspec.yaml']=pubspec;
    var manifest=files['android/app/src/main/AndroidManifest.xml']??'';
    manifest=manifest.replaceFirst(RegExp(r'android:label="[^"]*"'),'android:label="'+_releaseConfiguration.appName.replaceAll('"','&quot;')+'"');
    if(_releaseIconBytes!=null)manifest=manifest.replaceFirst('<application','<application android:icon="@drawable/bisho_app_icon"');
    files['android/app/src/main/AndroidManifest.xml']=manifest;
    files['android/app/build.gradle']=r'''
plugins {
    id "com.android.application"
    id "kotlin-android"
    id "dev.flutter.flutter-gradle-plugin"
}
def signingFile = rootProject.file("key.properties")
def signing = new Properties()
if (signingFile.exists()) { signing.load(new FileInputStream(signingFile)) }
android {
    namespace = "'''+_releaseConfiguration.applicationId+'''"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    defaultConfig {
        applicationId = "'''+_releaseConfiguration.applicationId+'''"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = '''+_releaseConfiguration.versionCode.toString()+'''
        versionName = "'''+_releaseConfiguration.versionName+'''"
    }
    signingConfigs {
        release {
            if (signingFile.exists()) {
                storeFile = rootProject.file(signing["storeFile"])
                storePassword = signing["storePassword"]
                keyAlias = signing["keyAlias"]
                keyPassword = signing["keyPassword"]
            }
        }
    }
    buildTypes {
        debug { signingConfig = signingConfigs.debug }
        release { signingConfig = signingFile.exists() ? signingConfigs.release : signingConfigs.debug }
    }
}
flutter { source = "../.." }
''';
    files['android/key.properties.example']='storeFile=app/release-key.jks\nstorePassword=YOUR_STORE_PASSWORD\nkeyAlias=YOUR_KEY_ALIAS\nkeyPassword=YOUR_KEY_PASSWORD\n';
    files['android/.gitignore']='key.properties\napp/release-key.jks\n';
    files['README_RELEASE.md']='# Android release configuration\n\nApp: '+_releaseConfiguration.appName+'\nApplication ID: '+_releaseConfiguration.applicationId+'\nVersion: '+version+'\nTarget: '+_releaseConfiguration.target.name+'\n\nSigned releases: create android/key.properties from android/key.properties.example and store the private keystore at android/app/release-key.jks. Never commit either private file. Without key.properties, Gradle uses the debug key for local testing only.\n\nCommands:\n- flutter build apk --debug\n- flutter build apk --release\n- flutter build appbundle --release\n';
    return files;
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
    // Never create a project archive when the design validator has found
    // broken references, unsupported bindings, or empty screens.
    if(_designIssues().isNotEmpty){
      await _showDesignReport();
      return;
    }
    final fontData=await rootBundle.load('assets/fonts/Cairo.ttf');
    final licenseData=await rootBundle.load('assets/fonts/OFL.txt');
    final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
    final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
    final files=Map<String,String>.from(_projectFiles());
    final binaryFiles=<String,Uint8List>{
      _exportedFontPath:fontBytes,
      'LICENSES/Cairo-OFL.txt':licenseBytes,
    };
    final config=_releaseConfig??VisualReleaseBuildConfig(appName:screenTitle,applicationId:'com.bisho.mystore',versionName:'1.0.0',versionCode:1,target:VisualBuildTarget.debugApk,useReleaseSigning:false);
    if(target==0){final failed=_releasePreflightChecks().where((x)=>!x.passed).toList();if(failed.isNotEmpty||config.validate().isNotEmpty){await _showReleaseBuildPanel();return;}_applyReleaseConfiguration(files,binaryFiles,config);}
    final result=VisualBuilderExport(
      fileName:fileName,
      language:language,
      source:target==0?_generate():files[fileName]??_generate(),
      files:files,
      binaryFiles:binaryFiles,
      buildTarget:config.target.name,
    );
    final callback=config.target==VisualBuildTarget.flutterProject?widget.onExport:(onComplete??widget.onExport);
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
      _syncActivePage();
      // Code Preview must use the complete Flutter project generator so
      // async input callbacks, lifecycle runners and variable state are
      // identical to the source that is exported and built.
      final source=target==0?_flutterCode():_generate();
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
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
              TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:source)),child:const Text('نسخ الكود')),
              TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
            ],
          ),
        ),
      );
    } catch(error) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عرض الكود: $error')));
    }
  }


  bool _validVariableName(String value)=>VisualExportPreflight.isValidDartIdentifier(value);
  Future<void> _createVariable({VoidCallback? onChanged}) async {
    final name=await _requestText(title:'متغير جديد',initialValue:'userName',label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>item.name==name)){
      if(mounted&&name!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));
      return;
    }
    final type=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,animationStyle:AnimationStyle.noAnimation,builder:(ctx)=>SimpleDialog(title:const Text('نوع المتغير'),children:[for(final value in const ['String','int','bool'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx,rootNavigator:false).pop(value),child:Text(value))]));
    if(!mounted||type==null)return;
    final initial=type=='String'?'أحمد':type=='int'?'0':'false';
    final value=await _requestText(title:'القيمة الابتدائية',initialValue:initial,label:type,confirmLabel:'إنشاء');
    if(!mounted||value==null)return;
    if((type=='int'&&int.tryParse(value)==null)||(type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));return;}
    // Keep a distinct final confirmation after validating the initial value.
    // This makes the create operation explicit and prevents a valid value entry
    // from committing a variable before the user confirms the summary.
    final confirmed=await showDialog<bool>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(dialogContext)=>AlertDialog(
        title:const Text('تأكيد إنشاء المتغير'),
        content:Column(
          mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,
          children:[
            Text(name,style:const TextStyle(fontWeight:FontWeight.w800)),
            const SizedBox(height:6),
            Text('$type = $value'),
            const SizedBox(height:8),
            const Text('هل تريد إنشاء هذا المتغير؟'),
          ],
        ),
        actions:[
          TextButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(false),
            child:const Text('إلغاء'),
          ),
          FilledButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(true),
            child:const Text('إنشاء'),
          ),
        ],
      ),
    );
    if(!mounted||confirmed!=true)return;
    _snapshot();
    setState(()=>variables.add(_VisualVariable(name,type,value)));
    onChanged?.call();
  }
  Future<void> _editVariable(_VisualVariable variable) async {
    final name=await _requestText(title:'تعديل المتغير',initialValue:variable.name,label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>!identical(item,variable)&&item.name==name))return;    final value=await _requestText(title:'قيمة المتغير',initialValue:variable.value,label:variable.type,confirmLabel:'حفظ');
    if(!mounted||value==null)return;
    if((variable.type=='int'&&int.tryParse(value)==null)||(variable.type=='bool'&&!const ['true','false'].contains(value.toLowerCase())))return;    final previousName=variable.name;
    _snapshot();
    _syncActivePage();    for(final node in _walkNodes(pages.expand((page)=>page.nodes))){
      if(node.textVariable==previousName)node.textVariable=name;
      if(node.visibilityVariable==previousName)node.visibilityVariable=name;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{final blocks=(jsonDecode(node.events[key]!) as List).whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();for(final block in blocks){final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});if(inputs['name']==previousName){inputs['name']=name;block['inputs']=inputs;}}node.events[key]=jsonEncode(blocks);}catch(_){}
      }
    }
    setState((){variable.name=name;variable.value=value;_syncActivePage();});
  }
  void _cleanVariableBindingsInNodes(Iterable<_Node> source,String name){
    for(final node in _walkNodes(source)){
      if(node.textVariable==name)node.textVariable=null;
      if(node.visibilityVariable==name)node.visibilityVariable=null;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{
          node.events[key]=VisualBuilderVariableCleanup.cleanEventJson(node.events[key]!,name);
        }catch(_){          // Discard only the malformed event payload; keep the rest of the node.
          node.events.remove(key);
        }
      }
    }
  }
  void _deleteVariable(_VisualVariable variable){    final name=variable.name;
    _snapshot();
    setState((){
      variables.remove(variable);
      // Pages hold snapshots while "nodes" is the live active-page model.
      // Clean both before syncing, otherwise the final sync could restore stale
      // references from the active page and reintroduce the deleted variable.
      for(final page in pages){
        _cleanVariableBindingsInNodes(page.nodes,name);
      }
      _cleanVariableBindingsInNodes(nodes,name);
      _syncActivePage();
    });
  }
  Future<void> _appendVariableAction(_VisualVariable variable) async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الحدث به.')));return;}
    final fallback=variable.type=='int'?'${variable.name} + 1':variable.type=='bool'?'!${variable.name}' : "'${variable.value}'";
    final expression=await _requestText(title:'تعديل المتغير من الحدث',initialValue:fallback,label:'تعبير Dart',confirmLabel:'إضافة');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _commitVisualBlock(pageId:activePageId,nodeId:node.id,eventName:_activeEventName,block:{'id':'variable-${node.id}-${DateTime.now().microsecondsSinceEpoch}','type':'setVariable','inputs':{'name':variable.name,'expression':expression.trim(),'state':true}});
  }
  Future<void> _showVariablesManager() async {
    if(_variablesDialogOpen)return;
    _variablesDialogOpen=true;
    try{
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(dialogContext,refresh)=>AlertDialog(
            title:const Text('المتغيرات والحالة'),
            content:SizedBox(
              width:420,
              height:MediaQuery.sizeOf(dialogContext).height*.55,
              child:_variablesManagerPanel(onChanged:()=>refresh((){})),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(),
                child:const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    }finally{
      _variablesDialogOpen=false;
    }
  }

  Widget _variablesManagerPanel({VoidCallback? onChanged})=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,
    children:[
      const Text('String · int · bool — الحالة تُولد داخل StatefulWidget.',style:TextStyle(color:Colors.white54,fontSize:11)),
      Align(
        alignment:AlignmentDirectional.centerEnd,
        child:FilledButton.icon(
          onPressed:()=>_createVariable(onChanged:onChanged),
          icon:const Icon(Icons.add),
          label:const Text('متغير جديد'),        ),
      ),
      Expanded(
        child:variables.isEmpty
          ?const Center(child:Text('لا توجد متغيرات بعد.',style:TextStyle(color:Colors.white54)))
          :ListView.builder(
            itemCount:variables.length,
            itemBuilder:(context,index){
              final variable=variables[index];
              return ListTile(
                dense:true,
                title:Text(variable.name,style:const TextStyle(color:Colors.white)),
                subtitle:Text('${variable.type} = ${variable.value}',style:const TextStyle(color:Colors.white60)),
                leading:Icon(variable.type=='bool'?Icons.toggle_on:variable.type=='int'?Icons.numbers:Icons.text_fields,color:cyan),
                trailing:Wrap(children:[
                  IconButton(tooltip:'إضافة حدث',onPressed:()=>_appendVariableAction(variable),icon:const Icon(Icons.bolt,color:cyan)),
                  IconButton(tooltip:'تعديل',onPressed:()=>_editVariable(variable),icon:const Icon(Icons.edit,color:Colors.white70)),
                  IconButton(tooltip:'حذف',onPressed:()=>_deleteVariable(variable),icon:const Icon(Icons.delete,color:Colors.redAccent)),
                ]),
              );
            },
          ),
      ),
    ],
  );

  void _insertReadyTemplate(String key){
    final templates=<String,(String,List<(String,String)>)>{
      'login':('نموذج تسجيل دخول',<(String,String)>[('heading','تسجيل الدخول'),('input','البريد الإلكتروني'),('input','كلمة المرور'),('button','دخول')]),
      'product':('بطاقة منتج',<(String,String)>[('image',''),('heading','اسم المنتج'),('text','وصف المنتج والسعر'),('button','أضف إلى السلة')]),
      'navigation':('شريط تنقل سفلي',<(String,String)>[('nav','الرئيسية|بحث|المفضلة|حسابي')]),
      'profile':('ترويسة ملف شخصي',<(String,String)>[('heading','مرحباً، أحمد'),('text','مصمم واجهات ومطور تطبيقات'),('button','تعديل الملف')]),
      'search':('نموذج بحث',<(String,String)>[('heading','اعثر على ما تبحث عنه'),('input','ابحث عن منتج أو خدمة'),('button','بحث')]),
      'checkout':('نموذج إتمام الطلب',<(String,String)>[('heading','إتمام الطلب'),('input','الاسم الكامل'),('input','رقم الهاتف'),('input','عنوان التوصيل'),('button','تأكيد الطلب')]),
      'contact':('نموذج تواصل',<(String,String)>[('heading','تواصل معنا'),('input','الاسم'),('input','البريد الإلكتروني'),('input','رسالتك'),('button','إرسال الرسالة')]),
      'empty':('حالة فارغة',<(String,String)>[('icon',''),('heading','لا توجد بيانات بعد'),('text','ستظهر العناصر هنا عند إضافتها.'),('button','إضافة عنصر')]),
      'stats':('بطاقات إحصائية',<(String,String)>[('heading','ملخص الأداء'),('card','إجمالي المبيعات · 12,450'),('card','الطلبات الجديدة · 28'),('card','العملاء · 164')]),
    };
    final template=templates[key]??templates['profile']!;
    _snapshot();
    final parent=_addModel('column',template.$1);
    parent.padding=14;
    parent.spacing=10;
    for(final spec in template.$2){
      final child=_addModel(spec.$1,spec.$2);
      child.padding=6;
      if(spec.$1=='image')child.height=110;
      parent.children.add(child);
    }
    setState(() { nodes.add(parent); selectedId=parent.id; selectedIds.clear(); _syncActivePage(); });
    // Newly inserted templates are appended to the canvas tree. Bring them
    // into view so users immediately see and can edit the inserted controls.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!mounted||!_canvasScrollController.hasClients)return;
      final position=_canvasScrollController.position;
      _canvasScrollController.animateTo(
        position.maxScrollExtent,
        duration:const Duration(milliseconds:220),
        curve:Curves.easeOutCubic,
      );
    });
  }
  Future<void> _showIconPicker() async {
    const choices=<String,IconData>{
      'home':Icons.home,'person':Icons.person,'search':Icons.search,'settings':Icons.settings,
      'favorite':Icons.favorite,'shopping_cart':Icons.shopping_cart,'menu':Icons.menu,'star':Icons.star,
      'email':Icons.email,'lock':Icons.lock,'visibility':Icons.visibility,'phone':Icons.phone,
      'add':Icons.add,'delete':Icons.delete,'edit':Icons.edit,'notifications':Icons.notifications,
      'camera_alt':Icons.camera_alt,'image':Icons.image,'check':Icons.check,'arrow_back':Icons.arrow_back,
      'cupertino_home':CupertinoIcons.home,'cupertino_person':CupertinoIcons.person,
      'cupertino_search':CupertinoIcons.search,'cupertino_heart':CupertinoIcons.heart,
      'cupertino_settings':CupertinoIcons.settings,
    };
    String query='';
    final chosen=await showDialog<String>(
      context:_designerPanelContext??context,
      builder:(dialogContext)=>StatefulBuilder(
        builder:(context,refresh)=>AlertDialog(
          backgroundColor:panel,
          title:const Text('الأيقونات والصور',style:TextStyle(color:Colors.white)),
          content:SizedBox(
            width:420,
            height:MediaQuery.sizeOf(context).height*.55,
            child:Column(children:[
              TextField(
                onChanged:(value)=>refresh(()=>query=value),
                style:const TextStyle(color:Colors.white),
                decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن Material أو Cupertino'),
              ),
              Expanded(child:Builder(builder:(context){
                final names=choices.keys.where((name)=>name.contains(query.toLowerCase())).toList();
                return GridView.builder(
                  gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:4),
                  itemCount:names.length,
                  itemBuilder:(context,index){
                    final name=names[index];
                    return InkWell(
                      onTap:()=>Navigator.pop(dialogContext,name),
                      child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                        Icon(choices[name],color:cyan),
                        Text(name,style:const TextStyle(color:Colors.white70,fontSize:9)),
                      ]),
                    );
                  },
                );
              })),
            ]),
          ),
          actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء'))],
        ),
      ),
    );
    if(!mounted||chosen==null||selected==null)return;
    _snapshot();
    setState((){selected!.iconName=chosen;selected!.events['__boundIcon']='true';});
  }
  Future<void> _pickImageForSelected() async {
    final node=selected;if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً.')));return;}
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final bytes=result.files.first.bytes;if(bytes==null||bytes.isEmpty||bytes.length>3*1024*1024)return;
    final ext=result.files.first.extension?.toLowerCase()??'png';final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':'png';
    _snapshot();setState(()=>node.assetImage='data:image/$mime;base64,${base64Encode(bytes)}');_syncActivePage();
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
    final libraryTemplate = VisualBuilderComponentLibrary.template(key);
    if (libraryTemplate != null) {
      _snapshot();
      final component = VisualBuilderComponentLibrary.decodeComponent(jsonEncode({
        'format': VisualBuilderComponentLibrary.format,
        'schemaVersion': VisualBuilderComponentLibrary.schemaVersion,
        'id': 'template-' + key,
        'name': libraryTemplate['title'].toString(),
        'description': libraryTemplate['description'].toString(),
        'nodes': libraryTemplate['nodes'],
        'variables': <dynamic>[],
      }));
      final instance = VisualBuilderComponentLibrary.instantiate(
        component,
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes.map((node) => _Node.fromJson(node)).toList();
      setState(() {
        nodes..clear()..addAll(imported);
        nextId = instance.nextNodeId;
        selectedId = imported.isEmpty ? null : imported.first.id;
        selectedIds.clear();
        screenTitle = libraryTemplate['title'].toString();
        _previewVariables.clear();
        _previewTextOverrides.clear();
        _previewColorOverrides.clear();
        _previewNotice = null;
      });
      _syncActivePage();
      return;
    }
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
  String _variableValue(String? name,String fallback){if(name!=null&&_previewVariables.containsKey(name))return _previewVariables[name]?.toString()??'';for(final item in variables){if(item.name==name)return item.value;}if(fallback.contains('{{'))return const VisualDataBindingResolver().interpolate(fallback,_previewDataContext);return fallback;}
  String _previewNodeText(_Node node){final key=node.sharedTextKey;if(key!=null&&key.trim().isNotEmpty&&_previewSharedState.containsKey(key)){return _previewSharedState[key]?.toString()??_variableValue(node.textVariable,node.text);}return _variableValue(node.textVariable,node.text);}
  bool _previewNodeVisible(_Node node){if(!_nodeAccessAllowed(node))return false;final key=node.sharedVisibilityKey;if(key!=null&&key.trim().isNotEmpty){final value=_previewSharedState[key];return value is bool?value:true;}return _variableVisible(node.visibilityVariable);}
  bool _previewNodeValue(_Node node){final key=node.sharedValueKey;if(key==null||key.trim().isEmpty)return false;final value=_previewSharedState[key];return value is bool?value:false;}
  bool _variableVisible(String? name){if(name==null)return true;return _variableValue(name,'false').toLowerCase()=='true';}
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('listView',Icons.list_alt,'قائمة'),('gridView',Icons.grid_view,'شبكة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('checkbox',Icons.check_box_outlined,'مربع اختيار'),('switch',Icons.toggle_on_outlined,'مفتاح تبديل'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','checkbox','switch','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','gridView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final categoryItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory));
    final normalizedQuery=_paletteSearchQuery.trim().toLowerCase();
    final visibleItems=categoryItems.where((item)=>normalizedQuery.isEmpty||
      item.$1.toLowerCase().contains(normalizedQuery)||item.$3.toLowerCase().contains(normalizedQuery)).toList();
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
    return _panel(SingleChildScrollView(
      padding:const EdgeInsets.only(bottom:72),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
       const Text('عناصر التخطيط السريعة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:4,runSpacing:4,children:[
         _paletteItem('container',Icons.crop_square,'حاوية'),
         _paletteItem('column',Icons.view_agenda,'عمود'),
         _paletteItem('row',Icons.view_week,'صف'),
       ]),
       const SizedBox(height:6),
       Row(children:[
         Expanded(child:OutlinedButton.icon(onPressed:_showIconPicker,icon:const Icon(Icons.apps,size:13),label:const Text('الأيقونات',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
         const SizedBox(width:4),
         Expanded(child:OutlinedButton.icon(onPressed:_pickImageForSelected,icon:const Icon(Icons.image_outlined,size:13),label:const Text('ربط صورة',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
       ]),
       const SizedBox(height:8),
       const Text('قوالب جاهزة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:3,runSpacing:3,children:[for(final item in const [('checkout','إتمام الطلب'),('search','نموذج بحث'),('login','نموذج تسجيل دخول'),('product','بطاقة منتج'),('navigation','شريط تنقل سفلي'),('profile','ترويسة ملف شخصي'),('contact','نموذج تواصل'),('empty','حالة فارغة'),('stats','بطاقات إحصائية')])OutlinedButton(key:ValueKey('visual_builder_template_${item.$1}'),onPressed:()=>_insertReadyTemplate(item.$1),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:5,vertical:3),visualDensity:VisualDensity.compact),child:Text(item.$2,style:const TextStyle(fontSize:9)))]),
       const SizedBox(height:6),


      const Divider(color:Colors.white12,height:10),
      Wrap(spacing:3,runSpacing:3,children:[
        Tooltip(message:'حفظ كمكوّن قابل لإعادة الاستخدام',child:OutlinedButton.icon(onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,size:13),label:const Text('حفظ مكوّن',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
        Tooltip(message:'إدراج مكوّن محفوظ',child:OutlinedButton.icon(onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,size:13),label:const Text('مكوّن محفوظ',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
      ]),
      const Divider(color:Colors.white12,height:10),
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      TextField(
        key:const ValueKey('visual_builder_palette_search'),
        onChanged:(value)=>setState(()=>_paletteSearchQuery=value),
        style:const TextStyle(color:Colors.white,fontSize:12),
        decoration:InputDecoration(
          hintText:'ابحث عن عنصر… مثل زر أو صورة',
          hintStyle:const TextStyle(color:Colors.white38,fontSize:11),
          prefixIcon:const Icon(Icons.search,color:cyan,size:18),
          suffixIcon:_paletteSearchQuery.isEmpty?null:IconButton(
            tooltip:'مسح البحث',
            onPressed:()=>setState(()=>_paletteSearchQuery=''),
            icon:const Icon(Icons.close,color:Colors.white54,size:16),
          ),
          filled:true,
          fillColor:bg,
          isDense:true,
          contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
          border:OutlineInputBorder(borderRadius:BorderRadius.circular(10),borderSide:BorderSide.none),
        ),
      ),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_palette_category_1'):null,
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
      if(visibleItems.isEmpty)
        const Padding(
          padding:EdgeInsets.symmetric(vertical:18,horizontal:8),
          child:Text('لا توجد عناصر مطابقة. جرّب كلمة بحث أخرى أو غيّر التصنيف.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:11)),
        )
      else
        Column(children:[
          for(final item in visibleItems)
            Padding(
              padding:const EdgeInsets.only(bottom:7),
              child:_paletteItem(item.$1,item.$2,item.$3),
            ),
        ]),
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
    ]),
    ));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>_walkNodes(nodes).where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}_syncActivePage();});
  }

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}_syncActivePage();});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}_syncActivePage();});
  }

  void _matchSelectedHeights(){
    // Resolve selection against the live tree immediately before mutation.
    // This avoids applying stale node references when the active page has
    // just been restored or synchronized from its persisted page snapshot.
    final selectedNodeIds=<int>{
      ...selectedIds,
      if(selectedId!=null) selectedId!,
    };
    final group=_walkNodes(nodes)
        .where((node)=>selectedNodeIds.contains(node.id))
        .toList(growable:false);
    if(group.length<2)return;
    final height=group
        .map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0))
        .reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){
      for(final node in group){
        node.height=height;
      }
    });
    // Persist a deep copy only after the live nodes have been updated.
    _syncActivePage();
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
      _syncActivePage();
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
      _syncActivePage();
    });
  }

  void _duplicateSelected(){
    final chosen=selectedIds.isNotEmpty?nodes.where((node)=>selectedIds.contains(node.id)).toList():< _Node >[];
    final siblings=selectedId==null?nodes:(_siblingsForNode(selectedId!)??nodes);
    final source=chosen.isNotEmpty?chosen:(selectedId==null?<_Node>[]:siblings.where((node)=>node.id==selectedId).toList());
    if(source.isEmpty)return;
    final lastIndex=siblings.indexWhere((node)=>node.id==source.last.id);
    if(lastIndex<0)return;
    _snapshot();
    final copies=source.map(_cloneWithFreshIds).toList();
    setState((){
      siblings.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
      _syncActivePage();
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
  Object? _evaluatePreviewExpression(String expression,Map<String,Object?> variables){
    try{
      return VisualPreviewRuntime().execute(
        [{'type':'setVariable','inputs':{'name':'__preview_value','expression':expression}}],
        initialVariables:variables,
      ).variables['__preview_value'];
    }catch(_){return expression;}
  }

  List<Map<String,dynamic>> _prepareLivePreviewBlocks(List<Map<String,dynamic>> source){
    final output=<Map<String,dynamic>>[];
    for(final raw in source){
      final block=Map<String,dynamic>.from(raw);
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      if(type=='writeAppState'){
        final key=inputs['key']?.toString().trim()??'';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']='__bisho_shared_$key'
            ..['expression']=inputs['expression']??'null';
        }
      }else if(type=='readAppState'||type=='readRouteArgument'){
        final key=inputs['key']?.toString().trim()??'';
        final variable=inputs['variable']?.toString().trim()??'value';
        final prefix=type=='readAppState'?'__bisho_shared_':'__bisho_route_';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']=variable
            ..['expression']='$prefix$key';
        }
      }else if(type=='navigate'){
        final mode=inputs['navigationMode']?.toString()??'push';
        _previewPendingNavigationMode=mode;
        if(mode=='pop')inputs['screenId']=_previewNavigationStack.isEmpty?null:_previewNavigationStack.last;
        final rawArgs=inputs['arguments'];
        if(rawArgs is Map){
          output.add({
            'type':'setVariable',
            'inputs':{
              'name':'__bisho_route_arguments',
              'expression':{'type':'literal','inputs':{'value':Map<String,dynamic>.from(rawArgs)}},
            },
          });
        }
        block['inputs']=inputs;
      }
      if(inputs['elseBlocks'] is List)inputs['elseBlocks']=_prepareLivePreviewBlocks(_asPreviewBlockList(inputs['elseBlocks']));
      block['inputs']=inputs;
      for(final key in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[key] is List)block[key]=_prepareLivePreviewBlocks(_asPreviewBlockList(block[key]));
      }
      if(block['next'] is Map)block['next']=_prepareLivePreviewBlocks([Map<String,dynamic>.from(block['next'] as Map)]).first;
      output.add(block);
    }
    return output;
  }

  List<Map<String,dynamic>> _asPreviewBlockList(Object? raw)=>raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];

  void _seedPreviewRouteFallbacks(List<Map<String,dynamic>> blocks,Map<String,Object?> initial){
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final key=inputs['key']?.toString().trim()??'';
      if(type=='readAppState'&&key.isNotEmpty){
        final name='__bisho_shared_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }else if(type=='readRouteArgument'&&key.isNotEmpty){
        final name='__bisho_route_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }
      for(final branch in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[branch] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(block[branch]),initial);
      }
      if(inputs['elseBlocks'] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(inputs['elseBlocks']),initial);
      if(block['next'] is Map)_seedPreviewRouteFallbacks([Map<String,dynamic>.from(block['next'] as Map)],initial);
    }
  }

  void _recordPreviewDebug(String category,String message,{bool error=false,String? blockType,int? elementId,Object? details}) {
    final currentPage=pages.where((page)=>page.id==activePageId).toList();
    _previewDebugLogs.insert(0,{'time':DateTime.now().toIso8601String(),'category':category,'message':message,'error':error,'screen':currentPage.isEmpty?screenTitle:currentPage.first.title,'element':elementId==null?null:'#$elementId','block':blockType,if(details!=null)'details':details});
    if(_previewDebugLogs.length>500)_previewDebugLogs.removeLast();
    if(mounted)setState((){});
  }
  void _mutatePreviewDebugValue(String scope,String key,Object? value) {
    if(!mounted)return;
    setState((){
      switch(scope){
        case 'shared':
          _previewSharedState[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'event':
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'route':
          _previewRouteArguments[key]=value;
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          _previewDataContext['__bisho_route_$key']=value;
          break;
      }
    });
    _recordPreviewDebug('State','تعديل مباشر · $scope.$key',details:jsonEncode(value));
  }
  Object? _parsePreviewDebugValue(String raw) {
    final value=raw.trim();if(value.isEmpty)return '';
    try{return jsonDecode(value);}catch(_){}
    if(value=='true')return true;if(value=='false')return false;if(value=='null')return null;
    return num.tryParse(value)??raw;
  }
  Future<void> _showLiveDebugger() async {
    if(!_livePreviewMode){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('شغّل المعاينة الحية أولاً.')));return;}
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:panel,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(20))),builder:(sheetContext)=>StatefulBuilder(builder:(context,refresh)=>SizedBox(height:MediaQuery.sizeOf(context).height*.84,child:Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
      Row(children:[const Icon(Icons.bug_report_outlined,color:cyan),const SizedBox(width:8),const Expanded(child:Text('مصحح التشغيل المباشر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900))),IconButton(tooltip:'مسح السجل',onPressed:(){setState((){_previewDebugLogs.clear();_previewApiLogs.clear();});refresh((){});},icon:const Icon(Icons.delete_sweep_outlined,color:Colors.white70)),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white70))]),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final item in const [(0,'الحالة والمتغيرات'),(1,'سجل التنفيذ'),(2,'قاعدة البيانات'),(3,'الشبكة API')])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(label:Text(item.$2),selected:_previewDebugTab==item.$1,onSelected:(_){setState(()=>_previewDebugTab=item.$1);refresh((){});},selectedColor:cyan))])),
      const Divider(color:Color(0x33475570)),
      Expanded(child:Builder(builder:(context){
        if(_previewDebugTab==0){
          Widget valueEditor(String scope,String key,Object? value){
            return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[
              Expanded(flex:4,child:Text(key,style:const TextStyle(color:Colors.white70,fontSize:11),overflow:TextOverflow.ellipsis)),
              Expanded(flex:6,child:TextFormField(
                key:ValueKey('debug_${scope}_${key}_${value}'),
                initialValue:jsonEncode(value),
                style:const TextStyle(color:Colors.white,fontSize:11),
                decoration:const InputDecoration(isDense:true,filled:true,fillColor:bg,border:OutlineInputBorder()),
                onFieldSubmitted:(raw){_mutatePreviewDebugValue(scope,key,_parsePreviewDebugValue(raw));refresh((){});},
              )),
            ]));
          }
          return ListView(children:[
            const Text('VisualAppState · تعديل فوري',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800)),
            if(_previewSharedState.isEmpty)const Text('لا توجد قيم حالة مشتركة بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewSharedState.entries)valueEditor('shared',entry.key,entry.value),
            const SizedBox(height:10),const Text('Event Variables · متغيرات الحدث',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewVariables.isEmpty)const Text('لا توجد متغيرات حدث بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewVariables.entries)valueEditor('event',entry.key,entry.value),
            const SizedBox(height:10),const Text('Route Arguments · وسائط التنقل',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewRouteArguments.isEmpty)const Text('لا توجد وسائط تنقل بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewRouteArguments.entries)valueEditor('route',entry.key,entry.value),
            const Padding(padding:EdgeInsets.only(top:8),child:Text('اكتب قيمة JSON ثم اضغط Enter لتحديث المعاينة مباشرة.',style:TextStyle(color:Colors.white38,fontSize:10))),
          ]);
        }
        if(_previewDebugTab==1){
          final logs=_previewDebugLogs.where((e)=>_previewDebugFilter=='All'||(_previewDebugFilter=='Errors'&&e['error']==true)||(_previewDebugFilter=='Network'&&e['category']=='Network')||(_previewDebugFilter=='Database'&&e['category']=='Database')).toList();
          return Column(children:[
            Wrap(spacing:4,children:[for(final filter in const ['All','Errors','Network','Database'])ChoiceChip(label:Text(filter),selected:_previewDebugFilter==filter,onSelected:(_){setState(()=>_previewDebugFilter=filter);refresh((){});})]),
            Expanded(child:logs.isEmpty?const Center(child:Text('لا توجد سجلات.',style:TextStyle(color:Colors.white54))):ListView.builder(itemCount:logs.length,itemBuilder:(context,index){final e=logs[index],failed=e['error']==true;return Container(margin:const EdgeInsets.symmetric(vertical:3),padding:const EdgeInsets.all(8),decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:failed?const Color(0x99EF4444):const Color(0x33475570))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Text(e['category'].toString(),style:TextStyle(color:failed?const Color(0xFFF87171):cyan,fontSize:10,fontWeight:FontWeight.bold)),const Spacer(),Text(e['time'].toString().substring(11,19),style:const TextStyle(color:Colors.white38,fontSize:9))]),Text(e['message'].toString(),style:TextStyle(color:failed?const Color(0xFFFCA5A5):Colors.white,fontSize:11)),Text([e['screen'],e['element'],e['block']].where((v)=>v!=null).join(' · '),style:const TextStyle(color:Colors.white38,fontSize:9)),if(e['details']!=null)Text(e['details'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9))]));})),
          ]);
        }
        if(_previewDebugTab==2){
          final engine=_previewDatabase;
          final snapshot=engine?.snapshot()??<String,List<Map<String,Object?>>>{};
          return ListView(children:[
            Row(children:[
              const Expanded(child:Text('Live DB Inspector · قاعدة بيانات المعاينة',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800))),
              IconButton(tooltip:'تحديث الجداول والسجلات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
            ]),
            const Text('المحرك الحالي محاكي SQLite داخل الذاكرة؛ يعرض سجلات عمليات المعاينة الحالية.',style:TextStyle(color:Colors.white54,fontSize:10)),
            if(_databaseSchema.tables.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد جداول. أنشئ مخطط قاعدة البيانات أولاً.',style:TextStyle(color:Colors.white54))),
            for(final definition in _databaseSchema.tables)
              Builder(builder:(_){
                final rows=snapshot[definition.name]??<Map<String,Object?>>[];
                final columns=definition.columns.map((column)=>column.name).toList();
                return ExpansionTile(
                  key:PageStorageKey<String>('debug_db_${definition.name}'),
                  title:Text(definition.name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('${rows.length} سجل · ${columns.length} عمود',style:const TextStyle(color:Colors.white54,fontSize:10)),
                  children:[
                    Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
                      onPressed:engine==null?null:(){
                        final removed=engine.clearTable(definition.name);
                        setState((){
                          _previewDataContext['database.${definition.name}.rows']=<Map<String,Object?>>[];
                          if(_previewSharedState.containsKey('database.${definition.name}.rows'))_previewSharedState['database.${definition.name}.rows']=<Map<String,Object?>>[];
                        });
                        _recordPreviewDebug('Database','Clear Table · ${definition.name}',details:'تم حذف $removed سجل من محرك المعاينة.');
                        refresh((){});
                      },
                      icon:const Icon(Icons.delete_sweep_outlined,color:Color(0xFFF87171),size:17),
                      label:const Text('تفريغ الجدول'),
                    )),
                    if(rows.isEmpty)const Padding(padding:EdgeInsets.all(10),child:Text('الجدول فارغ.',style:TextStyle(color:Colors.white38,fontSize:10))),
                    if(rows.isNotEmpty&&columns.isNotEmpty)SingleChildScrollView(
                      scrollDirection:Axis.horizontal,
                      child:DataTable(
                        headingRowHeight:36,dataRowMinHeight:32,dataRowMaxHeight:56,
                        columns:[for(final column in columns)DataColumn(label:Text(column,style:const TextStyle(color:cyan,fontSize:10)))],
                        rows:[for(final row in rows)DataRow(cells:[for(final column in columns)DataCell(ConstrainedBox(constraints:const BoxConstraints(maxWidth:180),child:Text(jsonEncode(row[column]),style:const TextStyle(color:Colors.white70,fontSize:10),overflow:TextOverflow.ellipsis)))])],
                      ),
                    ),
                  ],
                );
              }),
          ]);
        }
        return ListView(children:[
          Row(children:[
            const Expanded(child:Text('Live Network / API Inspector · سجل REST',style:TextStyle(color:cyan,fontWeight:FontWeight.w800))),
            IconButton(tooltip:'تحديث سجل الطلبات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
          ]),
          if(_previewApiLogs.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد طلبات REST منفذة في هذه المعاينة بعد.',style:TextStyle(color:Colors.white54,fontSize:11))),
          for(final e in _previewApiLogs)Container(
            margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
            decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:e['error']!=null?const Color(0x667F1D1D):const Color(0x33475570))),
,multiLine:true),'version: '+version);
    final manifestPath='android/app/src/main/AndroidManifest.xml';var manifest=files[manifestPath]??'';
    final label=c.appName.replaceAll('&','&amp;').replaceAll('"','&quot;').replaceAll('<','&lt;').replaceAll('>','&gt;');
    manifest=manifest.replaceFirst(RegExp(r'android:label="[^"]*"'),'android:label="'+label+'"');
    if(c.iconBytes!=null){if(manifest.contains('android:icon=')){manifest=manifest.replaceFirst(RegExp(r'android:icon="[^"]*"'),'android:icon="@drawable/bisho_launcher"');}else{manifest=manifest.replaceFirst('<application','<application android:icon="@drawable/bisho_launcher"');}binaries['android/app/src/main/res/drawable/bisho_launcher.png']=c.iconBytes!;}
    files[manifestPath]=manifest;
    files['android/settings.gradle']='''pluginManagement {
    def flutterSdkPath = { def p = new Properties(); file("local.properties").withInputStream { p.load(it) }; p.getProperty("flutter.sdk") }()
    includeBuild("\${flutterSdkPath}/packages/flutter_tools/gradle")
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
plugins {
    id "dev.flutter.flutter-plugin-loader" version "1.0.0"
    id "com.android.application" version "8.11.1" apply false
    id "org.jetbrains.kotlin.android" version "2.2.20" apply false
}
include ":app"
''';
    files['android/build.gradle']='''allprojects { repositories { google(); mavenCentral() } }
rootProject.buildDir = "../build"
subprojects { project.buildDir = "\${rootProject.buildDir}/\${project.name}" }
subprojects { project.evaluationDependsOn(":app") }
tasks.register("clean", Delete) { delete rootProject.buildDir }
''';
    files['android/gradle.properties']='org.gradle.jvmargs=-Xmx4096M -Dfile.encoding=UTF-8\nandroid.useAndroidX=true\nandroid.enableJetifier=false\n';
    files['android/app/build.gradle']='''plugins {
    id "com.android.application"
    id "kotlin-android"
    id "dev.flutter.flutter-gradle-plugin"
}
def keyProps = new Properties()
def keyPropsFile = rootProject.file("key.properties")
if (keyPropsFile.exists()) { keyPropsFile.withInputStream { keyProps.load(it) } }
android {
    namespace = "@APP@"
    compileSdk = 36
    defaultConfig { applicationId = "@APP@"; minSdk = 24; targetSdk = 35; versionCode = @CODE@; versionName = "@VERSION@" }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    signingConfigs { release { if (keyPropsFile.exists()) { storeFile = file(keyProps["storeFile"]); storePassword = keyProps["storePassword"]; keyAlias = keyProps["keyAlias"]; keyPassword = keyProps["keyPassword"] } } }
    buildTypes { debug { } release { signingConfig = keyPropsFile.exists() ? signingConfigs.release : signingConfigs.debug; minifyEnabled false } }
}
flutter { source = "../.." }
'''.replaceAll('@APP@',c.applicationId).replaceAll('@CODE@',c.versionCode.toString()).replaceAll('@VERSION@',c.versionName);
    final pkgPath=c.applicationId.split('.').join('/');
    files['android/app/src/main/kotlin/'+pkgPath+'/MainActivity.kt']='package '+c.applicationId+'\nimport io.flutter.embedding.android.FlutterActivity\nclass MainActivity : FlutterActivity()\n';
    files['android/key.properties.example']='storeFile=app/release-key.jks\nstorePassword=YOUR_STORE_PASSWORD\nkeyAlias=YOUR_KEY_ALIAS\nkeyPassword=YOUR_KEY_PASSWORD\n';
    files['android/.gitignore']='/key.properties\n/app/release-key.jks\n';
    files['.bisho/release-config.json']=jsonEncode({'schemaVersion':1,'appName':c.appName,'applicationId':c.applicationId,'versionName':c.versionName,'versionCode':c.versionCode,'buildTarget':c.target.name,'releaseSigning':c.useReleaseSigning,'secretsStoredOutsideProject':true});
    if(c.useReleaseSigning&&c.keystoreBytes!=null)binaries['android/app/release-key.jks']=c.keystoreBytes!;
    files['README.md']=(files['README.md']??'')+'\n\nBuild commands: flutter build apk --debug; flutter build apk --release; flutter build appbundle --release. Release signing reads android/key.properties (copy key.properties.example). Keep key.properties and the keystore private; passwords are not embedded in source files.\n';
  }

  Future<void> _export({ValueChanged<VisualBuilderExport>? onComplete}) async {
    try {
    // Never create a project archive when the design validator has found
    // broken references, unsupported bindings, or empty screens.
    if(_designIssues().isNotEmpty){
      await _showDesignReport();
      return;
    }
    final fontData=await rootBundle.load('assets/fonts/Cairo.ttf');
    final licenseData=await rootBundle.load('assets/fonts/OFL.txt');
    final fontBytes=Uint8List.fromList(fontData.buffer.asUint8List(fontData.offsetInBytes,fontData.lengthInBytes));
    final licenseBytes=Uint8List.fromList(licenseData.buffer.asUint8List(licenseData.offsetInBytes,licenseData.lengthInBytes));
    final generatedFiles=_projectFiles();
    final files=target==0?_applyReleaseFiles(generatedFiles):generatedFiles;
    final binaryFiles=<String,Uint8List>{
      _exportedFontPath:fontBytes,
      'LICENSES/Cairo-OFL.txt':licenseBytes,
      if(target==0&&_releaseIconBytes!=null)'android/app/src/main/res/drawable-nodpi/bisho_app_icon.png':_releaseIconBytes!,
      if(target==0&&_releaseKeystoreBytes!=null)'android/app/release-key.jks':_releaseKeystoreBytes!,
    };
    final result=VisualBuilderExport(
      fileName:fileName,
      language:language,
      source:target==0?_generate():files[fileName]??_generate(),
      files:files,
      binaryFiles:binaryFiles,
      releaseConfiguration:target==0?_releaseConfiguration:null,
      buildTarget:target==0?_releaseConfiguration.target:null,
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
      _syncActivePage();
      // Code Preview must use the complete Flutter project generator so
      // async input callbacks, lifecycle runners and variable state are
      // identical to the source that is exported and built.
      final source=target==0?_flutterCode():_generate();
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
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
              TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:source)),child:const Text('نسخ الكود')),
              TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
            ],
          ),
        ),
      );
    } catch(error) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عرض الكود: $error')));
    }
  }


  bool _validVariableName(String value)=>VisualExportPreflight.isValidDartIdentifier(value);
  Future<void> _createVariable({VoidCallback? onChanged}) async {
    final name=await _requestText(title:'متغير جديد',initialValue:'userName',label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>item.name==name)){
      if(mounted&&name!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));
      return;
    }
    final type=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,animationStyle:AnimationStyle.noAnimation,builder:(ctx)=>SimpleDialog(title:const Text('نوع المتغير'),children:[for(final value in const ['String','int','bool'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx,rootNavigator:false).pop(value),child:Text(value))]));
    if(!mounted||type==null)return;
    final initial=type=='String'?'أحمد':type=='int'?'0':'false';
    final value=await _requestText(title:'القيمة الابتدائية',initialValue:initial,label:type,confirmLabel:'إنشاء');
    if(!mounted||value==null)return;
    if((type=='int'&&int.tryParse(value)==null)||(type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));return;}
    // Keep a distinct final confirmation after validating the initial value.
    // This makes the create operation explicit and prevents a valid value entry
    // from committing a variable before the user confirms the summary.
    final confirmed=await showDialog<bool>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(dialogContext)=>AlertDialog(
        title:const Text('تأكيد إنشاء المتغير'),
        content:Column(
          mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,
          children:[
            Text(name,style:const TextStyle(fontWeight:FontWeight.w800)),
            const SizedBox(height:6),
            Text('$type = $value'),
            const SizedBox(height:8),
            const Text('هل تريد إنشاء هذا المتغير؟'),
          ],
        ),
        actions:[
          TextButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(false),
            child:const Text('إلغاء'),
          ),
          FilledButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(true),
            child:const Text('إنشاء'),
          ),
        ],
      ),
    );
    if(!mounted||confirmed!=true)return;
    _snapshot();
    setState(()=>variables.add(_VisualVariable(name,type,value)));
    onChanged?.call();
  }
  Future<void> _editVariable(_VisualVariable variable) async {
    final name=await _requestText(title:'تعديل المتغير',initialValue:variable.name,label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>!identical(item,variable)&&item.name==name))return;    final value=await _requestText(title:'قيمة المتغير',initialValue:variable.value,label:variable.type,confirmLabel:'حفظ');
    if(!mounted||value==null)return;
    if((variable.type=='int'&&int.tryParse(value)==null)||(variable.type=='bool'&&!const ['true','false'].contains(value.toLowerCase())))return;    final previousName=variable.name;
    _snapshot();
    _syncActivePage();    for(final node in _walkNodes(pages.expand((page)=>page.nodes))){
      if(node.textVariable==previousName)node.textVariable=name;
      if(node.visibilityVariable==previousName)node.visibilityVariable=name;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{final blocks=(jsonDecode(node.events[key]!) as List).whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();for(final block in blocks){final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});if(inputs['name']==previousName){inputs['name']=name;block['inputs']=inputs;}}node.events[key]=jsonEncode(blocks);}catch(_){}
      }
    }
    setState((){variable.name=name;variable.value=value;_syncActivePage();});
  }
  void _cleanVariableBindingsInNodes(Iterable<_Node> source,String name){
    for(final node in _walkNodes(source)){
      if(node.textVariable==name)node.textVariable=null;
      if(node.visibilityVariable==name)node.visibilityVariable=null;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{
          node.events[key]=VisualBuilderVariableCleanup.cleanEventJson(node.events[key]!,name);
        }catch(_){          // Discard only the malformed event payload; keep the rest of the node.
          node.events.remove(key);
        }
      }
    }
  }
  void _deleteVariable(_VisualVariable variable){    final name=variable.name;
    _snapshot();
    setState((){
      variables.remove(variable);
      // Pages hold snapshots while "nodes" is the live active-page model.
      // Clean both before syncing, otherwise the final sync could restore stale
      // references from the active page and reintroduce the deleted variable.
      for(final page in pages){
        _cleanVariableBindingsInNodes(page.nodes,name);
      }
      _cleanVariableBindingsInNodes(nodes,name);
      _syncActivePage();
    });
  }
  Future<void> _appendVariableAction(_VisualVariable variable) async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الحدث به.')));return;}
    final fallback=variable.type=='int'?'${variable.name} + 1':variable.type=='bool'?'!${variable.name}' : "'${variable.value}'";
    final expression=await _requestText(title:'تعديل المتغير من الحدث',initialValue:fallback,label:'تعبير Dart',confirmLabel:'إضافة');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _commitVisualBlock(pageId:activePageId,nodeId:node.id,eventName:_activeEventName,block:{'id':'variable-${node.id}-${DateTime.now().microsecondsSinceEpoch}','type':'setVariable','inputs':{'name':variable.name,'expression':expression.trim(),'state':true}});
  }
  Future<void> _showVariablesManager() async {
    if(_variablesDialogOpen)return;
    _variablesDialogOpen=true;
    try{
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(dialogContext,refresh)=>AlertDialog(
            title:const Text('المتغيرات والحالة'),
            content:SizedBox(
              width:420,
              height:MediaQuery.sizeOf(dialogContext).height*.55,
              child:_variablesManagerPanel(onChanged:()=>refresh((){})),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(),
                child:const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    }finally{
      _variablesDialogOpen=false;
    }
  }

  Widget _variablesManagerPanel({VoidCallback? onChanged})=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,
    children:[
      const Text('String · int · bool — الحالة تُولد داخل StatefulWidget.',style:TextStyle(color:Colors.white54,fontSize:11)),
      Align(
        alignment:AlignmentDirectional.centerEnd,
        child:FilledButton.icon(
          onPressed:()=>_createVariable(onChanged:onChanged),
          icon:const Icon(Icons.add),
          label:const Text('متغير جديد'),        ),
      ),
      Expanded(
        child:variables.isEmpty
          ?const Center(child:Text('لا توجد متغيرات بعد.',style:TextStyle(color:Colors.white54)))
          :ListView.builder(
            itemCount:variables.length,
            itemBuilder:(context,index){
              final variable=variables[index];
              return ListTile(
                dense:true,
                title:Text(variable.name,style:const TextStyle(color:Colors.white)),
                subtitle:Text('${variable.type} = ${variable.value}',style:const TextStyle(color:Colors.white60)),
                leading:Icon(variable.type=='bool'?Icons.toggle_on:variable.type=='int'?Icons.numbers:Icons.text_fields,color:cyan),
                trailing:Wrap(children:[
                  IconButton(tooltip:'إضافة حدث',onPressed:()=>_appendVariableAction(variable),icon:const Icon(Icons.bolt,color:cyan)),
                  IconButton(tooltip:'تعديل',onPressed:()=>_editVariable(variable),icon:const Icon(Icons.edit,color:Colors.white70)),
                  IconButton(tooltip:'حذف',onPressed:()=>_deleteVariable(variable),icon:const Icon(Icons.delete,color:Colors.redAccent)),
                ]),
              );
            },
          ),
      ),
    ],
  );

  void _insertReadyTemplate(String key){
    final templates=<String,(String,List<(String,String)>)>{
      'login':('نموذج تسجيل دخول',<(String,String)>[('heading','تسجيل الدخول'),('input','البريد الإلكتروني'),('input','كلمة المرور'),('button','دخول')]),
      'product':('بطاقة منتج',<(String,String)>[('image',''),('heading','اسم المنتج'),('text','وصف المنتج والسعر'),('button','أضف إلى السلة')]),
      'navigation':('شريط تنقل سفلي',<(String,String)>[('nav','الرئيسية|بحث|المفضلة|حسابي')]),
      'profile':('ترويسة ملف شخصي',<(String,String)>[('heading','مرحباً، أحمد'),('text','مصمم واجهات ومطور تطبيقات'),('button','تعديل الملف')]),
      'search':('نموذج بحث',<(String,String)>[('heading','اعثر على ما تبحث عنه'),('input','ابحث عن منتج أو خدمة'),('button','بحث')]),
      'checkout':('نموذج إتمام الطلب',<(String,String)>[('heading','إتمام الطلب'),('input','الاسم الكامل'),('input','رقم الهاتف'),('input','عنوان التوصيل'),('button','تأكيد الطلب')]),
      'contact':('نموذج تواصل',<(String,String)>[('heading','تواصل معنا'),('input','الاسم'),('input','البريد الإلكتروني'),('input','رسالتك'),('button','إرسال الرسالة')]),
      'empty':('حالة فارغة',<(String,String)>[('icon',''),('heading','لا توجد بيانات بعد'),('text','ستظهر العناصر هنا عند إضافتها.'),('button','إضافة عنصر')]),
      'stats':('بطاقات إحصائية',<(String,String)>[('heading','ملخص الأداء'),('card','إجمالي المبيعات · 12,450'),('card','الطلبات الجديدة · 28'),('card','العملاء · 164')]),
    };
    final template=templates[key]??templates['profile']!;
    _snapshot();
    final parent=_addModel('column',template.$1);
    parent.padding=14;
    parent.spacing=10;
    for(final spec in template.$2){
      final child=_addModel(spec.$1,spec.$2);
      child.padding=6;
      if(spec.$1=='image')child.height=110;
      parent.children.add(child);
    }
    setState(() { nodes.add(parent); selectedId=parent.id; selectedIds.clear(); _syncActivePage(); });
    // Newly inserted templates are appended to the canvas tree. Bring them
    // into view so users immediately see and can edit the inserted controls.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!mounted||!_canvasScrollController.hasClients)return;
      final position=_canvasScrollController.position;
      _canvasScrollController.animateTo(
        position.maxScrollExtent,
        duration:const Duration(milliseconds:220),
        curve:Curves.easeOutCubic,
      );
    });
  }
  Future<void> _showIconPicker() async {
    const choices=<String,IconData>{
      'home':Icons.home,'person':Icons.person,'search':Icons.search,'settings':Icons.settings,
      'favorite':Icons.favorite,'shopping_cart':Icons.shopping_cart,'menu':Icons.menu,'star':Icons.star,
      'email':Icons.email,'lock':Icons.lock,'visibility':Icons.visibility,'phone':Icons.phone,
      'add':Icons.add,'delete':Icons.delete,'edit':Icons.edit,'notifications':Icons.notifications,
      'camera_alt':Icons.camera_alt,'image':Icons.image,'check':Icons.check,'arrow_back':Icons.arrow_back,
      'cupertino_home':CupertinoIcons.home,'cupertino_person':CupertinoIcons.person,
      'cupertino_search':CupertinoIcons.search,'cupertino_heart':CupertinoIcons.heart,
      'cupertino_settings':CupertinoIcons.settings,
    };
    String query='';
    final chosen=await showDialog<String>(
      context:_designerPanelContext??context,
      builder:(dialogContext)=>StatefulBuilder(
        builder:(context,refresh)=>AlertDialog(
          backgroundColor:panel,
          title:const Text('الأيقونات والصور',style:TextStyle(color:Colors.white)),
          content:SizedBox(
            width:420,
            height:MediaQuery.sizeOf(context).height*.55,
            child:Column(children:[
              TextField(
                onChanged:(value)=>refresh(()=>query=value),
                style:const TextStyle(color:Colors.white),
                decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن Material أو Cupertino'),
              ),
              Expanded(child:Builder(builder:(context){
                final names=choices.keys.where((name)=>name.contains(query.toLowerCase())).toList();
                return GridView.builder(
                  gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:4),
                  itemCount:names.length,
                  itemBuilder:(context,index){
                    final name=names[index];
                    return InkWell(
                      onTap:()=>Navigator.pop(dialogContext,name),
                      child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                        Icon(choices[name],color:cyan),
                        Text(name,style:const TextStyle(color:Colors.white70,fontSize:9)),
                      ]),
                    );
                  },
                );
              })),
            ]),
          ),
          actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء'))],
        ),
      ),
    );
    if(!mounted||chosen==null||selected==null)return;
    _snapshot();
    setState((){selected!.iconName=chosen;selected!.events['__boundIcon']='true';});
  }
  Future<void> _pickImageForSelected() async {
    final node=selected;if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً.')));return;}
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final bytes=result.files.first.bytes;if(bytes==null||bytes.isEmpty||bytes.length>3*1024*1024)return;
    final ext=result.files.first.extension?.toLowerCase()??'png';final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':'png';
    _snapshot();setState(()=>node.assetImage='data:image/$mime;base64,${base64Encode(bytes)}');_syncActivePage();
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
    final libraryTemplate = VisualBuilderComponentLibrary.template(key);
    if (libraryTemplate != null) {
      _snapshot();
      final component = VisualBuilderComponentLibrary.decodeComponent(jsonEncode({
        'format': VisualBuilderComponentLibrary.format,
        'schemaVersion': VisualBuilderComponentLibrary.schemaVersion,
        'id': 'template-' + key,
        'name': libraryTemplate['title'].toString(),
        'description': libraryTemplate['description'].toString(),
        'nodes': libraryTemplate['nodes'],
        'variables': <dynamic>[],
      }));
      final instance = VisualBuilderComponentLibrary.instantiate(
        component,
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes.map((node) => _Node.fromJson(node)).toList();
      setState(() {
        nodes..clear()..addAll(imported);
        nextId = instance.nextNodeId;
        selectedId = imported.isEmpty ? null : imported.first.id;
        selectedIds.clear();
        screenTitle = libraryTemplate['title'].toString();
        _previewVariables.clear();
        _previewTextOverrides.clear();
        _previewColorOverrides.clear();
        _previewNotice = null;
      });
      _syncActivePage();
      return;
    }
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
  String _variableValue(String? name,String fallback){if(name!=null&&_previewVariables.containsKey(name))return _previewVariables[name]?.toString()??'';for(final item in variables){if(item.name==name)return item.value;}if(fallback.contains('{{'))return const VisualDataBindingResolver().interpolate(fallback,_previewDataContext);return fallback;}
  String _previewNodeText(_Node node){final key=node.sharedTextKey;if(key!=null&&key.trim().isNotEmpty&&_previewSharedState.containsKey(key)){return _previewSharedState[key]?.toString()??_variableValue(node.textVariable,node.text);}return _variableValue(node.textVariable,node.text);}
  bool _previewNodeVisible(_Node node){if(!_nodeAccessAllowed(node))return false;final key=node.sharedVisibilityKey;if(key!=null&&key.trim().isNotEmpty){final value=_previewSharedState[key];return value is bool?value:true;}return _variableVisible(node.visibilityVariable);}
  bool _previewNodeValue(_Node node){final key=node.sharedValueKey;if(key==null||key.trim().isEmpty)return false;final value=_previewSharedState[key];return value is bool?value:false;}
  bool _variableVisible(String? name){if(name==null)return true;return _variableValue(name,'false').toLowerCase()=='true';}
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('listView',Icons.list_alt,'قائمة'),('gridView',Icons.grid_view,'شبكة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('checkbox',Icons.check_box_outlined,'مربع اختيار'),('switch',Icons.toggle_on_outlined,'مفتاح تبديل'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','checkbox','switch','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','gridView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final categoryItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory));
    final normalizedQuery=_paletteSearchQuery.trim().toLowerCase();
    final visibleItems=categoryItems.where((item)=>normalizedQuery.isEmpty||
      item.$1.toLowerCase().contains(normalizedQuery)||item.$3.toLowerCase().contains(normalizedQuery)).toList();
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
    return _panel(SingleChildScrollView(
      padding:const EdgeInsets.only(bottom:72),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
       const Text('عناصر التخطيط السريعة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:4,runSpacing:4,children:[
         _paletteItem('container',Icons.crop_square,'حاوية'),
         _paletteItem('column',Icons.view_agenda,'عمود'),
         _paletteItem('row',Icons.view_week,'صف'),
       ]),
       const SizedBox(height:6),
       Row(children:[
         Expanded(child:OutlinedButton.icon(onPressed:_showIconPicker,icon:const Icon(Icons.apps,size:13),label:const Text('الأيقونات',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
         const SizedBox(width:4),
         Expanded(child:OutlinedButton.icon(onPressed:_pickImageForSelected,icon:const Icon(Icons.image_outlined,size:13),label:const Text('ربط صورة',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
       ]),
       const SizedBox(height:8),
       const Text('قوالب جاهزة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:3,runSpacing:3,children:[for(final item in const [('checkout','إتمام الطلب'),('search','نموذج بحث'),('login','نموذج تسجيل دخول'),('product','بطاقة منتج'),('navigation','شريط تنقل سفلي'),('profile','ترويسة ملف شخصي'),('contact','نموذج تواصل'),('empty','حالة فارغة'),('stats','بطاقات إحصائية')])OutlinedButton(key:ValueKey('visual_builder_template_${item.$1}'),onPressed:()=>_insertReadyTemplate(item.$1),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:5,vertical:3),visualDensity:VisualDensity.compact),child:Text(item.$2,style:const TextStyle(fontSize:9)))]),
       const SizedBox(height:6),


      const Divider(color:Colors.white12,height:10),
      Wrap(spacing:3,runSpacing:3,children:[
        Tooltip(message:'حفظ كمكوّن قابل لإعادة الاستخدام',child:OutlinedButton.icon(onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,size:13),label:const Text('حفظ مكوّن',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
        Tooltip(message:'إدراج مكوّن محفوظ',child:OutlinedButton.icon(onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,size:13),label:const Text('مكوّن محفوظ',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
      ]),
      const Divider(color:Colors.white12,height:10),
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      TextField(
        key:const ValueKey('visual_builder_palette_search'),
        onChanged:(value)=>setState(()=>_paletteSearchQuery=value),
        style:const TextStyle(color:Colors.white,fontSize:12),
        decoration:InputDecoration(
          hintText:'ابحث عن عنصر… مثل زر أو صورة',
          hintStyle:const TextStyle(color:Colors.white38,fontSize:11),
          prefixIcon:const Icon(Icons.search,color:cyan,size:18),
          suffixIcon:_paletteSearchQuery.isEmpty?null:IconButton(
            tooltip:'مسح البحث',
            onPressed:()=>setState(()=>_paletteSearchQuery=''),
            icon:const Icon(Icons.close,color:Colors.white54,size:16),
          ),
          filled:true,
          fillColor:bg,
          isDense:true,
          contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
          border:OutlineInputBorder(borderRadius:BorderRadius.circular(10),borderSide:BorderSide.none),
        ),
      ),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_palette_category_1'):null,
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
      if(visibleItems.isEmpty)
        const Padding(
          padding:EdgeInsets.symmetric(vertical:18,horizontal:8),
          child:Text('لا توجد عناصر مطابقة. جرّب كلمة بحث أخرى أو غيّر التصنيف.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:11)),
        )
      else
        Column(children:[
          for(final item in visibleItems)
            Padding(
              padding:const EdgeInsets.only(bottom:7),
              child:_paletteItem(item.$1,item.$2,item.$3),
            ),
        ]),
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
    ]),
    ));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>_walkNodes(nodes).where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}_syncActivePage();});
  }

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}_syncActivePage();});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}_syncActivePage();});
  }

  void _matchSelectedHeights(){
    // Resolve selection against the live tree immediately before mutation.
    // This avoids applying stale node references when the active page has
    // just been restored or synchronized from its persisted page snapshot.
    final selectedNodeIds=<int>{
      ...selectedIds,
      if(selectedId!=null) selectedId!,
    };
    final group=_walkNodes(nodes)
        .where((node)=>selectedNodeIds.contains(node.id))
        .toList(growable:false);
    if(group.length<2)return;
    final height=group
        .map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0))
        .reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){
      for(final node in group){
        node.height=height;
      }
    });
    // Persist a deep copy only after the live nodes have been updated.
    _syncActivePage();
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
      _syncActivePage();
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
      _syncActivePage();
    });
  }

  void _duplicateSelected(){
    final chosen=selectedIds.isNotEmpty?nodes.where((node)=>selectedIds.contains(node.id)).toList():< _Node >[];
    final siblings=selectedId==null?nodes:(_siblingsForNode(selectedId!)??nodes);
    final source=chosen.isNotEmpty?chosen:(selectedId==null?<_Node>[]:siblings.where((node)=>node.id==selectedId).toList());
    if(source.isEmpty)return;
    final lastIndex=siblings.indexWhere((node)=>node.id==source.last.id);
    if(lastIndex<0)return;
    _snapshot();
    final copies=source.map(_cloneWithFreshIds).toList();
    setState((){
      siblings.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
      _syncActivePage();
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
  Object? _evaluatePreviewExpression(String expression,Map<String,Object?> variables){
    try{
      return VisualPreviewRuntime().execute(
        [{'type':'setVariable','inputs':{'name':'__preview_value','expression':expression}}],
        initialVariables:variables,
      ).variables['__preview_value'];
    }catch(_){return expression;}
  }

  List<Map<String,dynamic>> _prepareLivePreviewBlocks(List<Map<String,dynamic>> source){
    final output=<Map<String,dynamic>>[];
    for(final raw in source){
      final block=Map<String,dynamic>.from(raw);
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      if(type=='writeAppState'){
        final key=inputs['key']?.toString().trim()??'';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']='__bisho_shared_$key'
            ..['expression']=inputs['expression']??'null';
        }
      }else if(type=='readAppState'||type=='readRouteArgument'){
        final key=inputs['key']?.toString().trim()??'';
        final variable=inputs['variable']?.toString().trim()??'value';
        final prefix=type=='readAppState'?'__bisho_shared_':'__bisho_route_';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']=variable
            ..['expression']='$prefix$key';
        }
      }else if(type=='navigate'){
        final mode=inputs['navigationMode']?.toString()??'push';
        _previewPendingNavigationMode=mode;
        if(mode=='pop')inputs['screenId']=_previewNavigationStack.isEmpty?null:_previewNavigationStack.last;
        final rawArgs=inputs['arguments'];
        if(rawArgs is Map){
          output.add({
            'type':'setVariable',
            'inputs':{
              'name':'__bisho_route_arguments',
              'expression':{'type':'literal','inputs':{'value':Map<String,dynamic>.from(rawArgs)}},
            },
          });
        }
        block['inputs']=inputs;
      }
      if(inputs['elseBlocks'] is List)inputs['elseBlocks']=_prepareLivePreviewBlocks(_asPreviewBlockList(inputs['elseBlocks']));
      block['inputs']=inputs;
      for(final key in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[key] is List)block[key]=_prepareLivePreviewBlocks(_asPreviewBlockList(block[key]));
      }
      if(block['next'] is Map)block['next']=_prepareLivePreviewBlocks([Map<String,dynamic>.from(block['next'] as Map)]).first;
      output.add(block);
    }
    return output;
  }

  List<Map<String,dynamic>> _asPreviewBlockList(Object? raw)=>raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];

  void _seedPreviewRouteFallbacks(List<Map<String,dynamic>> blocks,Map<String,Object?> initial){
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final key=inputs['key']?.toString().trim()??'';
      if(type=='readAppState'&&key.isNotEmpty){
        final name='__bisho_shared_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }else if(type=='readRouteArgument'&&key.isNotEmpty){
        final name='__bisho_route_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }
      for(final branch in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[branch] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(block[branch]),initial);
      }
      if(inputs['elseBlocks'] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(inputs['elseBlocks']),initial);
      if(block['next'] is Map)_seedPreviewRouteFallbacks([Map<String,dynamic>.from(block['next'] as Map)],initial);
    }
  }

  void _recordPreviewDebug(String category,String message,{bool error=false,String? blockType,int? elementId,Object? details}) {
    final currentPage=pages.where((page)=>page.id==activePageId).toList();
    _previewDebugLogs.insert(0,{'time':DateTime.now().toIso8601String(),'category':category,'message':message,'error':error,'screen':currentPage.isEmpty?screenTitle:currentPage.first.title,'element':elementId==null?null:'#$elementId','block':blockType,if(details!=null)'details':details});
    if(_previewDebugLogs.length>500)_previewDebugLogs.removeLast();
    if(mounted)setState((){});
  }
  void _mutatePreviewDebugValue(String scope,String key,Object? value) {
    if(!mounted)return;
    setState((){
      switch(scope){
        case 'shared':
          _previewSharedState[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'event':
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'route':
          _previewRouteArguments[key]=value;
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          _previewDataContext['__bisho_route_$key']=value;
          break;
      }
    });
    _recordPreviewDebug('State','تعديل مباشر · $scope.$key',details:jsonEncode(value));
  }
  Object? _parsePreviewDebugValue(String raw) {
    final value=raw.trim();if(value.isEmpty)return '';
    try{return jsonDecode(value);}catch(_){}
    if(value=='true')return true;if(value=='false')return false;if(value=='null')return null;
    return num.tryParse(value)??raw;
  }
  Future<void> _showLiveDebugger() async {
    if(!_livePreviewMode){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('شغّل المعاينة الحية أولاً.')));return;}
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:panel,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(20))),builder:(sheetContext)=>StatefulBuilder(builder:(context,refresh)=>SizedBox(height:MediaQuery.sizeOf(context).height*.84,child:Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
      Row(children:[const Icon(Icons.bug_report_outlined,color:cyan),const SizedBox(width:8),const Expanded(child:Text('مصحح التشغيل المباشر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900))),IconButton(tooltip:'مسح السجل',onPressed:(){setState((){_previewDebugLogs.clear();_previewApiLogs.clear();});refresh((){});},icon:const Icon(Icons.delete_sweep_outlined,color:Colors.white70)),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white70))]),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final item in const [(0,'الحالة والمتغيرات'),(1,'سجل التنفيذ'),(2,'قاعدة البيانات'),(3,'الشبكة API')])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(label:Text(item.$2),selected:_previewDebugTab==item.$1,onSelected:(_){setState(()=>_previewDebugTab=item.$1);refresh((){});},selectedColor:cyan))])),
      const Divider(color:Color(0x33475570)),
      Expanded(child:Builder(builder:(context){
        if(_previewDebugTab==0){
          Widget valueEditor(String scope,String key,Object? value){
            return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[
              Expanded(flex:4,child:Text(key,style:const TextStyle(color:Colors.white70,fontSize:11),overflow:TextOverflow.ellipsis)),
              Expanded(flex:6,child:TextFormField(
                key:ValueKey('debug_${scope}_${key}_${value}'),
                initialValue:jsonEncode(value),
                style:const TextStyle(color:Colors.white,fontSize:11),
                decoration:const InputDecoration(isDense:true,filled:true,fillColor:bg,border:OutlineInputBorder()),
                onFieldSubmitted:(raw){_mutatePreviewDebugValue(scope,key,_parsePreviewDebugValue(raw));refresh((){});},
              )),
            ]));
          }
          return ListView(children:[
            const Text('VisualAppState · تعديل فوري',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800)),
            if(_previewSharedState.isEmpty)const Text('لا توجد قيم حالة مشتركة بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewSharedState.entries)valueEditor('shared',entry.key,entry.value),
            const SizedBox(height:10),const Text('Event Variables · متغيرات الحدث',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewVariables.isEmpty)const Text('لا توجد متغيرات حدث بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewVariables.entries)valueEditor('event',entry.key,entry.value),
            const SizedBox(height:10),const Text('Route Arguments · وسائط التنقل',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewRouteArguments.isEmpty)const Text('لا توجد وسائط تنقل بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewRouteArguments.entries)valueEditor('route',entry.key,entry.value),
            const Padding(padding:EdgeInsets.only(top:8),child:Text('اكتب قيمة JSON ثم اضغط Enter لتحديث المعاينة مباشرة.',style:TextStyle(color:Colors.white38,fontSize:10))),
          ]);
        }
        if(_previewDebugTab==1){
          final logs=_previewDebugLogs.where((e)=>_previewDebugFilter=='All'||(_previewDebugFilter=='Errors'&&e['error']==true)||(_previewDebugFilter=='Network'&&e['category']=='Network')||(_previewDebugFilter=='Database'&&e['category']=='Database')).toList();
          return Column(children:[
            Wrap(spacing:4,children:[for(final filter in const ['All','Errors','Network','Database'])ChoiceChip(label:Text(filter),selected:_previewDebugFilter==filter,onSelected:(_){setState(()=>_previewDebugFilter=filter);refresh((){});})]),
            Expanded(child:logs.isEmpty?const Center(child:Text('لا توجد سجلات.',style:TextStyle(color:Colors.white54))):ListView.builder(itemCount:logs.length,itemBuilder:(context,index){final e=logs[index],failed=e['error']==true;return Container(margin:const EdgeInsets.symmetric(vertical:3),padding:const EdgeInsets.all(8),decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:failed?const Color(0x99EF4444):const Color(0x33475570))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Text(e['category'].toString(),style:TextStyle(color:failed?const Color(0xFFF87171):cyan,fontSize:10,fontWeight:FontWeight.bold)),const Spacer(),Text(e['time'].toString().substring(11,19),style:const TextStyle(color:Colors.white38,fontSize:9))]),Text(e['message'].toString(),style:TextStyle(color:failed?const Color(0xFFFCA5A5):Colors.white,fontSize:11)),Text([e['screen'],e['element'],e['block']].where((v)=>v!=null).join(' · '),style:const TextStyle(color:Colors.white38,fontSize:9)),if(e['details']!=null)Text(e['details'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9))]));})),
          ]);
        }
        if(_previewDebugTab==2){
          final engine=_previewDatabase;
          final snapshot=engine?.snapshot()??<String,List<Map<String,Object?>>>{};
          return ListView(children:[
            Row(children:[
              const Expanded(child:Text('Live DB Inspector · قاعدة بيانات المعاينة',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800))),
              IconButton(tooltip:'تحديث الجداول والسجلات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
            ]),
            const Text('المحرك الحالي محاكي SQLite داخل الذاكرة؛ يعرض سجلات عمليات المعاينة الحالية.',style:TextStyle(color:Colors.white54,fontSize:10)),
            if(_databaseSchema.tables.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد جداول. أنشئ مخطط قاعدة البيانات أولاً.',style:TextStyle(color:Colors.white54))),
            for(final definition in _databaseSchema.tables)
              Builder(builder:(_){
                final rows=snapshot[definition.name]??<Map<String,Object?>>[];
                final columns=definition.columns.map((column)=>column.name).toList();
                return ExpansionTile(
                  key:PageStorageKey<String>('debug_db_${definition.name}'),
                  title:Text(definition.name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('${rows.length} سجل · ${columns.length} عمود',style:const TextStyle(color:Colors.white54,fontSize:10)),
                  children:[
                    Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
                      onPressed:engine==null?null:(){
                        final removed=engine.clearTable(definition.name);
                        setState((){
                          _previewDataContext['database.${definition.name}.rows']=<Map<String,Object?>>[];
                          if(_previewSharedState.containsKey('database.${definition.name}.rows'))_previewSharedState['database.${definition.name}.rows']=<Map<String,Object?>>[];
                        });
                        _recordPreviewDebug('Database','Clear Table · ${definition.name}',details:'تم حذف $removed سجل من محرك المعاينة.');
                        refresh((){});
                      },
                      icon:const Icon(Icons.delete_sweep_outlined,color:Color(0xFFF87171),size:17),
                      label:const Text('تفريغ الجدول'),
                    )),
                    if(rows.isEmpty)const Padding(padding:EdgeInsets.all(10),child:Text('الجدول فارغ.',style:TextStyle(color:Colors.white38,fontSize:10))),
                    if(rows.isNotEmpty&&columns.isNotEmpty)SingleChildScrollView(
                      scrollDirection:Axis.horizontal,
                      child:DataTable(
                        headingRowHeight:36,dataRowMinHeight:32,dataRowMaxHeight:56,
                        columns:[for(final column in columns)DataColumn(label:Text(column,style:const TextStyle(color:cyan,fontSize:10)))],
                        rows:[for(final row in rows)DataRow(cells:[for(final column in columns)DataCell(ConstrainedBox(constraints:const BoxConstraints(maxWidth:180),child:Text(jsonEncode(row[column]),style:const TextStyle(color:Colors.white70,fontSize:10),overflow:TextOverflow.ellipsis)))])],
                      ),
                    ),
                  ],
                );
              }),
          ]);
        }
        return ListView(children:[
          Row(children:[
            const Expanded(child:Text('Live Network / API Inspector · سجل REST',style:TextStyle(color:cyan,fontWeight:FontWeight.w800))),
            IconButton(tooltip:'تحديث سجل الطلبات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
          ]),
          if(_previewApiLogs.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد طلبات REST منفذة في هذه المعاينة بعد.',style:TextStyle(color:Colors.white54,fontSize:11))),
          for(final e in _previewApiLogs)Container(
            margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
            decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:e['error']!=null?const Color(0x667F1D1D):const Color(0x33475570))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Wrap(spacing:8,runSpacing:4,children:[
                Text(e['method'].toString(),style:const TextStyle(color:cyan,fontWeight:FontWeight.w900,fontSize:11)),
                Text('HTTP ${e['status']}',style:TextStyle(color:e['error']!=null?const Color(0xFFF87171):const Color(0xFF10B981),fontWeight:FontWeight.bold,fontSize:11)),
                Text('${e['durationMs']??0} ms',style:const TextStyle(color:Colors.white54,fontSize:10)),
              ]),
              Text(e['name'].toString(),style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700)),
              SelectableText(e['url'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9)),
              const SizedBox(height:5),
              const Text('Response Body',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.bold)),
              SelectableText(e['response'] is String?e['response'].toString():const JsonEncoder.withIndent('  ').convert(e['response']),style:const TextStyle(color:Colors.white70,fontSize:10)),
              if(e['error']!=null&&e['error'].toString().isNotEmpty)Padding(padding:const EdgeInsets.only(top:5),child:Text('Error: ${e['error']}',style:const TextStyle(color:Color(0xFFF87171),fontSize:10))),
            ]),
          ),
        ]);
      })),
    ]))))));
  }

  Future<void> _runLiveEvent(_Node node) async {
    if(!_livePreviewMode)return;
    try{
      final initial=<String,Object?>{for(final variable in variables)variable.name:(variable.value=='true'?true:variable.value=='false'?false:num.tryParse(variable.value)??variable.value)}..addAll(_previewVariables);
      for(final entry in _previewSharedState.entries){
        initial[entry.key]=entry.value;
        initial['__bisho_shared_${entry.key}']=entry.value;
      }
      for(final entry in _previewRouteArguments.entries){
        initial['__bisho_route_${entry.key}']=entry.value;
      }
      _seedPreviewRouteFallbacks(_visualBlocks(node,'onPressed'),initial);
      _previewPendingNavigationMode=null;
      final endpoints=<String,VisualMockEndpoint>{for(final endpoint in _mockEndpoints)endpoint.id:endpoint};
      _recordPreviewDebug('Trace','بدء onPressed',elementId:node.id,blockType:'event');
      final execution=await VisualMockApiAstExecutor().execute(
        _prepareLivePreviewBlocks(_visualBlocks(node,'onPressed')),
        endpoints:endpoints,
        onTrace:(block,step)=>_recordPreviewDebug('Trace','الخطوة $step · ${block['type']??'unknown'} · ${block['id']??'بدون معرّف'}',elementId:node.id,blockType:block['type']?.toString()),
        onError:(block,step,error)=>_recordPreviewDebug('Errors','فشل تنفيذ الخطوة $step · ${block['type']??'unknown'} · ${error.toString()}',error:true,elementId:node.id,blockType:block['type']?.toString(),details:'Block ID: ${block['id']??'unknown'} · Inputs: ${jsonEncode(block['inputs']??{})}'),
        onExternalOperation:(type,inputs,values)=>_executePreviewExternalOperation(type,inputs,values),
        initialVariables:initial,
        onState:(endpointId,response){
          if(!mounted)return;
          setState((){
            _lastMockApiResult=response;
            if(response.state==VisualMockApiState.loading){
              _previewNotice='جار تحميل بيانات '+endpointId+'...';
            }else if(response.isSuccess){
              if(response.data is Map)_previewDataContext.addAll(Map<String,Object?>.from(response.data as Map));
              _previewNotice='نجح الطلب '+response.statusCode.toString()+' · '+endpointId;
            }else{
              _previewNotice='خطأ '+response.statusCode.toString()+': '+(response.errorMessage??'');
            }
          });
        },
      );
      if(!mounted)return;
      final result=execution.runtimeResult;
      final sharedUpdates=<String,Object?>{};
      for(final entry in result.variables.entries){
        if(entry.key.startsWith('__bisho_shared_'))sharedUpdates[entry.key.substring('__bisho_shared_'.length)]=entry.value;
      }
      final rawRouteArguments=result.variables['__bisho_route_arguments'];
      final nextRouteArguments=<String,Object?>{};
      if(rawRouteArguments is Map){
        for(final entry in rawRouteArguments.entries){
          final value=entry.value;
          if(value is Map&&value[r'$state'] is String){
            final key=value[r'$state'].toString();
            nextRouteArguments[entry.key.toString()]=result.variables['__bisho_shared_$key']??sharedUpdates[key]??_previewSharedState[key];
          }else if(value is Map&&value[r'$expression'] is String){
            nextRouteArguments[entry.key.toString()]=_evaluatePreviewExpression(value[r'$expression'].toString(),result.variables);
          }else{
            nextRouteArguments[entry.key.toString()]=value;
          }
        }
      }
      final cleanVariables=<String,Object?>{
        for(final entry in result.variables.entries)
          if(!entry.key.startsWith('__bisho_')&&entry.key!='__bisho_route_arguments')entry.key:entry.value,
      };
      setState((){
        _previewVariables..clear()..addAll(cleanVariables)..addAll(nextRouteArguments);
        _previewSharedState.addAll(sharedUpdates);
        _previewDataContext..addAll(cleanVariables)..addAll(sharedUpdates)..addAll(nextRouteArguments);
        if(rawRouteArguments is Map)_previewRouteArguments..clear()..addAll(nextRouteArguments);
        _previewTextOverrides.addAll(result.textUpdates);
        _previewColorOverrides.addAll(result.colorUpdates);
        if(execution.apiResults.isEmpty){
          _previewNotice=result.messages.isEmpty?'تم تنفيذ '+result.steps.toString()+' خطوة آمنة.':result.messages.join(' · ');
        }else if(result.messages.isNotEmpty){
          _previewNotice=result.messages.join(' · ');
        }
      });
      _recordPreviewDebug('Trace','اكتمل الحدث · ${result.steps} خطوة',elementId:node.id,blockType:'event');
      _enforceCurrentPreviewRoute();
      final target=result.navigationTarget;
      if(target!=null&&pages.any((page)=>page.id==target)){
        switch(_previewPendingNavigationMode){
          case 'push':_previewNavigationStack.add(activePageId);break;
          case 'replace':break;
          case 'clearStack':_previewNavigationStack.clear();break;
          case 'pop':if(_previewNavigationStack.isNotEmpty)_previewNavigationStack.removeLast();break;
        }
        _openPage(target);
      }
    }catch(error){_recordPreviewDebug('Errors','تعذر تنفيذ المعاينة: '+error.toString(),error:true,elementId:node.id,blockType:'event');if(mounted)setState(()=>_previewNotice='تعذر تنفيذ المعاينة: '+error.toString());}
  }
  Future<void> _loadMockEndpoints() async {
    try {
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString('visual_builder_mock_endpoints_v1');      if(raw==null||raw.isEmpty)return;
      final decoded=jsonDecode(raw);
      if(decoded is! List)return;
      final loaded=decoded.whereType<Map>().map((item)=>VisualMockEndpoint.fromJson(Map<String,dynamic>.from(item))).toList();      if(mounted)setState((){_mockEndpoints..clear()..addAll(loaded);});    } catch (_) {}
  }

  Future<void> _persistMockEndpoint(VisualMockEndpoint endpoint) async {
    final prefs=await SharedPreferences.getInstance();
    final updated=<VisualMockEndpoint>[..._mockEndpoints.where((item)=>item.id!=endpoint.id),endpoint];
    await prefs.setString('visual_builder_mock_endpoints_v1',jsonEncode(updated.map((item)=>item.toJson()).toList()));
    if(mounted)setState((){_mockEndpoints..clear()..addAll(updated);});
  }

  List<_Node> _buildBoundListChildren(_Node listNode) {
    final items=const VisualDataBindingResolver().expandList(_previewDataContext,listNode.text).take(50).toList();
    final result=< _Node >[];
    for(var itemIndex=0;itemIndex<items.length;itemIndex++){
      var sequence=0;
      _Node clone(_Node source){        final id=-((listNode.id.abs()+1)*100000+(itemIndex+1)*1000+(sequence++));
        final copy=_Node(id,source.kind,
          const VisualDataBindingResolver().interpolate(source.text,_previewDataContext,scope:{'item':items[itemIndex]}),
          color:source.color,background:source.background,size:source.size,padding:source.padding,
          radius:source.radius,height:source.height,width:source.width,spacing:source.spacing,
          marginHorizontal:source.marginHorizontal,alignment:source.alignment,fontFamily:source.fontFamily,          children:source.children.map(clone).toList(),events:Map<String,String>.from(source.events));
        copy.textVariable=null;copy.visibilityVariable=source.visibilityVariable;
        copy.assetImage=source.assetImage;copy.iconName=source.iconName;
        return copy;
      }
      for(final template in listNode.children){result.add(clone(template));}
    }
    return result;
  }

  Future<void> _showDataApiWorkbench() async {
    final id=TextEditingController(text:_mockEndpoints.isEmpty?'users':_mockEndpoints.first.id);
    final name=TextEditingController(text:_mockEndpoints.isEmpty?'مستخدمون':_mockEndpoints.first.name);
    final path=TextEditingController(text:_mockEndpoints.isEmpty?'/users':_mockEndpoints.first.path);
    final delay=TextEditingController(text:_mockEndpoints.isEmpty?'300':_mockEndpoints.first.delayMs.toString());
    final json=TextEditingController(text:_mockEndpoints.isEmpty?'{"user":{"name":"سارة","email":"sara@example.com"},"products":[{"name":"قلم","price":5},{"name":"دفتر","price":12}]}':_mockEndpoints.first.successJson);
    final error=TextEditingController(text:_mockEndpoints.isEmpty?'تعذر تحميل البيانات':_mockEndpoints.first.errorMessage);
    final binding=TextEditingController(text:'user.name');
    var errorStatus=500;
    try {
      await showDialog<void>(context:_designerPanelContext??context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
        backgroundColor:panel,
        title:const Text('محاكي API وربط البيانات',style:TextStyle(color:Colors.white)),
        content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('محاكاة محلية بالكامل — لا يوجد اتصال إنترنت.',style:TextStyle(color:Colors.white70)),
          if(_mockEndpoints.isNotEmpty)Wrap(spacing:6,children:_mockEndpoints.map((endpoint)=>ActionChip(label:Text(endpoint.name),onPressed:(){refresh((){id.text=endpoint.id;name.text=endpoint.name;path.text=endpoint.path;delay.text=endpoint.delayMs.toString();json.text=endpoint.successJson;error.text=endpoint.errorMessage;errorStatus=endpoint.errorStatus;});})).toList()),
          TextField(controller:id,decoration:const InputDecoration(labelText:'معرف نقطة الاتصال')),
          TextField(controller:name,decoration:const InputDecoration(labelText:'الاسم')),
          TextField(controller:path,decoration:const InputDecoration(labelText:'المسار المحلي مثل /users')),
          TextField(controller:delay,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'تأخير التحميل (ms)')),
          TextField(controller:json,maxLines:4,decoration:const InputDecoration(labelText:'Success 200 · JSON')),
          Align(alignment:AlignmentDirectional.centerStart,child:Wrap(spacing:8,children:[ChoiceChip(label:const Text('400'),selected:errorStatus==400,onSelected:(_)=>refresh(()=>errorStatus=400)),ChoiceChip(label:const Text('500'),selected:errorStatus==500,onSelected:(_)=>refresh(()=>errorStatus=500))])),
          TextField(controller:error,decoration:const InputDecoration(labelText:'رسالة الخطأ')),
          const Divider(height:22),
          const Text('ربط العنصر المحدد بمسار JSON',style:TextStyle(color:Colors.white)),
          TextField(controller:binding,decoration:const InputDecoration(labelText:'user.name أو products أو user.avatar')),
          Wrap(spacing:6,children:[
            TextButton(key:const ValueKey('visual_bind_selected_text'),onPressed:selected==null?null:(){
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState(()=>selected!.text='{{'+pathValue+'}}');_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط النص')),
            TextButton(key:const ValueKey('visual_bind_selected_image'),onPressed:selected==null?null:(){
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState(()=>selected!.text='{{'+pathValue+'}}');_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط رابط الصورة')),
            TextButton(key:const ValueKey('visual_bind_selected_list'),onPressed:selected==null?null:(){
              final node=selected!;
              final pathValue=binding.text.trim().replaceAll('{','').replaceAll('}','');
              _snapshot();setState((){
                if(!const {'listView','gridView'}.contains(node.kind))node.kind='listView';node.text='{{'+pathValue+'}}';
                if(node.children.isEmpty)node.children.add(_Node(nextId++,'text','{{item.name}}'));
              });_syncActivePage();Navigator.pop(dialogContext);
            },child:const Text('ربط قائمة')),
          ]),
          Wrap(spacing:6,children:[
            FilledButton(key:const ValueKey('visual_mock_api_save_endpoint'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                await _persistMockEndpoint(endpoint);
                if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content:Text('تم حفظ نقطة الاتصال محلياً.')));
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('تعذر الحفظ: '+e.toString())));}            },child:const Text('حفظ')),
            OutlinedButton(key:const ValueKey('visual_mock_api_test_success'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                final result=await VisualMockApiSimulator().execute(endpoint,succeed:true,onLoading:(value){if(mounted){setState(()=>_lastMockApiResult=value);refresh((){});}});
                if(!mounted)return;
                setState((){
                  _lastMockApiResult=result;
                  if(result.data is Map)_previewDataContext.addAll(Map<String,Object?>.from(result.data as Map));
                  _previewNotice='نجح Mock API: '+result.statusCode.toString();
                });
                refresh((){});
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('خطأ المحاكاة: '+e.toString())));}
            },child:const Text('اختبار نجاح')),
            OutlinedButton(key:const ValueKey('visual_mock_api_test_error'),onPressed:()async{
              try{
                final endpoint=VisualMockEndpoint.fromJson({'id':id.text.trim(),'name':name.text.trim(),'method':'GET','path':path.text.trim(),'delayMs':int.tryParse(delay.text)??300,'successStatus':200,'successJson':json.text,'errorStatus':errorStatus,'errorMessage':error.text});
                final result=await VisualMockApiSimulator().execute(endpoint,succeed:false,onLoading:(value){if(mounted){setState(()=>_lastMockApiResult=value);refresh((){});}});
                if(!mounted)return;
                setState(()=>_lastMockApiResult=result);
                refresh((){});
              }catch(e){if(dialogContext.mounted)ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content:Text('خطأ المحاكاة: '+e.toString())));}
            },child:const Text('اختبار خطأ')),
          ]),
          if(_lastMockApiResult!=null)Text(
            _lastMockApiResult!.state==VisualMockApiState.loading?'Loading...':
            _lastMockApiResult!.isSuccess?'Success '+_lastMockApiResult!.statusCode.toString():
            'Error '+_lastMockApiResult!.statusCode.toString()+': '+(_lastMockApiResult!.errorMessage??''),
            style:const TextStyle(color:Color(0xFF10B981)),
          ),
          const Text('استخدم {{user.name}} للنصوص و{{products}} للقوائم. أضف كتلة Mock API إلى حدث الزر لتشغيل فروع AST.',style:TextStyle(color:Colors.white54,fontSize:11)),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق'))],
      )));
    }finally{
      // showDialog completes when pop starts; let the reverse transition detach
      // its TextFields before disposing their controllers.
      await Future<void>.delayed(const Duration(milliseconds:300));
      id.dispose();name.dispose();path.dispose();delay.dispose();json.dispose();error.dispose();binding.dispose();
    }
  }

  void _updateSmartGuides(Offset globalPosition){
    final object=_canvasSurfaceKey.currentContext?.findRenderObject();if(object is! RenderBox||!object.hasSize)return;
    final local=object.globalToLocal(globalPosition),size=object.size;final xs=<double>[],ys=<double>[];final cx=size.width/2,cy=size.height/2;
    if((local.dx-cx).abs()<9)xs.add(cx);if((local.dy-cy).abs()<9)ys.add(cy);
    for(final entry in _nodeGuideKeys.entries){if(entry.key==_draggingGuideNodeId)continue;final target=entry.value.currentContext?.findRenderObject();if(target is! RenderBox||!target.hasSize)continue;final origin=object.globalToLocal(target.localToGlobal(Offset.zero));final center=origin+Offset(target.size.width/2,target.size.height/2);final xCandidates=<double>[origin.dx,center.dx,origin.dx+target.size.width];final yCandidates=<double>[origin.dy,center.dy,origin.dy+target.size.height];for(final x in xCandidates){if((local.dx-x).abs()<8)xs.add(x);}for(final y in yCandidates){if((local.dy-y).abs()<8)ys.add(y);}}
    final nextX=xs.toSet().toList()..sort(),nextY=ys.toSet().toList()..sort();if(mounted&&(nextX.toString()!=_smartGuideXs.toString()||nextY.toString()!=_smartGuideYs.toString()))setState((){_smartGuideXs=nextX;_smartGuideYs=nextY;});
  }
  void _clearSmartGuides(){if(mounted)setState((){_smartGuideXs=<double>[];_smartGuideYs=<double>[];_draggingGuideNodeId=null;});}

  Widget _previewTreeNode(_Node n,{int? index,bool root=false}){

    final active=n.id==selectedId||selectedIds.contains(n.id);
    final c=Color(n.color);
    Widget content;
    if(const {'column','row','container','card','listView','gridView','drawer','expanded','padding','center'}.contains(n.kind)){
      final children=(n.kind=='listView'||n.kind=='gridView')&&n.text.contains('{{')?_buildBoundListChildren(n):n.children;
      final empty=children.isEmpty;
      final rendered=empty
        ? <Widget>[Container(
            constraints:const BoxConstraints(minHeight:54,minWidth:70),
            alignment:Alignment.center,
            decoration:BoxDecoration(border:Border.all(color:const Color(0xFF60A5FA)),borderRadius:BorderRadius.circular(7),color:const Color(0xFFEFF6FF)),
            child:Text(n.kind=='drawer'?'قائمة جانبية':'أفلت عنصراً هنا',style:const TextStyle(color:Color(0xFF2563EB),fontSize:10)),
          )]
        : children.map((child)=>_previewNestedDropTarget(child,children)).toList();
      if(n.text.trim().isNotEmpty){
        rendered.insert(0,Padding(
          padding:const EdgeInsets.only(bottom:4),
          child:Text(
            _previewNodeText(n),
            style:TextStyle(color:Color(n.color),fontSize:n.size,fontWeight:FontWeight.w700,fontFamily:n.fontFamily),
          ),
        ));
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
              : n.kind=='gridView'
                ? GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,children:rendered)
                : n.height>0&&const {'container','card','drawer'}.contains(n.kind)
                ? SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered))
                : Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:rendered);
            return SizedBox(
              width:n.width>0?n.width:null,
              child:AnimatedContainer(
              duration:const Duration(milliseconds:120),
              constraints:const BoxConstraints(minHeight:64,minWidth:84),
              padding:EdgeInsets.all(n.padding),
              alignment:n.kind=='center'?Alignment.center:null,
              decoration:BoxDecoration(
                color:n.kind=='container'||n.kind=='card'||n.kind=='drawer'?Color(n.background):const Color(0xFFF8FAFC),
                border:Border.all(color:border,width:isHovering?2.5:1),
                borderRadius:BorderRadius.circular(n.radius),
                boxShadow:isHovering?const [BoxShadow(color:Color(0x553B82F6),blurRadius:9,spreadRadius:1)]:const [],
              ),
              child:child,
              ),
            );
          },
        ),
      );
    }else{
      switch(n.kind){
        case 'heading':content=Text(_previewTextOverrides[n.id]??_previewNodeText(n),style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:Color(_previewColorOverrides[n.id]??n.color),fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'text':content=Text(_previewTextOverrides[n.id]??_previewNodeText(n),style:TextStyle(fontSize:n.size,color:Color(_previewColorOverrides[n.id]??n.color),height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
        case 'button':content=FilledButton(onPressed:()=>_livePreviewMode?_runLiveEvent(n):n.actionTargetPageId==null?null:_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),visualDensity:VisualDensity.compact,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(_previewNodeText(n),style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'image':{
          final source=_previewNodeText(n);
          final isDataImage=source.startsWith('data:image/');
          final boundRemote=n.text.contains('{{')&&source.startsWith('http');
          final isLocalFile=source.isNotEmpty&&!isDataImage&&!source.startsWith('http://')&&!source.startsWith('https://')&&!boundRemote;
          final double imageHeight=n.height==0?160.0:n.height;
          content=ClipRRect(
            borderRadius:BorderRadius.circular(n.radius),
            child:isDataImage
              ?Image.memory(base64Decode(source.substring(source.indexOf(',')+1)),height:imageHeight,width:double.infinity,fit:BoxFit.cover)
              :boundRemote
                ?const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))
                :isLocalFile
                  ?Image.file(File(source),height:imageHeight,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35))))
                  :Image.network(source,height:imageHeight,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))),
          );
          break;
        }
        case 'card':content=Container(padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:Color(_previewColorOverrides[n.id]??n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(_previewNodeText(n),style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
        case 'nav':content=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
        case 'checkbox':{final key=n.sharedValueKey?.trim()??'';content=CheckboxListTile(value:_previewNodeValue(n),onChanged:!_livePreviewMode||key.isEmpty?null:(value){if(value!=null)setState(()=>_previewSharedState[key]=value);},title:Text(n.text));break;}
        case 'switch':{final key=n.sharedValueKey?.trim()??'';content=SwitchListTile(value:_previewNodeValue(n),onChanged:!_livePreviewMode||key.isEmpty?null:(value)=>setState(()=>_previewSharedState[key]=value),title:Text(n.text));break;}
        case 'input':{final key=n.sharedValueKey?.trim()??'';content=TextField(
           enabled:true,
           onTap:()=>_selectNode(n),
           onChanged:(value){_previewTextOverrides[n.id]=value;if(_livePreviewMode&&key.isNotEmpty)setState(()=>_previewSharedState[key]=value);},
           decoration:InputDecoration(isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:8),hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))),
         );break;}
case 'icon':content=Icon(_iconData(n.iconName),color:c,size:32);break;
        case 'divider':content=const Divider();break;
        default:content=SizedBox(height:n.height>0?n.height:18);
      }
    }
    if(n.events['__boundIcon']=='true')content=Row(mainAxisSize:MainAxisSize.min,children:[Icon(_iconData(n.iconName),color:c,size:20),const SizedBox(width:5),Flexible(child:content)]);
    if(n.assetImage!=null){final imageBytes=base64Decode(n.assetImage!.split(',').last);content=Stack(alignment:Alignment.center,children:[Positioned.fill(child:Image.memory(imageBytes,fit:BoxFit.cover)),content]);}
    return Visibility(visible:_previewNodeVisible(n),child:Draggable<int>(
      data:n.id,
      maxSimultaneousDrags:_livePreviewMode?0:1,
      onDragStarted:()=>setState(()=>_draggingGuideNodeId=n.id),
      onDragUpdate:(details)=>_updateSmartGuides(details.globalPosition),
      onDragEnd:(_)=>_clearSmartGuides(),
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
        onLongPress:_livePreviewMode?null:()=>_toggleGroupNode(n),
        onDoubleTap:_livePreviewMode?null:()=>_editInlineText(n),
        onTap:_livePreviewMode?null:()=>_selectNode(n),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(active&&root)_canvasContextPill(n),
          Container(
            key:_nodeGuideKeys.putIfAbsent(n.id,()=>GlobalKey()),
            margin:EdgeInsets.symmetric(vertical:n.spacing,horizontal:n.marginHorizontal),
            padding:EdgeInsets.all(active?3:1),
            decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:active?1.5:0),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),
            child:CustomPaint(
              foregroundPainter:_showLayoutBounds&&const {'container','row','column','padding','center','expanded','card','nav'}.contains(n.kind)?const _DashedBorderPainter(Color(0xFF38BDF8)):null,
              child:root
                ? Row(children:[
                    Expanded(child:Padding(
                      padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container','padding','center','expanded'}.contains(n.kind)?0:n.padding),
                      child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:content)),
                    )),
                    if(index!=null)ReorderableDragStartListener(index:index,child:Tooltip(message:'اسحب لإعادة الترتيب',child:Icon(Icons.drag_indicator,color:active?violet:Colors.blueGrey,size:16))),
                  ])
                : Padding(padding:EdgeInsets.all(const {'image','divider','spacer','column','row','container','padding','center','expanded'}.contains(n.kind)?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:null,height:n.height>0?n.height:null,child:content))),
            ),
          ),
        ]),
      ),
    ));
  }
  void _handleCanvasMenuAction(String action){
    if(action.startsWith('template:')){_applyTemplate(action.substring(9));return;}
    if(action.startsWith('target:')){final value=int.tryParse(action.substring(7));if(value!=null)setState(()=>target=value.clamp(0,5));return;}
    if(action.startsWith('palette:')){_applyPalette(action.substring(8));return;}
    switch(action){
      case 'rename':_rename();break;
      case 'deletePage':_deletePage();break;
      case 'importImage':_pickImage();break;
      case 'sketch':_openSketchImporter();break;
      case 'duplicate':_duplicateSelected();break;
      case 'saveWidget':_saveAsCustomWidget();break;
      case 'loadWidget':_loadCustomWidget();break;
      case 'designReport':_showDesignReport();break;
      case 'database':_openDatabaseDesigner();break;
      case 'saveDesign':_saveDesign();break;
      case 'restoreDesign':_loadDesign();break;
      case 'export':_showGeneratedCode();break;
    }
  }
  Widget _canvas({bool showSavedComponentActions=true})=>DragTarget<String>(key:const ValueKey('visual_builder_canvas_surface'),onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(mainAxisSize:MainAxisSize.max,children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(mainAxisSize:MainAxisSize.min,children:[
      const Icon(Icons.phone_iphone,color:cyan,size:16),const SizedBox(width:6),
      SizedBox(width:84,child:Text(_livePreviewMode?'وضع التشغيل':'المعاينة الفورية',key:const ValueKey('visual_builder_canvas_title'),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_livePreviewMode?const Color(0xFF10B981):Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
      IconButton(key:const ValueKey('visual_builder_live_preview_toggle'),tooltip:_livePreviewMode?'إيقاف المعاينة':'تشغيل المعاينة الحية',onPressed:(){if(_livePreviewMode){setState(()=>_livePreviewMode=false);}else{setState(()=>_livePreviewMode=true);unawaited(_restorePreviewPageAccess());}},icon:Icon(_livePreviewMode?Icons.edit_outlined:Icons.play_circle_fill,color:_livePreviewMode?const Color(0xFF10B981):cyan,size:18)),
      if(_livePreviewMode)IconButton(key:const ValueKey('visual_builder_live_debugger'),tooltip:'مصحح التشغيل المباشر',onPressed:_showLiveDebugger,icon:const Icon(Icons.bug_report_outlined,color:Color(0xFF10B981),size:18)),
      PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan,size:17),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),
      IconButton(key:const ValueKey('visual_builder_screen_access'),tooltip:'حماية الشاشة والصلاحيات',onPressed:_editActivePageAccess,icon:const Icon(Icons.admin_panel_settings_outlined,color:cyan,size:17)),
      if(showSavedComponentActions)IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan,size:17)),
      if(!widget.embedded&&showSavedComponentActions)IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan,size:17)),
      IconButton(tooltip:'فحص التصميم قبل التصدير',onPressed:_showDesignReport,icon:const Icon(Icons.fact_check_outlined,color:cyan,size:17)),
      IconButton(key:const ValueKey('visual_builder_create_page'),tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan,size:17)),
      IconButton(key:const ValueKey('visual_builder_route_parameters'),tooltip:'تعريف معاملات الشاشة المستقبِلة',onPressed:_editActivePageRouteParameters,icon:const Icon(Icons.input_rounded,color:cyan,size:17)),
      PopupMenuButton<String>(key:const ValueKey('visual_builder_templates'),tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan,size:17),onSelected:_applyTemplate,itemBuilder:(_)=>const [
        PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),
        PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),
        PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),
        PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),
        PopupMenuItem(value:'profile',child:Text('ملف شخصي')),
        PopupMenuItem(value:'products',child:Text('قائمة منتجات')),
        PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),
        PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),
        PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات')),
      ]),
      DropdownButton<int>(key:const ValueKey('visual_builder_target'),value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:10),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Compose'))],onChanged:(value)=>setState(()=>target=value??target)),
    ]))),
    if(!_livePreviewMode)_canvasMicroToolbar(),
    if(_livePreviewMode)Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:3),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_previewNotice??'وضع التشغيل: الأزرار تنفذ أحداث AST وتحدّث الحالة.',style:const TextStyle(color:Color(0xFF10B981),fontSize:9),maxLines:2,overflow:TextOverflow.ellipsis),if(_previewActionLog.isNotEmpty)SizedBox(height:22,child:ListView(scrollDirection:Axis.horizontal,children:[for(final item in _previewActionLog.take(8))Padding(padding:const EdgeInsetsDirectional.only(end:8),child:Chip(label:Text(item,style:const TextStyle(fontSize:8)),visualDensity:VisualDensity.compact,backgroundColor:const Color(0xFF26334D)))])),if(_previewVariables.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final entry in _previewVariables.entries)Padding(padding:const EdgeInsetsDirectional.only(end:8),child:Text('${entry.key} = ${entry.value}',style:const TextStyle(color:Colors.white70,fontSize:9)))]))])),
    Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:2),child:Row(children:[Expanded(child:Text(screenTitle,style:const TextStyle(color:Colors.white54,fontSize:9))),Text('${devicePreset==0?360:devicePreset==1?412:768}px',style:const TextStyle(color:cyan,fontSize:9))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?360.0:devicePreset==1?412.0:768.0;final availableWidth=(box.maxWidth-22).clamp(1.0,desiredWidth).toDouble();final w=tablet?(box.maxWidth-16).clamp(1.0,768.0).toDouble():availableWidth;final h=(box.maxHeight-(tablet?8:12)).clamp(1.0,900.0);return Center(child:Transform.scale(scale:_canvasZoom,child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(key:_canvasSurfaceKey,color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const SizedBox(width:4),Expanded(child:Text(screenTitle,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:9,color:Colors.blueGrey)))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ReorderableListView(
        padding:const EdgeInsets.fromLTRB(8,4,8,6),
        // Keep the small visual tree eagerly mounted so off-screen phone
        // widgets remain discoverable and selectable; scrolling stays bounded.
        cacheExtent:8000,
        key:const ValueKey('visual_builder_canvas_nodes'),
        scrollController:_canvasScrollController,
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
      ))) ]),
      Positioned.fill(child:IgnorePointer(child:CustomPaint(key:const ValueKey('visual_builder_smart_guides_layer'),painter:_SmartGuidePainter(_smartGuideXs,_smartGuideYs)))),
    ])))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9))),if(selectedIds.length>1&&!_splitShowInspector)Padding(padding:const EdgeInsets.only(bottom:5),child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',key:const ValueKey('visual_builder_group_selection_status'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(key:ValueKey('visual_builder_slider_$label'),value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change,onChangeEnd:(_)=>_syncActivePage())]);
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

  Widget _properties({bool showInspectorNavigation=true,bool scrollable=false,bool showNodeActions=true}){final n=selected;final content=Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),if(showNodeActions&&n!=null&&const {'column','row','container','card','listView','drawer'}.contains(n.kind))IconButton(tooltip:'إضافة عنصر داخل الحاوية',onPressed:()=>_chooseNestedChild(n.id),icon:const Icon(Icons.add_box_outlined,color:cyan,size:18)),if(showNodeActions)IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),if(showNodeActions)IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),if(showNodeActions)IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),if(showInspectorNavigation&&_mobileInspectorTab==0)Padding(padding:const EdgeInsets.only(top:4,bottom:6),child:Row(children:[Expanded(child:TextButton(key:const ValueKey('visual_builder_properties_navigation_tab_0'),onPressed:()=>setState(()=>_mobileInspectorTab=0),child:const Text('الخصائص',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_1'),onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),child:const Text('الطبقات',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_2'),onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(_findNodeById(selectedId??n!.id)??n!)),child:const Text('الأحداث',style:TextStyle(fontSize:9))))])),
    if(selectedIds.length>1)Padding(padding:const EdgeInsets.only(bottom:6),child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',key:const ValueKey('visual_builder_group_selection_status'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9))),
    if(n==null)const Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11)))
    else ListView(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),children:[_groupTools(),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);_syncActivePage();},onEditingComplete:(){_editingNodeId=null;_syncActivePage();},onFieldSubmitted:(_){_editingNodeId=null;_syncActivePage();}),Row(children:[Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.textVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('ربط النص بمتغير'),items:[const DropdownMenuItem<String?>(value:null,child:Text('نص ثابت')),for(final variable in variables.where((item)=>item.type=='String'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.textVariable=value);})),const SizedBox(width:8),Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.visibilityVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('الظهور'),items:[const DropdownMenuItem<String?>(value:null,child:Text('ظاهر دائماً')),for(final variable in variables.where((item)=>item.type=='bool'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.visibilityVariable=value);} ))]),const SizedBox(height:8),
       const Divider(color:Colors.white12,height:18),
       const Text('الصلاحيات والرؤية',style:TextStyle(color:cyan,fontSize:11,fontWeight:FontWeight.w800)),
       DropdownButtonFormField<String>(
         key:ValueKey('visual_builder_widget_auth_visibility_${n.id}'),
         value:n.authVisibility,
         isExpanded:true,
         dropdownColor:panel,
         decoration:const InputDecoration(labelText:'من يمكنه رؤية العنصر؟'),
         selectedItemBuilder:(context)=>const [
           Text('الجميع',maxLines:1,overflow:TextOverflow.ellipsis),
           Text('المسجلون فقط',maxLines:1,overflow:TextOverflow.ellipsis),
           Text('الزوار فقط',maxLines:1,overflow:TextOverflow.ellipsis),
         ],
         items:const [
           DropdownMenuItem(value:'all',child:Text('الجميع',maxLines:1,overflow:TextOverflow.ellipsis)),
           DropdownMenuItem(value:'loggedIn',child:Text('المستخدمون المسجلون فقط',maxLines:1,overflow:TextOverflow.ellipsis)),
           DropdownMenuItem(value:'guests',child:Text('الزوار فقط',maxLines:1,overflow:TextOverflow.ellipsis)),
         ],
         onChanged:(value){if(value==null)return;_snapshot();setState(()=>n.authVisibility=value);_syncActivePage();},
       ),
       TextFormField(
         key:ValueKey('visual_builder_widget_allowed_roles_${n.id}'),
         initialValue:n.allowedRoles,
         style:const TextStyle(color:Colors.white,fontSize:11),
         decoration:const InputDecoration(labelText:'الأدوار المسموح لها (افصل بفاصلة)',hintText:'admin, moderator · فارغ للجميع'),
         onChanged:(value){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}n.allowedRoles=value;_syncActivePage();},
         onEditingComplete:()=>_syncActivePage(),
       ),
       if(const {'heading','text','button','card','image'}.contains(n.kind))TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_text_key'),initialValue:n.sharedTextKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح النص من الحالة المشتركة',hintText:'مثلاً cartTitle',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedTextKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_visibility_key'),initialValue:n.sharedVisibilityKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح الظهور من الحالة المشتركة',hintText:'مثلاً isVisible',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedVisibilityKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       if(const {'checkbox','switch','input'}.contains(n.kind))TextFormField(key:ValueKey('node_'+n.id.toString()+'_shared_value_key'),initialValue:n.sharedValueKey??'',style:const TextStyle(color:Colors.white,fontSize:11),decoration:const InputDecoration(labelText:'مفتاح القيمة المشتركة',hintText:'مثلاً isLoggedIn',isDense:true),onTap:()=>_snapshot(),onChanged:(value){n.sharedValueKey=value.trim().isEmpty?null:value.trim();_syncActivePage();}),
       _slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),_slider('الهامش الأفقي',n.marginHorizontal,0,32,(v)=>setState(()=>n.marginHorizontal=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(const {'button','card','container'}.contains(n.kind))... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v){_snapshot();setState(()=>n.background=v);},n.background)]])
  ]);return _panel(scrollable?ListView(shrinkWrap:true,children:[content]):content);}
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
    final convert=await showDialog<bool>(context:_designerPanelContext??context,builder:(ctx)=>AlertDialog(
      title:const Text('استيراد صورة واستخراج النصوص'),
      content:const Text('يمكنك حفظ الصورة كعنصر مرئي، أو تشغيل Tesseract OCR محلياً لاستخراج النصوص العربية وتحويل كل سطر إلى عنصر نصي قابل للتحرير.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.of(ctx).pop(true),child:const Text('استخراج النصوص OCR'))],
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
      'textVariable':node.textVariable,
      'visibilityVariable':node.visibilityVariable,
      'assetImage':node.assetImage,
      'iconName':node.iconName,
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
          // Normalize every legacy branch key before AST parsing. Invalid
          // structures propagate to _saveDesign instead of being dropped.
          blocks.add(VisualBuilderEventCodec.legacyBlockToAst(raw));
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
      // Raw Dart entered in the legacy code field is encoded as a dedicated
      // callFunction source record. A real visual callFunction has name and
      // arguments instead; treating every callFunction as source used to
      // silently erase those visual actions on save/restore.
      final sourceBlocks=event.blocks.where((block)=>
        block.type==VisualAstBlockType.callFunction &&
        block.inputs['source'] is String &&
        block.inputs['language']=='dart',
      ).toList();
      if(sourceBlocks.isNotEmpty){
        events[event.name]=sourceBlocks.first.inputs['source'] as String;
      }
      final visualBlocks=event.blocks.where((block)=>!sourceBlocks.contains(block)).toList();
      if(visualBlocks.isNotEmpty){
        events['__visualBlocks_${event.name}']=jsonEncode(
          visualBlocks.map(VisualBuilderEventCodec.astBlockToLegacyJson).toList(),
        );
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
    late final VisualBuilderAst ast;
    try {
      ast = _buildAstDocument();
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ الأحداث دون فقدان بيانات: ${error.message}')),
        );
      }
      return;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تجهيز التصميم للحفظ: $error')),
        );
      }
      return;
    }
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
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList(),'routeParameters':p.routeParameters}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.map((item)=>item.toJson()).toList(),
      'databaseSchema':_databaseSchema.toJson(),
    }));
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content:Text('تم حفظ التصميم محلياً على الجهاز.'),
      behavior:SnackBarBehavior.floating,
      margin:EdgeInsets.fromLTRB(12,0,12,64),
      duration:Duration(seconds:2),
    ));
  }

  Future<void> _loadDesign() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    final raw=prefs.getString('bisho_visual_builder_draft');
    if(raw==null){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا يوجد تصميم محفوظ بعد.')));return;}
    try{
      final data=jsonDecode(raw) as Map<String,dynamic>;
      if(data['databaseSchema'] is Map){final schema=VisualDatabaseSchema.fromJson(Map<String,Object?>.from(data['databaseSchema'] as Map));await _saveDatabaseSchema(schema);}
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
        final savedParameterPages=(data['pages'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        savedPages = ast.screens.map((page) {
          final pageId=int.tryParse(page.id)??0;
          final legacy=savedParameterPages.firstWhere((item)=>(item['id'] as num?)?.toInt()==pageId,orElse:()=> <String,dynamic>{});
          final parameters=(legacy['routeParameters'] as List?)?.whereType<Map>().map((item)=>Map<String,String>.from(item.map((key,value)=>MapEntry(key.toString(),value.toString())))).toList()??<Map<String,String>>[];
          return _BuilderPage(pageId,page.name,page.nodes.map((node)=>_Node.fromJson(_fromAstNode(node))).toList(),routeParameters:parameters);
        }).toList();
        saved = savedPages.first.nodes.map((node) => node.copy()).toList();
      } else {
        // Backward compatibility with drafts saved before the AST format.
        saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
        savedPages=(data['pages'] as List<dynamic>?)?.map((e){final p=Map<String,dynamic>.from(e as Map);return _BuilderPage((p['id'] as num?)?.toInt()??0,p['title']?.toString()??'شاشة',((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList(),routeParameters:((p['routeParameters'] as List?)??const []).whereType<Map>().map((item)=>Map<String,String>.from(item.map((key,value)=>MapEntry(key.toString(),value.toString())))).toList());}).toList()??<_BuilderPage>[];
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

  List<_Node> _selectedComponentRoots() {
    final wanted = selectedIds.isNotEmpty
        ? Set<int>.from(selectedIds)
        : (selectedId == null ? <int>{} : <int>{selectedId!});
    if (wanted.isEmpty) return <_Node>[];
    _Node? prune(_Node node) {
      if (wanted.contains(node.id)) return node.copy();
      final nested = node.children.map(prune).whereType<_Node>().toList();
      if (nested.isEmpty) return null;
      final copy = node.copy();
      copy.children..clear()..addAll(nested);
      return copy;
    }
    return nodes.map(prune).whereType<_Node>().toList();
  }

  Future<void> _saveAsCustomWidget() async {
    final chosen = _selectedComponentRoots();
    if (chosen.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حدد عنصراً أو مجموعة عناصر أولاً.')),
      );
      return;
    }
    final name = await _requestText(
      title: 'حفظ كمكوّن مخصص بصيغة JSON',
      initialValue: '',
      label: 'اسم المكوّن',
      hint: 'بطاقة المنتج أو الشريط العلوي',
      confirmLabel: 'حفظ',
    );
    if (!mounted || name == null || name.trim().isEmpty) return;
    try {
      final encoded = VisualBuilderComponentLibrary.encodeComponent(
        name: name,
        nodes: chosen.map((node) => node.toJson()).toList(),
        variables: variables.map((item) => item.toJson()).toList(),
        description: 'Reusable Bisho Visual Designer component',
      );
      final prefs = await SharedPreferences.getInstance();
      final all = VisualBuilderComponentLibrary.readStored(
        prefs.getString(VisualBuilderComponentLibrary.storageKey),
        legacyJson: prefs.getString(VisualBuilderComponentLibrary.legacyStorageKey),
      );
      all.add(VisualBuilderComponentLibrary.decodeComponent(encoded));
      await prefs.setString(
        VisualBuilderComponentLibrary.storageKey,
        VisualBuilderComponentLibrary.writeStored(all),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ "$name" كملف مكوّن JSON مستقل.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ المكوّن: $error')),
        );
      }
    }
  }

  Future<void> _loadCustomWidget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = VisualBuilderComponentLibrary.readStored(
        prefs.getString(VisualBuilderComponentLibrary.storageKey),
        legacyJson: prefs.getString(VisualBuilderComponentLibrary.legacyStorageKey),
      );
      if (all.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('لم تحفظ أي مكوّن بعد.')),
          );
        }
        return;
      }
      final choice = await showDialog<int>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('مكتبة المكونات المخصصة'),
          children: [
            for (var index = 0; index < all.length; index++)
              SimpleDialogOption(
                key: ValueKey('visual_saved_component_$index'),
                onPressed: () => Navigator.pop(dialogContext, index),
                child: Text(all[index]['name']?.toString() ?? 'مكوّن محفوظ'),
              ),
          ],
        ),
      );
      if (!mounted || choice == null || choice < 0 || choice >= all.length) return;
      final instance = VisualBuilderComponentLibrary.instantiate(
        all[choice],
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes
          .map((node) => _Node.fromJson(node))
          .toList();
      _snapshot();
      setState(() {
        nodes.addAll(imported);
        nextId = instance.nextNodeId;
        for (final raw in instance.variables) {
          final variable = _VisualVariable.fromJson(raw);
          if (!variables.any((item) => item.name == variable.name)) {
            variables.add(variable);
          }
        }
        selectedId = imported.isEmpty ? selectedId : imported.last.id;
        selectedIds.clear();
        _syncActivePage();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إدراج المكوّن بمعرفات جديدة وفريدة.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل المكوّن: $error')),
        );
      }
    }
  }

  Future<void> _showTemplateGallery() async {
    final templates = VisualBuilderComponentLibrary.templates;
    final selectedKey = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        final columns = width >= 760 ? 3 : 2;
        return Dialog(
          backgroundColor: panel,
          insetPadding: const EdgeInsets.all(14),
          child: SizedBox(
            width: width >= 760 ? 760 : width - 28,
            height: MediaQuery.sizeOf(dialogContext).height * .72,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(children: [
                    const Expanded(
                      child: Text(
                        'معرض القوالب الجاهزة',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close, color: Colors.white70),
                    ),
                  ]),
                  const Text(
                    'قوالب مرنة قابلة للتعديل، مع أحداث AST تعمل في المعاينة الحية.',
                    style: TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: GridView.builder(
                      key: const ValueKey('visual_template_gallery_grid'),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: columns == 3 ? 1.25 : 1.0,
                      ),
                      itemCount: templates.length,
                      itemBuilder: (context, index) {
                        final item = templates[index];
                        final key = item['key'].toString();
                        return Material(
                          color: const Color(0xFF202D43),
                          borderRadius: BorderRadius.circular(13),
                          child: InkWell(
                            key: ValueKey('visual_template_$key'),
                            borderRadius: BorderRadius.circular(13),
                            onTap: () => Navigator.pop(dialogContext, key),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.dashboard_customize_outlined, color: cyan, size: 20),
                                  const Spacer(),
                                  Text(
                                    item['title'].toString(),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    item['description'].toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white60, fontSize: 9),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || selectedKey == null) return;
    _applyTemplate(selectedKey);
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
    final result=await showDialog<List<List<Offset>>>(context:_designerPanelContext??context,builder:(dialogContext){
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
        actions:[          TextButton(onPressed:()=>setDialogState(()=>strokes.clear()),child:const Text('مسح')),
          TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext,strokes),child:const Text('تحويل إلى عناصر')),
        ],      ));
    });    if(!mounted||result==null||result.isEmpty)return;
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
        nodes.add(_addModel(kind,label,size:kind=='heading'?22:15));      }
      if(nodes.isEmpty)nodes.add(_addModel('heading','واجهة مستخرجة من الرسم'));
      selectedId=nodes.first.id;
      selectedIds.clear();
      screenTitle='تصميم من رسم يدوي';    });
  }

  Future<void> _rename()async{final v=await _requestText(title:'اسم الشاشة',initialValue:screenTitle,label:'اسم الشاشة',confirmLabel:'حفظ');if(!mounted||v==null||v.isEmpty)return;_snapshot();setState(()=>screenTitle=v);_syncActivePage();}
  Future<void> _showMobileDesignerPanel(String title, Widget Function() buildChild) async {
    final screenHeight=MediaQuery.sizeOf(context).height;
    final previousPanelContext=_designerPanelContext;
    final previousPanelRevision=_mobilePanelRevision;
    final wasPanelOpen=_mobileDesignerPanelOpen;
    final panelRevision=ValueNotifier<int>(0);
    _mobilePanelRevision=panelRevision;
    if(mounted)setState(()=>_mobileDesignerPanelOpen=true);
    try{
      await showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        useRootNavigator:false,
        backgroundColor:bg,
        useSafeArea:true,
        barrierColor:Colors.black54,
        builder:(sheetContext){
          _designerPanelContext=sheetContext;
          return ValueListenableBuilder<int>(
          valueListenable:panelRevision,
          builder:(context,revision,_)=>SizedBox(
            height:(screenHeight-8).clamp(300.0,screenHeight),
            child:DraggableScrollableSheet(
              expand:false,
              initialChildSize:.97,
              minChildSize:.55,
              maxChildSize:.99,
              builder:(sheetContext,scrollController)=>Padding(
                padding:const EdgeInsets.fromLTRB(10,8,10,10),
                child:Column(children:[
                  Row(children:[
                    Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:13,fontWeight:FontWeight.w800))),
                    PopupMenuButton<String>(
                      tooltip:'أدوات المصمم',
                      icon:const Icon(Icons.more_horiz,color:cyan),
                      onSelected:_handleCanvasMenuAction,
                      itemBuilder:(_)=>const [
                        PopupMenuItem(value:'rename',child:Text('إعادة تسمية الشاشة')),
                        PopupMenuItem(value:'deletePage',child:Text('حذف الشاشة الحالية')),
                        PopupMenuDivider(),
                        PopupMenuItem(value:'saveWidget',child:Text('حفظ كمكوّن قابل لإعادة الاستخدام')),
                        PopupMenuItem(value:'loadWidget',child:Text('إدراج مكوّن محفوظ')),
                        PopupMenuItem(value:'saveDesign',child:Text('حفظ التصميم')),
                        PopupMenuItem(value:'restoreDesign',child:Text('استعادة التصميم')),
                        PopupMenuItem(value:'export',child:Text('معاينة الكود')),
                      ],
                    ),
                    IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,icon:const Icon(Icons.save_outlined,color:cyan)),
                    IconButton(
                      tooltip:'إغلاق اللوحة',
                      onPressed:()=>Navigator.of(sheetContext).pop(),
                      icon:const Icon(Icons.close,color:Colors.white70),
                    ),
                  ]),
                  const Divider(color:Colors.white12,height:1),
                  SizedBox(                    height:42,
                    child:ListView(scrollDirection:Axis.horizontal,children:[
                      IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),
                      IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),
                      IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
                      IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
                      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
                      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
                    ]),
                  ),
                  const SizedBox(height:5),
                  Expanded(child:PrimaryScrollController(controller:scrollController,child:buildChild())),
                ]),
              ),
            ),
          ),
          );
        },
      );
    }finally{
      if(_inlineRequestCompleter!=null)_finishInlineTextRequest(null);
      _eventEditorRefresh=null;
      _designerPanelContext=previousPanelContext;
      _mobilePanelRevision=previousPanelRevision;
      panelRevision.dispose();
      if(mounted)setState(()=>_mobileDesignerPanelOpen=wasPanelOpen);
    }
  }





  String _visualBlocksKey(String eventName)=>'__visualBlocks_$eventName';
  _Node _currentVisualNode(_Node fallback)=>_findNodeById(fallback.id)??fallback;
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
    // The event sheet belongs to the currently selected canvas element.
    // Prefer that live selection after async dialogs, then fall back to the
    // originally captured id if the selection has not changed.
    var targetNode=isActive
      ? _findNodeById(nodeId)
      : _findNodeById(nodeId,page.nodes);

    // The compact inspector can outlive a canvas-tree refresh while its
    // bottom sheet remains open. If the active tree no longer contains the
    // selected node, recover the active tree from the synchronized page
    // snapshot before applying the edit; never silently discard the block.
    if(isActive&&targetNode==null){
      // Dialogs opened from the compact inspector can leave the callback with
      // an obsolete node id after a page/tree replacement. Prefer the current
      // selection when it still exists in the synchronized page snapshot.
      final recoveryId=selectedId;
      final storedNode=_findNodeById(nodeId,page.nodes);
      final selectedStoredNode=recoveryId==null?null:_findNodeById(recoveryId,page.nodes);
      final resolvedId=selectedStoredNode!=null?recoveryId:(storedNode!=null?nodeId:null);
      if(resolvedId!=null){
        nodes
          ..clear()
          ..addAll(page.nodes.map((item)=>item.copy()));
        selectedId=resolvedId;
        targetNode=_findNodeById(resolvedId);
      }
    }
    if(targetNode==null){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('تعذر حفظ الكتلة: لم يعد العنصر المستهدف موجوداً في الشاشة الحالية. أعد تحديد العنصر وحاول مجدداً.')),
      );
      return false;
    }

    final updated=_visualBlocks(targetNode,eventName)
      ..add(Map<String,dynamic>.from(block));
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(updated);

    // Active-page edits are committed to the live editor tree first, then
    // synchronized into the page snapshot. Inactive pages are updated in
    // their own stored tree. This avoids writing to a copied page node and
    // subsequently overwriting that write during export synchronization.
    if(isActive)_syncActivePage();
    setState((){});
    // The mobile editor lives in a modal route with its own subtree. Refresh
    // that route explicitly after committing so newly added blocks and their
    // branch controls appear immediately instead of waiting for a reopen.
    return true;
  }
  Future<void> _addVisualBlock(_Node node,String type,{String eventName='onPressed',VoidCallback? onCommitted,int? nestedParentIndex,String nestedBranch='children',int nestedBranchIndex=0}) async {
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
    }else if(const {'authSignUp','authSignIn','authSignOut','authResetPassword'}.contains(type)){
      if(type=='authSignOut'){
        block['inputs']=<String,dynamic>{};
      }else{
        final identity=await _requestText(title:'هوية المستخدم',initialValue:'email',label:'اسم متغير البريد/اسم المستخدم أو قيمة ثابتة',confirmLabel:'التالي');
        if(!mounted||identity==null)return;
        final secret=await _requestText(title:'كلمة المرور',initialValue:'password',label:'اسم متغير كلمة المرور أو قيمة ثابتة',confirmLabel:'التالي');
        if(!mounted||secret==null)return;
        final inputs=<String,dynamic>{'identity':identity.trim(),'password':secret.trim()};
        if(type=='authSignUp'){
          final name=await _requestText(title:'اسم المستخدم',initialValue:'username',label:'اسم متغير اسم المستخدم أو قيمة ثابتة',confirmLabel:'التالي');
          if(!mounted||name==null)return;
          inputs['username']=name.trim();
          inputs['role']=await _requestText(title:'دور الحساب',initialValue:'user',label:'Role مثل admin أو user',confirmLabel:'إضافة')??'user';
        }
        block['inputs']=inputs;
      }
    }else if(type=='showLocalNotification'||type=='scheduleNotification'){
      final title=await _requestText(title:'عنوان الإشعار',initialValue:'تنبيه',label:'العنوان أو اسم متغير',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final body=await _requestText(title:'محتوى الإشعار',initialValue:'لديك تحديث جديد',label:'النص أو اسم متغير',confirmLabel:'التالي');
      if(!mounted||body==null)return;
      final inputs=<String,dynamic>{'title':title.trim(),'body':body.trim()};
      final id=await _requestText(title:'معرّف الإشعار (اختياري)',initialValue:'1',label:'عدد صحيح',confirmLabel:'التالي');
      if(!mounted||id==null)return;
      if(id.trim().isNotEmpty){final parsed=int.tryParse(id.trim());if(parsed==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('المعرّف يجب أن يكون رقماً صحيحاً.')));return;}inputs['id']=parsed;}
      if(type=='scheduleNotification'){
        final delay=await _requestText(title:'مدة الجدولة',initialValue:'5',label:'عدد موجب',confirmLabel:'التالي');
        if(!mounted||delay==null||num.tryParse(delay)==null||num.parse(delay)<=0)return;
        final unit=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('وحدة المدة'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('seconds'),child:const Text('ثوانٍ')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('minutes'),child:const Text('دقائق'))]));
        if(!mounted||unit==null)return;inputs['delay']=num.parse(delay);inputs['unit']=unit;
      }
      final variable=await _requestText(title:'متغير نتيجة الإشعار',initialValue:'notificationResult',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState',initialValue:variable,label:'مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      inputs['variable']=variable.trim();inputs['stateKey']=stateKey.trim().isEmpty?variable.trim():stateKey.trim();block['inputs']=inputs;
    }else if(type=='shareText'||type=='shareFile'||type=='copyToClipboard'){
      final key=type=='shareFile'?'path':'text';
      final value=await _requestText(title:type=='shareText'?'مشاركة نص':type=='shareFile'?'مشاركة ملف':'نسخ إلى الحافظة',initialValue:type=='shareFile'?'filePath':'Hello from Bisho',label:'قيمة ثابتة أو اسم متغير',confirmLabel:'إضافة');
      if(!mounted||value==null||value.trim().isEmpty)return;block['inputs']={key:value.trim()};
    }else if(type=='vibrate'){
      final duration=await _requestText(title:'الاهتزاز',initialValue:'0',label:'المدة بالمللي ثانية؛ 0 = Medium Haptic',confirmLabel:'إضافة');
      if(!mounted||duration==null||int.tryParse(duration)==null||int.parse(duration)<0||int.parse(duration)>10000)return;block['inputs']={'durationMs':int.parse(duration)};
    }else if(type=='callPhone'){
      final phone=await _requestText(title:'اتصال هاتفي',initialValue:'+967',label:'رقم الهاتف',confirmLabel:'إضافة');
      if(!mounted||phone==null||phone.trim().isEmpty)return;block['inputs']={'phone':phone.trim()};
    }else if(type=='launchAction'){
      final action=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('الإجراء الخارجي'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('url'),child:const Text('رابط HTTPS')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('whatsapp'),child:const Text('WhatsApp')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('email'),child:const Text('بريد إلكتروني'))]));
      if(!mounted||action==null)return;
      if(action=='whatsapp'){final phone=await _requestText(title:'WhatsApp',initialValue:'9677XXXXXXXX',label:'رقم مع رمز الدولة',confirmLabel:'إضافة');if(!mounted||phone==null||phone.trim().isEmpty)return;block['inputs']={'action':action,'phone':phone.trim()};}
      else{final url=await _requestText(title:action=='email'?'البريد الإلكتروني':'فتح رابط',initialValue:action=='email'?'user@example.com':'https://example.com',label:action=='email'?'عنوان البريد':'رابط HTTPS',confirmLabel:'إضافة');if(!mounted||url==null||url.trim().isEmpty)return;block['inputs']={'action':action,'url':url.trim()};}
    }else if(type=='showDialog'){
      final title=await _requestText(title:'عنوان مربع الحوار',initialValue:'تأكيد العملية',label:'العنوان',confirmLabel:'التالي');
      if(!mounted||title==null)return;
      final message=await _requestText(title:'محتوى مربع الحوار',initialValue:'هل تريد المتابعة؟',label:'الرسالة',confirmLabel:'إضافة');
      if(!mounted||message==null)return;
      block['inputs']={'title':title,'message':message};
    }else if(type=='navigate'){
      final mode=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع التنقل'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('push'),child:const Text('فتح شاشة جديدة')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('replace'),child:const Text('استبدال الشاشة الحالية')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('clearStack'),child:const Text('فتح الشاشة ومسح سجل التنقل')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('pop'),child:const Text('العودة للشاشة السابقة')),
        ],
      ));
      if(!mounted||mode==null)return;
      if(mode=='pop'){
        block['inputs']={'navigationMode':'pop'};
      }else{
        final targetPageId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('انتقال إلى شاشة'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||targetPageId==null)return;
        final rawArgs=await _requestText(title:'وسائط الشاشة',initialValue:'{}',label:'وسائط JSON: قيم ثابتة أو \$state أو \$expression',hint:r'{"productId":{"$state":"productId"}} أو {"total":{"$expression":"cartCount + 1"}}',confirmLabel:'إضافة');
        if(!mounted||rawArgs==null)return;
        Map<String,dynamic> routeArgs;
        try{
          final decoded=jsonDecode(rawArgs.trim().isEmpty?'{}':rawArgs);
          if(decoded is! Map)throw const FormatException('يجب إدخال كائن JSON.');
          routeArgs=Map<String,dynamic>.from(decoded);
        }catch(_){
          if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('وسائط الشاشة يجب أن تكون كائن JSON صالحاً.')));
          return;
        }
        block['inputs']={'screenId':targetPageId,'navigationMode':mode,'arguments':routeArgs};
      }
    }else if(type=='readRouteArgument'){
      final key=await _requestText(title:'قراءة وسيط الشاشة',initialValue:'productId',label:'مفتاح الوسيط',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'اسم المتغير المستقبِل',initialValue:'routeValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final fallback=await _requestText(title:'قيمة افتراضية (اختياري)',initialValue:'',label:'تعبير Dart يُستخدم عند غياب الوسيط',confirmLabel:'إضافة');
      if(!mounted||fallback==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'fallback':fallback.trim()};
    }else if(type=='readAppState'){
      final key=await _requestText(title:'قراءة حالة التطبيق المشتركة',initialValue:'cartCount',label:'مفتاح الحالة المشتركة',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'اسم المتغير المستقبِل',initialValue:'sharedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final fallback=await _requestText(title:'قيمة افتراضية (اختياري)',initialValue:'null',label:'تعبير Dart عند عدم وجود قيمة',confirmLabel:'إضافة');
      if(!mounted||fallback==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'fallback':fallback.trim().isEmpty?'null':fallback.trim()};
    }else if(type=='writeAppState'){
      final key=await _requestText(title:'كتابة حالة التطبيق المشتركة',initialValue:'cartCount',label:'مفتاح الحالة المشتركة',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final value=await _requestText(title:'قيمة الحالة المشتركة',initialValue:'0',label:'تعبير Dart للقيمة مثل cartCount + 1 أو "تم"',confirmLabel:'إضافة');
      if(!mounted||value==null||value.trim().isEmpty)return;
      block['inputs']={'key':key.trim(),'expression':value.trim()};

    }else if(const {'dbInsert','dbQuery','dbUpdate','dbDelete'}.contains(type)){
      final table=await _requestText(title:'عملية قاعدة البيانات',initialValue:_databaseSchema.tables.isEmpty?'products':_databaseSchema.tables.first.name,label:'اسم الجدول',confirmLabel:'التالي');
      if(!mounted||table==null||!_databaseSchema.tables.any((t)=>t.name==table.trim()))return;
      final inputs=<String,dynamic>{'table':table.trim()};
      if(type=='dbInsert'||type=='dbUpdate'){
        final values=await _requestText(title:'بيانات السجل',initialValue:'{}',label:'كائن JSON للأعمدة والقيم',confirmLabel:'التالي');
        if(!mounted||values==null)return;try{if(jsonDecode(values) is! Map)throw const FormatException();}catch(_){return;}inputs['values']=values;
      }
      if(type!='dbInsert'){
        final where=await _requestText(title:'شرط Where',initialValue:'{}',label:'كائن JSON للتصفية',confirmLabel:'التالي');
        if(!mounted||where==null)return;try{if(jsonDecode(where) is! Map)throw const FormatException();}catch(_){return;}inputs['where']=where;
      }
      if(type=='dbQuery'){final order=await _requestText(title:'ترتيب النتائج',initialValue:'id',label:'عمود الترتيب (اختياري)',confirmLabel:'التالي');if(!mounted||order==null)return;inputs['orderBy']=order.trim();final direction=await _requestText(title:'اتجاه الترتيب',initialValue:'asc',label:'اكتب asc تصاعدي أو desc تنازلي',confirmLabel:'إضافة');if(!mounted||direction==null)return;final normalizedDirection=direction.trim().toLowerCase();if(!const {'asc','desc'}.contains(normalizedDirection))return;inputs['descending']=normalizedDirection=='desc';}
      final variable=await _requestText(title:'متغير نتيجة العملية',initialValue:type=='dbQuery'?'records':'affectedRows',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;inputs['variable']=variable.trim();
      final stateKey=await _requestText(title:'ربط نتائج الجدول بالحالة المشتركة',initialValue:table.trim(),label:'مفتاح القائمة في VisualAppState (اختياري)',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      if(stateKey.trim().isNotEmpty)inputs['stateKey']=stateKey.trim();
      block['inputs']=inputs;
    }else if(type=='saveLocal'){
      final key=await _requestText(title:'حفظ إعداد محلي',initialValue:'app_language',label:'مفتاح التخزين الدائم',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final value=await _requestText(title:'قيمة الإعداد',initialValue:'ar',label:'القيمة المراد حفظها',confirmLabel:'التالي');
      if(!mounted||value==null)return;
      final valueType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع القيمة'),
        children:[for(final option in const [('string','نص'),('int','عدد صحيح'),('double','عدد عشري'),('bool','منطقي')])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.$1),child:Text(option.$2))],
      ));
      if(!mounted||valueType==null)return;
      block['inputs']={'key':key.trim(),'value':value,'valueType':valueType};
    }else if(type=='readLocal'){
      final key=await _requestText(title:'قراءة إعداد محلي',initialValue:'app_language',label:'مفتاح التخزين الدائم',confirmLabel:'التالي');
      if(!mounted||key==null||key.trim().isEmpty)return;
      final variable=await _requestText(title:'متغير القيمة المسترجعة',initialValue:'savedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final valueType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع القيمة المخزنة'),
        children:[for(final option in const [('string','نص'),('int','عدد صحيح'),('double','عدد عشري'),('bool','منطقي'),('auto','تلقائي')])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.$1),child:Text(option.$2))],
      ));
      if(!mounted||valueType==null)return;
      block['inputs']={'key':key.trim(),'variable':variable.trim(),'valueType':valueType};
    }else if(type=='setVariable'){
      final name=await _requestText(title:'إنشاء متغير',initialValue:'counter',label:'اسم المتغير',confirmLabel:'التالي');
      if(!mounted||name==null||name.isEmpty)return;
      final expression=await _requestText(title:'قيمة المتغير',initialValue:'0',label:'قيمة Dart أو نص',confirmLabel:'إضافة');
      if(!mounted||expression==null)return;
      block['inputs']={'name':name,'expression':expression,'state':variables.any((item)=>item.name==name)};
    }else if(type=='ifElse'){
      final conditionType=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('نوع الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('compare'),child:const Text('مقارنة قيمتين')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('logical'),child:const Text('شرط منطقي AND / OR')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('literal'),child:const Text('شرط مباشر true / false')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('expression'),child:const Text('تعبير منطقي مباشر')),
        ],
      ));
      if(!mounted||conditionType==null)return;
      Map<String,dynamic> condition;
      if(conditionType=='compare'){
        final left=await _requestText(title:'القيمة الأولى',initialValue:'counter',label:'تعبير Dart',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('عامل المقارنة'),
          children:[for(final op in const ['==','!=','>','<','>=','<='])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(op),child:Text(op))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'القيمة الثانية',initialValue:'0',label:'تعبير Dart',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'compare','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='logical'){
        final left=await _requestText(title:'الشرط الأول',initialValue:'isLoggedIn',label:'تعبير Dart منطقي',confirmLabel:'التالي');
        if(!mounted||left==null||left.isEmpty)return;
        final operator=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('العامل المنطقي'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('&&'),child:const Text('AND · &&')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('||'),child:const Text('OR · ||'))],
        ));
        if(!mounted||operator==null)return;
        final right=await _requestText(title:'الشرط الثاني',initialValue:'hasPermission',label:'تعبير Dart منطقي',confirmLabel:'إضافة الشرط');
        if(!mounted||right==null||right.isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'logical','inputs':{'left':left,'operator':operator,'right':right}};
      }else if(conditionType=='literal'){
        final value=await showDialog<bool>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('قيمة الشرط'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(true),child:const Text('صحيح · true')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('خطأ · false'))],
        ));
        if(!mounted||value==null)return;
        condition={'id':'${block['id']}-condition','type':'literal','inputs':{'value':value}};
      }else{
        final expression=await _requestText(title:'التعبير المنطقي',initialValue:'isLoggedIn && hasPermission',label:'تعبير Dart يُرجع bool',confirmLabel:'إضافة الشرط');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        condition={'id':'${block['id']}-condition','type':'condition','inputs':{'expression':expression}};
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
    }else if(type=='for'){
      final initializer=await _requestText(title:'تهيئة حلقة For',initialValue:'var i = 0',label:'تعريف المتغير',confirmLabel:'التالي');
      if(!mounted||initializer==null||initializer.trim().isEmpty)return;
      final condition=await _requestText(title:'شرط حلقة For',initialValue:'i < 10',label:'شرط الاستمرار',confirmLabel:'التالي');
      if(!mounted||condition==null||condition.trim().isEmpty)return;
      final update=await _requestText(title:'تحديث حلقة For',initialValue:'i++',label:'تعبير التحديث',confirmLabel:'إضافة');
      if(!mounted||update==null||update.trim().isEmpty)return;
      block['inputs']={'initializer':initializer,'condition':condition,'update':update};
    }else if(type=='while'){
      final condition=await _requestText(title:'شرط حلقة While',initialValue:'isRunning',label:'تعبير منطقي Dart',confirmLabel:'إضافة');
      if(!mounted||condition==null||condition.trim().isEmpty)return;
      block['inputs']={'condition':condition};
    }else if(type=='forEach'){
      final item=await _requestText(title:'متغير ForEach',initialValue:'item',label:'اسم متغير العنصر',confirmLabel:'التالي');
      if(!mounted||item==null||item.trim().isEmpty)return;
      final iterable=await _requestText(title:'قائمة ForEach',initialValue:'items',label:'تعبير Iterable Dart',confirmLabel:'إضافة');
      if(!mounted||iterable==null||iterable.trim().isEmpty)return;
      block['inputs']={'item':item.trim(),'iterable':iterable};
    }else if(type=='tryCatch'){
      final errorVariable=await _requestText(title:'معالجة الأخطاء',initialValue:'error',label:'اسم متغير الخطأ',confirmLabel:'إضافة');
      if(!mounted||errorVariable==null||errorVariable.trim().isEmpty)return;
      block['inputs']={'errorVariable':errorVariable.trim()};
      block['children']=<Map<String,dynamic>>[];
      block['catchBlocks']=<Map<String,dynamic>>[];
    }else if(type=='extractJsonField'){
      final sourceVariable=await _requestText(title:'مصدر JSON',initialValue:'apiResponse',label:'اسم متغير الاستجابة أو المصدر',confirmLabel:'التالي');
      if(!mounted||sourceVariable==null||sourceVariable.trim().isEmpty)return;
      final path=await _requestText(title:'مسار JSON',initialValue:'data.user.name',label:'مثال: data.user.name أو items[0].price أو results',confirmLabel:'التالي');
      if(!mounted||path==null||path.trim().isEmpty)return;
      final variable=await _requestText(title:'متغير النتيجة',initialValue:'extractedValue',label:'اسم متغير Dart',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.trim().isEmpty)return;
      final stateKey=await _requestText(title:'حفظ في VisualAppState',initialValue:variable.trim(),label:'مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null||stateKey.trim().isEmpty)return;
      block['type']='extractJsonField';
      block['inputs']={'sourceVariable':sourceVariable.trim(),'path':path.trim(),'variable':variable.trim(),'stateKey':stateKey.trim()};
    }else if(type=='callApi'){
      if(_apiEndpoints.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أنشئ REST Endpoint أولاً من زر السحابة في شريط المصمم.')));
        return;
      }
      final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر REST Endpoint'),
        children:_apiEndpoints.map((endpoint)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(endpoint.id),
          child:Text(endpoint.name+' · '+endpoint.method+' '+endpoint.url),
        )).toList(),
      ));
      if(!mounted||endpointId==null)return;
      final resultVariable=await _requestText(title:'متغير بيانات الاستجابة',initialValue:'apiResponse',label:'اسم متغير JSON (Map/List)',confirmLabel:'التالي');
      if(!mounted||resultVariable==null||resultVariable.trim().isEmpty)return;
      final loadingKey=await _requestText(title:'حالة التحميل',initialValue:'isLoading',label:'مفتاح VisualAppState',confirmLabel:'التالي');
      if(!mounted||loadingKey==null||loadingKey.trim().isEmpty)return;
      final responseKey=await _requestText(title:'بيانات الاستجابة',initialValue:resultVariable.trim(),label:'مفتاح VisualAppState',confirmLabel:'التالي');
      if(!mounted||responseKey==null||responseKey.trim().isEmpty)return;
      final errorKey=await _requestText(title:'رسالة الخطأ',initialValue:'apiError',label:'مفتاح VisualAppState',confirmLabel:'إضافة');
      if(!mounted||errorKey==null||errorKey.trim().isEmpty)return;
      block['type']='callApi';
      final configuredEndpoint=_apiEndpoints.firstWhere((item)=>item.id==endpointId);
      block['inputs']={'endpointId':endpointId,'method':configuredEndpoint.method,'url':configuredEndpoint.url,'headers':configuredEndpoint.headersJson,'body':configuredEndpoint.bodyJson,'contentType':configuredEndpoint.contentType,'multipartJson':configuredEndpoint.multipartJson,'timeoutSeconds':configuredEndpoint.timeoutSeconds,'responseVariable':resultVariable.trim(),'loadingStateKey':loadingKey.trim(),'responseStateKey':responseKey.trim(),'errorStateKey':errorKey.trim(),'statusStateKey':'apiStatus'};
      block['successChildren']=<Map<String,dynamic>>[];
      block['errorChildren']=<Map<String,dynamic>>[];
    }else if(type=='mockApiRequest'){
      if(_mockEndpoints.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أنشئ نقطة اتصال وهمية أولاً من أداة API أعلى المصمم.')));
        return;
      }
      final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر Mock Endpoint'),
        children:_mockEndpoints.map((endpoint)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(endpoint.id),
          child:Text(endpoint.name+' · '+endpoint.method+' '+endpoint.path),
        )).toList(),
      ));
      if(!mounted||endpointId==null)return;
      final endpoint=_mockEndpoints.firstWhere((item)=>item.id==endpointId);
      final resultVariable=await _requestText(title:'متغير الاستجابة',initialValue:'apiResponse',label:'اسم متغير JSON',confirmLabel:'التالي');
      if(!mounted||resultVariable==null||resultVariable.trim().isEmpty)return;
      final errorVariable=await _requestText(title:'متغير الخطأ',initialValue:'apiError',label:'اسم متغير رسالة الخطأ',confirmLabel:'إضافة');
      if(!mounted||errorVariable==null||errorVariable.trim().isEmpty)return;
      final state=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('حالة الاستجابة في المعاينة'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('success'),child:const Text('Success 200')),
          SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('error'),child:const Text('Error')),
        ],
      ));
      if(!mounted||state==null)return;
      block['type']='await';
      block['inputs']={'endpointId':endpointId,'endpointName':endpoint.name,'expression':'Future<void>.value()','resultVariable':resultVariable.trim(),'errorVariable':errorVariable.trim(),'mockState':state};
      block['loadingBlocks']=[{'id':block['id'].toString()+'-loading','type':'showMessage','inputs':{'message':'جار تحميل البيانات...'}}];
      block['successBlocks']=<Map<String,dynamic>>[];
      block['errorBlocks']=<Map<String,dynamic>>[];
    }else if(type=='await'){
      final expression=await _requestText(title:'انتظار Async / Await',initialValue:'Future<void>.delayed(const Duration(milliseconds: 300))',label:'تعبير Dart قابل للانتظار',confirmLabel:'إضافة');
      if(!mounted||expression==null||expression.trim().isEmpty)return;
      block['inputs']={'expression':expression};
    }else if(type=='break'||type=='continue'){
      block['inputs']=<String,dynamic>{};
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
      final method=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('طريقة الطلب'),
        children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item),child:Text(item))],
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
      final targetId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر العنصر المستهدف'),
        children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList(),
      ));
      if(!mounted||targetId==null)return;
      if(type=='setText'){
        final value=await _requestText(title:'تغيير نص العنصر',initialValue:'نص جديد',label:'النص الجديد',confirmLabel:'إضافة');
        if(!mounted||value==null)return;
        block['inputs']={'targetNodeId':targetId,'text':value};
      }else{
        final property=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع اللون'),
          children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('text'),child:const Text('لون النص'))],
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
    }else if(type=='pickImage'||type=='capturePhoto'){
      final variable=await _requestText(title:type=='capturePhoto'?'التقاط صورة بالكاميرا':'اختيار صورة من المعرض',initialValue:type=='capturePhoto'?'capturedPhotoPath':'selectedImagePath',label:'اسم متغير مسار الصورة',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState (اختياري)',initialValue:variable,label:'اسم مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      block['inputs']={'source':type=='capturePhoto'?'camera':'gallery','variable':variable,'stateKey':stateKey.trim().isEmpty?variable:stateKey.trim()};
    }else if(type=='getCurrentLocation'){
      final variable=await _requestText(title:'جلب الموقع الحالي',initialValue:'currentLocation',label:'اسم متغير كائن الموقع',confirmLabel:'التالي');
      if(!mounted||variable==null||variable.isEmpty)return;
      final stateKey=await _requestText(title:'مفتاح VisualAppState',initialValue:variable,label:'اسم مفتاح الحالة المشتركة',confirmLabel:'إضافة');
      if(!mounted||stateKey==null)return;
      block['inputs']={'variable':variable,'stateKey':stateKey.trim().isEmpty?variable:stateKey.trim()};
    }else if(type=='openMapCoordinates'){
      final latitude=await _requestText(title:'فتح الموقع في الخرائط',initialValue:'12.7855',label:'Latitude',confirmLabel:'التالي');
      if(!mounted||latitude==null)return;
      final longitude=await _requestText(title:'إحداثيات الخرائط',initialValue:'45.0187',label:'Longitude',confirmLabel:'إضافة');
      if(!mounted||longitude==null)return;
      block['inputs']={'latitude':latitude,'longitude':longitude};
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
      final emailNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل البريد الإلكتروني'),
        children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
      ));
      if(!mounted||emailNodeId==null)return;
      final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
      final passwordNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
        title:const Text('اختر حقل كلمة المرور'),
        children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList(),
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
    if(nestedParentIndex!=null){
      if(!mounted||activePageId!=pageId||!pages.any((page)=>page.id==pageId))return;
      _snapshot();
      final currentNode=_findNodeById(nodeId);
      if(currentNode==null){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('تعذر إضافة الإجراء المتداخل: لم يعد العنصر المستهدف موجوداً في الشاشة الحالية.')),
        );
        return;
      }
      final blocks=_visualBlocks(currentNode,targetEvent);
      if(nestedParentIndex<0||nestedParentIndex>=blocks.length)return;
      final root=Map<String,dynamic>.from(blocks[nestedParentIndex]);
      final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
      final elseIfBranches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      dynamic raw;
      if(nestedBranch=='else'){raw=inputs['elseBlocks'];}
      else if(nestedBranch=='catch'){raw=root['catchBlocks'];}
      else if(nestedBranch=='loading'){raw=root['loadingBlocks'];}
      else if(nestedBranch=='success'){raw=root['successBlocks'];}
      else if(nestedBranch=='error'){raw=root['errorBlocks'];}
      else if(nestedBranch=='elseIf'){
        if(nestedBranchIndex<0||nestedBranchIndex>=elseIfBranches.length)return;
        raw=elseIfBranches[nestedBranchIndex]['children'];
      }else{raw=root['children'];}
      final nested=raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];
      nested.add(_cloneVisualBlock(block));
      if(nestedBranch=='else'){inputs['elseBlocks']=nested;root['inputs']=inputs;}
      else if(nestedBranch=='catch'){root['catchBlocks']=nested;}
      else if(nestedBranch=='loading'){root['loadingBlocks']=nested;}
      else if(nestedBranch=='success'){root['successBlocks']=nested;}
      else if(nestedBranch=='error'){root['errorBlocks']=nested;}
      else if(nestedBranch=='elseIf'){elseIfBranches[nestedBranchIndex]['children']=nested;root['elseIf']=elseIfBranches;}
      else{root['children']=nested;}
      blocks[nestedParentIndex]=root;
      currentNode.events[_visualBlocksKey(targetEvent)]=jsonEncode(blocks);
      _syncActivePage();
      setState((){});
      onCommitted?.call();
      return;
    }
    final committed=_commitVisualBlock(
      pageId:pageId,
      nodeId:nodeId,
      eventName:targetEvent,
      block:block,
    );
    if(committed)onCommitted?.call();
  }
  Future<void> _editVisualBlock(_Node node,int index,{String eventName='onPressed',Map<String,dynamic>? blockOverride,ValueChanged<Map<String,dynamic>>? onBlockSaved}) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockOverride==null&&(index<0||index>=blocks.length))return;
    final original=Map<String,dynamic>.from(blockOverride??blocks[index]);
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
      case 'readRouteArgument':
        final key=await ask('تعديل مفتاح الوسيط','مفتاح routeArgs','key',fallback:'productId');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final variable=await ask('تعديل المتغير المستقبِل','اسم متغير Dart','variable',fallback:'routeValue');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        final fallback=await ask('تعديل القيمة الافتراضية','تعبير Dart اختياري','fallback');
        if(!mounted||fallback==null)return;
        inputs['key']=key.trim();inputs['variable']=variable.trim();inputs['fallback']=fallback.trim();
        break;
      case 'readAppState':
        final key=await ask('تعديل مفتاح الحالة المشتركة','مفتاح VisualAppState','key',fallback:'cartCount');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final variable=await ask('تعديل المتغير المستقبِل','اسم متغير Dart','variable',fallback:'sharedValue');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        final fallback=await ask('تعديل القيمة الافتراضية','تعبير Dart عند غياب القيمة','fallback',fallback:'null');
        if(!mounted||fallback==null)return;
        inputs['key']=key.trim();inputs['variable']=variable.trim();inputs['fallback']=fallback.trim().isEmpty?'null':fallback.trim();
        break;
      case 'writeAppState':
        final key=await ask('تعديل مفتاح الحالة المشتركة','مفتاح VisualAppState','key',fallback:'cartCount');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final value=await ask('تعديل قيمة الحالة المشتركة','تعبير Dart للقيمة','expression',fallback:'0');
        if(!mounted||value==null||value.trim().isEmpty)return;
        inputs['key']=key.trim();inputs['expression']=value.trim();
        break;
      case 'setVariable':
        final name=await ask('تعديل المتغير','اسم المتغير','name',fallback:'counter');
        if(!mounted||name==null||name.isEmpty)return;
        final value=await ask('تعديل القيمة','تعبير Dart','expression',fallback:'0');
        if(!mounted||value==null)return;
        inputs['name']=name;inputs['expression']=value;inputs['state']=variables.any((item)=>item.name==name);
        break;
      case 'ifElse':
        final currentCondition=Map<String,dynamic>.from((inputs['condition'] as Map?)??const {});
        final currentConditionInputs=Map<String,dynamic>.from((currentCondition['inputs'] as Map?)??const {});
        var initialCondition=currentConditionInputs['expression']?.toString()??'true';
        if(currentCondition['type']=='compare'){initialCondition='${currentConditionInputs['left']??'false'} ${currentConditionInputs['operator']??'=='} ${currentConditionInputs['right']??'false'}';}
        else if(currentCondition['type']=='logical'){initialCondition='(${currentConditionInputs['left']??'false'}) ${currentConditionInputs['operator']??'&&'} (${currentConditionInputs['right']??'false'})';}
        else if(currentCondition['type']=='literal'){initialCondition=currentConditionInputs['value']==true?'true':'false';}
        final conditionExpression=await _requestText(title:'تعديل شرط If',initialValue:initialCondition,label:'تعبير Dart يُرجع bool',confirmLabel:'حفظ الشرط');
        if(!mounted||conditionExpression==null||conditionExpression.trim().isEmpty)return;
        inputs['condition']={'id':currentCondition['id']??'condition-${original['id']}','type':'condition','inputs':{'expression':conditionExpression}};
        break;
      case 'loop':
        final rawCount=await ask('تعديل عدد التكرارات','عدد صحيح من 0 إلى 10000','count',fallback:'3');
        if(!mounted||rawCount==null)return;
        final count=int.tryParse(rawCount);
        if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}
        inputs['count']=count;
        break;
      case 'navigate':
        final currentMode=inputs['navigationMode']?.toString()??'push';
        final mode=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('نوع التنقل'),
          children:[
            for(final option in <MapEntry<String,String>>[
              const MapEntry('push','فتح شاشة جديدة'),
              const MapEntry('replace','استبدال الشاشة الحالية'),
              const MapEntry('clearStack','فتح الشاشة ومسح سجل التنقل'),
              const MapEntry('pop','العودة للشاشة السابقة'),
            ]) SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(option.key),child:Text(option.value+(currentMode==option.key?' ✓':''))),
          ],
        ));
        if(!mounted||mode==null)return;
        inputs['navigationMode']=mode;
        if(mode=='pop'){
          inputs.remove('screenId');
          inputs.remove('arguments');
        }else{
          final pageId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('انتقال إلى شاشة'),children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(page.id),child:Text(page.title))).toList()));
          if(!mounted||pageId==null)return;
          final rawArgs=await _requestText(title:'وسائط الشاشة',initialValue:jsonEncode(inputs['arguments']??<String,dynamic>{}),label:'وسائط JSON: ثابتة أو \$state أو \$expression',hint:r'{"productId":{"$state":"productId"}} أو {"total":{"$expression":"cartCount + 1"}}',confirmLabel:'حفظ');
          if(!mounted||rawArgs==null)return;
          try{
            final decoded=jsonDecode(rawArgs.trim().isEmpty?'{}':rawArgs);
            if(decoded is! Map)throw const FormatException('Expected JSON object.');
            inputs['arguments']=Map<String,dynamic>.from(decoded);
          }catch(_){
            if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('وسائط الشاشة يجب أن تكون كائن JSON صالحاً.')));
            return;
          }
          inputs['screenId']=pageId;
        }
        break;
      case 'setText':
      case 'setColor':
        final targets=_walkNodes(nodes).toList();
        if(targets.isEmpty)return;
        final targetId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر العنصر المستهدف'),children:targets.map((target)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(target.id),child:Text(target.text.isEmpty?target.kind:target.text))).toList()));
        if(!mounted||targetId==null)return;
        inputs['targetNodeId']=targetId;
        if(type=='setText'){
          final value=await ask('تعديل نص العنصر','النص الجديد','text',fallback:'نص جديد');
          if(!mounted||value==null)return;
          inputs['text']=value;
        }else{
          final property=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('نوع اللون'),children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('background'),child:const Text('لون الخلفية')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('text'),child:const Text('لون النص'))]));
          if(!mounted||property==null)return;
          final color=await ask('تعديل اللون','HEX مثل #2563EB','color',fallback:'#2563EB');
          if(!mounted||color==null)return;
          inputs['property']=property;inputs['color']=color;
        }
        break;
      case 'firebaseSignIn':
        final inputNodes=_walkNodes(nodes).where((item)=>item.kind=='input').toList();
        if(inputNodes.length<2){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أضف حقلي إدخال للبريد وكلمة المرور أولاً.')));return;}
        final emailNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر حقل البريد الإلكتروني'),children:inputNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList()));
        if(!mounted||emailNodeId==null)return;
        final passwordNodes=inputNodes.where((item)=>item.id!=emailNodeId).toList();
        final passwordNodeId=await showDialog<int>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(title:const Text('اختر حقل كلمة المرور'),children:passwordNodes.map((item)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item.id),child:Text(item.text.isEmpty?'حقل ${item.id}':item.text))).toList()));
        if(!mounted||passwordNodeId==null)return;
        inputs['emailNodeId']=emailNodeId;inputs['passwordNodeId']=passwordNodeId;
        break;
      case 'saveLocal':
      case 'readLocal':
        final key=await ask('تعديل مفتاح التخزين','مفتاح التخزين','key',fallback:'user_value');
        if(!mounted||key==null||key.trim().isEmpty)return;
        inputs['key']=key;
        if(type=='saveLocal'){
          final value=await ask('تعديل قيمة التخزين','القيمة النصية','value',fallback:'hello');
          if(!mounted||value==null)return;
          inputs['value']=value;
        }else{
          final variable=await ask('تعديل متغير القراءة','اسم المتغير','variable',fallback:'savedValue');
          if(!mounted||variable==null||variable.trim().isEmpty)return;
          inputs['variable']=variable;
        }
        break;
      case 'for':
        final initializer=await ask('تعديل تهيئة For','تعريف المتغير','initializer',fallback:'var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('تعديل شرط For','شرط الاستمرار','condition',fallback:'i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تعديل تحديث For','تعبير التحديث','update',fallback:'i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        inputs['initializer']=initializer;inputs['condition']=condition;inputs['update']=update;
        break;
      case 'while':
        final condition=await ask('تعديل شرط While','تعبير منطقي','condition',fallback:'isRunning');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        inputs['condition']=condition;
        break;
      case 'forEach':
        final item=await ask('تعديل متغير ForEach','اسم العنصر','item',fallback:'item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('تعديل قائمة ForEach','تعبير Iterable','iterable',fallback:'items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        inputs['item']=item.trim();inputs['iterable']=iterable;
        break;
      case 'tryCatch':
        final errorName=await ask('تعديل متغير الخطأ','اسم المتغير','errorVariable',fallback:'error');
        if(!mounted||errorName==null||errorName.trim().isEmpty)return;
        inputs['errorVariable']=errorName.trim();
        break;
      case 'await':
        if(inputs.containsKey('endpointId')){
          if(_mockEndpoints.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لا توجد نقاط اتصال وهمية محفوظة.')));return;}
          final endpointId=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
            title:const Text('اختيار Mock Endpoint'),
            children:_mockEndpoints.map((endpoint)=>SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(endpoint.id),child:Text(endpoint.name+' · '+endpoint.path))).toList(),
          ));
          if(!mounted||endpointId==null)return;
          final endpoint=_mockEndpoints.firstWhere((item)=>item.id==endpointId);
          inputs['endpointId']=endpointId;inputs['endpointName']=endpoint.name;
          final state=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
            title:const Text('حالة الاستجابة'),
            children:[SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('success'),child:const Text('Success 200')),SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop('error'),child:const Text('Error'))],
          ));
          if(!mounted||state==null)return;
          inputs['mockState']=state;
          break;
        }
        final expression=await ask('تعديل تعبير Await','تعبير قابل للانتظار','expression',fallback:'Future<void>.value()');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        inputs['expression']=expression;
        break;
      case 'break':
      case 'continue':
        return;
      case 'httpRequest':
        final url=await ask('تعديل طلب HTTP','رابط API','url',fallback:'https://example.com/api');
        if(!mounted||url==null||url.isEmpty)return;
        final method=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,builder:(ctx)=>SimpleDialog(
          title:const Text('طريقة الطلب'),
          children:[for(final item in const ['GET','POST','PUT','DELETE'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx).pop(item),child:Text(item))],
        ));
        if(!mounted||method==null)return;
        inputs['url']=url;inputs['method']=method;
        if(method=='POST'||method=='PUT'){
          final body=await ask('تعديل جسم الطلب','JSON أو نص','body',fallback:'{}');
          if(!mounted||body==null)return;
          inputs['body']=body;
        }
        break;
      case 'showLocalNotification':
      case 'scheduleNotification':
        final title=await ask('عنوان الإشعار','عنوان أو متغير','title',fallback:'تنبيه');
        if(!mounted||title==null)return;
        final body=await ask('نص الإشعار','نص أو متغير','body',fallback:'تحديث جديد');
        if(!mounted||body==null)return;
        inputs['title']=title;inputs['body']=body;
        if(type=='scheduleNotification'){
          final delay=await ask('مدة الجدولة','عدد الثواني أو الدقائق','delay',fallback:'5');
          if(!mounted||delay==null||num.tryParse(delay)==null||num.parse(delay)<=0)return;
          inputs['delay']=num.parse(delay);
        }
        break;
      case 'shareText':
      case 'copyToClipboard':
        final textValue=await ask('النص','نص أو اسم متغير','text',fallback:'Hello');
        if(!mounted||textValue==null)return;
        inputs['text']=textValue;
        break;
      case 'shareFile':
        final path=await ask('مسار الملف','مسار أو اسم متغير','path',fallback:'filePath');
        if(!mounted||path==null)return;
        inputs['path']=path;
        break;
      case 'callPhone':
        final phone=await ask('رقم الهاتف','رقم هاتف','phone',fallback:'+967');
        if(!mounted||phone==null)return;
        inputs['phone']=phone;
        break;
      case 'launchAction':
        final url=await ask('الرابط الخارجي','https:// أو mailto:','url',fallback:'https://example.com');
        if(!mounted||url==null)return;
        inputs['url']=url;
        break;
      case 'vibrate':
        final duration=await ask('مدة الاهتزاز','0 إلى 10000 ms','durationMs',fallback:'0');
        if(!mounted||duration==null||int.tryParse(duration)==null)return;
        inputs['durationMs']=int.parse(duration);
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
      default:        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تحرير هذه الكتلة يتم بحذفها وإضافتها من جديد حالياً.')));
        return;
    }    _snapshot();
    final currentNode=_currentVisualNode(node);
    if(onBlockSaved!=null){
      onBlockSaved({...original,'inputs':inputs});      _syncActivePage();
      setState((){});
      return;
    }
    final latestBlocks=_visualBlocks(currentNode,eventName);
    if(index<0||index>=latestBlocks.length)return;
    latestBlocks[index]={...latestBlocks[index],'inputs':inputs};
    setState(()=>currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latestBlocks));
  }
  Future<void> _appendNestedLoopBlock(_Node node,int blockIndex,{String eventName='onPressed'}) async {    final rawCount=await _requestText(title:'حلقة تكرار متداخلة',initialValue:'2',label:'عدد التكرارات من 0 إلى 10000',confirmLabel:'التالي');
    if(!mounted||rawCount==null)return;
    final count=int.tryParse(rawCount);
    if(count==null||count<0||count>10000){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل عدداً بين 0 و10000.')));return;}    final message=await _requestText(title:'إجراء الحلقة المتداخلة',initialValue:'تكرار داخلي',label:'رسالة داخل الحلقة',confirmLabel:'إضافة الحلقة');
    if(!mounted||message==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    final suffix=DateTime.now().microsecondsSinceEpoch;
    children.add({'id':'nested-${root['id']}-loop-$suffix','type':'loop','inputs':{'count':count,'index':'nestedIndex_$suffix'},'children':[{'id':'nested-$suffix-message','type':'showMessage','inputs':{'message':message}}]});
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _appendNestedLoopControl(_Node node,int blockIndex,String type,{String eventName='onPressed'}) async {
    if(type!='break'&&type!='continue')return;
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    children.add({'id':'nested-${root['id']}-${type}-${DateTime.now().microsecondsSinceEpoch}','type':type,'inputs':<String,dynamic>{}});
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _appendNestedIfElseBlock(_Node node,int blockIndex,{String eventName='onPressed'}) async {
    final expression=await _requestText(title:'شرط متداخل',initialValue:'isReady',label:'تعبير Dart يُرجع bool',confirmLabel:'التالي');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    final yesMessage=await _requestText(title:'إجراء فرع نعم',initialValue:'تم تحقق الشرط المتداخل',label:'رسالة فرع If',confirmLabel:'التالي');
    if(!mounted||yesMessage==null)return;
    final noMessage=await _requestText(title:'إجراء فرع لا',initialValue:'',label:'اتركه فارغاً إذا لا تريد Else',confirmLabel:'إضافة الشرط');
    if(!mounted||noMessage==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final nestedInputs=<String,dynamic>{'condition':{'id':'nested-condition','type':'condition','inputs':{'expression':expression}}};
    final nested=<String,dynamic>{'id':'nested-${root['id']}-if-${DateTime.now().microsecondsSinceEpoch}','type':'ifElse','inputs':nestedInputs,'children':[{'id':'nested-yes','type':'showMessage','inputs':{'message':yesMessage}}]};
    if(noMessage.trim().isNotEmpty)nestedInputs['elseBlocks']=[{'id':'nested-no','type':'showMessage','inputs':{'message':noMessage}}];
    final children=(root['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    children.add(nested);
    root['children']=children;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addVisualElseIfBranch(_Node node,int blockIndex,{String eventName='onPressed'}) async {
    final expression=await _requestText(title:'شرط فرع Else If',initialValue:'isAdmin',label:'تعبير Dart يُرجع bool',confirmLabel:'إضافة الفرع');
    if(!mounted||expression==null||expression.trim().isEmpty)return;    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({
      'id':'elseif-${root['id']}-${DateTime.now().microsecondsSinceEpoch}',
      'condition':{'id':'condition-${root['id']}-${branches.length}','type':'condition','inputs':{'expression':expression}},
      'children':<Map<String,dynamic>>[],
    });
    root['elseIf']=branches;
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualElseIfBranch(_Node node,int blockIndex,int branchIndex,{String eventName='onPressed'}) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=branches.length)return;
    final branch=branches[branchIndex];
    final condition=Map<String,dynamic>.from((branch['condition'] as Map?)??const {});
    final conditionInputs=Map<String,dynamic>.from((condition['inputs'] as Map?)??const {});
    final expression=await _requestText(title:'تعديل شرط Else If',initialValue:conditionInputs['expression']?.toString()??'',label:'تعبير Dart يُرجع bool',confirmLabel:'حفظ الشرط');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final latest=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=latest.length)return;
    final latestRoot=Map<String,dynamic>.from(latest[blockIndex]);
    final latestBranches=(latestRoot['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=latestBranches.length)return;
    latestBranches[branchIndex]['condition']={'id':condition['id']??'condition-${latestRoot['id']}-$branchIndex','type':'condition','inputs':{'expression':expression}};
    latestRoot['elseIf']=latestBranches;
    latest[blockIndex]=latestRoot;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latest);
    _syncActivePage();
    setState((){});
  }

  void _removeVisualElseIfBranch(_Node node,int blockIndex,int branchIndex,{String eventName='onPressed'}) {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    if(branchIndex<0||branchIndex>=branches.length)return;
    _snapshot();
    branches.removeAt(branchIndex);
    if(branches.isEmpty){root.remove('elseIf');}else{root['elseIf']=branches;}
    blocks[blockIndex]=root;
    node.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _chooseNestedVisualBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
  }) async {
    const actions=<String,String>{
      'showMessage':'عرض رسالة','showDialog':'مربع حوار',
      'setVariable':'تعيين متغير','readRouteArgument':'قراءة وسيط شاشة','readAppState':'قراءة حالة مشتركة','writeAppState':'كتابة حالة مشتركة','callFunction':'استدعاء دالة',
      'navigate':'الانتقال إلى شاشة','setText':'تغيير نص عنصر',
      'setColor':'تغيير لون عنصر','httpRequest':'طلب HTTP / API',
      'mockApiRequest':'محاكاة API محلية','callApi':'استدعاء REST API فعلي','extractJsonField':'استخراج حقل JSON',
      'saveLocal':'حفظ محلي','readLocal':'قراءة محلية',
      'openUrl':'فتح رابط','showLocalNotification':'إرسال إشعار محلي','scheduleNotification':'جدولة إشعار',
      'shareText':'مشاركة نص','shareFile':'مشاركة ملف','vibrate':'اهتزاز / Haptic','callPhone':'اتصال هاتفي','launchAction':'إجراء خارجي','copyToClipboard':'نسخ إلى الحافظة',
      'pickFile':'اختيار ملف','pickImage':'اختيار صورة من المعرض',
      'capturePhoto':'التقاط صورة بالكاميرا','getCurrentLocation':'جلب الموقع الحالي',
      'openMapCoordinates':'فتح الإحداثيات في الخرائط','playAudio':'تشغيل صوت','hiveSave':'حفظ Hive','hiveRead':'قراءة Hive',
      'firebaseSignIn':'تسجيل دخول Firebase','firestoreWrite':'كتابة Firestore',
      'firestoreRead':'قراءة Firestore','await':'انتظار Async',
      'ifElse':'شرط If / Else','for':'حلقة For','while':'حلقة While',
      'forEach':'حلقة ForEach','loop':'حلقة تكرار',
      'tryCatch':'معالجة Try / Catch','break':'إيقاف الحلقة Break',
      'continue':'تخطي التكرار Continue',
    };

    // Else If uses one combined picker/editor so choosing an action never
    // removes the text field from the active dialog route.
    if(branch=='elseIf'){
      var selectedAction='showMessage';
      var message='تم تنفيذ الإجراء';
      final result=await showDialog<Map<String,String>>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(ctx,updateDialog)=>AlertDialog(
            title:const Text('إضافة إجراء لفرع Else If'),
            content:SizedBox(
              width:double.maxFinite,
              child:Column(
                mainAxisSize:MainAxisSize.min,
                crossAxisAlignment:CrossAxisAlignment.stretch,
                children:[
                  const Text('نوع الإجراء',style:TextStyle(fontWeight:FontWeight.w800)),
                  const SizedBox(height:6),
                  SizedBox(
                    height:190,
                    child:SingleChildScrollView(
                      child:Column(
                        mainAxisSize:MainAxisSize.min,
                        children:actions.entries.map((entry)=>ListTile(
                          dense:true,
                          selected:selectedAction==entry.key,
                          leading:Icon(
                            selectedAction==entry.key?Icons.radio_button_checked:Icons.radio_button_unchecked,
                            color:selectedAction==entry.key?cyan:Colors.white54,
                            size:19,
                          ),
                          title:Text(entry.value,style:TextStyle(
                            color:selectedAction==entry.key?cyan:null,
                            fontWeight:selectedAction==entry.key?FontWeight.w800:FontWeight.normal,
                          )),
                          onTap:()=>updateDialog(()=>selectedAction=entry.key),
                        )).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height:8),
                  TextFormField(
                    key:const ValueKey('visual_builder_request_text_field'),
                    initialValue:message,
                    autofocus:false,
                    onChanged:(value)=>message=value,
                    decoration:const InputDecoration(
                      labelText:'نص الرسالة',
                      hintText:'اكتب النص الذي سيظهر عند تنفيذ الفرع',
                      border:OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext).pop(),
                child:const Text('إلغاء'),
              ),
              FilledButton(
                key:const ValueKey('visual_builder_request_text_confirm'),
                onPressed:()=>Navigator.of(dialogContext).pop({
                  'type':selectedAction,
                  'message':message,
                }),
                child:const Text('إضافة الإجراء'),
              ),
            ],
          ),
        ),
      );
      if(!mounted||result==null)return;
      final selected=result['type']??'showMessage';
      if(selected!='showMessage'){
        await _addVisualBlock(
          node,selected,eventName:eventName,nestedParentIndex:blockIndex,
          nestedBranch:branch,nestedBranchIndex:branchIndex,
        );
        return;
      }

      final pageId=activePageId;
      final nodeId=node.id;
      _snapshot();
      final pageIndex=pages.indexWhere((page)=>page.id==pageId);
      if(pageIndex<0)return;
      final page=pages[pageIndex];
      final currentNode=activePageId==pageId
          ?_findNodeById(nodeId)
          :_findNodeById(nodeId,page.nodes);
      if(currentNode==null)return;
      final blocks=_visualBlocks(currentNode,eventName);
      if(blockIndex<0||blockIndex>=blocks.length)return;
      final root=Map<String,dynamic>.from(blocks[blockIndex]);
      final branches=(root['elseIf'] as List?)
          ?.whereType<Map>()
          .map((item)=>Map<String,dynamic>.from(item))
          .toList()??<Map<String,dynamic>>[];
      dynamic raw;
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
      final nested=raw is List
          ?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
          :<Map<String,dynamic>>[];
      nested.add({
        'id':'nested-${root['id']}-${DateTime.now().microsecondsSinceEpoch}',
        'type':'showMessage',
        'inputs':{'message':result['message']??''},
      });
      branches[branchIndex]['children']=nested;
      root['elseIf']=branches;
      blocks[blockIndex]=root;
      currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
      _syncActivePage();
      setState((){});
      return;
    }

    final selected=await showDialog<String>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(ctx)=>SimpleDialog(
        title:const Text('اختر إجراءً متداخلاً'),
        children:actions.entries.map((entry)=>SimpleDialogOption(
          onPressed:()=>Navigator.of(ctx).pop(entry.key),
          child:Text(entry.value),
        )).toList(),
      ),
    );
    if(!mounted||selected==null)return;
    await _addVisualBlock(
      node,selected,eventName:eventName,nestedParentIndex:blockIndex,
      nestedBranch:branch,nestedBranchIndex:branchIndex,
    );
  }

  Future<void> _appendNestedMessageBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
  }) async {
    final message=await _requestText(
      title:branch=='else'?'إضافة إجراء لفرع لا':branch=='catch'||branch=='error'?'إضافة إجراء لمعالجة الخطأ':branch=='success'?'إضافة إجراء عند النجاح':branch=='elseIf'?'إضافة إجراء لفرع Else If':'إضافة إجراء داخل الكتلة',
      initialValue:'تم تنفيذ الإجراء',
      label:'نص الرسالة',
      confirmLabel:'إضافة الإجراء',
    );
    if(!mounted||message==null)return;
    _snapshot();
    final currentNode=_currentVisualNode(node);
    final blocks=_visualBlocks(currentNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else'){raw=inputs['elseBlocks'];}
    else if(branch=='catch'){raw=root['catchBlocks'];}
    else if(branch=='loading'){raw=root['loadingBlocks'];}
    else if(branch=='success'){raw=root['successBlocks'];}
    else if(branch=='error'){raw=root['errorBlocks'];}
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    final nested=raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];
    nested.add({'id':'nested-${root['id']}-${DateTime.now().microsecondsSinceEpoch}','type':'showMessage','inputs':{'message':message}});
    if(branch=='else'){inputs['elseBlocks']=nested;root['inputs']=inputs;}
    else if(branch=='elseIf'){branches[branchIndex]['children']=nested;root['elseIf']=branches;}
    else if(branch=='catch'){root['catchBlocks']=nested;}
    else if(branch=='loading'){root['loadingBlocks']=nested;}
    else if(branch=='success'){root['successBlocks']=nested;}
    else if(branch=='error'){root['errorBlocks']=nested;}
    else{root['children']=nested;}
    // The action already captured its undo snapshot before mutation. A second
    // snapshot here records the same old state and creates a phantom undo step.
    blocks[blockIndex]=root;
    currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editNestedMessageBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
    int childIndex=0,
  }) async {
    final blocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else')raw=inputs['elseBlocks'];
    else if(branch=='catch')raw=root['catchBlocks'];
    else if(branch=='loading')raw=root['loadingBlocks'];
    else if(branch=='success')raw=root['successBlocks'];
    else if(branch=='error')raw=root['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    if(raw is! List||childIndex<0||childIndex>=raw.length||raw[childIndex] is! Map)return;
    final child=Map<String,dynamic>.from(raw[childIndex] as Map);
    final rootId=root['id']?.toString();
    final childId=child['id']?.toString();
    final pageId=activePageId;
    final nodeId=node.id;
    await _editVisualBlock(
      node,
      blockIndex,
      eventName:eventName,
      blockOverride:child,
      onBlockSaved:(updated){
        final pageIndex=pages.indexWhere((page)=>page.id==pageId);
        if(pageIndex<0)return;
        final page=pages[pageIndex];
        final currentNode=activePageId==pageId
          ?_findNodeById(nodeId)
          :_findNodeById(nodeId,page.nodes);
        if(currentNode==null)return;
        final latest=_visualBlocks(currentNode,eventName);
        final latestRootIndex=latest.indexWhere((item)=>item['id']?.toString()==rootId);
        if(latestRootIndex<0)return;
        final latestRoot=Map<String,dynamic>.from(latest[latestRootIndex]);
        final latestInputs=Map<String,dynamic>.from((latestRoot['inputs'] as Map?)??const {});
        final latestBranches=(latestRoot['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        dynamic latestRaw;
        if(branch=='else')latestRaw=latestInputs['elseBlocks'];
        else if(branch=='catch')latestRaw=latestRoot['catchBlocks'];
        else if(branch=='loading')latestRaw=latestRoot['loadingBlocks'];
        else if(branch=='success')latestRaw=latestRoot['successBlocks'];
        else if(branch=='error')latestRaw=latestRoot['errorBlocks'];
        else if(branch=='elseIf'){
          if(branchIndex<0||branchIndex>=latestBranches.length)return;
          latestRaw=latestBranches[branchIndex]['children'];
        }else{latestRaw=latestRoot['children'];}
        if(latestRaw is! List)return;
        final nested=latestRaw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
        if(nested.length!=latestRaw.length)return;
        final latestChildIndex=childId==null
            ?childIndex
            :nested.indexWhere((item)=>item['id']?.toString()==childId);
        if(latestChildIndex<0||latestChildIndex>=nested.length)return;
        nested[latestChildIndex]=updated;
        if(branch=='else'){latestInputs['elseBlocks']=nested;latestRoot['inputs']=latestInputs;}
        else if(branch=='catch'){latestRoot['catchBlocks']=nested;}
        else if(branch=='loading'){latestRoot['loadingBlocks']=nested;}
        else if(branch=='success'){latestRoot['successBlocks']=nested;}
        else if(branch=='error'){latestRoot['errorBlocks']=nested;}
        else if(branch=='elseIf'){latestBranches[branchIndex]['children']=nested;latestRoot['elseIf']=latestBranches;}
        else{latestRoot['children']=nested;}
        latest[latestRootIndex]=latestRoot;
        currentNode.events[_visualBlocksKey(eventName)]=jsonEncode(latest);
      },
    );
  }

  void _removeNestedVisualBlock(
    _Node node,
    int blockIndex, {
    String eventName='onPressed',
    String branch='children',
    int branchIndex=0,
    int childIndex=0,
  }) {
    // Snapshot synchronizes the active editor tree into its page. Never keep
    // block/list references acquired before that boundary: they may point at
    // the previous in-memory page copy.
    final pageId=activePageId;
    final nodeId=node.id;
    // Reject an invalid target before adding an undo entry. The preflight
    // references are read-only and are deliberately discarded after snapshot.
    final preflightBlocks=_visualBlocks(node,eventName);
    if(blockIndex<0||blockIndex>=preflightBlocks.length)return;
    final preflightRoot=preflightBlocks[blockIndex];
    final preflightInputs=Map<String,dynamic>.from((preflightRoot['inputs'] as Map?)??const {});
    final preflightElseIf=(preflightRoot['elseIf'] as List?)??const [];
    dynamic preflightBranch;
    if(branch=='else')preflightBranch=preflightInputs['elseBlocks'];
    else if(branch=='catch')preflightBranch=preflightRoot['catchBlocks'];
    else if(branch=='loading')preflightBranch=preflightRoot['loadingBlocks'];
    else if(branch=='success')preflightBranch=preflightRoot['successBlocks'];
    else if(branch=='error')preflightBranch=preflightRoot['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=preflightElseIf.length)return;
      final entry=preflightElseIf[branchIndex];
      if(entry is! Map)return;
      preflightBranch=entry['children'];
    }else{preflightBranch=preflightRoot['children'];}
    if(preflightBranch is! List||childIndex<0||childIndex>=preflightBranch.length||preflightBranch[childIndex] is! Map)return;
    _snapshot();
    final pageIndex=pages.indexWhere((page)=>page.id==pageId);
    if(pageIndex<0)return;
    final page=pages[pageIndex];
    final targetNode=activePageId==pageId
        ?_findNodeById(nodeId)
        :_findNodeById(nodeId,page.nodes);
    if(targetNode==null)return;
    final blocks=_visualBlocks(targetNode,eventName);
    if(blockIndex<0||blockIndex>=blocks.length)return;
    final root=Map<String,dynamic>.from(blocks[blockIndex]);
    final inputs=Map<String,dynamic>.from((root['inputs'] as Map?)??const {});
    final branches=(root['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    dynamic raw;
    if(branch=='else')raw=inputs['elseBlocks'];
    else if(branch=='catch')raw=root['catchBlocks'];
    else if(branch=='loading')raw=root['loadingBlocks'];
    else if(branch=='success')raw=root['successBlocks'];
    else if(branch=='error')raw=root['errorBlocks'];
    else if(branch=='elseIf'){
      if(branchIndex<0||branchIndex>=branches.length)return;
      raw=branches[branchIndex]['children'];
    }else{raw=root['children'];}
    if(raw is! List||childIndex<0||childIndex>=raw.length)return;
    final nested=raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
    if(nested.length!=raw.length)return;
    nested.removeAt(childIndex);
    if(branch=='else'){
      if(nested.isEmpty){inputs.remove('elseBlocks');}else{inputs['elseBlocks']=nested;}
      root['inputs']=inputs;
    }else if(branch=='catch'){
      if(nested.isEmpty){root.remove('catchBlocks');}else{root['catchBlocks']=nested;}
    }else if(branch=='loading'){
      if(nested.isEmpty){root.remove('loadingBlocks');}else{root['loadingBlocks']=nested;}
    }else if(branch=='success'){
      if(nested.isEmpty){root.remove('successBlocks');}else{root['successBlocks']=nested;}
    }else if(branch=='error'){
      if(nested.isEmpty){root.remove('errorBlocks');}else{root['errorBlocks']=nested;}
    }else if(branch=='elseIf'){
      branches[branchIndex]['children']=nested;
      root['elseIf']=branches;
    }else{root['children']=nested;}
    blocks[blockIndex]=root;
    targetNode.events[_visualBlocksKey(eventName)]=jsonEncode(blocks);
    if(activePageId==pageId)_syncActivePage();
    setState((){});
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


  String _eventCallback(_Node node,String eventName,{String? argument}){
    final compiled=_compileVisualBlockTree(
      _visualBlocks(node,eventName),
      validScreenIds:pages.map((page)=>page.id).toSet(),
      validNodeIds:_walkNodes(pages.expand((page)=>page.nodes)).map((item)=>item.id).toSet(),
      validVariableNames:variables.map((item)=>item.name).toSet(),
    );
    final statements=<String>[];
    final source=node.events[eventName]?.trim()??'';
    if(source.isNotEmpty)statements.add(source);
    if(compiled.code.trim().isNotEmpty)statements.add(compiled.code);
    if(statements.isNotEmpty){
      final body=statements.join(' ');
      final signature=argument==null?'()':'($argument)';
      final isAsync=compiled.isAsync||RegExp(r'\bawait\b').hasMatch(source)||RegExp(r'\bawait\b').hasMatch(compiled.code);
      return isAsync?'$signature async { $body }':'$signature { $body }';
    }
    if(eventName=='onPressed'&&node.actionTargetPageId!=null)return '() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}(appState: widget.appState)))';
    return argument==null?'() {}':'($argument) {}';
  }
  String _buttonOnPressed(_Node node)=>_eventCallback(node,'onPressed');

  Widget _draggableBlockTool(String type, Widget child) => LongPressDraggable<String>(
    key: ValueKey('visual_builder_logic_tool_$type'),
    delay:const Duration(milliseconds:200),
    data: type,
    feedback: Material(
      color: Colors.transparent,
      elevation: 8,
      child: Opacity(opacity: .88, child: child),
    ),
    childWhenDragging: Opacity(opacity: .35, child: child),
    child: child,
  );

  Widget _eventEditor(_Node node)=>StatefulBuilder(builder:(context,refresh){
      // Keep the inline request card in this route's own StatefulBuilder
      // subtree; parent-screen setState alone is not a reliable route refresh.
      _eventEditorRefresh=()=>refresh((){});
      // Resolve the current node on every local rebuild. The modal editor owns
      // its subtree, so commit completion must refresh this subtree directly.
      final editorNode=_findNodeById(selectedId??node.id)??_findNodeById(node.id)??node;
      Future<void> addBlock(String type)=>_addVisualBlock(
        editorNode,type,
        // Read the active event at the moment the user adds the block. This
        // avoids a stale StatefulBuilder closure writing Await to onPressed
        // after the dropdown has switched to onChanged.
        eventName:_activeEventName,
        onCommitted:(){
          refresh((){});
          // Keep the event tool palette at the top after insertion. Automatically
          // jumping to the last block hid the tools needed to add subsequent
          // loop/condition/async blocks on compact phone viewports.
        },
      );
      return SingleChildScrollView(
    key:const ValueKey('visual_builder_event_editor_list'),
    controller:_eventEditorScrollController,
    padding:const EdgeInsets.all(8),
    child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,
      children:[
      if(_inlineRequestCompleter!=null)_inlineTextRequestCard(),
      Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:4,children:[const Text('الحدث المستهدف',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),OutlinedButton.icon(onPressed:_showVariablesManager,icon:const Icon(Icons.data_object,size:15),label:const Text('المتغيرات والحالة',style:TextStyle(fontSize:10)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:7,vertical:3)))]),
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
      ],onChanged:(value){if(value!=null){setState(()=>_activeEventName=value);refresh((){});}}),
      const SizedBox(height:6),
      Text(_activeEventName=='onInit'?'كتل بدء الشاشة — تعمل بعد ظهور الواجهة':_activeEventName=='onDispose'?'تنظيف الشاشة — استخدم استدعاءات دوال متزامنة فقط':'كتل مرئية — تُحفظ مع الحدث وتتحول إلى كود Flutter',style:const TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
       Wrap(
         spacing:4,
         runSpacing:4,
         children:[
           for(final tool in const <(String,IconData,String)>[
             ('showMessage',Icons.message_outlined,'رسالة'),
             ('showDialog',Icons.chat_bubble_outline,'حوار'),
             ('callFunction',Icons.functions,'دالة'),
             ('navigate',Icons.navigation_outlined,'انتقال'),
             ('setVariable',Icons.data_object,'متغير'),
              ('readRouteArgument',Icons.input_rounded,'وسيط شاشة'),
              ('readAppState',Icons.cloud_download_outlined,'حالة مشتركة'),
              ('writeAppState',Icons.cloud_upload_outlined,'حفظ مشترك'),
             ('dbInsert',Icons.add_to_photos_outlined,'DB Insert'),
             ('dbQuery',Icons.table_view_outlined,'DB Query'),
             ('dbUpdate',Icons.edit_note_outlined,'DB Update'),
             ('dbDelete',Icons.delete_sweep_outlined,'DB Delete'),
             ('ifElse',Icons.call_split,'شرط'),
             ('loop',Icons.repeat,'تكرار'),
             ('for',Icons.loop,'For'),
             ('while',Icons.sync,'While'),
             ('forEach',Icons.list_alt,'ForEach'),
             ('tryCatch',Icons.bug_report_outlined,'Try/Catch'),
             ('await',Icons.hourglass_bottom,'Await'),
             ('mockApiRequest',Icons.api_outlined,'Mock API'),
             ('callApi',Icons.cloud_outlined,'Call API'),
             ('extractJsonField',Icons.data_object,'Extract JSON Field'),
             ('authSignUp',Icons.person_add_alt_1,'Auth Sign Up'),
             ('authSignIn',Icons.login,'Auth Sign In'),
             ('authSignOut',Icons.logout,'Auth Sign Out'),
             ('authResetPassword',Icons.lock_reset,'Auth Reset Password'),
             ('break',Icons.stop_circle_outlined,'Break'),
             ('continue',Icons.skip_next,'Continue'),
             ('httpRequest',Icons.cloud_outlined,'HTTP'),
             ('saveLocal',Icons.save_outlined,'حفظ'),
             ('readLocal',Icons.folder_open,'قراءة'),
             ('setText',Icons.text_fields,'تغيير نص'),
             ('setColor',Icons.palette_outlined,'تغيير لون'),
           ])
             _draggableBlockTool(
               tool.$1,
               OutlinedButton.icon(
                 onPressed:()=>addBlock(tool.$1),
                 icon:Icon(tool.$2,size:13),
                 label:Text(tool.$3,style:const TextStyle(fontSize:10)),
                 style:OutlinedButton.styleFrom(
                   foregroundColor:cyan,
                   padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),
                   minimumSize:const Size(0,30),
                   visualDensity:VisualDensity.compact,
                   tapTargetSize:MaterialTapTargetSize.shrinkWrap,
                 ),
               ),
             ),
         ],
       ),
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
      if(_activeEventName=='onPressed'||_activeEventName=='onChanged'||_activeEventName=='onInit'||_activeEventName=='onDispose') ...[
      const SizedBox(height:12),

      const SizedBox(height:8),
      const Text('التكاملات والخدمات',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      Wrap(spacing:7,runSpacing:7,children:[
        _draggableBlockTool('openUrl', OutlinedButton.icon(onPressed:()=>addBlock('openUrl'),icon:const Icon(Icons.open_in_new,size:16),label:const Text('رابط'))),
        _draggableBlockTool('showLocalNotification',OutlinedButton.icon(onPressed:()=>addBlock('showLocalNotification'),icon:const Icon(Icons.notifications_active_outlined,size:16),label:const Text('إشعار'))),
        _draggableBlockTool('scheduleNotification',OutlinedButton.icon(onPressed:()=>addBlock('scheduleNotification'),icon:const Icon(Icons.schedule,size:16),label:const Text('جدولة'))),
        _draggableBlockTool('shareText',OutlinedButton.icon(onPressed:()=>addBlock('shareText'),icon:const Icon(Icons.share_outlined,size:16),label:const Text('مشاركة نص'))),
        _draggableBlockTool('shareFile',OutlinedButton.icon(onPressed:()=>addBlock('shareFile'),icon:const Icon(Icons.ios_share,size:16),label:const Text('مشاركة ملف'))),
        _draggableBlockTool('vibrate',OutlinedButton.icon(onPressed:()=>addBlock('vibrate'),icon:const Icon(Icons.vibration,size:16),label:const Text('اهتزاز'))),
        _draggableBlockTool('callPhone',OutlinedButton.icon(onPressed:()=>addBlock('callPhone'),icon:const Icon(Icons.call_outlined,size:16),label:const Text('اتصال'))),
        _draggableBlockTool('launchAction',OutlinedButton.icon(onPressed:()=>addBlock('launchAction'),icon:const Icon(Icons.open_in_new_rounded,size:16),label:const Text('إجراء'))),
        _draggableBlockTool('copyToClipboard',OutlinedButton.icon(onPressed:()=>addBlock('copyToClipboard'),icon:const Icon(Icons.content_copy,size:16),label:const Text('نسخ'))),
        _draggableBlockTool('pickFile', OutlinedButton.icon(onPressed:()=>addBlock('pickFile'),icon:const Icon(Icons.attach_file,size:16),label:const Text('ملف'))),
        _draggableBlockTool('pickImage', OutlinedButton.icon(onPressed:()=>addBlock('pickImage'),icon:const Icon(Icons.photo_library_outlined,size:16),label:const Text('المعرض'))),
        _draggableBlockTool('capturePhoto', OutlinedButton.icon(onPressed:()=>addBlock('capturePhoto'),icon:const Icon(Icons.camera_alt_outlined,size:16),label:const Text('التقاط صورة'))),
        _draggableBlockTool('getCurrentLocation', OutlinedButton.icon(onPressed:()=>addBlock('getCurrentLocation'),icon:const Icon(Icons.my_location,size:16),label:const Text('GPS'))),
        _draggableBlockTool('openMapCoordinates', OutlinedButton.icon(onPressed:()=>addBlock('openMapCoordinates'),icon:const Icon(Icons.map_outlined,size:16),label:const Text('الخرائط'))),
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
        constraints:const BoxConstraints(minHeight:72),
        child:Column(
          mainAxisSize:MainAxisSize.min,
          children:[
          for(var index=0;index<_visualBlocks(editorNode,_activeEventName).length;index++)
            (() {
        final block=_visualBlocks(editorNode,_activeEventName)[index];
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        final type=block['type']?.toString()??'unknown';
        final nestedCount=(block['children'] is List?(block['children'] as List).length:0);
        final elseCount=(inputs['elseBlocks'] is List?(inputs['elseBlocks'] as List).length:0);
        final elseIfBranches=block['elseIf'] is List?(block['elseIf'] as List).whereType<Map>().toList():<Map>[];
        final catchCount=block['catchBlocks'] is List?(block['catchBlocks'] as List).length:0;
        final loadingCount=block['loadingBlocks'] is List?(block['loadingBlocks'] as List).length:0;
        final successCount=block['successBlocks'] is List?(block['successBlocks'] as List).length:0;
        final errorCount=block['errorBlocks'] is List?(block['errorBlocks'] as List).length:0;
        final nestedSummary=type=='ifElse'?' · نعم $nestedCount / لا $elseCount / Else If ${elseIfBranches.length}':type=='loop'||type=='for'||type=='while'||type=='forEach'?' · داخلها $nestedCount':type=='tryCatch'?' · Try $nestedCount / Catch $catchCount':type=='await'?' · تحميل $loadingCount / نجاح $successCount / خطأ $errorCount':'';
        final matchingPages=pages.where((item)=>item.id==(inputs['screenId'] as num?)?.toInt());
        final page=matchingPages.isEmpty?null:matchingPages.first;
        final label=switch(type){
          'showMessage'=>'رسالة: ${inputs['message']??''}',
          'showDialog'=>'حوار: ${inputs['title']??''}',
          'callFunction'=>'استدعاء: ${inputs['name']??''}',
          'navigate'=>'انتقال إلى: ${page?.title??'شاشة غير موجودة'}',
          'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
          'readRouteArgument'=>'قراءة ${inputs['key']??''} ← ${inputs['variable']??''}',
          'readAppState'=>'حالة مشتركة ${inputs['key']??''} ← ${inputs['variable']??''}',
          'writeAppState'=>'حفظ مشترك ${inputs['key']??''} = ${inputs['expression']??''}',
          'ifElse'=>'إذا ${(inputs['condition'] is Map)?(inputs['condition'] as Map)['type']??'شرط':inputs['expression']??''}',
          'loop'=>'تكرار ${inputs['count']??0} مرة',
          'for'=>'For: ${inputs['initializer']??''} · ${inputs['condition']??''}',
          'while'=>'While: ${inputs['condition']??''}',
          'forEach'=>'ForEach: ${inputs['item']??'item'} in ${inputs['iterable']??''}',
          'tryCatch'=>'معالجة الأخطاء: ${inputs['errorVariable']??'error'}',
          'await'=>inputs.containsKey('endpointId')?'Mock API: '+(inputs['endpointName']??inputs['endpointId']).toString():'انتظار: '+(inputs['expression']??'').toString(),
          'break'=>'إيقاف الحلقة Break',
          'continue'=>'تخطي التكرار Continue',
          'httpRequest'=>'طلب ${inputs['method']??'GET'}: ${inputs['url']??''}',
          'saveLocal'=>'حفظ: ${inputs['key']??''}',
          'readLocal'=>'قراءة: ${inputs['key']??''}',
          'setText'=>'تغيير النص للعنصر ${inputs['targetNodeId']??''}',
          'setColor'=>'تغيير اللون للعنصر ${inputs['targetNodeId']??''}',
          'openUrl'=>'فتح: ${inputs['url']??''}',
          'showLocalNotification'=>'إشعار: ${inputs['title']??''}',
          'scheduleNotification'=>'جدولة إشعار: ${inputs['delay']??''} ${inputs['unit']??'seconds'}',
          'shareText'=>'مشاركة نص: ${inputs['text']??''}',
          'shareFile'=>'مشاركة ملف: ${inputs['path']??''}',
          'vibrate'=>'اهتزاز: ${inputs['durationMs']??0} ms',
          'callPhone'=>'اتصال: ${inputs['phone']??''}',
          'launchAction'=>'إجراء: ${inputs['action']??''}',
          'copyToClipboard'=>'نسخ: ${inputs['text']??''}',
          'pickFile'=>'اختيار ملف → ${inputs['variable']??''}',
          'pickImage'=>'اختيار صورة من المعرض → ${inputs['variable']??''}',
          'capturePhoto'=>'التقاط صورة بالكاميرا → ${inputs['variable']??''}',
          'getCurrentLocation'=>'جلب الموقع → ${inputs['variable']??''}',
          'openMapCoordinates'=>'فتح الخرائط: ${inputs['latitude']??''}, ${inputs['longitude']??''}',
          'playAudio'=>'تشغيل صوت: ${inputs['url']??''}',
          'hiveSave'=>'Hive حفظ: ${inputs['box']??''}/${inputs['key']??''}',
          'hiveRead'=>'Hive قراءة: ${inputs['box']??''}/${inputs['key']??''}',
          'firebaseSignIn'=>'Firebase دخول من حقلي ${inputs['emailNodeId']??''} و${inputs['passwordNodeId']??''}',
          'firestoreWrite'=>'Firestore حفظ: ${inputs['collection']??''}',
          'firestoreRead'=>'Firestore قراءة: ${inputs['collection']??''}',
          _=>'كتلة غير معروفة: $type',
        };
        return Card(
          key:ValueKey(block['id']??'block-$index'),
          color:const Color(0xFF1E293B),
          child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,
            children:[
              InkWell(
                onTap:()=>_editVisualBlock(editorNode,index,eventName:_activeEventName),
                borderRadius:BorderRadius.circular(10),
                child:Padding(
                  padding:const EdgeInsetsDirectional.fromSTEB(12,10,8,4),
                  child:Row(children:[
                    Icon(switch(type){
                      'showMessage'=>Icons.message_outlined,
                      'showDialog'=>Icons.chat_bubble_outline,
                      'callFunction'=>Icons.functions,
                      'navigate'=>Icons.navigation_outlined,
                      'setVariable'=>Icons.data_object,
                       'readAppState'=>Icons.cloud_download_outlined,
                       'writeAppState'=>Icons.cloud_upload_outlined,
                      'ifElse'=>Icons.call_split,
                      'loop'=>Icons.repeat,
                      'for'=>Icons.loop,
                      'while'=>Icons.sync,
                      'forEach'=>Icons.list_alt,
                      'tryCatch'=>Icons.bug_report_outlined,
                      'await'=>Icons.api_outlined,
                      'break'=>Icons.stop_circle_outlined,
                      'continue'=>Icons.skip_next,
                      'httpRequest'=>Icons.cloud_outlined,
                      'saveLocal'=>Icons.save_outlined,
                      'readLocal'=>Icons.folder_open,
                      'setText'=>Icons.text_fields,
                      'setColor'=>Icons.palette_outlined,
                      'openUrl'=>Icons.open_in_new,
                      'showLocalNotification'=>Icons.notifications_active_outlined,
                      'scheduleNotification'=>Icons.schedule,
                      'shareText'=>Icons.share_outlined,
                      'shareFile'=>Icons.ios_share,
                      'vibrate'=>Icons.vibration,
                      'callPhone'=>Icons.call_outlined,
                      'launchAction'=>Icons.open_in_new_rounded,
                      'copyToClipboard'=>Icons.content_copy,
                      'pickFile'=>Icons.attach_file,
                      'pickImage'=>Icons.photo_library_outlined,
                      'capturePhoto'=>Icons.camera_alt_outlined,
                      'getCurrentLocation'=>Icons.my_location,
                      'openMapCoordinates'=>Icons.map_outlined,
                      'playAudio'=>Icons.volume_up_outlined,
                      'hiveSave'=>Icons.storage,
                      'hiveRead'=>Icons.storage_outlined,
                      'firebaseSignIn'=>Icons.verified_user_outlined,
                      'firestoreWrite'=>Icons.cloud_upload_outlined,
                      'firestoreRead'=>Icons.cloud_download_outlined,
                      _=>Icons.widgets_outlined,
                    },color:cyan),
                    const SizedBox(width:9),
                    Expanded(child:Column(
                      crossAxisAlignment:CrossAxisAlignment.start,
                      children:[
                        Text(label,style:const TextStyle(color:Colors.white,fontSize:12)),
                        const SizedBox(height:3),
                        Text('اضغط للتعديل · كتلة ${index+1} · $_activeEventName$nestedSummary',style:const TextStyle(color:Colors.white54,fontSize:10)),
                      ],
                    )),
                  ]),
                ),
              ),
              Padding(
                padding:const EdgeInsetsDirectional.fromSTEB(4,0,4,4),
                child:Wrap(
                  alignment:WrapAlignment.end,
                  spacing:0,
                  runSpacing:0,
                  children:[
                    IconButton(tooltip:'تحريك لأعلى',onPressed:index==0?null:()=>_moveVisualBlock(editorNode,index,-1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:18),visualDensity:VisualDensity.compact),
                    IconButton(tooltip:'تحريك لأسفل',onPressed:index==_visualBlocks(editorNode,_activeEventName).length-1?null:()=>_moveVisualBlock(editorNode,index,1,eventName:_activeEventName),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:18),visualDensity:VisualDensity.compact),
                    if(type=='ifElse') ...[
                      IconButton(tooltip:'إضافة إجراء لفرع نعم',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة شرط متداخل داخل نعم',onPressed:()=>_appendNestedIfElseBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.call_split,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة حلقة داخل فرع نعم',onPressed:()=>_appendNestedLoopBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.repeat,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء لفرع لا',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.alt_route,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة فرع Else If',onPressed:()=>_addVisualElseIfBranch(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.alt_route,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) ...[
                        IconButton(tooltip:'إضافة رسالة مباشرة لفرع Else If',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex),icon:const Icon(Icons.message_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'إضافة إجراء لفرع Else If',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex),icon:const Icon(Icons.add_circle_outline,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      ],
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editVisualElseIfBranch(editorNode,index,branchIndex,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++) IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeVisualElseIfBranch(editorNode,index,branchIndex,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++)
                        for(var childIndex=0;childIndex<((elseIfBranches[branchIndex]['children'] as List?)?.length??0);childIndex++)
                          IconButton(tooltip:childIndex==0?'تعديل إجراء Else If':'تعديل إجراء Else If ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      for(var branchIndex=0;branchIndex<elseIfBranches.length;branchIndex++)
                        for(var childIndex=0;childIndex<((elseIfBranches[branchIndex]['children'] as List?)?.length??0);childIndex++)
                          IconButton(tooltip:childIndex==0?'حذف إجراء Else If':'حذف إجراء Else If ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'elseIf',branchIndex:branchIndex,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء فرع نعم',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء فرع نعم ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء فرع نعم',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء فرع نعم ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                      if(elseCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء فرع لا',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.edit_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<elseCount;childIndex++) IconButton(tooltip:'تعديل إجراء فرع لا ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'else',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.orangeAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء فرع لا',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<elseCount;childIndex++) IconButton(tooltip:'حذف إجراء فرع لا ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'else',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                    ] else if(type=='tryCatch') ...[
                      IconButton(tooltip:'إضافة إجراء داخل Try',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'اختيار كتلة داخل Try',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.playlist_add,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) IconButton(tooltip:'تعديل إجراء Try',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء Try ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) IconButton(tooltip:'حذف إجراء Try',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء Try ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء إلى Catch',onPressed:()=>_appendNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.add_circle_outline,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'اختيار كتلة إلى Catch',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.playlist_add,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      if(catchCount>0) IconButton(tooltip:'تعديل إجراء Catch',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<catchCount;childIndex++) IconButton(tooltip:'تعديل إجراء Catch ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'catch',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(catchCount>0) IconButton(tooltip:'حذف إجراء Catch',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<catchCount;childIndex++) IconButton(tooltip:'حذف إجراء Catch ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'catch',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                    ] else if(type=='await') ...[
                      IconButton(tooltip:'إضافة إجراء أثناء التحميل',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.hourglass_top,color:Colors.amberAccent,size:18),visualDensity:VisualDensity.compact),
                      if(loadingCount>0) IconButton(tooltip:'تعديل إجراء التحميل',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.edit_outlined,color:Colors.amberAccent,size:17),visualDensity:VisualDensity.compact),
                      if(loadingCount>0) IconButton(tooltip:'حذف إجراء التحميل',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'loading'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء عند النجاح',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.check_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة إجراء عند الخطأ',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.error_outline,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      if(successCount>0) IconButton(tooltip:'تعديل إجراء النجاح',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<successCount;childIndex++) IconButton(tooltip:'تعديل إجراء النجاح ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'success',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(successCount>0) IconButton(tooltip:'حذف إجراء النجاح',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<successCount;childIndex++) IconButton(tooltip:'حذف إجراء النجاح ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'success',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      if(errorCount>0) IconButton(tooltip:'تعديل إجراء الخطأ',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<errorCount;childIndex++) IconButton(tooltip:'تعديل إجراء الخطأ ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,branch:'error',childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:cyan,size:17),visualDensity:VisualDensity.compact),
                      if(errorCount>0) IconButton(tooltip:'حذف إجراء الخطأ',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error'),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<errorCount;childIndex++) IconButton(tooltip:'حذف إجراء الخطأ ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,branch:'error',childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                    ] else if(type=='loop'||type=='for'||type=='while'||type=='forEach') ...[
                      IconButton(tooltip:'إضافة إجراء داخل التكرار',onPressed:()=>_chooseNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.add_circle_outline,color:Colors.lightGreenAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة شرط متداخل',onPressed:()=>_appendNestedIfElseBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.call_split,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة حلقة متداخلة',onPressed:()=>_appendNestedLoopBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.repeat,color:cyan,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة Break داخل الحلقة',onPressed:()=>_appendNestedLoopControl(editorNode,index,'break',eventName:_activeEventName),icon:const Icon(Icons.stop_circle_outlined,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      IconButton(tooltip:'إضافة Continue داخل الحلقة',onPressed:()=>_appendNestedLoopControl(editorNode,index,'continue',eventName:_activeEventName),icon:const Icon(Icons.skip_next,color:Colors.orangeAccent,size:18),visualDensity:VisualDensity.compact),
                      if(nestedCount>0) ...[
                        IconButton(tooltip:'تعديل إجراء داخل التكرار',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'تعديل إجراء داخل التكرار ${childIndex+1}',onPressed:()=>_editNestedMessageBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.edit_outlined,color:Colors.lightGreenAccent,size:17),visualDensity:VisualDensity.compact),
                        IconButton(tooltip:'حذف إجراء داخل التكرار',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                       for(var childIndex=1;childIndex<nestedCount;childIndex++) IconButton(tooltip:'حذف إجراء داخل التكرار ${childIndex+1}',onPressed:()=>_removeNestedVisualBlock(editorNode,index,eventName:_activeEventName,childIndex:childIndex),icon:const Icon(Icons.remove_circle_outline,color:Colors.redAccent,size:17),visualDensity:VisualDensity.compact),
                      ],
                    ],
                    IconButton(tooltip:'حذف الكتلة',onPressed:()=>_removeVisualBlock(editorNode,index,eventName:_activeEventName),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:18),visualDensity:VisualDensity.compact),
                  ],
                ),
              ),
            ],
          ),
        );
            })(),
          ],
        ),
          ),
        ),
      ),
      ],
    ]),
  );
  });


  Widget _layerTree(){
    final all=_walkNodes(nodes).toList();
    if(all.isEmpty)return _panel(const Center(child:Text('لا توجد عناصر في هذه الشاشة',style:TextStyle(color:Colors.white54))));
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('عناصر الشاشة',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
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
                subtitle:Text([node.kind,if(node.sharedTextKey!=null)'نص ↔ '+node.sharedTextKey!,if(node.sharedVisibilityKey!=null)'ظهور ↔ '+node.sharedVisibilityKey!,if(node.sharedValueKey!=null)'قيمة ↔ '+node.sharedValueKey!].join(' · '),maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.cyanAccent,fontSize:9)),
                onTap:(){_selectNode(node);if(_mobileDesignerPanelOpen&&Navigator.of(context).canPop())Navigator.pop(context);},
              ),
            ),          );
        },      )),
    ]));
  }
  int _nodeDepth(int id){
    int walk(Iterable<_Node> source,int depth){
      for(final node in source){        if(node.id==id)return depth;
        final found=walk(node.children,depth+1);
        if(found>=0)return found;
      }
      return -1;
    }
    return walk(nodes,0).clamp(0,20).toInt();  }
  IconData _iconData(String name)=>switch(name){
    'home'=>Icons.home,'person'=>Icons.person,'search'=>Icons.search,'settings'=>Icons.settings,    'favorite'=>Icons.favorite,'shopping_cart'=>Icons.shopping_cart,'menu'=>Icons.menu,'star'=>Icons.star,
    'email'=>Icons.email,'lock'=>Icons.lock,'visibility'=>Icons.visibility,'phone'=>Icons.phone,
    'add'=>Icons.add,'delete'=>Icons.delete,'edit'=>Icons.edit,'notifications'=>Icons.notifications,
    'camera_alt'=>Icons.camera_alt,'image'=>Icons.image,'check'=>Icons.check,'arrow_back'=>Icons.arrow_back,
    'cupertino_home'=>CupertinoIcons.home,'cupertino_person'=>CupertinoIcons.person,
    'cupertino_search'=>CupertinoIcons.search,'cupertino_heart'=>CupertinoIcons.heart,
    'cupertino_settings'=>CupertinoIcons.settings,
    _=>Icons.star,
  };
  IconData _nodeIcon(String kind)=>switch(kind){
    'column'=>Icons.view_agenda,'row'=>Icons.view_week,'center'=>Icons.center_focus_strong,'padding'=>Icons.padding,'expanded'=>Icons.expand,
    'container'=>Icons.crop_square,'card'=>Icons.credit_card,
    'button'=>Icons.smart_button,'input'=>Icons.input,'checkbox'=>Icons.check_box_outlined,'switch'=>Icons.toggle_on_outlined,
    'image'=>Icons.image_outlined,'heading'=>Icons.title,'text'=>Icons.notes,
    'listView'=>Icons.list_alt,'nav'=>Icons.navigation_outlined,
    _=>Icons.widgets_outlined,
  };







  Widget _designerHeader()=>Container(
    height:38,
    padding:const EdgeInsetsDirectional.only(start:4,end:7),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),
    ),
    child:Row(children:[
      IconButton(
        tooltip:'العودة إلى محرر الأكواد',
        onPressed:widget.onExitToCode,
        visualDensity:VisualDensity.compact,
        padding:EdgeInsets.zero,
        constraints:const BoxConstraints.tightFor(width:30,height:30),
        icon:const Icon(Icons.arrow_back_rounded,color:Colors.white70,size:18),
      ),
      const SizedBox(width:4),
      const Expanded(child:Text('مصمم التطبيقات',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),
      Text('${pages.length} شاشة',style:const TextStyle(color:Colors.white54,fontSize:9)),
      const SizedBox(width:4),
      IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:28,height:30),icon:const Icon(Icons.undo_rounded,size:17,color:Colors.white70)),
      IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:28,height:30),icon:const Icon(Icons.redo_rounded,size:17,color:Colors.white70)),
      IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:30,height:30),icon:const Icon(Icons.save_outlined,size:18,color:cyan)),
    ]),
  );

  Widget _mobilePrototypeFooter()=>Container(
    height:48,
    padding:const EdgeInsets.symmetric(horizontal:5,vertical:4),
    decoration:BoxDecoration(
      color:const Color(0xFF111827),
      borderRadius:BorderRadius.circular(12),
      border:Border.all(color:const Color(0x2638BDF8)),    ),
    child:Row(children:[
      Expanded(child:_mobileAction(Icons.play_arrow_rounded,'تشغيل',()=>_export(onComplete:widget.onRun),
        gradientColors:const [Color(0xFF087F5B),Color(0xFF10B981)])),
      const SizedBox(width:5),
      Expanded(child:_mobileAction(Icons.build_rounded,'بناء / إصدار',()=>_showReleaseConfiguration(startBuild:true),
        gradientColors:const [Color(0xFF5426A8),Color(0xFF8B5CF6)])),
      const SizedBox(width:5),
      if(widget.embedded)Expanded(child:_mobileAction(Icons.ios_share_rounded,'تصدير',_export,
        key:const ValueKey('visual_builder_export_action'),
        gradientColors:const [Color(0xFF124C9C),Color(0xFF1677E8)])),
    ]),
  );

  Widget _mobileAction(IconData icon, String label, VoidCallback onPressed,{Key? key,List<Color> gradientColors=const [Color(0xFF25304B),Color(0xFF35265C)]}) =>
    Container(
      decoration:BoxDecoration(
        gradient:LinearGradient(colors:gradientColors),
        borderRadius:BorderRadius.circular(11),
        border:Border.all(color:Colors.white24),
        boxShadow:[BoxShadow(color:gradientColors.last.withOpacity(.22),blurRadius:9)],
      ),
      child:Material(
        color:Colors.transparent,
        child:InkWell(
          key:key,
          onTap:onPressed,
          borderRadius:BorderRadius.circular(11),
          child:Padding(
            padding:const EdgeInsets.symmetric(vertical:8,horizontal:5),
            child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
              Icon(icon,size:17,color:Colors.white),
              const SizedBox(width:4),
              Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
                style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
            ]),
          ),
        ),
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
    Widget action(String label,IconData icon,VoidCallback onTap,{Key? key})=>Tooltip(
      message:label,
      child:OutlinedButton.icon(
      key:key,
      onPressed:node==null?null:onTap,
      icon:Icon(icon,size:12),
      label:FittedBox(fit:BoxFit.scaleDown,child:Text(label,maxLines:1,softWrap:false,style:const TextStyle(fontSize:9))),
      style:OutlinedButton.styleFrom(
        foregroundColor:Colors.white,
        side:const BorderSide(color:Color(0x334D91FF)),
        padding:const EdgeInsets.symmetric(horizontal:2,vertical:1),
        minimumSize:const Size(0,26),
        tapTargetSize:MaterialTapTargetSize.shrinkWrap,
        visualDensity:VisualDensity.compact,
      ),
    ));
    return Container(
      height:_mobileInspectorExpanded?null:38.0,
      padding:const EdgeInsets.fromLTRB(6,2,6,2),
      decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x2638BDF8))),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        GestureDetector(
          key:const ValueKey('visual_builder_mobile_sheet_handle'),
          behavior:HitTestBehavior.opaque,
          onTap:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
          onVerticalDragEnd:(_)=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
          child:Center(child:Container(
            width:34,height:4,margin:const EdgeInsets.only(bottom:3),
            decoration:BoxDecoration(color:Colors.white38,borderRadius:BorderRadius.circular(4)),
          )),
        ),
        Row(children:[
          Expanded(child:GestureDetector(key:const ValueKey('visual_builder_inspector_tab_0'),onTap:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),child:const Text('خصائص العنصر',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w800)))),
          if(_mobileInspectorExpanded)IconButton(key:const ValueKey('visual_builder_inspector_tab_1'),tooltip:'الطبقات',onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.account_tree_outlined,color:cyan,size:15)),
          if(_mobileInspectorExpanded)IconButton(key:const ValueKey('visual_builder_inspector_tab_2'),tooltip:'الأحداث',onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(node??nodes.first)),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.bolt_outlined,color:cyan,size:15)),
          IconButton(key:const ValueKey('visual_builder_inspector_toggle'),tooltip:_mobileInspectorExpanded?'طي الخصائص':'فتح الخصائص',onPressed:()=>setState(()=>_mobileInspectorExpanded=!_mobileInspectorExpanded),padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:23,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:Icon(_mobileInspectorExpanded?Icons.keyboard_arrow_down:Icons.keyboard_arrow_up,color:cyan,size:17)),
        ]),
        if(_mobileInspectorExpanded&&selectedIds.length>1&&!_mobileDesignerPanelOpen)SizedBox(height:34,child:Center(child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9)))),
        if(_mobileInspectorExpanded&&selectedIds.length<=1)SizedBox(
          height:34,
          child:SingleChildScrollView(
            scrollDirection:Axis.horizontal,
            child:Row(children:[
              if(node!=null&&const {'heading','text','button','card'}.contains(node.kind))...[
                action('تعديل مباشر',Icons.edit,()=>_editInlineText(node),key:const ValueKey('visual_builder_inline_edit')),
                const SizedBox(width:4),
              ],
              action('العرض',Icons.width_wide,()=>_editCompactNumber('العرض',node!.width,(v)=>node.width=v)),
              const SizedBox(width:4),
              action('الارتفاع',Icons.height,()=>_editCompactNumber('الارتفاع',node!.height,(v)=>node.height=v)),
              const SizedBox(width:4),
              action('المحاذاة',Icons.align_horizontal_center,()=>_showMobileDesignerPanel('محاذاة العنصر',()=>Wrap(spacing:5,children:[for(final item in const [('بداية','start'),('توسيط','center'),('نهاية','end'),('تمدد بعرض المساحة','stretch')])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.alignment=item.$2);Navigator.pop(context);},child:Text(item.$1,style:const TextStyle(fontSize:10)))]))),
              const SizedBox(width:4),
              action('الحشو',Icons.padding,()=>_editCompactNumber('الحشو',node!.padding,(v)=>node.padding=v)),
              const SizedBox(width:4),
              action('الهامش',Icons.space_bar,()=>_editCompactNumber('الهامش',node!.spacing,(v)=>node.spacing=v)),
              const SizedBox(width:4),
              action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',()=>_colors((v)=>setState(()=>node.color=v),node!.color))),
              const SizedBox(width:4),
              action('الخط',Icons.text_fields,()=>_showMobileDesignerPanel('الخط العربي',()=>Wrap(spacing:5,children:[for(final font in const ['Cairo','Tajawal','Almarai','Noto Naskh Arabic','Arial'])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.fontFamily=font);Navigator.pop(context);},child:Text(font,style:const TextStyle(fontSize:9)))]))),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _splitPanel({required String title,required Widget child,required VoidCallback onClose,Widget? trailing,String closeTooltip='إغلاق اللوحة'}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: const Color(0xFF10162B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x6648DDF5), width: 1),
        boxShadow: const [BoxShadow(color: Color(0x1838BDF8), blurRadius: 14, spreadRadius: 1)],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 5, 5, 5),
          child: Row(children: [
            Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12))),
            if (trailing != null) trailing,
            IconButton(
              tooltip: closeTooltip, visualDensity: VisualDensity.compact,
              onPressed: onClose, icon: const Icon(Icons.keyboard_double_arrow_right, color: cyan, size: 18),
            ),
          ]),
        ),
        const Divider(height: 1, color: Color(0x3329D8F2)),
        Expanded(child: child),
      ]),
    );
  }

  Widget _splitTopBar({required bool compact}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 10, vertical: 4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF10172D), Color(0xFF21143C)]),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x665C4CCB)),
        boxShadow: const [BoxShadow(color: Color(0x1838DDF5), blurRadius: 12)],
      ),
      child: Row(children: [
        const Icon(Icons.auto_awesome_mosaic, color: Color(0xFF43DDF5), size: 20),
        const SizedBox(width: 6),
        Expanded(child: Text('Bisho IDE · مصمم التطبيقات',
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: compact ? 11 : 14))),
        if(!compact)Text('${pages.length} شاشة', style: const TextStyle(color: Colors.white60, fontSize: 10)),
        IconButton(
          tooltip:'تراجع',
          onPressed:undoStack.isEmpty?null:_undo,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.undo_rounded,color:Colors.white70,size:18),
        ),
        IconButton(
          tooltip:'إعادة',
          onPressed:redoStack.isEmpty?null:_redo,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.redo_rounded,color:Colors.white70,size:18),
        ),
        IconButton(
          tooltip:'حفظ',
          onPressed:_saveDesign,
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:const Icon(Icons.save_outlined,color:cyan,size:18),
        ),
        if(!compact)PopupMenuButton<int>(
          tooltip:'الشاشات',
          icon:const Icon(Icons.layers_outlined,color:Colors.white70),
          onSelected:_openPage,
          itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList(),
        ),
        if(!_mobileDesignerPanelOpen)PopupMenuButton<String>(
          tooltip:'أدوات المصمم',
          icon:const Icon(Icons.more_vert,color:Color(0xFFC4A7FF),size:18),
          onSelected: _handleCanvasMenuAction,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'rename', child: Text('إعادة تسمية الشاشة')),
            PopupMenuItem(value: 'deletePage', child: Text('حذف الشاشة الحالية')),
            PopupMenuItem(value: 'duplicate', child: Text('تكرار العنصر المحدد')),
            PopupMenuItem(value: 'importImage', child: Text('استيراد صورة')),
            PopupMenuItem(value: 'sketch', child: Text('تحويل الرسم إلى عناصر')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'saveWidget', child: Text('حفظ كمكوّن مخصص')),
            if (widget.embedded) PopupMenuItem(value: 'loadWidget', child: Text('إدراج مكوّن محفوظ')),
            PopupMenuItem(value: 'saveDesign', child: Text('حفظ التصميم')),
            PopupMenuItem(value: 'restoreDesign', child: Text('استعادة التصميم')),
            PopupMenuItem(value: 'designReport', child: Text('فحص التصميم')),
            PopupMenuItem(value: 'database', child: Text('قاعدة البيانات المحلية')),
            PopupMenuItem(value: 'export', child: Text('معاينة الكود')),
          ],
        ),
        IconButton(
          tooltip:_splitViewFullScreen?'استعادة اللوحات':'ملء الشاشة للمعاينة',
          onPressed:()=>setState((){
            _splitViewFullScreen=!_splitViewFullScreen;
            _mobileWorkspaceTab=0;
            _splitShowPalette=!_splitViewFullScreen;
            _splitShowInspector=!_splitViewFullScreen;
            _splitShowEvents=!_splitViewFullScreen;
          }),
          constraints:BoxConstraints.tightFor(width:compact?30:40,height:compact?30:40),
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          icon:Icon(_splitViewFullScreen?Icons.fullscreen_exit:Icons.fullscreen,color:const Color(0xFFC4A7FF),size:18),
        ),
      ]),
    );
  }

  Widget _splitTabBar({required bool compact}) {
    Widget tab(String label, IconData icon, int value) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: TextButton.icon(
          key: ValueKey('visual_builder_mobile_tab_$value'),
          onPressed: () {
            if (value == 2 && _eventEditorScrollController.hasClients) {
              _eventEditorScrollController.jumpTo(0);
            }
            setState(() {
              _mobileWorkspaceTab = value;
              _compactToolsExpanded = compact && value != 0;
            });
          },
          icon: Icon(icon, size: 15),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 10 : 11)),
          style: TextButton.styleFrom(
            foregroundColor: _mobileWorkspaceTab == value ? Colors.white : Colors.white60,
            backgroundColor: _mobileWorkspaceTab == value ? const Color(0xFF244C9B) : const Color(0xFF151D32),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: _mobileWorkspaceTab == value ? cyan : const Color(0x334A5A78))),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          ),
        ),
      ),
    );
    return Row(children: [
      tab('المعاينة', Icons.phone_android, 0),
      tab('المكونات', Icons.widgets_outlined, 1),
      tab('الأحداث', Icons.account_tree_outlined, 2),
    ]);
  }

  Widget _splitCanvasArea({required bool compact,required bool showEvents}) {
    return Column(children: [
      Expanded(
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Color(0xFF10172B), Color(0xFF1A103C)]),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x8847D9F4)),
            boxShadow: const [BoxShadow(color: Color(0x2238DDF5), blurRadius: 18)],
          ),
          padding: EdgeInsets.all(compact ? 3 : 8),
          child: KeyedSubtree(key: const ValueKey('visual_builder_phone_canvas'), child: _canvas(showSavedComponentActions: compact)),
        ),
      ),
      if (showEvents && !_splitViewFullScreen) ...[
        const SizedBox(height: 7),
        AnimatedContainer(
          key: const ValueKey('visual_builder_desktop_events'),
          duration: const Duration(milliseconds: 220),
          height: _splitShowEvents ? (compact ? 150 : 205) : 38,
          decoration: BoxDecoration(
            color: const Color(0xFF10172B),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x775C4CCB)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            SizedBox(height: 36, child: Row(children: [
              const SizedBox(width: 10),
              const Expanded(child: Text('الأحداث والكتل المرئية', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11))),
              IconButton(
                tooltip: _splitShowEvents ? 'طي الأحداث' : 'فتح الأحداث',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _splitShowEvents = !_splitShowEvents),
                icon: Icon(_splitShowEvents ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up, color: cyan),
              ),
            ])),
            if (_splitShowEvents) Expanded(child: selected == null
              ? const Center(child: Text('حدد عنصراً لعرض أحداثه', style: TextStyle(color: Colors.white54)))
              : KeyedSubtree(key: const ValueKey('visual_builder_split_events'), child: _eventEditor(selected!))),
          ]),
        ),
      ],
    ]);
  }

  Widget _workspaceLayout(BuildContext context,{required bool includeModeSwitcher}) =>
    SafeArea(child: LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final wide = width >= 1120;
      final medium = width >= 760 && width < 1120;
      final compact = !wide && !medium;
      final shortViewport = constraints.maxHeight < 700;
      final padding = compact ? 5.0 : 9.0;

      Widget palettePanel() => _splitPanel(
        title: 'مكتبة المكونات',
        closeTooltip: 'إغلاق مكتبة المكونات',
        onClose: () => setState(() => _splitShowPalette = false),
        trailing: IconButton(tooltip: 'حفظ مكوّن', onPressed: _saveAsCustomWidget,
          icon: const Icon(Icons.widgets_outlined, color: Color(0xFFC4A7FF), size: 18)),
        child: KeyedSubtree(key: const ValueKey('visual_builder_widget_palette'), child: _palette()),
      );
      Widget inspectorPanel() => _splitPanel(
        title: 'الخصائص وشجرة الواجهات',
        onClose: () => setState(() => _splitShowInspector = false),
        child: DefaultTabController(length: 2, child: Column(children: [
          const TabBar(
            indicatorColor: Color(0xFF43DDF5),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white54,
            tabs: [
              Tab(
                key: const ValueKey('visual_builder_inspector_tab_0'),
                text: 'الخصائص',
              ),
              Tab(
                key: const ValueKey('visual_builder_desktop_layers'),
                text: 'الطبقات',
              ),
            ],
          ),
          Expanded(child: TabBarView(children: [
            KeyedSubtree(key: const ValueKey('visual_builder_desktop_properties'), child: _properties(showInspectorNavigation:false,scrollable:true)),
            _layerTree(),
          ])),
        ])),
      );

      Widget compactToolsPanel() => _splitPanel(
        title: _mobileWorkspaceTab == 1 ? 'المكونات' : _mobileWorkspaceTab == 2 ? 'الأحداث' : 'الخصائص',
        closeTooltip: 'طي لوحة الأدوات',
        onClose: () => setState(() => _compactToolsExpanded = false),
        child:Column(children:[
          if (_mobileWorkspaceTab != 0)
            SizedBox(height:38,child:Row(children:[
              Expanded(child:Text(_mobileWorkspaceTab == 1 ? 'اختيار المكونات' : 'محرر الأحداث',style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w800))),
              IconButton(tooltip:'طي لوحة الأدوات',visualDensity:VisualDensity.compact,onPressed:()=>setState(()=>_compactToolsExpanded=false),icon:const Icon(Icons.keyboard_double_arrow_right,color:cyan,size:18)),
            ]))
          else
            _compactInspector(),
          SizedBox(height:34,child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            IconButton(key:const ValueKey('visual_builder_template_gallery'),tooltip:'معرض القوالب الجاهزة',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showTemplateGallery,icon:const Icon(Icons.grid_view_rounded,color:cyan,size:18)),
            IconButton(key:const ValueKey('visual_builder_data_api'),tooltip:'ربط البيانات ومحاكي API',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showDataApiWorkbench,icon:const Icon(Icons.api_rounded,color:cyan,size:18)),
          ])),
          Expanded(child:_mobileWorkspaceTab == 1
            ? KeyedSubtree(key: const ValueKey('visual_builder_widget_palette'), child: _palette())
            : _mobileWorkspaceTab == 2
              ? (selected == null
                  ? const Center(child: Text('اختر عنصراً لربط الأحداث به.', style: TextStyle(color: Colors.white70)))
                  : KeyedSubtree(key: const ValueKey('visual_builder_compact_events'), child: _eventEditor(selected!)))
              : const Center(child:Text('حدد عنصراً من المعاينة، ثم افتح الخصائص لإجراء التعديلات.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:10)))),
        ]),
      );

      Widget compactToolRail() => Container(
        width: 42,
        decoration: BoxDecoration(
          color: const Color(0xFF10162B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x6648DDF5)),
        ),
        child: Column(children: [
          IconButton(
            tooltip: 'فتح لوحة الأدوات',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _compactToolsExpanded = true),
            icon: const Icon(Icons.keyboard_double_arrow_left, color: cyan, size: 19),
          ),
          const Divider(height: 1, color: Color(0x3348DDF5)),
          IconButton(
            key:const ValueKey('visual_builder_compact_palette_rail'),
            tooltip:'المكونات',
            visualDensity:VisualDensity.compact,
            onPressed:()=>setState(()=>_mobileWorkspaceTab=1),
            icon:Icon(Icons.widgets_outlined,size:18,color:_mobileWorkspaceTab==1?cyan:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_0'),
            tooltip:'الخصائص',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('خصائص العنصر',()=>_properties(showInspectorNavigation:false,scrollable:true)),
            icon:const Icon(Icons.tune,size:18,color:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_1'),
            tooltip:'الطبقات',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),
            icon:const Icon(Icons.layers_outlined,size:18,color:Colors.white60),
          ),
          IconButton(
            key:const ValueKey('visual_builder_inspector_tab_2'),
            tooltip:'الأحداث',
            visualDensity:VisualDensity.compact,
            onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(selected??nodes.first)),
            icon:const Icon(Icons.account_tree_outlined,size:18,color:Colors.white60),
          ),
        ]),
      );

      return Padding(
        padding: EdgeInsets.all(padding),
        child: Column(children: [
          if (widget.embedded) ...[_designerHeader(), const SizedBox(height: 6)],
          _splitTopBar(compact: compact),
          const SizedBox(height: 6),
          if (includeModeSwitcher) ...[_ideModeSwitcher(), const SizedBox(height: 5)],
          if (wide && !_splitViewFullScreen) ...[
            Expanded(key: const ValueKey('visual_builder_adaptive_desktop'), child: Row(
              textDirection: TextDirection.rtl,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_splitShowInspector) Expanded(flex: 25, child: inspectorPanel()),
                if (_splitShowInspector) const SizedBox(width: 7),
                Expanded(flex: 52, child: _splitCanvasArea(compact: false, showEvents: true)),
                if (_splitShowPalette) const SizedBox(width: 7),
                if (_splitShowPalette) Expanded(flex: 23, child: palettePanel()),
                if (!_splitShowPalette || !_splitShowInspector) ...[
                  const SizedBox(width: 4),
                  SizedBox(width: 42, child: Column(children: [
                    if (!_splitShowPalette) IconButton(tooltip: 'فتح المكونات', onPressed: () => setState(() => _splitShowPalette = true), icon: const Icon(Icons.widgets, color: cyan)),
                    if (!_splitShowInspector) IconButton(key: const ValueKey('visual_builder_inspector_tab_0'), tooltip: 'فتح الخصائص', onPressed: () => setState(() => _splitShowInspector = true), icon: const Icon(Icons.tune, color: cyan)),
                  ])),
                ],
              ],
            )),
          ] else if (medium && !_splitViewFullScreen) ...[
            Expanded(key: const ValueKey('visual_builder_adaptive_tablet'), child: Row(textDirection: TextDirection.rtl, children: [
              Expanded(flex: 58, child: _splitCanvasArea(compact: shortViewport, showEvents: !shortViewport)),
              const SizedBox(width: 7),
              Expanded(flex: 42, child: _mobileWorkspaceTab == 1 ? palettePanel() : inspectorPanel()),
            ])),
            const SizedBox(height: 5),
            _splitTabBar(compact: false),
          ] else if (compact) ...[
            Expanded(
              key: const ValueKey('visual_builder_adaptive_mobile'),
              child: LayoutBuilder(builder: (context, mobileConstraints) {
                final toolsWidth = (mobileConstraints.maxWidth * .44).clamp(150.0, 190.0);
                return Row(
                  textDirection: TextDirection.rtl,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _splitCanvasArea(compact: true, showEvents: false),
                    ),
                    const SizedBox(width: 6),
                    if (_compactToolsExpanded)
                      SizedBox(width: toolsWidth, child: compactToolsPanel())
                    else
                      SizedBox(width: 46, child: compactToolRail()),
                  ],
                );
              }),
            ),
            if (!_splitViewFullScreen) ...[
              const SizedBox(height: 5),
              _splitTabBar(compact: true),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  IconButton(
                    key: const ValueKey('visual_builder_mobile_add'),
                    tooltip: 'إضافة مكوّن',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _mobileWorkspaceTab = 1;
                      _compactToolsExpanded = true;
                    }),
                    icon: const Icon(Icons.add_box_outlined, color: cyan),
                  ),
                  IconButton(
                    key: const ValueKey('visual_builder_mobile_events'),
                    tooltip: 'الأحداث',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      if (_eventEditorScrollController.hasClients) {
                        _eventEditorScrollController.jumpTo(0);
                      }
                      setState(() {
                        _mobileWorkspaceTab = 2;
                        _compactToolsExpanded = true;
                      });
                    },
                    icon: const Icon(Icons.account_tree_outlined, color: cyan),
                  ),
                ]),
              ),
            ],
          ] else ...[
            Expanded(child: _splitCanvasArea(compact: false, showEvents: true)),
          ],
          if ((wide || medium) && !_splitViewFullScreen) ...[
            const SizedBox(height: 5),
            Row(children: [
              if (!_splitShowPalette) TextButton.icon(onPressed: () => setState(() => _splitShowPalette = true), icon: const Icon(Icons.widgets, size: 15), label: const Text('المكونات')),
              if (!_splitShowInspector) TextButton.icon(onPressed: () => setState(() => _splitShowInspector = true), icon: const Icon(Icons.tune, size: 15), label: const Text('الخصائص')),
            ]),
          ],
          const SizedBox(height: 6),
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
        resizeToAvoidBottomInset:false,
        backgroundColor:bg,
        appBar:AppBar(
          backgroundColor:const Color(0xFF111827),
          foregroundColor:Colors.white,
          title:Text('مصمم التطبيقات · ${pages.length} شاشات',style:const TextStyle(fontSize:14,fontWeight:FontWeight.w800)),
          actions:[
            if(!_mobileDesignerPanelOpen)TextButton(
              key:const ValueKey('visual_builder_export_action'),
              onPressed:()=>target==0?_showReleaseConfiguration():_export(),
              style:TextButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:5),minimumSize:const Size(0,32),visualDensity:VisualDensity.compact),
              child:const Text('تصدير',style:TextStyle(fontSize:11)),
            ),
            IconButton(tooltip:'اسم الشاشة',onPressed:_rename,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.edit)),
            IconButton(tooltip:'حفظ التصميم',onPressed:_saveDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.save_outlined,color:cyan)),
            IconButton(tooltip:'استعادة التصميم المحفوظ',onPressed:_loadDesign,visualDensity:VisualDensity.compact,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:36),icon:const Icon(Icons.restore_rounded,color:cyan)),
          ],
        ),
        body:_workspaceLayout(context,includeModeSwitcher:true),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter(this.color);
  final Color color;
  final double radius=9;
  @override
  void paint(Canvas canvas,Size size){
    final paint=Paint()..color=color..style=PaintingStyle.stroke..strokeWidth=1;
    final path=Path()..addRRect(RRect.fromRectAndRadius(Offset.zero&size,Radius.circular(radius)));
    for(final metric in path.computeMetrics()){
      for(double distance=0;distance<metric.length;distance+=10){
        final end=distance+6<metric.length?distance+6:metric.length;
        canvas.drawPath(metric.extractPath(distance,end),paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate)=>oldDelegate.color!=color||oldDelegate.radius!=radius;
}

class _SmartGuidePainter extends CustomPainter{
  _SmartGuidePainter(this.vertical,this.horizontal);
  final List<double> vertical,horizontal;
  @override void paint(Canvas canvas,Size size){final paint=Paint()..color=const Color(0xFF00A6FF)..strokeWidth=1.2;for(final x in vertical){canvas.drawLine(Offset(x,0),Offset(x,size.height),paint);}for(final y in horizontal){canvas.drawLine(Offset(0,y),Offset(size.width,y),paint);}}
  @override bool shouldRepaint(covariant _SmartGuidePainter old)=>old.vertical.toString()!=vertical.toString()||old.horizontal.toString()!=horizontal.toString();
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
        scrollable: true,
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
},multiLine:true),'version: '+version);
    files['pubspec.yaml']=pubspec;
    var manifest=files['android/app/src/main/AndroidManifest.xml']??'';
    manifest=manifest.replaceFirst(RegExp(r'android:label="[^"]*"'),'android:label="'+_releaseConfiguration.appName.replaceAll('"','&quot;')+'"');
    if(_releaseIconBytes!=null)manifest=manifest.replaceFirst('<application','<application android:icon="@drawable/bisho_app_icon"');
    files['android/app/src/main/AndroidManifest.xml']=manifest;
    files['android/app/build.gradle']=r'''
plugins {
    id "com.android.application"
    id "kotlin-android"
    id "dev.flutter.flutter-gradle-plugin"
}
def signingFile = rootProject.file("key.properties")
def signing = new Properties()
if (signingFile.exists()) { signing.load(new FileInputStream(signingFile)) }
android {
    namespace = "'''+_releaseConfiguration.applicationId+'''"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    defaultConfig {
        applicationId = "'''+_releaseConfiguration.applicationId+'''"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = '''+_releaseConfiguration.versionCode.toString()+'''
        versionName = "'''+_releaseConfiguration.versionName+'''"
    }
    signingConfigs {
        release {
            if (signingFile.exists()) {
                storeFile = rootProject.file(signing["storeFile"])
                storePassword = signing["storePassword"]
                keyAlias = signing["keyAlias"]
                keyPassword = signing["keyPassword"]
            }
        }
    }
    buildTypes {
        debug { signingConfig = signingConfigs.debug }
        release { signingConfig = signingFile.exists() ? signingConfigs.release : signingConfigs.debug }
    }
}
flutter { source = "../.." }
''';
    files['android/key.properties.example']='storeFile=app/release-key.jks\nstorePassword=YOUR_STORE_PASSWORD\nkeyAlias=YOUR_KEY_ALIAS\nkeyPassword=YOUR_KEY_PASSWORD\n';
    files['android/.gitignore']='key.properties\napp/release-key.jks\n';
    files['README_RELEASE.md']='# Android release configuration\n\nApp: '+_releaseConfiguration.appName+'\nApplication ID: '+_releaseConfiguration.applicationId+'\nVersion: '+version+'\nTarget: '+_releaseConfiguration.target.name+'\n\nSigned releases: create android/key.properties from android/key.properties.example and store the private keystore at android/app/release-key.jks. Never commit either private file. Without key.properties, Gradle uses the debug key for local testing only.\n\nCommands:\n- flutter build apk --debug\n- flutter build apk --release\n- flutter build appbundle --release\n';
    return files;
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
    // Never create a project archive when the design validator has found
    // broken references, unsupported bindings, or empty screens.
    if(_designIssues().isNotEmpty){
      await _showDesignReport();
      return;
    }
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
      source:target==0?_generate():files[fileName]??_generate(),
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
      _syncActivePage();
      // Code Preview must use the complete Flutter project generator so
      // async input callbacks, lifecycle runners and variable state are
      // identical to the source that is exported and built.
      final source=target==0?_flutterCode():_generate();
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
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
              TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:source)),child:const Text('نسخ الكود')),
              TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
            ],
          ),
        ),
      );
    } catch(error) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر عرض الكود: $error')));
    }
  }


  bool _validVariableName(String value)=>VisualExportPreflight.isValidDartIdentifier(value);
  Future<void> _createVariable({VoidCallback? onChanged}) async {
    final name=await _requestText(title:'متغير جديد',initialValue:'userName',label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>item.name==name)){
      if(mounted&&name!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('اسم المتغير غير صالح أو مستخدم بالفعل.')));
      return;
    }
    final type=await showDialog<String>(context:_designerPanelContext??context,useRootNavigator:false,animationStyle:AnimationStyle.noAnimation,builder:(ctx)=>SimpleDialog(title:const Text('نوع المتغير'),children:[for(final value in const ['String','int','bool'])SimpleDialogOption(onPressed:()=>Navigator.of(ctx,rootNavigator:false).pop(value),child:Text(value))]));
    if(!mounted||type==null)return;
    final initial=type=='String'?'أحمد':type=='int'?'0':'false';
    final value=await _requestText(title:'القيمة الابتدائية',initialValue:initial,label:type,confirmLabel:'إنشاء');
    if(!mounted||value==null)return;
    if((type=='int'&&int.tryParse(value)==null)||(type=='bool'&&!const ['true','false'].contains(value.toLowerCase()))){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('القيمة لا تطابق نوع المتغير.')));return;}
    // Keep a distinct final confirmation after validating the initial value.
    // This makes the create operation explicit and prevents a valid value entry
    // from committing a variable before the user confirms the summary.
    final confirmed=await showDialog<bool>(
      context:_designerPanelContext??context,
      useRootNavigator:false,
      animationStyle:AnimationStyle.noAnimation,
      builder:(dialogContext)=>AlertDialog(
        title:const Text('تأكيد إنشاء المتغير'),
        content:Column(
          mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,
          children:[
            Text(name,style:const TextStyle(fontWeight:FontWeight.w800)),
            const SizedBox(height:6),
            Text('$type = $value'),
            const SizedBox(height:8),
            const Text('هل تريد إنشاء هذا المتغير؟'),
          ],
        ),
        actions:[
          TextButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(false),
            child:const Text('إلغاء'),
          ),
          FilledButton(
            onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(true),
            child:const Text('إنشاء'),
          ),
        ],
      ),
    );
    if(!mounted||confirmed!=true)return;
    _snapshot();
    setState(()=>variables.add(_VisualVariable(name,type,value)));
    onChanged?.call();
  }
  Future<void> _editVariable(_VisualVariable variable) async {
    final name=await _requestText(title:'تعديل المتغير',initialValue:variable.name,label:'اسم المتغير',confirmLabel:'التالي');
    if(!mounted||name==null||!_validVariableName(name)||variables.any((item)=>!identical(item,variable)&&item.name==name))return;    final value=await _requestText(title:'قيمة المتغير',initialValue:variable.value,label:variable.type,confirmLabel:'حفظ');
    if(!mounted||value==null)return;
    if((variable.type=='int'&&int.tryParse(value)==null)||(variable.type=='bool'&&!const ['true','false'].contains(value.toLowerCase())))return;    final previousName=variable.name;
    _snapshot();
    _syncActivePage();    for(final node in _walkNodes(pages.expand((page)=>page.nodes))){
      if(node.textVariable==previousName)node.textVariable=name;
      if(node.visibilityVariable==previousName)node.visibilityVariable=name;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{final blocks=(jsonDecode(node.events[key]!) as List).whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();for(final block in blocks){final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});if(inputs['name']==previousName){inputs['name']=name;block['inputs']=inputs;}}node.events[key]=jsonEncode(blocks);}catch(_){}
      }
    }
    setState((){variable.name=name;variable.value=value;_syncActivePage();});
  }
  void _cleanVariableBindingsInNodes(Iterable<_Node> source,String name){
    for(final node in _walkNodes(source)){
      if(node.textVariable==name)node.textVariable=null;
      if(node.visibilityVariable==name)node.visibilityVariable=null;
      for(final key in node.events.keys.where((key)=>key.startsWith('__visualBlocks_')).toList()){
        try{
          node.events[key]=VisualBuilderVariableCleanup.cleanEventJson(node.events[key]!,name);
        }catch(_){          // Discard only the malformed event payload; keep the rest of the node.
          node.events.remove(key);
        }
      }
    }
  }
  void _deleteVariable(_VisualVariable variable){    final name=variable.name;
    _snapshot();
    setState((){
      variables.remove(variable);
      // Pages hold snapshots while "nodes" is the live active-page model.
      // Clean both before syncing, otherwise the final sync could restore stale
      // references from the active page and reintroduce the deleted variable.
      for(final page in pages){
        _cleanVariableBindingsInNodes(page.nodes,name);
      }
      _cleanVariableBindingsInNodes(nodes,name);
      _syncActivePage();
    });
  }
  Future<void> _appendVariableAction(_VisualVariable variable) async {
    final node=selected;
    if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً لربط الحدث به.')));return;}
    final fallback=variable.type=='int'?'${variable.name} + 1':variable.type=='bool'?'!${variable.name}' : "'${variable.value}'";
    final expression=await _requestText(title:'تعديل المتغير من الحدث',initialValue:fallback,label:'تعبير Dart',confirmLabel:'إضافة');
    if(!mounted||expression==null||expression.trim().isEmpty)return;
    _commitVisualBlock(pageId:activePageId,nodeId:node.id,eventName:_activeEventName,block:{'id':'variable-${node.id}-${DateTime.now().microsecondsSinceEpoch}','type':'setVariable','inputs':{'name':variable.name,'expression':expression.trim(),'state':true}});
  }
  Future<void> _showVariablesManager() async {
    if(_variablesDialogOpen)return;
    _variablesDialogOpen=true;
    try{
      await showDialog<void>(
        context:_designerPanelContext??context,
        useRootNavigator:false,
        animationStyle:AnimationStyle.noAnimation,
        builder:(dialogContext)=>StatefulBuilder(
          builder:(dialogContext,refresh)=>AlertDialog(
            title:const Text('المتغيرات والحالة'),
            content:SizedBox(
              width:420,
              height:MediaQuery.sizeOf(dialogContext).height*.55,
              child:_variablesManagerPanel(onChanged:()=>refresh((){})),
            ),
            actions:[
              TextButton(
                onPressed:()=>Navigator.of(dialogContext,rootNavigator:false).pop(),
                child:const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    }finally{
      _variablesDialogOpen=false;
    }
  }

  Widget _variablesManagerPanel({VoidCallback? onChanged})=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,
    children:[
      const Text('String · int · bool — الحالة تُولد داخل StatefulWidget.',style:TextStyle(color:Colors.white54,fontSize:11)),
      Align(
        alignment:AlignmentDirectional.centerEnd,
        child:FilledButton.icon(
          onPressed:()=>_createVariable(onChanged:onChanged),
          icon:const Icon(Icons.add),
          label:const Text('متغير جديد'),        ),
      ),
      Expanded(
        child:variables.isEmpty
          ?const Center(child:Text('لا توجد متغيرات بعد.',style:TextStyle(color:Colors.white54)))
          :ListView.builder(
            itemCount:variables.length,
            itemBuilder:(context,index){
              final variable=variables[index];
              return ListTile(
                dense:true,
                title:Text(variable.name,style:const TextStyle(color:Colors.white)),
                subtitle:Text('${variable.type} = ${variable.value}',style:const TextStyle(color:Colors.white60)),
                leading:Icon(variable.type=='bool'?Icons.toggle_on:variable.type=='int'?Icons.numbers:Icons.text_fields,color:cyan),
                trailing:Wrap(children:[
                  IconButton(tooltip:'إضافة حدث',onPressed:()=>_appendVariableAction(variable),icon:const Icon(Icons.bolt,color:cyan)),
                  IconButton(tooltip:'تعديل',onPressed:()=>_editVariable(variable),icon:const Icon(Icons.edit,color:Colors.white70)),
                  IconButton(tooltip:'حذف',onPressed:()=>_deleteVariable(variable),icon:const Icon(Icons.delete,color:Colors.redAccent)),
                ]),
              );
            },
          ),
      ),
    ],
  );

  void _insertReadyTemplate(String key){
    final templates=<String,(String,List<(String,String)>)>{
      'login':('نموذج تسجيل دخول',<(String,String)>[('heading','تسجيل الدخول'),('input','البريد الإلكتروني'),('input','كلمة المرور'),('button','دخول')]),
      'product':('بطاقة منتج',<(String,String)>[('image',''),('heading','اسم المنتج'),('text','وصف المنتج والسعر'),('button','أضف إلى السلة')]),
      'navigation':('شريط تنقل سفلي',<(String,String)>[('nav','الرئيسية|بحث|المفضلة|حسابي')]),
      'profile':('ترويسة ملف شخصي',<(String,String)>[('heading','مرحباً، أحمد'),('text','مصمم واجهات ومطور تطبيقات'),('button','تعديل الملف')]),
      'search':('نموذج بحث',<(String,String)>[('heading','اعثر على ما تبحث عنه'),('input','ابحث عن منتج أو خدمة'),('button','بحث')]),
      'checkout':('نموذج إتمام الطلب',<(String,String)>[('heading','إتمام الطلب'),('input','الاسم الكامل'),('input','رقم الهاتف'),('input','عنوان التوصيل'),('button','تأكيد الطلب')]),
      'contact':('نموذج تواصل',<(String,String)>[('heading','تواصل معنا'),('input','الاسم'),('input','البريد الإلكتروني'),('input','رسالتك'),('button','إرسال الرسالة')]),
      'empty':('حالة فارغة',<(String,String)>[('icon',''),('heading','لا توجد بيانات بعد'),('text','ستظهر العناصر هنا عند إضافتها.'),('button','إضافة عنصر')]),
      'stats':('بطاقات إحصائية',<(String,String)>[('heading','ملخص الأداء'),('card','إجمالي المبيعات · 12,450'),('card','الطلبات الجديدة · 28'),('card','العملاء · 164')]),
    };
    final template=templates[key]??templates['profile']!;
    _snapshot();
    final parent=_addModel('column',template.$1);
    parent.padding=14;
    parent.spacing=10;
    for(final spec in template.$2){
      final child=_addModel(spec.$1,spec.$2);
      child.padding=6;
      if(spec.$1=='image')child.height=110;
      parent.children.add(child);
    }
    setState(() { nodes.add(parent); selectedId=parent.id; selectedIds.clear(); _syncActivePage(); });
    // Newly inserted templates are appended to the canvas tree. Bring them
    // into view so users immediately see and can edit the inserted controls.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!mounted||!_canvasScrollController.hasClients)return;
      final position=_canvasScrollController.position;
      _canvasScrollController.animateTo(
        position.maxScrollExtent,
        duration:const Duration(milliseconds:220),
        curve:Curves.easeOutCubic,
      );
    });
  }
  Future<void> _showIconPicker() async {
    const choices=<String,IconData>{
      'home':Icons.home,'person':Icons.person,'search':Icons.search,'settings':Icons.settings,
      'favorite':Icons.favorite,'shopping_cart':Icons.shopping_cart,'menu':Icons.menu,'star':Icons.star,
      'email':Icons.email,'lock':Icons.lock,'visibility':Icons.visibility,'phone':Icons.phone,
      'add':Icons.add,'delete':Icons.delete,'edit':Icons.edit,'notifications':Icons.notifications,
      'camera_alt':Icons.camera_alt,'image':Icons.image,'check':Icons.check,'arrow_back':Icons.arrow_back,
      'cupertino_home':CupertinoIcons.home,'cupertino_person':CupertinoIcons.person,
      'cupertino_search':CupertinoIcons.search,'cupertino_heart':CupertinoIcons.heart,
      'cupertino_settings':CupertinoIcons.settings,
    };
    String query='';
    final chosen=await showDialog<String>(
      context:_designerPanelContext??context,
      builder:(dialogContext)=>StatefulBuilder(
        builder:(context,refresh)=>AlertDialog(
          backgroundColor:panel,
          title:const Text('الأيقونات والصور',style:TextStyle(color:Colors.white)),
          content:SizedBox(
            width:420,
            height:MediaQuery.sizeOf(context).height*.55,
            child:Column(children:[
              TextField(
                onChanged:(value)=>refresh(()=>query=value),
                style:const TextStyle(color:Colors.white),
                decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن Material أو Cupertino'),
              ),
              Expanded(child:Builder(builder:(context){
                final names=choices.keys.where((name)=>name.contains(query.toLowerCase())).toList();
                return GridView.builder(
                  gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:4),
                  itemCount:names.length,
                  itemBuilder:(context,index){
                    final name=names[index];
                    return InkWell(
                      onTap:()=>Navigator.pop(dialogContext,name),
                      child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                        Icon(choices[name],color:cyan),
                        Text(name,style:const TextStyle(color:Colors.white70,fontSize:9)),
                      ]),
                    );
                  },
                );
              })),
            ]),
          ),
          actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء'))],
        ),
      ),
    );
    if(!mounted||chosen==null||selected==null)return;
    _snapshot();
    setState((){selected!.iconName=chosen;selected!.events['__boundIcon']='true';});
  }
  Future<void> _pickImageForSelected() async {
    final node=selected;if(node==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('حدد عنصراً أولاً.')));return;}
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false,withData:true);
    if(!mounted||result==null||result.files.isEmpty)return;
    final bytes=result.files.first.bytes;if(bytes==null||bytes.isEmpty||bytes.length>3*1024*1024)return;
    final ext=result.files.first.extension?.toLowerCase()??'png';final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':'png';
    _snapshot();setState(()=>node.assetImage='data:image/$mime;base64,${base64Encode(bytes)}');_syncActivePage();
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
    final libraryTemplate = VisualBuilderComponentLibrary.template(key);
    if (libraryTemplate != null) {
      _snapshot();
      final component = VisualBuilderComponentLibrary.decodeComponent(jsonEncode({
        'format': VisualBuilderComponentLibrary.format,
        'schemaVersion': VisualBuilderComponentLibrary.schemaVersion,
        'id': 'template-' + key,
        'name': libraryTemplate['title'].toString(),
        'description': libraryTemplate['description'].toString(),
        'nodes': libraryTemplate['nodes'],
        'variables': <dynamic>[],
      }));
      final instance = VisualBuilderComponentLibrary.instantiate(
        component,
        firstNodeId: nextId,
        blockIdSeed: nextId * 1000,
      );
      final imported = instance.nodes.map((node) => _Node.fromJson(node)).toList();
      setState(() {
        nodes..clear()..addAll(imported);
        nextId = instance.nextNodeId;
        selectedId = imported.isEmpty ? null : imported.first.id;
        selectedIds.clear();
        screenTitle = libraryTemplate['title'].toString();
        _previewVariables.clear();
        _previewTextOverrides.clear();
        _previewColorOverrides.clear();
        _previewNotice = null;
      });
      _syncActivePage();
      return;
    }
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
  String _variableValue(String? name,String fallback){if(name!=null&&_previewVariables.containsKey(name))return _previewVariables[name]?.toString()??'';for(final item in variables){if(item.name==name)return item.value;}if(fallback.contains('{{'))return const VisualDataBindingResolver().interpolate(fallback,_previewDataContext);return fallback;}
  String _previewNodeText(_Node node){final key=node.sharedTextKey;if(key!=null&&key.trim().isNotEmpty&&_previewSharedState.containsKey(key)){return _previewSharedState[key]?.toString()??_variableValue(node.textVariable,node.text);}return _variableValue(node.textVariable,node.text);}
  bool _previewNodeVisible(_Node node){if(!_nodeAccessAllowed(node))return false;final key=node.sharedVisibilityKey;if(key!=null&&key.trim().isNotEmpty){final value=_previewSharedState[key];return value is bool?value:true;}return _variableVisible(node.visibilityVariable);}
  bool _previewNodeValue(_Node node){final key=node.sharedValueKey;if(key==null||key.trim().isEmpty)return false;final value=_previewSharedState[key];return value is bool?value:false;}
  bool _variableVisible(String? name){if(name==null)return true;return _variableValue(name,'false').toLowerCase()=='true';}
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('listView',Icons.list_alt,'قائمة'),('gridView',Icons.grid_view,'شبكة'),('drawer',Icons.menu_open,'قائمة جانبية'),
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('checkbox',Icons.check_box_outlined,'مربع اختيار'),('switch',Icons.toggle_on_outlined,'مفتاح تبديل'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    const categories=<String>['الكل','Layouts','Widgets','Lists','Material'];
    bool belongsToCategory(String kind,int category)=>switch(category){
      1=>const {'column','row','container','drawer'}.contains(kind),
      2=>const {'heading','text','button','image','input','checkbox','switch','icon','divider','spacer'}.contains(kind),
      3=>const {'listView','gridView','nav'}.contains(kind),
      _=>const {'card','button','input','icon'}.contains(kind),
    };
    final categoryItems=_paletteCategory<0
        ?items
        :items.where((item)=>belongsToCategory(item.$1,_paletteCategory));
    final normalizedQuery=_paletteSearchQuery.trim().toLowerCase();
    final visibleItems=categoryItems.where((item)=>normalizedQuery.isEmpty||
      item.$1.toLowerCase().contains(normalizedQuery)||item.$3.toLowerCase().contains(normalizedQuery)).toList();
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
    return _panel(SingleChildScrollView(
      padding:const EdgeInsets.only(bottom:72),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
       const Text('عناصر التخطيط السريعة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:4,runSpacing:4,children:[
         _paletteItem('container',Icons.crop_square,'حاوية'),
         _paletteItem('column',Icons.view_agenda,'عمود'),
         _paletteItem('row',Icons.view_week,'صف'),
       ]),
       const SizedBox(height:6),
       Row(children:[
         Expanded(child:OutlinedButton.icon(onPressed:_showIconPicker,icon:const Icon(Icons.apps,size:13),label:const Text('الأيقونات',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
         const SizedBox(width:4),
         Expanded(child:OutlinedButton.icon(onPressed:_pickImageForSelected,icon:const Icon(Icons.image_outlined,size:13),label:const Text('ربط صورة',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),minimumSize:const Size(0,30),visualDensity:VisualDensity.compact))),
       ]),
       const SizedBox(height:8),
       const Text('قوالب جاهزة',style:TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),
       Wrap(spacing:3,runSpacing:3,children:[for(final item in const [('checkout','إتمام الطلب'),('search','نموذج بحث'),('login','نموذج تسجيل دخول'),('product','بطاقة منتج'),('navigation','شريط تنقل سفلي'),('profile','ترويسة ملف شخصي'),('contact','نموذج تواصل'),('empty','حالة فارغة'),('stats','بطاقات إحصائية')])OutlinedButton(key:ValueKey('visual_builder_template_${item.$1}'),onPressed:()=>_insertReadyTemplate(item.$1),style:OutlinedButton.styleFrom(foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:5,vertical:3),visualDensity:VisualDensity.compact),child:Text(item.$2,style:const TextStyle(fontSize:9)))]),
       const SizedBox(height:6),


      const Divider(color:Colors.white12,height:10),
      Wrap(spacing:3,runSpacing:3,children:[
        Tooltip(message:'حفظ كمكوّن قابل لإعادة الاستخدام',child:OutlinedButton.icon(onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,size:13),label:const Text('حفظ مكوّن',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
        Tooltip(message:'إدراج مكوّن محفوظ',child:OutlinedButton.icon(onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,size:13),label:const Text('مكوّن محفوظ',style:TextStyle(fontSize:9)),style:OutlinedButton.styleFrom(foregroundColor:cyan,padding:const EdgeInsets.symmetric(horizontal:4,vertical:2)))),
      ]),
      const Divider(color:Colors.white12,height:10),
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:7),
      TextField(
        key:const ValueKey('visual_builder_palette_search'),
        onChanged:(value)=>setState(()=>_paletteSearchQuery=value),
        style:const TextStyle(color:Colors.white,fontSize:12),
        decoration:InputDecoration(
          hintText:'ابحث عن عنصر… مثل زر أو صورة',
          hintStyle:const TextStyle(color:Colors.white38,fontSize:11),
          prefixIcon:const Icon(Icons.search,color:cyan,size:18),
          suffixIcon:_paletteSearchQuery.isEmpty?null:IconButton(
            tooltip:'مسح البحث',
            onPressed:()=>setState(()=>_paletteSearchQuery=''),
            icon:const Icon(Icons.close,color:Colors.white54,size:16),
          ),
          filled:true,
          fillColor:bg,
          isDense:true,
          contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
          border:OutlineInputBorder(borderRadius:BorderRadius.circular(10),borderSide:BorderSide.none),
        ),
      ),
      const SizedBox(height:7),
      SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:Row(children:[
          for(var i=0;i<categories.length;i++)
            Padding(
              padding:const EdgeInsetsDirectional.only(end:5),
              child:ChoiceChip(
                key:i==1?const ValueKey('visual_builder_palette_category_1'):null,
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
      if(visibleItems.isEmpty)
        const Padding(
          padding:EdgeInsets.symmetric(vertical:18,horizontal:8),
          child:Text('لا توجد عناصر مطابقة. جرّب كلمة بحث أخرى أو غيّر التصنيف.',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:11)),
        )
      else
        Column(children:[
          for(final item in visibleItems)
            Padding(
              padding:const EdgeInsets.only(bottom:7),
              child:_paletteItem(item.$1,item.$2,item.$3),
            ),
        ]),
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
    ]),
    ));
  }
  void _selectNode(_Node n){
    setState((){selectedId=n.id;selectedIds.clear();});
    if(MediaQuery.sizeOf(context).height<430){
      showModalBottomSheet<void>(
        context:_designerPanelContext??context,
        isScrollControlled:true,
        backgroundColor:bg,
        builder:(_)=>SizedBox(
          height:280,
          child:Padding(padding:const EdgeInsets.all(10),child:_properties()),
        ),
      );
    }
  }

  List<_Node> get _selectedGroup=>_walkNodes(nodes).where((node)=>selectedIds.contains(node.id)).toList();

  void _alignSelected(String alignment){
    final group=_selectedGroup;
    if(group.length<2)return;
    _snapshot();
    setState((){for(final node in group){node.alignment=alignment;}_syncActivePage();});
  }

  void _normalizeSelectedSpacing(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final average=group.map((node)=>node.spacing).reduce((a,b)=>a+b)/group.length;
    if(group.every((node)=>(node.spacing-average).abs()<0.001))return;
    _snapshot();
    setState((){for(final node in group){node.spacing=average;}_syncActivePage();});
  }

  void _matchSelectedWidths(){
    final group=_selectedGroup;
    if(group.length<2)return;
    final width=group.map((node)=>node.width).reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.width==width))return;
    _snapshot();
    setState((){for(final node in group){node.width=width;}_syncActivePage();});
  }

  void _matchSelectedHeights(){
    // Resolve selection against the live tree immediately before mutation.
    // This avoids applying stale node references when the active page has
    // just been restored or synchronized from its persisted page snapshot.
    final selectedNodeIds=<int>{
      ...selectedIds,
      if(selectedId!=null) selectedId!,
    };
    final group=_walkNodes(nodes)
        .where((node)=>selectedNodeIds.contains(node.id))
        .toList(growable:false);
    if(group.length<2)return;
    final height=group
        .map((node)=>node.height>0?node.height:(node.kind=='image'?160.0:64.0))
        .reduce((a,b)=>a>b?a:b);
    if(group.every((node)=>node.height==height))return;
    _snapshot();
    setState((){
      for(final node in group){
        node.height=height;
      }
    });
    // Persist a deep copy only after the live nodes have been updated.
    _syncActivePage();
  }

  void _deleteSelectedGroup(){
    final ids=selectedIds.toSet();
    if(ids.length<2)return;
    _snapshot();
    setState((){
      nodes.removeWhere((node)=>ids.contains(node.id));
      selectedIds.clear();
      selectedId=nodes.isEmpty?null:nodes.first.id;
      _syncActivePage();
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
      _syncActivePage();
    });
  }

  void _duplicateSelected(){
    final chosen=selectedIds.isNotEmpty?nodes.where((node)=>selectedIds.contains(node.id)).toList():< _Node >[];
    final siblings=selectedId==null?nodes:(_siblingsForNode(selectedId!)??nodes);
    final source=chosen.isNotEmpty?chosen:(selectedId==null?<_Node>[]:siblings.where((node)=>node.id==selectedId).toList());
    if(source.isEmpty)return;
    final lastIndex=siblings.indexWhere((node)=>node.id==source.last.id);
    if(lastIndex<0)return;
    _snapshot();
    final copies=source.map(_cloneWithFreshIds).toList();
    setState((){
      siblings.insertAll(lastIndex+1,copies);
      selectedIds..clear()..addAll(copies.map((node)=>node.id));
      selectedId=copies.last.id;
      _syncActivePage();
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
  Object? _evaluatePreviewExpression(String expression,Map<String,Object?> variables){
    try{
      return VisualPreviewRuntime().execute(
        [{'type':'setVariable','inputs':{'name':'__preview_value','expression':expression}}],
        initialVariables:variables,
      ).variables['__preview_value'];
    }catch(_){return expression;}
  }

  List<Map<String,dynamic>> _prepareLivePreviewBlocks(List<Map<String,dynamic>> source){
    final output=<Map<String,dynamic>>[];
    for(final raw in source){
      final block=Map<String,dynamic>.from(raw);
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      if(type=='writeAppState'){
        final key=inputs['key']?.toString().trim()??'';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']='__bisho_shared_$key'
            ..['expression']=inputs['expression']??'null';
        }
      }else if(type=='readAppState'||type=='readRouteArgument'){
        final key=inputs['key']?.toString().trim()??'';
        final variable=inputs['variable']?.toString().trim()??'value';
        final prefix=type=='readAppState'?'__bisho_shared_':'__bisho_route_';
        if(key.isNotEmpty){
          block['type']='setVariable';
          inputs
            ..['name']=variable
            ..['expression']='$prefix$key';
        }
      }else if(type=='navigate'){
        final mode=inputs['navigationMode']?.toString()??'push';
        _previewPendingNavigationMode=mode;
        if(mode=='pop')inputs['screenId']=_previewNavigationStack.isEmpty?null:_previewNavigationStack.last;
        final rawArgs=inputs['arguments'];
        if(rawArgs is Map){
          output.add({
            'type':'setVariable',
            'inputs':{
              'name':'__bisho_route_arguments',
              'expression':{'type':'literal','inputs':{'value':Map<String,dynamic>.from(rawArgs)}},
            },
          });
        }
        block['inputs']=inputs;
      }
      if(inputs['elseBlocks'] is List)inputs['elseBlocks']=_prepareLivePreviewBlocks(_asPreviewBlockList(inputs['elseBlocks']));
      block['inputs']=inputs;
      for(final key in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[key] is List)block[key]=_prepareLivePreviewBlocks(_asPreviewBlockList(block[key]));
      }
      if(block['next'] is Map)block['next']=_prepareLivePreviewBlocks([Map<String,dynamic>.from(block['next'] as Map)]).first;
      output.add(block);
    }
    return output;
  }

  List<Map<String,dynamic>> _asPreviewBlockList(Object? raw)=>raw is List?raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList():<Map<String,dynamic>>[];

  void _seedPreviewRouteFallbacks(List<Map<String,dynamic>> blocks,Map<String,Object?> initial){
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final key=inputs['key']?.toString().trim()??'';
      if(type=='readAppState'&&key.isNotEmpty){
        final name='__bisho_shared_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }else if(type=='readRouteArgument'&&key.isNotEmpty){
        final name='__bisho_route_$key';
        if(!initial.containsKey(name))initial[name]=_evaluatePreviewExpression(inputs['fallback']?.toString()??'null',initial);
      }
      for(final branch in ['children','elseChildren','successChildren','errorChildren','catchChildren','loadingBlocks','successBlocks','errorBlocks','catchBlocks']){
        if(block[branch] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(block[branch]),initial);
      }
      if(inputs['elseBlocks'] is List)_seedPreviewRouteFallbacks(_asPreviewBlockList(inputs['elseBlocks']),initial);
      if(block['next'] is Map)_seedPreviewRouteFallbacks([Map<String,dynamic>.from(block['next'] as Map)],initial);
    }
  }

  void _recordPreviewDebug(String category,String message,{bool error=false,String? blockType,int? elementId,Object? details}) {
    final currentPage=pages.where((page)=>page.id==activePageId).toList();
    _previewDebugLogs.insert(0,{'time':DateTime.now().toIso8601String(),'category':category,'message':message,'error':error,'screen':currentPage.isEmpty?screenTitle:currentPage.first.title,'element':elementId==null?null:'#$elementId','block':blockType,if(details!=null)'details':details});
    if(_previewDebugLogs.length>500)_previewDebugLogs.removeLast();
    if(mounted)setState((){});
  }
  void _mutatePreviewDebugValue(String scope,String key,Object? value) {
    if(!mounted)return;
    setState((){
      switch(scope){
        case 'shared':
          _previewSharedState[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'event':
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          break;
        case 'route':
          _previewRouteArguments[key]=value;
          _previewVariables[key]=value;
          _previewDataContext[key]=value;
          _previewDataContext['__bisho_route_$key']=value;
          break;
      }
    });
    _recordPreviewDebug('State','تعديل مباشر · $scope.$key',details:jsonEncode(value));
  }
  Object? _parsePreviewDebugValue(String raw) {
    final value=raw.trim();if(value.isEmpty)return '';
    try{return jsonDecode(value);}catch(_){}
    if(value=='true')return true;if(value=='false')return false;if(value=='null')return null;
    return num.tryParse(value)??raw;
  }
  Future<void> _showLiveDebugger() async {
    if(!_livePreviewMode){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('شغّل المعاينة الحية أولاً.')));return;}
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:panel,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(20))),builder:(sheetContext)=>StatefulBuilder(builder:(context,refresh)=>SizedBox(height:MediaQuery.sizeOf(context).height*.84,child:Directionality(textDirection:TextDirection.rtl,child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
      Row(children:[const Icon(Icons.bug_report_outlined,color:cyan),const SizedBox(width:8),const Expanded(child:Text('مصحح التشغيل المباشر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900))),IconButton(tooltip:'مسح السجل',onPressed:(){setState((){_previewDebugLogs.clear();_previewApiLogs.clear();});refresh((){});},icon:const Icon(Icons.delete_sweep_outlined,color:Colors.white70)),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white70))]),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final item in const [(0,'الحالة والمتغيرات'),(1,'سجل التنفيذ'),(2,'قاعدة البيانات'),(3,'الشبكة API')])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(label:Text(item.$2),selected:_previewDebugTab==item.$1,onSelected:(_){setState(()=>_previewDebugTab=item.$1);refresh((){});},selectedColor:cyan))])),
      const Divider(color:Color(0x33475570)),
      Expanded(child:Builder(builder:(context){
        if(_previewDebugTab==0){
          Widget valueEditor(String scope,String key,Object? value){
            return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(children:[
              Expanded(flex:4,child:Text(key,style:const TextStyle(color:Colors.white70,fontSize:11),overflow:TextOverflow.ellipsis)),
              Expanded(flex:6,child:TextFormField(
                key:ValueKey('debug_${scope}_${key}_${value}'),
                initialValue:jsonEncode(value),
                style:const TextStyle(color:Colors.white,fontSize:11),
                decoration:const InputDecoration(isDense:true,filled:true,fillColor:bg,border:OutlineInputBorder()),
                onFieldSubmitted:(raw){_mutatePreviewDebugValue(scope,key,_parsePreviewDebugValue(raw));refresh((){});},
              )),
            ]));
          }
          return ListView(children:[
            const Text('VisualAppState · تعديل فوري',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800)),
            if(_previewSharedState.isEmpty)const Text('لا توجد قيم حالة مشتركة بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewSharedState.entries)valueEditor('shared',entry.key,entry.value),
            const SizedBox(height:10),const Text('Event Variables · متغيرات الحدث',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewVariables.isEmpty)const Text('لا توجد متغيرات حدث بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewVariables.entries)valueEditor('event',entry.key,entry.value),
            const SizedBox(height:10),const Text('Route Arguments · وسائط التنقل',style:TextStyle(color:cyan,fontWeight:FontWeight.w800)),
            if(_previewRouteArguments.isEmpty)const Text('لا توجد وسائط تنقل بعد.',style:TextStyle(color:Colors.white54)),
            for(final entry in _previewRouteArguments.entries)valueEditor('route',entry.key,entry.value),
            const Padding(padding:EdgeInsets.only(top:8),child:Text('اكتب قيمة JSON ثم اضغط Enter لتحديث المعاينة مباشرة.',style:TextStyle(color:Colors.white38,fontSize:10))),
          ]);
        }
        if(_previewDebugTab==1){
          final logs=_previewDebugLogs.where((e)=>_previewDebugFilter=='All'||(_previewDebugFilter=='Errors'&&e['error']==true)||(_previewDebugFilter=='Network'&&e['category']=='Network')||(_previewDebugFilter=='Database'&&e['category']=='Database')).toList();
          return Column(children:[
            Wrap(spacing:4,children:[for(final filter in const ['All','Errors','Network','Database'])ChoiceChip(label:Text(filter),selected:_previewDebugFilter==filter,onSelected:(_){setState(()=>_previewDebugFilter=filter);refresh((){});})]),
            Expanded(child:logs.isEmpty?const Center(child:Text('لا توجد سجلات.',style:TextStyle(color:Colors.white54))):ListView.builder(itemCount:logs.length,itemBuilder:(context,index){final e=logs[index],failed=e['error']==true;return Container(margin:const EdgeInsets.symmetric(vertical:3),padding:const EdgeInsets.all(8),decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:failed?const Color(0x99EF4444):const Color(0x33475570))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Text(e['category'].toString(),style:TextStyle(color:failed?const Color(0xFFF87171):cyan,fontSize:10,fontWeight:FontWeight.bold)),const Spacer(),Text(e['time'].toString().substring(11,19),style:const TextStyle(color:Colors.white38,fontSize:9))]),Text(e['message'].toString(),style:TextStyle(color:failed?const Color(0xFFFCA5A5):Colors.white,fontSize:11)),Text([e['screen'],e['element'],e['block']].where((v)=>v!=null).join(' · '),style:const TextStyle(color:Colors.white38,fontSize:9)),if(e['details']!=null)Text(e['details'].toString(),style:const TextStyle(color:Colors.white54,fontSize:9))]));})),
          ]);
        }
        if(_previewDebugTab==2){
          final engine=_previewDatabase;
          final snapshot=engine?.snapshot()??<String,List<Map<String,Object?>>>{};
          return ListView(children:[
            Row(children:[
              const Expanded(child:Text('Live DB Inspector · قاعدة بيانات المعاينة',style:TextStyle(color:Color(0xFF10B981),fontWeight:FontWeight.w800))),
              IconButton(tooltip:'تحديث الجداول والسجلات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
            ]),
            const Text('المحرك الحالي محاكي SQLite داخل الذاكرة؛ يعرض سجلات عمليات المعاينة الحالية.',style:TextStyle(color:Colors.white54,fontSize:10)),
            if(_databaseSchema.tables.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد جداول. أنشئ مخطط قاعدة البيانات أولاً.',style:TextStyle(color:Colors.white54))),
            for(final definition in _databaseSchema.tables)
              Builder(builder:(_){
                final rows=snapshot[definition.name]??<Map<String,Object?>>[];
                final columns=definition.columns.map((column)=>column.name).toList();
                return ExpansionTile(
                  key:PageStorageKey<String>('debug_db_${definition.name}'),
                  title:Text(definition.name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('${rows.length} سجل · ${columns.length} عمود',style:const TextStyle(color:Colors.white54,fontSize:10)),
                  children:[
                    Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
                      onPressed:engine==null?null:(){
                        final removed=engine.clearTable(definition.name);
                        setState((){
                          _previewDataContext['database.${definition.name}.rows']=<Map<String,Object?>>[];
                          if(_previewSharedState.containsKey('database.${definition.name}.rows'))_previewSharedState['database.${definition.name}.rows']=<Map<String,Object?>>[];
                        });
                        _recordPreviewDebug('Database','Clear Table · ${definition.name}',details:'تم حذف $removed سجل من محرك المعاينة.');
                        refresh((){});
                      },
                      icon:const Icon(Icons.delete_sweep_outlined,color:Color(0xFFF87171),size:17),
                      label:const Text('تفريغ الجدول'),
                    )),
                    if(rows.isEmpty)const Padding(padding:EdgeInsets.all(10),child:Text('الجدول فارغ.',style:TextStyle(color:Colors.white38,fontSize:10))),
                    if(rows.isNotEmpty&&columns.isNotEmpty)SingleChildScrollView(
                      scrollDirection:Axis.horizontal,
                      child:DataTable(
                        headingRowHeight:36,dataRowMinHeight:32,dataRowMaxHeight:56,
                        columns:[for(final column in columns)DataColumn(label:Text(column,style:const TextStyle(color:cyan,fontSize:10)))],
                        rows:[for(final row in rows)DataRow(cells:[for(final column in columns)DataCell(ConstrainedBox(constraints:const BoxConstraints(maxWidth:180),child:Text(jsonEncode(row[column]),style:const TextStyle(color:Colors.white70,fontSize:10),overflow:TextOverflow.ellipsis)))])],
                      ),
                    ),
                  ],
                );
              }),
          ]);
        }
        return ListView(children:[
          Row(children:[
            const Expanded(child:Text('Live Network / API Inspector · سجل REST',style:TextStyle(color:cyan,fontWeight:FontWeight.w800))),
            IconButton(tooltip:'تحديث سجل الطلبات',onPressed:(){setState((){});refresh((){});},icon:const Icon(Icons.refresh,color:cyan)),
          ]),
          if(_previewApiLogs.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد طلبات REST منفذة في هذه المعاينة بعد.',style:TextStyle(color:Colors.white54,fontSize:11))),
          for(final e in _previewApiLogs)Container(
            margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
            decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(8),border:Border.all(color:e['error']!=null?const Color(0x667F1D1D):const Color(0x33475570))),
