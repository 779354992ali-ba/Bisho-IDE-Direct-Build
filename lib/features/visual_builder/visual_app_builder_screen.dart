import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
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
  const VisualBuilderExport({required this.fileName, required this.language, required this.source, this.files=const {}, this.binaryFiles=const {}, this.buildTarget='debugApk'});
  final String fileName;
  final String language;
  final String source;
  final Map<String,String> files;
  final Map<String,Uint8List> binaryFiles;
  final String buildTarget;
}

/// A JSON-tree node: each visual component owns its properties, events and children.
/// The reader accepts the previous flat format so existing saved projects remain compatible.
class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.width=0,this.spacing=6,this.marginHorizontal=0,this.alignment='stretch',this.gridColumns=2,this.fontFamily='Cairo',List<_Node>? children,Map<String,String>? events})
      : children=children??< _Node >[], events=events??<String,String>{};
  final int id;
  String kind;
  String text;
  int color, background;
  double size, padding, radius, height, width, spacing, marginHorizontal;
  int gridColumns;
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
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,width:width,spacing:spacing,marginHorizontal:marginHorizontal,alignment:alignment,gridColumns:gridColumns,fontFamily:fontFamily,children:children.map((node)=>node.copy()).toList(),events:Map<String,String>.from(events))..textVariable=textVariable..visibilityVariable=visibilityVariable..sharedTextKey=sharedTextKey..sharedVisibilityKey=sharedVisibilityKey..sharedValueKey=sharedValueKey..authVisibility=authVisibility..allowedRoles=allowedRoles..assetImage=assetImage..iconName=iconName..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{
    'schemaVersion':1,'id':id,'type':kind,
    'properties':{'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'width':width,'spacing':spacing,'marginHorizontal':marginHorizontal,'alignment':alignment,'gridColumns':gridColumns,'fontFamily':fontFamily,'textVariable':textVariable,'visibilityVariable':visibilityVariable,'sharedTextKey':sharedTextKey,'sharedVisibilityKey':sharedVisibilityKey,'sharedValueKey':sharedValueKey,'authVisibility':authVisibility,'allowedRoles':allowedRoles,'assetImage':assetImage,'iconName':iconName,'actionTargetPageId':actionTargetPageId},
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
      gridColumns:((properties['gridColumns'] as num?)?.toInt()??2).clamp(1,6).toInt(),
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

class _VisualAppBuilderScreenState extends State<VisualAppBuilderScreen> with WidgetsBindingObserver {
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
  String? _mobileInlinePanelTitle;
  Widget Function()? _mobileInlinePanelBuilder;
  bool _splitViewFullScreen=false;
  bool _splitShowPalette=true;
  bool _splitShowInspector=true;
  bool _splitShowEvents=true;
  bool _compactToolsExpanded=true;
  bool _variablesDialogOpen=false;
  VoidCallback? _eventEditorRefresh;
  ValueNotifier<int>? _mobilePanelRevision;
  BuildContext? _designerPanelContext;
  NavigatorState? _designerPanelNavigator;
  Route<dynamic>? _designerPanelRoute;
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
  String projectName='مشروعي الجديد';
  String applicationId='com.bisho.myapp';
  String projectTheme='dark';
  String projectDirection='rtl';
  static const String _projectsStorageKey='bisho_visual_projects_v1';
  Timer? _projectAutosaveTimer;
  bool _hasSavedProject=false;
  bool _projectSaveRunning=false;
  bool _projectSavePending=false;
  Completer<void>? _projectSaveCompleter;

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
    if(_hasSavedProject)unawaited(_flushProjectAutosave());
    _projectAutosaveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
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
    WidgetsBinding.instance.addObserver(this);
    _loadMockEndpoints();
    _loadRealApiEndpoints();
    _loadAuthConfiguration();
    _loadDatabaseSchema();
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
  void _syncActivePage({bool scheduleAutosave=true}){final i=pages.indexWhere((p)=>p.id==activePageId);if(i>=0){pages[i].title=screenTitle;pages[i].nodes=nodes.map((n)=>n.copy()).toList();}if(scheduleAutosave)_scheduleProjectAutosave();}
  void _scheduleProjectAutosave(){if(!_hasSavedProject||!mounted)return;_projectSavePending=true;if(_projectSaveRunning)return;_projectAutosaveTimer?.cancel();_projectAutosaveTimer=Timer(const Duration(milliseconds:700),(){_projectAutosaveTimer=null;unawaited(_saveCurrentProject(showFeedback:false));});}
  Future<void> _flushProjectAutosave() async {if(!_hasSavedProject)return;_projectAutosaveTimer?.cancel();_projectAutosaveTimer=null;await _saveCurrentProject(showFeedback:false);}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.inactive||state==AppLifecycleState.paused||state==AppLifecycleState.detached)unawaited(_flushProjectAutosave());}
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
    if(moving==null||!const {'column','row','container','card','listView','gridView','drawer','padding','center','expanded'}.contains(target.kind))return false;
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
    _scheduleProjectAutosave();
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
    _syncActivePage();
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
        const {'column','row','container','card','listView','gridView','drawer'}.contains(parent.kind);
    _snapshot();
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','checkbox':'اختيار','switch':'تفعيل','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':'','column':'','row':'','container':'','listView':'قائمة العناصر','gridView':'شبكة العناصر','drawer':'القائمة الجانبية'};
    final n=_addModel(kind,labels[kind]??'عنصر جديد');
    if(const {'column','row','container','listView','gridView','drawer'}.contains(kind)){n.height=kind=='container'?120:kind=='drawer'?180:72;}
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
    if(parent==null||!const {'column','row','container','card','listView','gridView','drawer'}.contains(parent.kind))return;
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':'','column':'','row':'','container':'','listView':'قائمة العناصر','gridView':'شبكة العناصر','drawer':'القائمة الجانبية'};
    final child=_addModel(kind,labels[kind]??'عنصر جديد');
    if(const {'column','row','container','listView','gridView','drawer'}.contains(kind)){child.height=kind=='container'?112:kind=='drawer'?160:64;}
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
          for(final item in const [('heading','عنوان'),('text','نص'),('button','زر'),('image','صورة'),('card','بطاقة'),('input','حقل إدخال'),('listView','قائمة عناصر'),('gridView','شبكة عناصر'),('icon','أيقونة'),('divider','فاصل')])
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
    // The chooser is the only modal route in this flow. Its own Navigator.pop
    // above already closes it; the properties inspector is rendered inline,
    // so popping again would dismiss the workspace route and leave an
    // Offstage/AbsorbPointer overlay intercepting subsequent interactions.
  }
  void _delete(){
    if(selected==null)return;
    _snapshot();
    setState((){
      final ids=selectedIds.isNotEmpty?Set<int>.from(selectedIds):<int>{selectedId!};
      _removeNodeIds(nodes,ids);
      selectedIds.clear();
      final remaining=_walkNodes(nodes).toList();
      selectedId=remaining.isEmpty?null:remaining.last.id;
      _syncActivePage();
    });
  }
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
  bool _placeContextToolbarBelow(_Node node){
    final nodeContext=_nodeGuideKeys[node.id]?.currentContext;
    final canvasContext=_canvasSurfaceKey.currentContext;
    if(nodeContext==null||canvasContext==null)return false;
    final nodeObject=nodeContext.findRenderObject();
    final canvasObject=canvasContext.findRenderObject();
    if(nodeObject is! RenderBox||canvasObject is! RenderBox||!nodeObject.hasSize||!canvasObject.hasSize)return false;
    final nodeTop=nodeObject.localToGlobal(Offset.zero).dy;
    final canvasTop=canvasObject.localToGlobal(Offset.zero).dy;
    return nodeTop-canvasTop<48;
  }

  Widget _canvasContextPill(_Node node){
    final siblings=_siblingsForNode(node.id)??nodes;
    final index=siblings.indexWhere((item)=>item.id==node.id);
    Widget action({required String tooltip,required VoidCallback? onPressed,required Widget icon,double width=28}){
      return SizedBox(
        width:width,
        height:28,
        child:IconButton(
          tooltip:tooltip,
          onPressed:onPressed,
          padding:EdgeInsets.zero,
          visualDensity:VisualDensity.compact,
          constraints:BoxConstraints.tightFor(width:width,height:28),
          style:IconButton.styleFrom(
            minimumSize:Size(width,28),
            maximumSize:Size(width,28),
            tapTargetSize:MaterialTapTargetSize.shrinkWrap,
            padding:EdgeInsets.zero,
          ),
          icon:icon,
        ),
      );
    }
    return Material(
      color:const Color(0xFF17243A),
      elevation:6,
      borderRadius:BorderRadius.circular(18),
      child:Padding(
        padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),
        child:LayoutBuilder(
          builder:(context,constraints){
            final available=constraints.maxWidth.isFinite
              ?constraints.maxWidth
              :MediaQuery.sizeOf(context).width-32;
            final toolbarWidth=available.clamp(0.0,168.0).toDouble();
            return SizedBox(
              width:toolbarWidth,
              height:32,
              child:SingleChildScrollView(
                scrollDirection:Axis.horizontal,
                physics:const ClampingScrollPhysics(),
                child:Row(mainAxisSize:MainAxisSize.min,children:[
                  action(
                    tooltip:'تكرار العنصر',
                    onPressed:_duplicateSelected,
                    icon:const Icon(Icons.copy_rounded,color:Colors.white,size:15),
                  ),
                  action(
                    tooltip:'تحريك لأعلى',
                    onPressed:index>0?()=>_move(-1):null,
                    icon:const Icon(Icons.keyboard_arrow_up_rounded,color:Colors.white,size:18),
                  ),
                  action(
                    tooltip:'تحريك لأسفل',
                    onPressed:index>=0&&index<siblings.length-1?()=>_move(1):null,
                    icon:const Icon(Icons.keyboard_arrow_down_rounded,color:Colors.white,size:18),
                  ),
                  action(
                    tooltip:'ربط الحدث · On Tap',
                    onPressed:()=>_showMobileDesignerPanel('أحداث العنصر',()=>_eventEditor(node)),
                    width:30,
                    icon:const Icon(Icons.bolt_rounded,color:Color(0xFF38BDF8),size:17),
                  ),
                  action(
                    tooltip:'حذف العنصر',
                    onPressed:_delete,
                    icon:const Icon(Icons.delete_outline_rounded,color:Colors.redAccent,size:16),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    );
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
            Container(
              key: const ValueKey('visual_builder_empty'),
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF111F33),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x334D91FF)),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.dashboard_customize_outlined, color: cyan, size: 38),
                const SizedBox(height: 10),
                const Text('لنبدأ تصميم تطبيقك', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                const Text('١. أضف عنصراً من مكتبة العناصر أو ابدأ بالذكاء الاصطناعي.\n٢. اربط العنصر بحدث مناسب.\n٣. عاين تطبيقك ثم صدّره.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, height: 1.7, fontSize: 12)),
                const SizedBox(height: 12),
                Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: _openAiPromptPanel, icon: const Icon(Icons.auto_awesome), label: const Text('ابدأ بالذكاء الاصطناعي')),
                  OutlinedButton.icon(onPressed: () => setState(() { _splitShowPalette = true; _mobileWorkspaceTab = 1; }),
                    icon: const Icon(Icons.widgets_outlined), label: const Text('اختر عنصراً')),
                ]),
              ]),
            ),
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
    Row(children:[Expanded(child:Text('خصائص العنصر',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w800,fontSize:11))),if(showNodeActions&&n!=null&&const {'column','row','container','card','listView','gridView','drawer'}.contains(n.kind))IconButton(tooltip:'إضافة عنصر داخل الحاوية',onPressed:()=>_chooseNestedChild(n.id),constraints:const BoxConstraints.tightFor(width:28,height:28),padding:EdgeInsets.zero,visualDensity:VisualDensity.compact,style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.add_box_outlined,color:cyan,size:17)),if(showNodeActions)IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),constraints:const BoxConstraints.tightFor(width:28,height:28),padding:EdgeInsets.zero,visualDensity:VisualDensity.compact,style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:16)),if(showNodeActions)IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),constraints:const BoxConstraints.tightFor(width:28,height:28),padding:EdgeInsets.zero,visualDensity:VisualDensity.compact,style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:16)),if(showNodeActions)IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,constraints:const BoxConstraints.tightFor(width:28,height:28),padding:EdgeInsets.zero,visualDensity:VisualDensity.compact,style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:17))]),if(showInspectorNavigation&&_mobileInspectorTab==0)Padding(padding:const EdgeInsets.only(top:4,bottom:6),child:Row(children:[Expanded(child:TextButton(key:const ValueKey('visual_builder_properties_navigation_tab_0'),onPressed:()=>setState(()=>_mobileInspectorTab=0),child:const Text('الخصائص',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_1'),onPressed:()=>_showMobileDesignerPanel('طبقات الشاشة',_layerTree),child:const Text('الطبقات',style:TextStyle(fontSize:9)))),Expanded(child:TextButton(key:const ValueKey('visual_builder_inspector_tab_2'),onPressed:_openMobileEvents,child:const Text('الأحداث',style:TextStyle(fontSize:9))))])),
    if(selectedIds.length>1)Padding(padding:const EdgeInsets.only(bottom:6),child:Text('تم تحديد ${selectedIds.length} عناصر · اضغط خصائص العنصر لإدارة المجموعة',key:const ValueKey('visual_builder_group_selection_status'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:9))),
    if(n==null)const Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11)))
    else ListView(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),children:[
      _groupTools(),
      Material(color: Colors.transparent, child: ExpansionTile(
        key: ValueKey('visual_builder_inspector_appearance_${n.id}'),
        initiallyExpanded: true,
        leading: const Icon(Icons.palette_outlined, color: cyan, size: 18),
        title: const Text('المظهر والنص', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
        children: [
          Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),if(n.kind=='gridView')Padding(padding:const EdgeInsets.only(top:8,bottom:4),child:DropdownButtonFormField<int>(key:ValueKey('visual_builder_grid_columns_${n.id}'),value:n.gridColumns,dropdownColor:panel,decoration:const InputDecoration(labelText:'عدد أعمدة الشبكة',isDense:true),items:List.generate(6,(index)=>DropdownMenuItem(value:index+1,child:Text('${index+1} أعمدة'))),onChanged:(value){if(value!=null){_snapshot();setState(()=>n.gridColumns=value);_syncActivePage();}})),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);_syncActivePage();},onEditingComplete:(){_editingNodeId=null;_syncActivePage();},onFieldSubmitted:(_){_editingNodeId=null;_syncActivePage();}),Row(children:[Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.textVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('ربط النص بمتغير'),items:[const DropdownMenuItem<String?>(value:null,child:Text('نص ثابت')),for(final variable in variables.where((item)=>item.type=='String'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.textVariable=value);})),const SizedBox(width:8),Expanded(child:DropdownButton<String?>(isExpanded:true,value:n.visibilityVariable,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:10),hint:const Text('الظهور'),items:[const DropdownMenuItem<String?>(value:null,child:Text('ظاهر دائماً')),for(final variable in variables.where((item)=>item.type=='bool'))DropdownMenuItem<String?>(value:variable.name,child:Text(variable.name))],onChanged:(value){_snapshot();setState(()=>n.visibilityVariable=value);} ))]),const SizedBox(height:8),
       
          _slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),_slider('الهامش الأفقي',n.marginHorizontal,0,32,(v)=>setState(()=>n.marginHorizontal=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(const {'button','card','container'}.contains(n.kind))... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v){_snapshot();setState(()=>n.background=v);},n.background)]
        ],
      )),
      Material(color: Colors.transparent, child: ExpansionTile(
        key: ValueKey('visual_builder_inspector_events_${n.id}'),
        initiallyExpanded: false,
        leading: const Icon(Icons.bolt_outlined, color: cyan, size: 18),
        title: const Text('التفاعل والأحداث', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.account_tree_outlined, color: cyan),
            title: const Text('محرر الكتل والأحداث', style: TextStyle(color: Colors.white, fontSize: 12)),
            subtitle: const Text('اربط الضغط والتغيير والتنقل والرسائل بإجراءات مرئية.', style: TextStyle(color: Colors.white54, fontSize: 10)),
            onTap: () => _showMobileDesignerPanel('أحداث العنصر', () => _eventEditor(n)),
          ),
        ],
      )),
      Material(color: Colors.transparent, child: ExpansionTile(
        key: ValueKey('visual_builder_inspector_data_${n.id}'),
        initiallyExpanded: false,
        leading: const Icon(Icons.hub_outlined, color: cyan, size: 18),
        title: const Text('البيانات والصلاحيات', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
        children: [
          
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
       
        ],
      )),
    ])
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
      'gridColumns': node.gridColumns,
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
    _syncActivePage(scheduleAutosave:false);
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


  Map<String,dynamic> _projectDocument() {
    _syncActivePage(scheduleAutosave:false);
    final ast=_buildAstDocument();
    final issues=ast.validate();
    if(issues.isNotEmpty) throw FormatException(issues.first);
    return {
      'format':'bisho-visual-builder-draft',
      'schemaVersion':VisualBuilderAst.currentSchemaVersion,
      'ast':ast.toJson(),
      'title':screenTitle,'target':target,'devicePreset':devicePreset,
      'activePageId':activePageId,'nextPageId':nextPageId,
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList(),'routeParameters':p.routeParameters,'accessLevel':p.accessLevel,'requiredRole':p.requiredRole,'redirectScreenId':p.redirectScreenId}).toList(),
      'nodes':nodes.map((n)=>n.toJson()).toList(),
      'variables':variables.map((item)=>item.toJson()).toList(),
      'databaseSchema':_databaseSchema.toJson(),
    };
  }

  Future<List<Map<String,dynamic>>> _readProjects() async {
    final prefs=await SharedPreferences.getInstance();
    final raw=prefs.getString(_projectsStorageKey);
    if(raw==null||raw.isEmpty)return <Map<String,dynamic>>[];
    final decoded=jsonDecode(raw);
    if(decoded is! List)return <Map<String,dynamic>>[];
    return decoded.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList();
  }

  Future<void> _writeProjects(List<Map<String,dynamic>> projects) async {
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString(_projectsStorageKey,jsonEncode(projects));
  }

  Future<void> _saveCurrentProject({bool showFeedback=true}) async {
    _projectAutosaveTimer?.cancel();
    _projectAutosaveTimer=null;
    if(_projectSaveRunning){_projectSavePending=true;await _projectSaveCompleter?.future;return;}
    _projectSaveRunning=true;
    _projectSaveCompleter=Completer<void>();
    var saved=false;
    try {
      do {
        _projectSavePending=false;
        final projects=await _readProjects();
        final document=_projectDocument();
        final record=<String,dynamic>{
          'id':applicationId,'name':projectName,'theme':projectTheme,
          'direction':projectDirection,'document':document,
          'updatedAt':DateTime.now().toIso8601String(),
        };
        final index=projects.indexWhere((item)=>item['id']==applicationId);
        if(index<0)projects.add(record);else projects[index]=record;
        await _writeProjects(projects);
        saved=true;
      } while(_projectSavePending);
      if(saved){_hasSavedProject=true;if(showFeedback&&mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ المشروع في قائمة المشاريع.')));}
    } catch(error) {
      if(showFeedback&&mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تعذر حفظ المشروع: $error')));
    } finally {
      _projectSaveRunning=false;
      _projectSaveCompleter?.complete();
      _projectSaveCompleter=null;
      if(_projectSavePending&&_hasSavedProject)_scheduleProjectAutosave();
    }
  }

  Future<void> _openSavedProject(Map<String,dynamic> project) async {
    await _flushProjectAutosave();
    _projectAutosaveTimer?.cancel();
    // Re-read after flushing: the project list may contain a stale snapshot
    // from before the last autosave, especially when reopening the active project.
    final requestedId=project['id']?.toString()??'';
    final latestProjects=await _readProjects();
    var latestProject=Map<String,dynamic>.from(project);
    for(final candidate in latestProjects){
      if(candidate['id']?.toString()==requestedId){
        latestProject=candidate;
        break;
      }
    }
    final document=latestProject['document'];
    if(document is! Map) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('ملف المشروع غير صالح.')));
      return;
    }
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('bisho_visual_builder_draft',jsonEncode(Map<String,dynamic>.from(document)));
    if(!mounted)return;
    _hasSavedProject=true;
    setState((){
      projectName=latestProject['name']?.toString()??'مشروعي';
      applicationId=latestProject['id']?.toString()??'com.bisho.myapp';
      projectTheme=latestProject['theme']?.toString()??'dark';
      projectDirection=latestProject['direction']?.toString()??'rtl';
    });
    await _loadDesign();
  }

  Future<void> _showProjectManager() async {
    var projects = await _readProjects();
    if (!mounted) return;
    await showDialog<void>(
      context: _designerPanelContext ?? context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          backgroundColor: panel,
          title: const Text('قائمة المشاريع', style: TextStyle(color: Colors.white)),
          content: SizedBox(
            width: 480,
            height: 360,
            child: Column(
              children: [
                Expanded(
                  child: projects.isEmpty
                    ? const Center(
                        child: Text(
                          'لا توجد مشاريع محفوظة بعد. أنشئ مشروعاً جديداً للبدء.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    : ListView.separated(
                        itemCount: projects.length,
                        separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                        itemBuilder: (_, index) {
                          final project = projects[index];
                          return ListTile(
                            leading: const Icon(Icons.folder_outlined, color: cyan),
                            title: Text(project['name']?.toString() ?? 'مشروع',
                              style: const TextStyle(color: Colors.white)),
                            subtitle: Text(project['id']?.toString() ?? '',
                              style: const TextStyle(color: Colors.white54, fontSize: 10)),
                            onTap: () async {
                              Navigator.pop(ctx);
                              await _openSavedProject(project);
                            },
                            trailing: IconButton(
                              tooltip: 'حذف المشروع',
                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                              onPressed: () async {
                                final id = project['id'];
                                projects.removeWhere((item) => item['id'] == id);
                                await _writeProjects(projects);
                                refresh(() {});
                              },
                            ),
                          );
                        },
                      ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _createProject();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('إنشاء مشروع جديد'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
            TextButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await _editProjectSettings();
              },
              icon: const Icon(Icons.settings_outlined),
              label: const Text('إعدادات المشروع'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await _saveCurrentProject();
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('حفظ المشروع الحالي'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editProjectSettings() async {
    final name = TextEditingController(text: projectName);
    final id = TextEditingController(text: applicationId);
    var theme = projectTheme;
    var direction = projectDirection;
    try {
      final accepted = await showDialog<bool>(
        context: _designerPanelContext ?? context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            backgroundColor: panel,
            title: const Text('الإعدادات الأساسية للمشروع', style: TextStyle(color: Colors.white)),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: name, style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'اسم المشروع')),
                    TextField(controller: id, style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'معرّف التطبيق')),
                    DropdownButtonFormField<String>(
                      value: theme, dropdownColor: panel,
                      decoration: const InputDecoration(labelText: 'المظهر'),
                      items: const [
                        DropdownMenuItem(value: 'dark', child: Text('داكن')),
                        DropdownMenuItem(value: 'light', child: Text('فاتح')),
                      ],
                      onChanged: (value) => refresh(() => theme = value ?? 'dark'),
                    ),
                    DropdownButtonFormField<String>(
                      value: direction, dropdownColor: panel,
                      decoration: const InputDecoration(labelText: 'اتجاه الواجهة'),
                      items: const [
                        DropdownMenuItem(value: 'rtl', child: Text('من اليمين إلى اليسار RTL')),
                        DropdownMenuItem(value: 'ltr', child: Text('من اليسار إلى اليمين LTR')),
                      ],
                      onChanged: (value) => refresh(() => direction = value ?? 'rtl'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ الإعدادات')),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted) return;
      final cleanName = name.text.trim();
      final cleanId = id.text.trim();
      final validId = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$').hasMatch(cleanId);
      if (cleanName.isEmpty || !validId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تحقق من اسم المشروع ومعرّف التطبيق مثل com.example.app.')),
        );
        return;
      }
      final previousId = applicationId;
      setState(() {
        projectName = cleanName;
        applicationId = cleanId;
        projectTheme = theme;
        projectDirection = direction;
      });
      final projects = await _readProjects();
      projects.removeWhere((item) => item['id'] == previousId);
      await _writeProjects(projects);
      await _saveCurrentProject();
    } finally {
      name.dispose();
      id.dispose();
    }
  }

  Future<void> _createProject() async {
    final name = TextEditingController(text: 'Bisho Shop');
    final id = TextEditingController(text: 'com.bisho.shop');
    var theme = 'dark';
    var direction = 'rtl';
    try {
      final accepted = await showDialog<bool>(
        context: _designerPanelContext ?? context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            backgroundColor: panel,
            title: const Text('إنشاء مشروع جديد', style: TextStyle(color: Colors.white)),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: name, style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'اسم المشروع')),
                    TextField(controller: id, style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'معرّف التطبيق', hintText: 'com.example.app')),
                    DropdownButtonFormField<String>(
                      value: theme, dropdownColor: panel,
                      decoration: const InputDecoration(labelText: 'المظهر'),
                      items: const [
                        DropdownMenuItem(value: 'dark', child: Text('داكن')),
                        DropdownMenuItem(value: 'light', child: Text('فاتح')),
                      ],
                      onChanged: (value) => refresh(() => theme = value ?? 'dark'),
                    ),
                    DropdownButtonFormField<String>(
                      value: direction, dropdownColor: panel,
                      decoration: const InputDecoration(labelText: 'اتجاه الواجهة'),
                      items: const [
                        DropdownMenuItem(value: 'rtl', child: Text('من اليمين إلى اليسار RTL')),
                        DropdownMenuItem(value: 'ltr', child: Text('من اليسار إلى اليمين LTR')),
                      ],
                      onChanged: (value) => refresh(() => direction = value ?? 'rtl'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء المشروع')),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted) return;

      final cleanName = name.text.trim();
      final cleanId = id.text.trim();
      final validApplicationId = RegExp(
        r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
      ).hasMatch(cleanId);
      if (cleanName.isEmpty || !validApplicationId) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('أدخل اسم مشروع ومعرّف تطبيق صالحاً مثل com.example.app.')),
          );
        }
        return;
      }

      await _flushProjectAutosave();
      _projectAutosaveTimer?.cancel();
      _snapshot();
      setState(() {
        _hasSavedProject=true;
        projectName = cleanName;
        applicationId = cleanId;
        projectTheme = theme;
        projectDirection = direction;
        screenTitle = 'الرئيسية';
        pages
          ..clear()
          ..add(_BuilderPage(nextPageId, 'الرئيسية', <_Node>[]));
        activePageId = nextPageId;
        nextPageId++;
        nodes.clear();
        selectedId = null;
        selectedIds.clear();
        nextId = 1;
        variables.clear();
      });
      await _saveDesign();
      if (!mounted) return;
      await _saveCurrentProject();
    } finally {
      name.dispose();
      id.dispose();
    }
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
      'pages':pages.map((p)=>{'id':p.id,'title':p.title,'nodes':p.nodes.map((n)=>n.toJson()).toList(),'routeParameters':p.routeParameters,'accessLevel':p.accessLevel,'requiredRole':p.requiredRole,'redirectScreenId':p.redirectScreenId}).toList(),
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
          final accessLevel=legacy['accessLevel']?.toString()??'public';
          return _BuilderPage(
            pageId,
            page.name,
            page.nodes.map((node)=>_Node.fromJson(_fromAstNode(node))).toList(),
            routeParameters:parameters,
            accessLevel:const {'public','authenticated','role'}.contains(accessLevel)?accessLevel:'public',
            requiredRole:legacy['requiredRole']?.toString()??'',
            redirectScreenId:(legacy['redirectScreenId'] as num?)?.toInt(),
          );
        }).toList();
        saved = savedPages.first.nodes.map((node) => node.copy()).toList();
      } else {
        // Backward compatibility with drafts saved before the AST format.
        saved=(data['nodes'] as List<dynamic>).map((e)=>_Node.fromJson(Map<String,dynamic>.from(e as Map))).toList();
        savedPages=(data['pages'] as List<dynamic>?)?.map((e){
          final p=Map<String,dynamic>.from(e as Map);
          final accessLevel=p['accessLevel']?.toString()??'public';
          return _BuilderPage(
            (p['id'] as num?)?.toInt()??0,
            p['title']?.toString()??'شاشة',
            ((p['nodes'] as List<dynamic>?)??[]).map((n)=>_Node.fromJson(Map<String,dynamic>.from(n as Map))).toList(),
            routeParameters:((p['routeParameters'] as List?)??const []).whereType<Map>().map((item)=>Map<String,String>.from(item.map((key,value)=>MapEntry(key.toString(),value.toString())))).toList(),
            accessLevel:const {'public','authenticated','role'}.contains(accessLevel)?accessLevel:'public',
            requiredRole:p['requiredRole']?.toString()??'',
            redirectScreenId:(p['redirectScreenId'] as num?)?.toInt(),
          );
        }).toList()??<_BuilderPage>[];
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
  void _dismissMobileDesignerPanel() {
    if (!mounted) return;
    setState(() {
      _mobileDesignerPanelOpen = false;
      _mobileInlinePanelTitle = null;
      _mobileInlinePanelBuilder = null;
    });
  }

  void _openMobileEvents() {
    if (!mounted) return;
    if (_eventEditorScrollController.hasClients) {
      _eventEditorScrollController.jumpTo(0);
    }
    setState(() {
      _mobileWorkspaceTab = 2;
      _compactToolsExpanded = true;
      _mobileDesignerPanelOpen = false;
      _mobileInlinePanelTitle = null;
      _mobileInlinePanelBuilder = null;
    });
  }

  void _closeCompactToolsPanel() {
    if (!mounted) return;
    setState(() {
      _mobileWorkspaceTab = 0;
      _compactToolsExpanded = true;
      _mobileDesignerPanelOpen = false;
      _mobileInlinePanelTitle = null;
      _mobileInlinePanelBuilder = null;
    });
  }

  Future<void> _showMobileDesignerPanel(
    String title,
    Widget Function() buildChild,
  ) async {
    // Keep phone inspector content inside the existing workspace instead of
    // pushing a modal route. A modal bottom sheet leaves an Offstage /
    // AbsorbPointer layer in the Navigator during transitions; that layer
    // intercepted event-palette taps and drags after switching tabs.
    if (!mounted) return;
    setState(() {
      // Inspector actions can be invoked while the compact tools rail is
      // collapsed. Expanding it here is essential: otherwise the panel state
      // changes but its widget subtree remains unmounted, so layer/event
      // finders, taps and drags target controls that are not in the tree.
      _compactToolsExpanded = true;
      _mobileDesignerPanelOpen = true;
      _mobileInlinePanelTitle = title;
      _mobileInlinePanelBuilder = buildChild;
    });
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
  Future<void> _addVisualBlock(_Node node,String type,{String eventName='onPressed',VoidCallback? onCommitted,int? nestedParentIndex,String nestedBranch='children',int nestedBranchIndex=0,Map<String,dynamic>? initialInputs}) async {
    // Keep stable identifiers, not a mutable node reference, across dialogs.
    // The active page/tree can be rebuilt while the user configures a block.
    final nodeId=node.id;
    final pageId=activePageId;
    final targetEvent=eventName;
    final block=<String,dynamic>{'id':'block-$nodeId-${DateTime.now().microsecondsSinceEpoch}','type':type,'inputs':initialInputs==null?<String,dynamic>{}:Map<String,dynamic>.from(initialInputs)};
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
    }else if(type=='openUrl' && initialInputs==null){
      final url=await _requestText(title:'فتح رابط',initialValue:'https://example.com',label:'رابط HTTPS',confirmLabel:'إضافة');
      if(!mounted||url==null||url.trim().isEmpty)return;
      final parsed=Uri.tryParse(url.trim());
      if(parsed==null||!parsed.hasScheme||!{'http','https'}.contains(parsed.scheme.toLowerCase())){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('أدخل رابطاً صالحاً يبدأ بـ https:// أو http://.')));
        return;
      }
      block['inputs']={'url':url.trim()};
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
      'showMessage':'عرض رسالة','showDialog':'مربع حوار','openUrl':'فتح رابط',
      'setVariable':'تعيين متغير','readRouteArgument':'قراءة وسيط شاشة','readAppState':'قراءة حالة مشتركة','writeAppState':'كتابة حالة مشتركة','callFunction':'استدعاء دالة',
      'navigate':'الانتقال إلى شاشة','setText':'تغيير نص عنصر',
      'setColor':'تغيير لون عنصر','httpRequest':'طلب HTTP / API',
      'mockApiRequest':'محاكاة API محلية','callApi':'استدعاء REST API فعلي','extractJsonField':'استخراج حقل JSON',
      'saveLocal':'حفظ محلي','readLocal':'قراءة محلية',
      'showLocalNotification':'إرسال إشعار محلي','scheduleNotification':'جدولة إشعار',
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
                    decoration:InputDecoration(
                      labelText:selectedAction=='openUrl'?'رابط HTTPS':'نص الرسالة',
                      hintText:selectedAction=='openUrl'?'https://example.com':'اكتب النص الذي سيظهر عند تنفيذ الفرع',
                      border:const OutlineInputBorder(),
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
        Map<String,dynamic>? configuredInputs;
        if(selected=='openUrl'){
          final url=(result['message']??'').trim();
          final parsed=Uri.tryParse(url);
          if(parsed==null||!parsed.hasScheme||!{'http','https'}.contains(parsed.scheme.toLowerCase())||parsed.host.isEmpty){
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content:Text('أدخل رابطاً صالحاً يبدأ بـ https:// أو http://.')),
            );
            return;
          }
          configuredInputs={'url':url};
        }
        await _addVisualBlock(
          node,selected,eventName:eventName,nestedParentIndex:blockIndex,
          nestedBranch:branch,nestedBranchIndex:branchIndex,
          initialInputs:configuredInputs,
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

  Widget _draggableBlockTool(String type, Widget child) {
    // The same complete palette tile must support both interactions. Keeping
    // Draggable on a separate handle meant taps on that handle never invoked
    // the tile's InkWell, while drags started from the text/card missed the
    // draggable entirely. Wrapping the tile lets a stationary pointer resolve
    // to InkWell.onTap and a moving pointer resolve to Draggable.
    return LayoutBuilder(builder: (context, constraints) {
      final availableWidth = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : 156.0;
      final tileWidth = availableWidth.clamp(35.0, 156.0).toDouble();
      return SizedBox(
        width: tileWidth,
        child: Draggable<String>(
          key: ValueKey('visual_builder_logic_tool_$type'),
          data: type,
          maxSimultaneousDrags: 1,
          feedback: Material(
            color: Colors.transparent,
            elevation: 8,
            child: SizedBox(
              width: tileWidth,
              child: Opacity(opacity: .88, child: child),
            ),
          ),
          childWhenDragging: Opacity(opacity: .35, child: child),
          child: child,
        ),
      );
    });
  }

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
      // Capture the event identity for this field. The selected event can
      // change while the editor subtree is alive, so callbacks never write
      // through a later dropdown value or a stale node reference.
      final manualEventName=_activeEventName;
      final manualNodeId=editorNode.id;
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
             ('ifElse',Icons.call_split,'شرط'),
             ('await',Icons.hourglass_bottom,'Await'),
             ('loop',Icons.repeat,'تكرار الإجراءات'),
             ('for',Icons.loop,'For'),
             ('while',Icons.sync,'While'),
             ('forEach',Icons.list_alt,'ForEach'),
             ('tryCatch',Icons.bug_report_outlined,'Try/Catch'),
             ('showDialog',Icons.chat_bubble_outline,'فتح نافذة حوار'),
             ('callFunction',Icons.functions,'دالة'),
             ('navigate',Icons.navigation_outlined,'الانتقال إلى شاشة'),
             ('setVariable',Icons.data_object,'متغير'),
              ('readRouteArgument',Icons.input_rounded,'وسيط شاشة'),
              ('readAppState',Icons.cloud_download_outlined,'حالة مشتركة'),
              ('writeAppState',Icons.cloud_upload_outlined,'حفظ مشترك'),
             ('dbInsert',Icons.add_to_photos_outlined,'حفظ في قاعدة البيانات'),
             ('dbQuery',Icons.table_view_outlined,'قراءة من قاعدة البيانات'),
             ('dbUpdate',Icons.edit_note_outlined,'تحديث سجل في قاعدة البيانات'),
             ('dbDelete',Icons.delete_sweep_outlined,'حذف سجل من قاعدة البيانات'),
             ('mockApiRequest',Icons.api_outlined,'Mock API'),
             ('callApi',Icons.cloud_outlined,'إرسال طلب إلى API'),
             ('extractJsonField',Icons.data_object,'Extract JSON Field'),
             ('authSignUp',Icons.person_add_alt_1,'Auth Sign Up'),
             ('authSignIn',Icons.login,'Auth Sign In'),
             ('authSignOut',Icons.logout,'Auth Sign Out'),
             ('authResetPassword',Icons.lock_reset,'Auth Reset Password'),
             ('break',Icons.stop_circle_outlined,'Break'),
             ('continue',Icons.skip_next,'Continue'),
             ('httpRequest',Icons.cloud_outlined,'طلب شبكة HTTP'),
             ('saveLocal',Icons.save_outlined,'حفظ على الجهاز'),
             ('readLocal',Icons.folder_open,'قراءة من الجهاز'),
             ('setText',Icons.text_fields,'تغيير نص'),
             ('setColor',Icons.palette_outlined,'تغيير لون'),
           ])
             _draggableBlockTool(
               tool.$1,
               Material(
                 color:Colors.transparent,
                 child:InkWell(
                   onTap:()=>addBlock(tool.$1),
                   borderRadius:BorderRadius.circular(9),
                   child:Container(
                     height:48,
                     padding:const EdgeInsets.symmetric(horizontal:5,vertical:5),
                     decoration:BoxDecoration(
                       border:Border.all(color:cyan.withOpacity(.7)),
                       borderRadius:BorderRadius.circular(9),
                     ),
                     child:Row(
                       mainAxisSize:MainAxisSize.max,
                       mainAxisAlignment:MainAxisAlignment.center,
                       children:[
                         Icon(tool.$2,size:13,color:cyan),
                         const SizedBox(width:4),
                         Expanded(
                           child:Text(
                             tool.$3,
                             textAlign:TextAlign.center,
                             softWrap:true,
                             maxLines:2,
                             overflow:TextOverflow.ellipsis,
                             style:const TextStyle(fontSize:10,color:cyan),
                           ),
                         ),
                       ],
                     ),
                   ),
                 ),
               ),
             ),
         ],
       ),
      TextFormField(
        key:ValueKey('event_${manualEventName}_${manualNodeId}_$_propertyFieldRevision'),
        initialValue:editorNode.events[manualEventName]??'',
        minLines:3,maxLines:7,
        style:const TextStyle(color:Colors.white,fontFamily:'monospace',fontSize:12),
        decoration:const InputDecoration(hintText:'// اكتب أوامر Dart التي تنفذ عند الضغط',border:OutlineInputBorder()),
        onChanged:(value){
          final eventKey='${manualNodeId}:${manualEventName}';
          if(_editingEventKey!=eventKey){
            _snapshot();
            _editingEventKey=eventKey;
          }
          final currentNode=_findNodeById(manualNodeId);
          if(currentNode==null)return;
          currentNode.events[manualEventName]=value;
          // Keep the active page's persisted snapshot in lockstep with the
          // phone event editor. Export may happen immediately after a tab
          // switch, before another widget rebuild has a chance to sync it.
          _syncActivePage();
          setState((){});
        },
        onEditingComplete:(){
          _editingEventKey=null;
          _syncActivePage();
        },
        onFieldSubmitted:(_){
          _editingEventKey=null;
          _syncActivePage();
        },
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
                onTap:(){
                  // Close the mobile sheet through the Navigator captured
                  // before the overlay was created. Do not resolve navigation
                  // from an overlay context while its route is transitioning.
                  _dismissMobileDesignerPanel();
                  _selectNode(node);
                },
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
    height:34,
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
      const Spacer(),
      Text('${pages.length} شاشة',style:const TextStyle(color:Colors.white54,fontSize:9)),
      const SizedBox(width:4),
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
      Expanded(child:_mobileAction(Icons.build_rounded,'بناء APK',()=>_export(onComplete:widget.onBuild),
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
          if(_mobileInspectorExpanded)IconButton(key:const ValueKey('visual_builder_inspector_tab_2'),tooltip:'الأحداث',onPressed:_openMobileEvents,padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:23),style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),icon:const Icon(Icons.bolt_outlined,color:cyan,size:15)),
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
              action('المحاذاة',Icons.align_horizontal_center,()=>_showMobileDesignerPanel('محاذاة العنصر',()=>Wrap(spacing:5,children:[for(final item in const [('بداية','start'),('توسيط','center'),('نهاية','end'),('تمدد بعرض المساحة','stretch')])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.alignment=item.$2);_dismissMobileDesignerPanel();},child:Text(item.$1,style:const TextStyle(fontSize:10)))]))),
              const SizedBox(width:4),
              action('الحشو',Icons.padding,()=>_editCompactNumber('الحشو',node!.padding,(v)=>node.padding=v)),
              const SizedBox(width:4),
              action('الهامش',Icons.space_bar,()=>_editCompactNumber('الهامش',node!.spacing,(v)=>node.spacing=v)),
              const SizedBox(width:4),
              action('اللون',Icons.palette_outlined,()=>_showMobileDesignerPanel('لون العنصر',()=>_colors((v)=>setState(()=>node.color=v),node!.color))),
              const SizedBox(width:4),
              action('الخط',Icons.text_fields,()=>_showMobileDesignerPanel('الخط العربي',()=>Wrap(spacing:5,children:[for(final font in const ['Cairo','Tajawal','Almarai','Noto Naskh Arabic','Arial'])OutlinedButton(onPressed:(){_snapshot();setState(()=>node!.fontFamily=font);_dismissMobileDesignerPanel();},child:Text(font,style:const TextStyle(fontSize:9)))]))),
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
        color: const Color(0xFF151F32),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x332F4563), width: 1),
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
        color: const Color(0xFF151F32),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x332F4563)),
      ),
      child: Row(children: [
        IconButton(
          key: const ValueKey('visual_builder_project_manager'),
          tooltip: 'قائمة المشاريع',
          onPressed: _showProjectManager,
          constraints: BoxConstraints.tightFor(
            width: compact ? 30 : 48,
            height: compact ? 30 : 48,
          ),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.folder_open_outlined, color: cyan, size: 19),
        ),
        Expanded(child: Text('$projectName · مصمم التطبيقات',
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: compact ? 11 : 14))),
        IconButton(
          tooltip: 'تراجع',
          onPressed: undoStack.isEmpty ? null : _undo,
          constraints: BoxConstraints.tightFor(width: compact ? 30 : 40, height: compact ? 30 : 40),
          padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.undo_rounded, color: Colors.white70, size: 18),
        ),
        IconButton(
          tooltip: 'إعادة',
          onPressed: redoStack.isEmpty ? null : _redo,
          constraints: BoxConstraints.tightFor(width: compact ? 30 : 40, height: compact ? 30 : 40),
          padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.redo_rounded, color: Colors.white70, size: 18),
        ),
        IconButton(
          tooltip: 'استعادة التصميم المحفوظ', onPressed: _loadDesign,
          constraints: BoxConstraints.tightFor(width: compact ? 30 : 40, height: compact ? 30 : 40),
          padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.restore_rounded, color: Color(0xFFC4A7FF), size: 18),
        ),
        IconButton(
          tooltip: 'حفظ التصميم', onPressed: _saveDesign,
          constraints: BoxConstraints.tightFor(width: compact ? 30 : 40, height: compact ? 30 : 40),
          padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.save_outlined, color: Color(0xFF10B981), size: 18),
        ),
        if (!_mobileDesignerPanelOpen)
          PopupMenuButton<String>(
            tooltip: 'أدوات المصمم',
            padding: EdgeInsets.zero,
            icon: compact ? null : const Icon(Icons.grid_view_rounded, color: cyan),
            child: compact
                ? const SizedBox(
                    width: 30,
                    height: 30,
                    child: Center(
                      child: Icon(Icons.grid_view_rounded, color: cyan, size: 19),
                    ),
                  )
                : null,
            onSelected: (tool) {
              switch (tool) {
                case 'ai': _openAiPromptPanel(); break;
                case 'database': _openDatabaseDesigner(); break;
                case 'api': _openVisualApiClient(); break;
                case 'accounts': _showAuthWorkbench(); break;
                case 'debug': _showLiveDebugger(); break;
                case 'release': _showReleaseBuildPanel(); break;
                case 'data': _showDataApiWorkbench(); break;
                default: _handleCanvasMenuAction(tool);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'ai', child: ListTile(dense: true,
                leading: Icon(Icons.auto_awesome), title: Text('الذكاء الاصطناعي'))),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'database', child: ListTile(dense: true,
                leading: Icon(Icons.storage_outlined), title: Text('قاعدة البيانات'))),
              const PopupMenuItem(value: 'api', child: ListTile(dense: true,
                leading: Icon(Icons.cloud_outlined), title: Text('اتصالات API'))),
              const PopupMenuItem(value: 'data', child: ListTile(dense: true,
                leading: Icon(Icons.dataset_outlined), title: Text('البيانات التجريبية والربط'))),
              const PopupMenuItem(value: 'accounts', child: ListTile(dense: true,
                leading: Icon(Icons.manage_accounts_outlined), title: Text('الحسابات والصلاحيات'))),
              const PopupMenuItem(value: 'debug', child: ListTile(dense: true,
                leading: Icon(Icons.bug_report_outlined), title: Text('لوحة التصحيح'))),
              const PopupMenuItem(value: 'release', child: ListTile(dense: true,
                leading: Icon(Icons.rocket_launch_outlined), title: Text('إعدادات الإصدار والبناء'))),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'rename', child: Text('إعادة تسمية الشاشة')),
              PopupMenuItem(value: 'deletePage', child: Text('حذف الشاشة الحالية')),
              PopupMenuItem(value: 'duplicate', child: Text('تكرار العنصر المحدد')),
              PopupMenuItem(value: 'importImage', child: Text('استيراد صورة')),
              PopupMenuItem(value: 'sketch', child: Text('تحويل الرسم إلى عناصر')),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'saveDesign', child: Text('حفظ التصميم')),
              if (!compact) PopupMenuItem(value: 'saveWidget', child: Text('حفظ كمكوّن مخصص')),
              if (widget.embedded) PopupMenuItem(value: 'loadWidget', child: Text('إدراج مكوّن محفوظ')),
            ],
          ),
        IconButton(
          tooltip: _splitViewFullScreen ? 'استعادة اللوحات' : 'ملء الشاشة للمعاينة',
          onPressed: () => setState(() {
            _splitViewFullScreen = !_splitViewFullScreen;
            _compactToolsExpanded = false;
            _mobileWorkspaceTab = 0;
            _splitShowPalette = !_splitViewFullScreen;
            _splitShowInspector = !_splitViewFullScreen;
            _splitShowEvents = !_splitViewFullScreen;
          }),
          constraints: BoxConstraints.tightFor(width: compact ? 30 : 40, height: compact ? 30 : 40),
          padding: EdgeInsets.zero, visualDensity: VisualDensity.compact,
          icon: Icon(_splitViewFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
            color: const Color(0xFFC4A7FF), size: 18),
        ),
      ]),
    );
  }

  Widget _primaryActionBar() {
    // Embedded workspaces already expose export beside Run and Build in the
    // persistent prototype footer. Avoid rendering a second export action.
    if (widget.embedded) return const SizedBox.shrink();
    // Component selection already has a dedicated workspace tab. Keep this
    // action strip focused on the distinct export operation.
    final exportAction = KeyedSubtree(
      key: const ValueKey('visual_builder_export_action'),
      child: _workflowAction(Icons.ios_share_outlined, 'تصدير', _export),
    );
    return SizedBox(
      height: 42,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: exportAction,
      ),
    );
  }

  Widget _workflowChip(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: const Color(0xFF1B293D),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: const Color(0x223F5878)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: cyan),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
    ]),
  );

  Widget _workflowAction(IconData icon, String label, VoidCallback onTap) =>
    Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: _workflowChip(icon, label),
      ),
    );

  Widget _splitTabBar({required bool compact}) {
    Widget tab(String label, IconData icon, int value) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: TextButton.icon(
          key: ValueKey('visual_builder_mobile_tab_$value'),
          onPressed: () {
            // Always tear down a previously opened mobile inspector route
            // before switching to the in-workspace tools. This is deliberately
            // done even if its reverse animation has already visually ended.
            _dismissMobileDesignerPanel();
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
            color: const Color(0xFF111B2D),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x33445A78)),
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
        closeTooltip: _mobileWorkspaceTab == 2 ? 'إغلاق اللوحة' : 'طي لوحة الأدوات',
        onClose: _closeCompactToolsPanel,
        child:Column(children:[
          if (_mobileWorkspaceTab != 0)
            SizedBox(
              height: 38,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  _mobileWorkspaceTab == 1 ? 'اختيار المكونات' : 'محرر الأحداث',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
            )
          else if (_mobileDesignerPanelOpen)
            SizedBox(
              height: 38,
              child: Row(children: [
                Expanded(child: Text(
                  _mobileInlinePanelTitle ?? 'أدوات العنصر',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                )),
                IconButton(
                  tooltip: 'إغلاق اللوحة',
                  visualDensity: VisualDensity.compact,
                  onPressed: _dismissMobileDesignerPanel,
                  icon: const Icon(Icons.close, color: cyan, size: 17),
                ),
              ]),
            )
          else
            _compactInspector(),
          SizedBox(height:34,child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            IconButton(key:const ValueKey('visual_builder_template_gallery'),tooltip:'معرض القوالب الجاهزة',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showTemplateGallery,icon:const Icon(Icons.grid_view_rounded,color:cyan,size:18)),
            IconButton(key:const ValueKey('visual_builder_data_api'),tooltip:'ربط البيانات ومحاكي API',visualDensity:VisualDensity.compact,constraints:const BoxConstraints.tightFor(width:42,height:32),onPressed:_showDataApiWorkbench,icon:const Icon(Icons.api_rounded,color:cyan,size:18)),
          ])),
          Expanded(child:
            _mobileWorkspaceTab == 1
              ? KeyedSubtree(key: const ValueKey('visual_builder_widget_palette'), child: _palette())
              : _mobileWorkspaceTab == 2
                ? (selected == null
                    ? const Center(child: Text('اختر عنصراً لربط الأحداث به.', style: TextStyle(color: Colors.white70)))
                    : KeyedSubtree(key: const ValueKey('visual_builder_compact_events'), child: _eventEditor(selected!)))
                : _mobileDesignerPanelOpen
                  ? (_mobileInlinePanelTitle == 'خصائص العنصر'
                      ? DraggableScrollableSheet(
                          key: const ValueKey('visual_builder_mobile_properties_sheet'),
                          initialChildSize: .72,
                          minChildSize: .35,
                          maxChildSize: 1,
                          builder: (context, scrollController) =>
                              SingleChildScrollView(
                            controller: scrollController,
                            child: _mobileInlinePanelBuilder?.call() ??
                                const SizedBox.shrink(),
                          ),
                        )
                      : (_mobileInlinePanelBuilder?.call() ??
                          const SizedBox.shrink()))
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
            onPressed:_openMobileEvents,
            icon:const Icon(Icons.account_tree_outlined,size:18,color:Colors.white60),
          ),
        ]),
      );

      return Padding(
        padding: EdgeInsets.all(padding),
        child: Column(children: [
          if (widget.embedded) ...[_designerHeader(), const SizedBox(height: 4)],
          _splitTopBar(compact: compact),
          if (!widget.embedded) ...[
            const SizedBox(height: 5),
            _primaryActionBar(),
            const SizedBox(height: 5),
          ],
          if (includeModeSwitcher) ...[_ideModeSwitcher(), const SizedBox(height: 5)],
          if (wide && !_splitViewFullScreen) ...[
            Expanded(key: const ValueKey('visual_builder_adaptive_desktop'), child: Row(
              textDirection: TextDirection.rtl,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_splitShowInspector) Expanded(flex: 22, child: inspectorPanel()),
                if (_splitShowInspector) const SizedBox(width: 7),
                Expanded(flex: 60, child: _splitCanvasArea(compact: false, showEvents: true)),
                if (_splitShowPalette) const SizedBox(width: 7),
                if (_splitShowPalette) Expanded(flex: 18, child: palettePanel()),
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
              Expanded(flex: 72, child: _splitCanvasArea(compact: shortViewport, showEvents: !shortViewport)),
              const SizedBox(width: 7),
              Expanded(flex: 28, child: _mobileWorkspaceTab == 1 ? palettePanel() : inspectorPanel()),
            ])),
            const SizedBox(height: 5),
            _splitTabBar(compact: false),
          ] else if (compact) ...[
            Expanded(
              key: const ValueKey('visual_builder_adaptive_mobile'),
              child: LayoutBuilder(builder: (context, mobileConstraints) {
                final toolsWidth = (mobileConstraints.maxWidth * .34).clamp(126.0, 148.0);
                if (_mobileWorkspaceTab == 2) {
                  return _splitPanel(
                    title: 'محرر الأحداث',
                    closeTooltip: 'إغلاق اللوحة',
                    onClose: _closeCompactToolsPanel,
                    trailing: IconButton(
                      key: const ValueKey('visual_builder_inspector_tab_2'),
                      tooltip: 'الأحداث',
                      onPressed: _openMobileEvents,
                      icon: const Icon(Icons.bolt_outlined, color: cyan, size: 17),
                    ),
                    child: selected == null
                        ? const Center(child: Text('اختر عنصراً لربط الأحداث به.', style: TextStyle(color: Colors.white70)))
                        : KeyedSubtree(
                            key: const ValueKey('visual_builder_compact_events'),
                            child: _eventEditor(selected!),
                          ),
                  );
                }
                return Row(
                  textDirection: TextDirection.rtl,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _splitCanvasArea(compact: true, showEvents: false),
                    ),
                    const SizedBox(width: 6),
                    if (!_splitViewFullScreen)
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
                    onPressed: _openMobileEvents,
                    icon: const Icon(Icons.account_tree_outlined, color: cyan),
                  ),
                ]),
              ),
            ],
          ] else ...[
            Expanded(child: _splitCanvasArea(compact: false, showEvents: true)),
          ],
          if (medium && !_splitViewFullScreen) ...[
            const SizedBox(height: 5),
            Row(children: [
              if (!_splitShowPalette) TextButton.icon(onPressed: () => setState(() => _splitShowPalette = true), icon: const Icon(Icons.widgets, size: 15), label: const Text('المكونات')),
              if (!_splitShowInspector) TextButton.icon(onPressed: () => setState(() => _splitShowInspector = true), icon: const Icon(Icons.tune, size: 15), label: const Text('الخصائص')),
            ]),
          ],
          const SizedBox(height: 4),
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
}