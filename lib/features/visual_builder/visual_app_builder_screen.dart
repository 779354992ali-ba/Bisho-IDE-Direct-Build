import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.width=0,this.spacing=6,this.alignment='stretch',this.fontFamily='Cairo',Map<String,List<Map<String,dynamic>>>? events})
      : events=events??<String,List<Map<String,dynamic>>>{};
  final int id;
  final String kind;
  String text;
  int color, background;
  double size, padding, radius, height, width, spacing;
  String alignment;
  String fontFamily;
  int? actionTargetPageId;
  Map<String,List<Map<String,dynamic>>> events;
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,width:width,spacing:spacing,alignment:alignment,fontFamily:fontFamily,events:_copyVisualEvents(events))..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{'id':id,'kind':kind,'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'width':width,'spacing':spacing,'alignment':alignment,'fontFamily':fontFamily,'actionTargetPageId':actionTargetPageId,'events':events};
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
    events:_decodeVisualEvents(value['events']),
  )..actionTargetPageId=(value['actionTargetPageId'] as num?)?.toInt();
}

Map<String,List<Map<String,dynamic>>> _copyVisualEvents(Map<String,List<Map<String,dynamic>>> source) {
  return source.map((key,blocks)=>MapEntry(key,blocks.map((block)=>Map<String,dynamic>.from(jsonDecode(jsonEncode(block)) as Map)).toList()));
}

Map<String,List<Map<String,dynamic>>> _decodeVisualEvents(dynamic raw) {
  if(raw is! Map)return <String,List<Map<String,dynamic>>>{};
  final result=<String,List<Map<String,dynamic>>>{};
  for(final entry in raw.entries){
    final rawBlocks = entry.value is List ? entry.value as List : <dynamic>[entry.value];
    result[entry.key.toString()] = rawBlocks.asMap().entries.map((item) {
      final block = item.value;
      if (block is Map) return Map<String, dynamic>.from(block);
      // Keep malformed legacy entries visible to validation instead of silently
      // discarding them while loading an older visual design.
      return <String, dynamic>{
        'id': 'legacy-invalid-${item.key}',
        'type': '__invalid_legacy_event__',
        'inputs': <String, dynamic>{},
        'legacyValue': block,
      };
    }).toList();
  }
  return result;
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
  });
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
  int? _editingNodeId;
  int _propertyFieldRevision=0;
  bool _isRecognizingImage=false;
  bool showGrid=true;
  String _activeVisualEventName='onPressed';
  String screenTitle='شاشتي الجديدة';
  _Node? get selected { for (final n in nodes) { if (n.id == selectedId) return n; } return null; }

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
    const labels={'heading':'عنوان رئيسي','text':'اكتب النص هنا','button':'زر جديد','image':'https://picsum.photos/640/360','card':'بطاقة محتوى','input':'أدخل النص هنا','icon':'star','nav':'الرئيسية|بحث|حسابي','divider':'','spacer':''};
    final n=_addModel(kind,labels[kind]??'عنصر جديد');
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

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final dynamicText="(_visualState['visual_text_${n.id}'] ?? '$t').toString()";
    final dynamicColor="(_visualState['visual_color_${n.id}'] as int? ?? $c)";
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=_dEsc(n.fontFamily);
    final navItems=n.text.split('|').asMap().entries.map((entry){
      final page=entry.key<pages.length?pages[entry.key]:null;
      final action=page==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${page.id}()))';
      return "TextButton(onPressed: $action, child: Text('${_dEsc(entry.value)}'))";
    }).join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text($dynamicText, style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($dynamicColor), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text($dynamicText, style: TextStyle(fontSize: $sz, color: Color($dynamicColor), height: 1.6, fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial']))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${_flutterEventCallback(n)}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($dynamicColor), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text($dynamicText, style: TextStyle(fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(margin: EdgeInsets.zero, elevation: 0, color: Color($b), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r)), child: Padding(padding: EdgeInsets.all($p), child: Text($dynamicText, style: TextStyle(fontSize: $sz, color: Color($dynamicColor), fontFamily: '$font', fontFamilyFallback: const ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Tahoma', 'Arial'])))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(onChanged: ${_flutterInputCallback(n)}, decoration: InputDecoration(hintText: $dynamicText, border: OutlineInputBorder(borderRadius: BorderRadius.circular($r))))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterAlignment(String value)=>switch(value){'start'=>'AlignmentDirectional.centerStart','center'=>'AlignmentDirectional.center','end'=>'AlignmentDirectional.centerEnd',_=>'AlignmentDirectional.center'};

  Set<String> _collectVisualVariables(List<Map<String,dynamic>> blocks) {
    final names=<String>{};
    void visit(List<Map<String,dynamic>> items) {
      for(final block in items) {
        final type=block['type']?.toString()??'';
        final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
        if(type=='setVariable'||type=='readLocal') {
          final name=inputs['name']?.toString()??'';
          if(_isValidVisualIdentifier(name))names.add(name);
        }
        List<Map<String,dynamic>> nested(String key)=>
            (block[key] as List?)?.whereType<Map>()
                .map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
        visit(nested('children'));
        for(final branch in (block['elseIf'] as List?)?.whereType<Map>()??const <Map>[]) {
          final children=(branch['children'] as List?)?.whereType<Map>()
              .map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
          visit(children);
        }
        visit(nested('elseBlocks'));
        visit(nested('catchBlocks'));
      }
    }
    visit(blocks);
    return names;
  }

  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final variables=<String>{};
      for(final node in page.nodes) {
        for(final blocks in node.events.values) {
          variables.addAll(_collectVisualVariables(blocks));
        }
      }
      final variableFields=variables.map((name)=>'  dynamic $name;').join('\n');
      final body=page.nodes.map((n)=>"      Padding(padding: EdgeInsets.symmetric(vertical: ${n.spacing}), child: Align(alignment: ${_flutterAlignment(n.alignment)}, child: SizedBox(width: ${n.width>0?n.width.toString():n.alignment=='stretch'?'double.infinity':'null'}, height: ${n.height>0?n.height.toString():'null'}, child: ${_flutterNode(n)}))),").join('\n');
      final title=_dEsc(page.title);
      final initBody=page.nodes.map((node)=>_flutterEventStatements(node.events['onInit']??const <Map<String,dynamic>>[],indent:'      ')).join();
      final disposeBody=page.nodes.map((node)=>_flutterEventStatements(node.events['onDispose']??const <Map<String,dynamic>>[],indent:'    ')).join();
      return '''class VisualScreen${page.id} extends StatefulWidget {
  const VisualScreen${page.id}({super.key});
  @override State<VisualScreen${page.id}> createState() => _VisualScreen${page.id}State();
}
class _VisualScreen${page.id}State extends State<VisualScreen${page.id}> {
  final Map<String,dynamic> _visualState = <String,dynamic>{};
$variableFields
  @override void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
$initBody
    });
  }
  @override void dispose() {
$disposeBody
    super.dispose();
  }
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
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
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
    final wrapper='display:flex;justify-content:$align;width:100%;height:${n.height>0?'${n.height}px':'auto'};margin:$gap 0';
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
    final wrapper='display:"flex",justifyContent:"$justify",width:"100%",height:${n.height>0?'${n.height}':'"auto"'},margin:"${n.spacing}px 0"';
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

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final inputState=page.nodes.where((n)=>n.kind=='input').map((n)=>'    @State private var input${n.id} = ""').join('\n');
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
        return '            Group { $element }.frame(height: ${n.height>0?n.height:'nil'}).padding(.vertical, ${n.spacing}).padding(${n.padding})$width';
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
    final inputs=all.expand((page)=>page.nodes).where((n)=>n.kind=='input')
      .map((n)=>'    var input${n.id} by remember { mutableStateOf("") }').join('\n');
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final text=_kotlinEsc(n.text);
        final color='0xFF${n.color.toRadixString(16).substring(2).toUpperCase()}';
        final background='0xFF${n.background.toRadixString(16).substring(2).toUpperCase()}';
        final width=n.width>0?'.width(${n.width}.dp)':n.alignment=='stretch'?'.fillMaxWidth()':'.wrapContentWidth()';
        final horizontal=n.alignment=='start'?'Arrangement.Start':n.alignment=='end'?'Arrangement.End':n.alignment=='center'?'Arrangement.Center':'Arrangement.Start';
        final rowModifier='Modifier.fillMaxWidth()${n.height>0?'.height(${n.height}.dp)':''}.padding(vertical = ${n.spacing}.dp)';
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
  shared_preferences: ^2.3.2
  url_launcher: ^6.3.1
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
      for(final node in page.nodes) {
        if(!nodeIds.add(node.id)) {
          issues.add('يوجد عنصر بمعرف مكرر داخل الشاشة "${page.title}".');
        }
        if(!const {'heading','text','button','card','input','image','icon','nav','divider','spacer'}.contains(node.kind)) {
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
  bool _isValidVisualIdentifier(String? value) {
    if(value==null)return false;
    final name=value.trim();
    const reserved=<String>{
      'assert','break','case','catch','class','const','continue','default','do',
      'else','enum','extends','false','final','finally','for','if','in','is',
      'new','null','rethrow','return','super','switch','this','throw','true',
      'try','var','void','while','with','yield','async','await','import',
      'library','part','typedef','operator','factory','get','set','static',
      'abstract','external','extension','implements','mixin','required',
      // Avoid shadowing members inherited from State or generated lifecycle members.
      'context','widget','mounted','setState','initState','didChangeDependencies',
      'didUpdateWidget','deactivate','dispose','reassemble','build',
      'debugFillProperties','debugDescribeChildren','toDiagnosticsNode',
      'toStringShort','toStringDeep','toStringShallow','key','hashCode',
      'runtimeType','noSuchMethod','toString','_visualState',
    };
    return !reserved.contains(name) &&
        RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').matchAsPrefix(name)?.end == name.length;
  }

  bool _hasMalformedVisualEventData(Map<String, dynamic> block) {
    for (final key in const ['children', 'elseBlocks', 'catchBlocks']) {
      final raw = block[key];
      if (raw == null) continue;
      if (raw is! List || raw.any((item) => item is! Map)) return true;
    }
    final rawElseIf = block['elseIf'];
    if (rawElseIf != null) {
      if (rawElseIf is! List) return true;
      for (final branch in rawElseIf) {
        if (branch is! Map) return true;
        final branchChildren = branch['children'];
        if (branchChildren != null &&
            (branchChildren is! List ||
                branchChildren.any((item) => item is! Map))) {
          return true;
        }
      }
    }
    return false;
  }

  String? _validateEventTree(
    List<Map<String, dynamic>> blocks, {
    int loopDepth = 0,
    required String eventName,
    required List<_Node> targetNodes,
  }) {
    for (final block in blocks) {
      if (_hasMalformedVisualEventData(block)) {
        return 'تحتوي الكتلة على فروع منطقية غير سليمة؛ احتفظنا بالبيانات وأوقفنا التصدير لمنع فقدانها.';
      }
      final type = block['type']?.toString() ?? '';
      final rawInputs = block['inputs'];
      if (rawInputs != null && rawInputs is! Map) {
        return 'مدخلات الكتلة "$type" تالفة؛ احتفظنا بها وأوقفنا التصدير حتى لا تضيع.';
      }
      final inputs = Map<String, dynamic>.from(
        (rawInputs as Map?) ?? const {},
      );
      if (!const {
        // These are the only event types currently emitted by the Flutter code generator.
        'showMessage', 'showDialog', 'openUrl', 'saveLocal', 'readLocal', 'setText', 'setColor',
        'callFunction', 'setVariable', 'navigate', 'ifElse', 'for', 'while',
        'forEach', 'loop', 'await', 'tryCatch', 'break', 'continue',
      }.contains(type)) {
        return 'كتلة "$type" محفوظة من تصميم قديم أو غير مدعومة بعد؛ لم نحذفها، لكن أوقفنا التصدير حتى لا يُفقد منطقها بصمت.';
      }
      if ((type == 'break' || type == 'continue') && loopDepth == 0) {
        return 'كتلة $type يجب أن تكون داخل حلقة تكرار.';
      }
      if (eventName == 'onDispose' &&
          const {'await', 'showMessage', 'showDialog', 'openUrl', 'saveLocal', 'readLocal', 'navigate', 'setText', 'setColor'}.contains(type)) {
        return 'لا يمكن تنفيذ عمليات غير متزامنة أو عرض رسائل أو فتح روابط أو تحديث عناصر الواجهة أثناء إغلاق الشاشة.';
      }
      if (type == 'ifElse' &&
          !_isValidVisualCondition(inputs['condition'])) {
        return 'كتلة If تحتاج شرطاً صالحاً.';
      }
      if (type == 'showDialog' &&
          ((inputs['title']?.toString().trim().isEmpty ?? true) ||
           (inputs['message']?.toString().trim().isEmpty ?? true) ||
           (inputs['buttonLabel']?.toString().trim().isEmpty ?? true))) {
        return 'مربع الحوار يحتاج عنواناً ورسالة ونص زر الإغلاق.';
      }
      if (type == 'showMessage' &&
          (inputs['message']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة عرض الرسالة تحتاج نصاً غير فارغ.';
      }
      if(type=='setText'||type=='setColor'){
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card','input'}:const {'heading','text','button','card'};
        _Node? target;
        for(final candidate in targetNodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){target=candidate;break;}}
        final expression=inputs['expression']?.toString().trim()??'';
        if(target==null||expression.isEmpty){
          return 'تغيير النص أو اللون يحتاج عنصراً مستهدفاً وتعبيراً صالحاً.';
        }
        if(type=='setColor'&&(expression.length!=10||!expression.startsWith('0x')||int.tryParse(expression.substring(2),radix:16)==null)){
          return 'لون العنصر يجب أن يكون بصيغة ARGB مثل 0xFF2563EB.';
        }
      }
      if (type == 'openUrl') {
        final parsedUrl = Uri.tryParse(inputs['url']?.toString() ?? '');
        if (parsedUrl == null || !const {'http','https'}.contains(parsedUrl.scheme) || parsedUrl.host.isEmpty) {
          return 'الرابط يجب أن يكون عنوان HTTP أو HTTPS صالحاً.';
        }
      }
      if (type == 'saveLocal' &&
          ((inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['expression']?.toString().trim().isEmpty ?? true))) {
        return 'الحفظ المحلي يحتاج مفتاحاً وقيمة.';
      }
      if (type == 'readLocal' &&
          (!_isValidVisualIdentifier(inputs['name']?.toString()) ||
           (inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['fallback']?.toString().trim().isEmpty ?? true))) {
        return 'القراءة المحلية تحتاج اسماً صالحاً ومفتاحاً وقيمة افتراضية.';
      }
      if ((type == 'setVariable' || type == 'readLocal') &&
          !_isValidVisualIdentifier(inputs['name']?.toString())) {
        return 'اسم المتغير غير صالح أو محجوز في Dart؛ استخدم اسماً فريداً صالحاً.';
      }
      if (type == 'navigate') {
        final destinationId=int.tryParse(inputs['pageId']?.toString()??'');
        if(destinationId==null||!_exportPages().any((page)=>page.id==destinationId)) {
          return 'كتلة التنقل تشير إلى شاشة غير موجودة؛ اختر شاشة محفوظة في المشروع.';
        }
      }
      if (type == 'setVariable' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'تعيين المتغير يحتاج قيمة أو تعبير Dart صالحاً.';
      }
      if ((type == 'forEach' &&
           !_isValidVisualIdentifier(inputs['item']?.toString())) ||
          (type == 'tryCatch' &&
           !_isValidVisualIdentifier(inputs['errorVariable']?.toString()))) {
        return 'اسم المتغير المحلي غير صالح أو محجوز في Dart.';
      }
      if (type == 'for' &&
          ((inputs['condition']?.toString().trim().isEmpty ?? true) ||
              (inputs['initializer']?.toString().trim().isEmpty ?? true) ||
              (inputs['update']?.toString().trim().isEmpty ?? true))) {
        return 'حلقة For تحتاج التهيئة والشرط والتحديث.';
      }
      if (type == 'while' &&
          !_isValidVisualCondition(inputs['condition'])) {
        return 'حلقة While تحتاج شرطاً صالحاً.';
      }
      if (type == 'forEach' &&
          (inputs['iterable']?.toString().trim().isEmpty ?? true)) {
        return 'حلقة ForEach تحتاج قائمة أو تعبير Iterable.';
      }
      if (type == 'loop') {
        final count = int.tryParse(inputs['count']?.toString() ?? '');
        if (count == null || count < 0 || count > 10000) {
          return 'عدد تكرارات الحلقة يجب أن يكون بين 0 و10000.';
        }
      }
      if (type == 'await' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة Await تحتاج تعبيراً قابلاً للانتظار.';
      }
      if (type == 'callFunction' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة استدعاء الدالة تحتاج تعبيراً صالحاً.';
      }
      final nestedDepth = loopDepth +
          (const {'for', 'while', 'forEach', 'loop'}.contains(type) ? 1 : 0);
      final childError = _validateEventTree(
        _mutableEventList(block, 'children'),
        loopDepth: nestedDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (childError != null) return childError;
      for (final branch in _mutableEventList(block, 'elseIf')) {
        if (!_isValidVisualCondition(branch['condition'])) {
          return 'فرع Else If يحتاج شرطاً صالحاً.';
        }
        final error = _validateEventTree(
          _mutableEventList(branch, 'children'),
          loopDepth: loopDepth,
          eventName: eventName,
          targetNodes: targetNodes,
        );
        if (error != null) return error;
      }
      final elseError = _validateEventTree(
        _mutableEventList(block, 'elseBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (elseError != null) return elseError;
      final catchError = _validateEventTree(
        _mutableEventList(block, 'catchBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (catchError != null) return catchError;
    }
    return null;
  }

  String? _validateAllVisualEvents() {
    final exportPages=_exportPages();
    final pageIds=<int>{};
    for(final page in exportPages){
      if(!pageIds.add(page.id)){
        return 'معرّف الشاشة ${page.id} مكرر؛ أصلح تكرار معرّفات الشاشات قبل التصدير حتى لا تتعارض أسماء الصفحات والتنقل.';
      }
      final nodeIds=<int>{};
      for(final node in page.nodes){
        if(!nodeIds.add(node.id)){
          return 'معرّف العنصر ${node.id} مكرر في الشاشة "${page.title}"; أصلح التكرار قبل التصدير حتى لا تتداخل أهداف الأحداث المرئية.';
        }
      }
    }
    if(target!=0&&exportPages.expand((page)=>page.nodes).any((node)=>node.events.values.any((blocks)=>blocks.isNotEmpty)))return 'توليد الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث.';
    const supportedEventNames={'onPressed','onChanged','onInit','onDispose'};
    for(final page in exportPages){
      for(final node in page.nodes){
        for(final entry in node.events.entries){
          if(!supportedEventNames.contains(entry.key)) {
            return 'الحدث "${entry.key}" غير مدعوم في مولّد Flutter؛ احتفظنا به وأوقفنا التصدير لتجنب فقدانه.';
          }
          if(entry.key=='onPressed'&&node.kind!='button')return 'حدث onPressed يحتاج إلى عنصر زر.';
          if(entry.key=='onChanged'&&node.kind!='input')return 'حدث onChanged يحتاج إلى حقل إدخال.';
          final error=_validateEventTree(entry.value,eventName:entry.key,targetNodes:page.nodes);
          if(error!=null)return 'العنصر ${node.id} · ${entry.key}: $error';
        }
      }
    }
    return null;
  }

  Future<void> _export() async {
    final eventError=_validateAllVisualEvents();
    if(eventError!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(eventError)));return;}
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
    final callback=widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
  }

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
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:items.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:items.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(items[i].$1,items[i].$2,items[i].$3),
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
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
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,events:_copyVisualEvents(node.events))..actionTargetPageId=node.actionTargetPageId;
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
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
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


  List<Map<String,dynamic>> _eventBlocks(_Node node,String eventName)=>node.events.putIfAbsent(eventName,()=> <Map<String,dynamic>>[]);

  List<Map<String,dynamic>> _mutableEventList(Map<String,dynamic> owner,String key) {
    final raw=owner[key];
    if(raw is List<Map<String,dynamic>>)return raw;
    final converted=raw is List
        ? raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
        : <Map<String,dynamic>>[];
    owner[key]=converted;
    return converted;
  }

  Future<Map<String,dynamic>?> _configureVisualCondition() async {
    final kind=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('بناء شرط مرئي'),
      children:const [
        ('expression','تعبير منطقي مباشر'),
        ('compare','مقارنة قيمتين'),
        ('logical','شرط مركب AND / OR'),
        ('literal','قيمة True / False'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||kind==null)return null;
    if(kind=='literal'){
      final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('قيمة الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false')),
        ],
      ));
      if(!mounted||value==null)return null;
      return {'kind':'literal','value':value};
    }
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'التالي');
    if(kind=='expression'){
      final value=await ask('التعبير المنطقي','isLoggedIn','تعبير Dart يُرجع bool');
      if(!mounted||value==null||value.trim().isEmpty)return null;
      return {'kind':'expression','value':value};
    }
    final left=await ask('الطرف الأول',kind=='compare'?'counter':'isLoggedIn','تعبير Dart');
    if(!mounted||left==null||left.trim().isEmpty)return null;
    final operators=kind=='compare'?const ['==','!=','>','<','>=','<=']:const ['&&','||'];
    final selectedOperator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(kind=='compare'?'عامل المقارنة':'العامل المنطقي'),
      children:operators.map((value)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value))).toList(),
    ));
    if(!mounted||selectedOperator==null)return null;
    final right=await ask('الطرف الثاني',kind=='compare'?'0':'hasPermission','تعبير Dart');
    if(!mounted||right==null||right.trim().isEmpty)return null;
    return {'kind':kind,'left':left,'operator':selectedOperator,'right':right};
  }

  bool _isValidVisualCondition(dynamic raw) {
    if(raw is String)return raw.trim().isNotEmpty;
    if(raw is! Map)return false;
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']) {
      case 'literal':
        return condition['value'] is bool;
      case 'expression':
        return condition['value']?.toString().trim().isNotEmpty??false;
      case 'compare':
        return (condition['left']?.toString().trim().isNotEmpty??false) &&
            const {'==','!=','>','<','>=','<='}.contains(condition['operator']) &&
            (condition['right']?.toString().trim().isNotEmpty??false);
      case 'logical':
        return (condition['left']?.toString().trim().isNotEmpty??false) &&
            const {'&&','||'}.contains(condition['operator']) &&
            (condition['right']?.toString().trim().isNotEmpty??false);
      default:
        return false;
    }
  }

  String _visualConditionExpression(dynamic raw) {
    if(raw is! Map)return raw?.toString()??'false';
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']){
      case 'literal':return condition['value']==true?'true':'false';
      case 'compare':return '(${condition['left']??'0'} ${condition['operator']??'=='} ${condition['right']??'0'})';
      case 'logical':return '(${condition['left']??'false'} ${condition['operator']=='||'?'||':'&&'} ${condition['right']??'false'})';
      case 'expression':return condition['value']?.toString()??'false';
      default:return 'false';
    }
  }

  Future<_Node?> _chooseVisualTargetNode(String eventType) async {
    final allowedKinds=eventType=='setText'?const {'heading','text','button','card','input'}:const {'heading','text','button','card'};
    final candidates=nodes.where((node)=>allowedKinds.contains(node.kind)).toList();
    if(candidates.isEmpty)return null;
    return showDialog<_Node>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('اختيار العنصر المستهدف'),
      children:candidates.map((node)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,node),
        child:Text('${node.kind} · ${node.text.isEmpty?'عنصر بلا نص':node.text} · #${node.id}',maxLines:1,overflow:TextOverflow.ellipsis),
      )).toList(),
    ));
  }

  Future<Map<String,dynamic>?> _configureVisualEventBlock(String type) async {
    final inputs=<String,dynamic>{};
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'متابعة');
    switch(type){
      case 'setText':
      case 'setColor':
        final targetNode=await _chooseVisualTargetNode(type);
        if(!mounted||targetNode==null)return null;
        if(type=='setText'){
          final value=await ask('تغيير نص العنصر',targetNode.text,'النص الجديد');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']="'${_dEsc(value)}'";
        }else{
          final value=await ask('تغيير لون النص','0xFF2563EB','لون ARGB بصيغة 0xFF2563EB');
          if(!mounted||value==null||value.trim().length!=10||!value.trim().startsWith('0x')||int.tryParse(value.trim().substring(2),radix:16)==null)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card','input'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'لون ARGB مثل 0xFF2563EB','expression',type=='setText'?targetNode.text:'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        if(type=='setColor'&&(value.trim().length!=10||!value.trim().startsWith('0x')||int.tryParse(value.trim().substring(2),radix:16)==null))return;
        updated['targetId']=targetNode.id;
        updated['expression']=type=='setText'?"'${_dEsc(value)}'":value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}if (mounted) await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}if (mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  if (mounted) setState(() {");
          out.writeln("${indent}    this.$name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}    _visualState['$name'] = this.$name;");
          out.writeln("${indent}  });");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          // Evaluate user expressions once; side effects must not run twice.
          out.writeln('${indent}this.$name = $expression;');
          out.writeln("${indent}_visualState['$name'] = this.$name;");
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          // Scope the generated counter to this block. Multiple sequential fixed
          // loops otherwise redeclare _visualIndex in the same callback.
          out.writeln('${indent}{');
          out.writeln("${indent}  for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(expression)){
          return 'لون العنصر يجب أن يكون بصيغة ARGB مثل 0xFF2563EB.';
        }
      }
      if (type == 'openUrl') {
        final parsedUrl = Uri.tryParse(inputs['url']?.toString() ?? '');
        if (parsedUrl == null || !const {'http','https'}.contains(parsedUrl.scheme) || parsedUrl.host.isEmpty) {
          return 'الرابط يجب أن يكون عنوان HTTP أو HTTPS صالحاً.';
        }
      }
      if (type == 'saveLocal' &&
          ((inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['expression']?.toString().trim().isEmpty ?? true))) {
        return 'الحفظ المحلي يحتاج مفتاحاً وقيمة.';
      }
      if (type == 'readLocal' &&
          (!_isValidVisualIdentifier(inputs['name']?.toString()) ||
           (inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['fallback']?.toString().trim().isEmpty ?? true))) {
        return 'القراءة المحلية تحتاج اسماً صالحاً ومفتاحاً وقيمة افتراضية.';
      }
      if ((type == 'setVariable' || type == 'readLocal') &&
          !_isValidVisualIdentifier(inputs['name']?.toString())) {
        return 'اسم المتغير غير صالح أو محجوز في Dart؛ استخدم اسماً فريداً صالحاً.';
      }
      if (type == 'navigate') {
        final destinationId=int.tryParse(inputs['pageId']?.toString()??'');
        if(destinationId==null||!_exportPages().any((page)=>page.id==destinationId)) {
          return 'كتلة التنقل تشير إلى شاشة غير موجودة؛ اختر شاشة محفوظة في المشروع.';
        }
      }
      if (type == 'setVariable' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'تعيين المتغير يحتاج قيمة أو تعبير Dart صالحاً.';
      }
      if ((type == 'forEach' &&
           !_isValidVisualIdentifier(inputs['item']?.toString())) ||
          (type == 'tryCatch' &&
           !_isValidVisualIdentifier(inputs['errorVariable']?.toString()))) {
        return 'اسم المتغير المحلي غير صالح أو محجوز في Dart.';
      }
      if (type == 'for' &&
          ((inputs['condition']?.toString().trim().isEmpty ?? true) ||
              (inputs['initializer']?.toString().trim().isEmpty ?? true) ||
              (inputs['update']?.toString().trim().isEmpty ?? true))) {
        return 'حلقة For تحتاج التهيئة والشرط والتحديث.';
      }
      if (type == 'while' &&
          (inputs['condition'] == null ||
              _visualConditionExpression(inputs['condition']).trim().isEmpty)) {
        return 'حلقة While تحتاج شرطاً صالحاً.';
      }
      if (type == 'forEach' &&
          (inputs['iterable']?.toString().trim().isEmpty ?? true)) {
        return 'حلقة ForEach تحتاج قائمة أو تعبير Iterable.';
      }
      if (type == 'loop') {
        final count = int.tryParse(inputs['count']?.toString() ?? '');
        if (count == null || count < 0 || count > 10000) {
          return 'عدد تكرارات الحلقة يجب أن يكون بين 0 و10000.';
        }
      }
      if (type == 'await' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة Await تحتاج تعبيراً قابلاً للانتظار.';
      }
      if (type == 'callFunction' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة استدعاء الدالة تحتاج تعبيراً صالحاً.';
      }
      final nestedDepth = loopDepth +
          (const {'for', 'while', 'forEach', 'loop'}.contains(type) ? 1 : 0);
      final childError = _validateEventTree(
        _mutableEventList(block, 'children'),
        loopDepth: nestedDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (childError != null) return childError;
      for (final branch in _mutableEventList(block, 'elseIf')) {
        if (branch['condition'] == null ||
            _visualConditionExpression(branch['condition']).trim().isEmpty) {
          return 'فرع Else If يحتاج شرطاً صالحاً.';
        }
        final error = _validateEventTree(
          _mutableEventList(branch, 'children'),
          loopDepth: loopDepth,
          eventName: eventName,
          targetNodes: targetNodes,
        );
        if (error != null) return error;
      }
      final elseError = _validateEventTree(
        _mutableEventList(block, 'elseBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (elseError != null) return elseError;
      final catchError = _validateEventTree(
        _mutableEventList(block, 'catchBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (catchError != null) return catchError;
    }
    return null;
  }

  String? _validateAllVisualEvents() {
    if(target!=0&&_exportPages().expand((page)=>page.nodes).any((node)=>node.events.values.any((blocks)=>blocks.isNotEmpty)))return 'توليد الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث.';
    const supportedEventNames={'onPressed','onChanged','onInit','onDispose'};
    for(final page in _exportPages()){
      for(final node in page.nodes){
        for(final entry in node.events.entries){
          if(!supportedEventNames.contains(entry.key)) {
            return 'الحدث "${entry.key}" غير مدعوم في مولّد Flutter؛ احتفظنا به وأوقفنا التصدير لتجنب فقدانه.';
          }
          if(entry.key=='onPressed'&&node.kind!='button')return 'حدث onPressed يحتاج إلى عنصر زر.';
          if(entry.key=='onChanged'&&node.kind!='input')return 'حدث onChanged يحتاج إلى حقل إدخال.';
          final error=_validateEventTree(entry.value,eventName:entry.key,targetNodes:page.nodes);
          if(error!=null)return 'العنصر ${node.id} · ${entry.key}: $error';
        }
      }
    }
    return null;
  }

  Future<void> _export() async {
    final eventError=_validateAllVisualEvents();
    if(eventError!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(eventError)));return;}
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
    final callback=widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
  }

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
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:items.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:items.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(items[i].$1,items[i].$2,items[i].$3),
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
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
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,events:_copyVisualEvents(node.events))..actionTargetPageId=node.actionTargetPageId;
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
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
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


  List<Map<String,dynamic>> _eventBlocks(_Node node,String eventName)=>node.events.putIfAbsent(eventName,()=> <Map<String,dynamic>>[]);

  List<Map<String,dynamic>> _mutableEventList(Map<String,dynamic> owner,String key) {
    final raw=owner[key];
    if(raw is List<Map<String,dynamic>>)return raw;
    final converted=raw is List
        ? raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
        : <Map<String,dynamic>>[];
    owner[key]=converted;
    return converted;
  }

  Future<Map<String,dynamic>?> _configureVisualCondition() async {
    final kind=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('بناء شرط مرئي'),
      children:const [
        ('expression','تعبير منطقي مباشر'),
        ('compare','مقارنة قيمتين'),
        ('logical','شرط مركب AND / OR'),
        ('literal','قيمة True / False'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||kind==null)return null;
    if(kind=='literal'){
      final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('قيمة الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false')),
        ],
      ));
      if(!mounted||value==null)return null;
      return {'kind':'literal','value':value};
    }
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'التالي');
    if(kind=='expression'){
      final value=await ask('التعبير المنطقي','isLoggedIn','تعبير Dart يُرجع bool');
      if(!mounted||value==null||value.trim().isEmpty)return null;
      return {'kind':'expression','value':value};
    }
    final left=await ask('الطرف الأول',kind=='compare'?'counter':'isLoggedIn','تعبير Dart');
    if(!mounted||left==null||left.trim().isEmpty)return null;
    final operators=kind=='compare'?const ['==','!=','>','<','>=','<=']:const ['&&','||'];
    final selectedOperator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(kind=='compare'?'عامل المقارنة':'العامل المنطقي'),
      children:operators.map((value)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value))).toList(),
    ));
    if(!mounted||selectedOperator==null)return null;
    final right=await ask('الطرف الثاني',kind=='compare'?'0':'hasPermission','تعبير Dart');
    if(!mounted||right==null||right.trim().isEmpty)return null;
    return {'kind':kind,'left':left,'operator':selectedOperator,'right':right};
  }

  String _visualConditionExpression(dynamic raw) {
    if(raw is! Map)return raw?.toString()??'false';
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']){
      case 'literal':return condition['value']==true?'true':'false';
      case 'compare':return '(${condition['left']??'0'} ${condition['operator']??'=='} ${condition['right']??'0'})';
      case 'logical':return '(${condition['left']??'false'} ${condition['operator']=='||'?'||':'&&'} ${condition['right']??'false'})';
      case 'expression':return condition['value']?.toString()??'false';
      default:return 'false';
    }
  }

  Future<_Node?> _chooseVisualTargetNode(String eventType) async {
    final allowedKinds=eventType=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
    final candidates=nodes.where((node)=>allowedKinds.contains(node.kind)).toList();
    if(candidates.isEmpty)return null;
    return showDialog<_Node>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('اختيار العنصر المستهدف'),
      children:candidates.map((node)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,node),
        child:Text('${node.kind} · ${node.text.isEmpty?'عنصر بلا نص':node.text} · #${node.id}',maxLines:1,overflow:TextOverflow.ellipsis),
      )).toList(),
    ));
  }

  Future<Map<String,dynamic>?> _configureVisualEventBlock(String type) async {
    final inputs=<String,dynamic>{};
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'متابعة');
    switch(type){
      case 'setText':
      case 'setColor':
        final targetNode=await _chooseVisualTargetNode(type);
        if(!mounted||targetNode==null)return null;
        if(type=='setText'){
          final value=await ask('تغيير نص العنصر',targetNode.text,'النص الجديد');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']="'${_dEsc(value)}'";
        }else{
          final value=await ask('تغيير لون النص','0xFF2563EB','تعبير لون Dart من نوع int');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'تعبير اللون','expression',type=='setText'?"'${_dEsc(targetNode.text)}'":'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['targetId']=targetNode.id;
        updated['expression']=value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(value.trim()))return;
        updated['targetId']=targetNode.id;
        updated['expression']=type=='setText'?"'${_dEsc(value)}'":value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(expression)){
          return 'لون العنصر يجب أن يكون بصيغة ARGB مثل 0xFF2563EB.';
        }
      }
      if (type == 'openUrl') {
        final parsedUrl = Uri.tryParse(inputs['url']?.toString() ?? '');
        if (parsedUrl == null || !const {'http','https'}.contains(parsedUrl.scheme) || parsedUrl.host.isEmpty) {
          return 'الرابط يجب أن يكون عنوان HTTP أو HTTPS صالحاً.';
        }
      }
      if (type == 'saveLocal' &&
          ((inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['expression']?.toString().trim().isEmpty ?? true))) {
        return 'الحفظ المحلي يحتاج مفتاحاً وقيمة.';
      }
      if (type == 'readLocal' &&
          (!_isValidVisualIdentifier(inputs['name']?.toString()) ||
           (inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['fallback']?.toString().trim().isEmpty ?? true))) {
        return 'القراءة المحلية تحتاج اسماً صالحاً ومفتاحاً وقيمة افتراضية.';
      }
      if ((type == 'setVariable' || type == 'readLocal') &&
          !_isValidVisualIdentifier(inputs['name']?.toString())) {
        return 'اسم المتغير غير صالح أو محجوز في Dart؛ استخدم اسماً فريداً صالحاً.';
      }
      if (type == 'navigate') {
        final destinationId=int.tryParse(inputs['pageId']?.toString()??'');
        if(destinationId==null||!_exportPages().any((page)=>page.id==destinationId)) {
          return 'كتلة التنقل تشير إلى شاشة غير موجودة؛ اختر شاشة محفوظة في المشروع.';
        }
      }
      if (type == 'setVariable' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'تعيين المتغير يحتاج قيمة أو تعبير Dart صالحاً.';
      }
      if ((type == 'forEach' &&
           !_isValidVisualIdentifier(inputs['item']?.toString())) ||
          (type == 'tryCatch' &&
           !_isValidVisualIdentifier(inputs['errorVariable']?.toString()))) {
        return 'اسم المتغير المحلي غير صالح أو محجوز في Dart.';
      }
      if (type == 'for' &&
          ((inputs['condition']?.toString().trim().isEmpty ?? true) ||
              (inputs['initializer']?.toString().trim().isEmpty ?? true) ||
              (inputs['update']?.toString().trim().isEmpty ?? true))) {
        return 'حلقة For تحتاج التهيئة والشرط والتحديث.';
      }
      if (type == 'while' &&
          (inputs['condition'] == null ||
              _visualConditionExpression(inputs['condition']).trim().isEmpty)) {
        return 'حلقة While تحتاج شرطاً صالحاً.';
      }
      if (type == 'forEach' &&
          (inputs['iterable']?.toString().trim().isEmpty ?? true)) {
        return 'حلقة ForEach تحتاج قائمة أو تعبير Iterable.';
      }
      if (type == 'loop') {
        final count = int.tryParse(inputs['count']?.toString() ?? '');
        if (count == null || count < 0 || count > 10000) {
          return 'عدد تكرارات الحلقة يجب أن يكون بين 0 و10000.';
        }
      }
      if (type == 'await' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة Await تحتاج تعبيراً قابلاً للانتظار.';
      }
      if (type == 'callFunction' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة استدعاء الدالة تحتاج تعبيراً صالحاً.';
      }
      final nestedDepth = loopDepth +
          (const {'for', 'while', 'forEach', 'loop'}.contains(type) ? 1 : 0);
      final childError = _validateEventTree(
        _mutableEventList(block, 'children'),
        loopDepth: nestedDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (childError != null) return childError;
      for (final branch in _mutableEventList(block, 'elseIf')) {
        if (branch['condition'] == null ||
            _visualConditionExpression(branch['condition']).trim().isEmpty) {
          return 'فرع Else If يحتاج شرطاً صالحاً.';
        }
        final error = _validateEventTree(
          _mutableEventList(branch, 'children'),
          loopDepth: loopDepth,
          eventName: eventName,
          targetNodes: targetNodes,
        );
        if (error != null) return error;
      }
      final elseError = _validateEventTree(
        _mutableEventList(block, 'elseBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (elseError != null) return elseError;
      final catchError = _validateEventTree(
        _mutableEventList(block, 'catchBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (catchError != null) return catchError;
    }
    return null;
  }

  String? _validateAllVisualEvents() {
    if(target!=0&&_exportPages().expand((page)=>page.nodes).any((node)=>node.events.values.any((blocks)=>blocks.isNotEmpty)))return 'توليد الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث.';
    const supportedEventNames={'onPressed','onChanged','onInit','onDispose'};
    for(final page in _exportPages()){
      for(final node in page.nodes){
        for(final entry in node.events.entries){
          if(!supportedEventNames.contains(entry.key)) {
            return 'الحدث "${entry.key}" غير مدعوم في مولّد Flutter؛ احتفظنا به وأوقفنا التصدير لتجنب فقدانه.';
          }
          if(entry.key=='onPressed'&&node.kind!='button')return 'حدث onPressed يحتاج إلى عنصر زر.';
          if(entry.key=='onChanged'&&node.kind!='input')return 'حدث onChanged يحتاج إلى حقل إدخال.';
          final error=_validateEventTree(entry.value,eventName:entry.key,targetNodes:page.nodes);
          if(error!=null)return 'العنصر ${node.id} · ${entry.key}: $error';
        }
      }
    }
    return null;
  }

  Future<void> _export() async {
    final eventError=_validateAllVisualEvents();
    if(eventError!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(eventError)));return;}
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
    final callback=widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
  }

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
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:items.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:items.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(items[i].$1,items[i].$2,items[i].$3),
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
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
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,events:_copyVisualEvents(node.events))..actionTargetPageId=node.actionTargetPageId;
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
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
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


  List<Map<String,dynamic>> _eventBlocks(_Node node,String eventName)=>node.events.putIfAbsent(eventName,()=> <Map<String,dynamic>>[]);

  List<Map<String,dynamic>> _mutableEventList(Map<String,dynamic> owner,String key) {
    final raw=owner[key];
    if(raw is List<Map<String,dynamic>>)return raw;
    final converted=raw is List
        ? raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
        : <Map<String,dynamic>>[];
    owner[key]=converted;
    return converted;
  }

  Future<Map<String,dynamic>?> _configureVisualCondition() async {
    final kind=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('بناء شرط مرئي'),
      children:const [
        ('expression','تعبير منطقي مباشر'),
        ('compare','مقارنة قيمتين'),
        ('logical','شرط مركب AND / OR'),
        ('literal','قيمة True / False'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||kind==null)return null;
    if(kind=='literal'){
      final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('قيمة الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false')),
        ],
      ));
      if(!mounted||value==null)return null;
      return {'kind':'literal','value':value};
    }
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'التالي');
    if(kind=='expression'){
      final value=await ask('التعبير المنطقي','isLoggedIn','تعبير Dart يُرجع bool');
      if(!mounted||value==null||value.trim().isEmpty)return null;
      return {'kind':'expression','value':value};
    }
    final left=await ask('الطرف الأول',kind=='compare'?'counter':'isLoggedIn','تعبير Dart');
    if(!mounted||left==null||left.trim().isEmpty)return null;
    final operators=kind=='compare'?const ['==','!=','>','<','>=','<=']:const ['&&','||'];
    final selectedOperator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(kind=='compare'?'عامل المقارنة':'العامل المنطقي'),
      children:operators.map((value)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value))).toList(),
    ));
    if(!mounted||selectedOperator==null)return null;
    final right=await ask('الطرف الثاني',kind=='compare'?'0':'hasPermission','تعبير Dart');
    if(!mounted||right==null||right.trim().isEmpty)return null;
    return {'kind':kind,'left':left,'operator':selectedOperator,'right':right};
  }

  String _visualConditionExpression(dynamic raw) {
    if(raw is! Map)return raw?.toString()??'false';
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']){
      case 'literal':return condition['value']==true?'true':'false';
      case 'compare':return '(${condition['left']??'0'} ${condition['operator']??'=='} ${condition['right']??'0'})';
      case 'logical':return '(${condition['left']??'false'} ${condition['operator']=='||'?'||':'&&'} ${condition['right']??'false'})';
      case 'expression':return condition['value']?.toString()??'false';
      default:return 'false';
    }
  }

  Future<_Node?> _chooseVisualTargetNode(String eventType) async {
    final allowedKinds=eventType=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
    final candidates=nodes.where((node)=>allowedKinds.contains(node.kind)).toList();
    if(candidates.isEmpty)return null;
    return showDialog<_Node>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('اختيار العنصر المستهدف'),
      children:candidates.map((node)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,node),
        child:Text('${node.kind} · ${node.text.isEmpty?'عنصر بلا نص':node.text} · #${node.id}',maxLines:1,overflow:TextOverflow.ellipsis),
      )).toList(),
    ));
  }

  Future<Map<String,dynamic>?> _configureVisualEventBlock(String type) async {
    final inputs=<String,dynamic>{};
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'متابعة');
    switch(type){
      case 'setText':
      case 'setColor':
        final targetNode=await _chooseVisualTargetNode(type);
        if(!mounted||targetNode==null)return null;
        if(type=='setText'){
          final value=await ask('تغيير نص العنصر',targetNode.text,'النص الجديد');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']="'${_dEsc(value)}'";
        }else{
          final value=await ask('تغيير لون النص','0xFF2563EB','تعبير لون Dart من نوع int');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'تعبير اللون','expression',type=='setText'?"'${_dEsc(targetNode.text)}'":'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['targetId']=targetNode.id;
        updated['expression']=value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(value.trim()))return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'لون ARGB مثل 0xFF2563EB','expression',type=='setText'?targetNode.text:'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        if(type=='setColor'&&(value.trim().length!=10||!value.trim().startsWith('0x')||int.tryParse(value.trim().substring(2),radix:16)==null))return;
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(expression)){
          return 'لون العنصر يجب أن يكون بصيغة ARGB مثل 0xFF2563EB.';
        }
      }
      if (type == 'openUrl') {
        final parsedUrl = Uri.tryParse(inputs['url']?.toString() ?? '');
        if (parsedUrl == null || !const {'http','https'}.contains(parsedUrl.scheme) || parsedUrl.host.isEmpty) {
          return 'الرابط يجب أن يكون عنوان HTTP أو HTTPS صالحاً.';
        }
      }
      if (type == 'saveLocal' &&
          ((inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['expression']?.toString().trim().isEmpty ?? true))) {
        return 'الحفظ المحلي يحتاج مفتاحاً وقيمة.';
      }
      if (type == 'readLocal' &&
          (!_isValidVisualIdentifier(inputs['name']?.toString()) ||
           (inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['fallback']?.toString().trim().isEmpty ?? true))) {
        return 'القراءة المحلية تحتاج اسماً صالحاً ومفتاحاً وقيمة افتراضية.';
      }
      if ((type == 'setVariable' || type == 'readLocal') &&
          !_isValidVisualIdentifier(inputs['name']?.toString())) {
        return 'اسم المتغير غير صالح أو محجوز في Dart؛ استخدم اسماً فريداً صالحاً.';
      }
      if (type == 'navigate') {
        final destinationId=int.tryParse(inputs['pageId']?.toString()??'');
        if(destinationId==null||!_exportPages().any((page)=>page.id==destinationId)) {
          return 'كتلة التنقل تشير إلى شاشة غير موجودة؛ اختر شاشة محفوظة في المشروع.';
        }
      }
      if (type == 'setVariable' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'تعيين المتغير يحتاج قيمة أو تعبير Dart صالحاً.';
      }
      if ((type == 'forEach' &&
           !_isValidVisualIdentifier(inputs['item']?.toString())) ||
          (type == 'tryCatch' &&
           !_isValidVisualIdentifier(inputs['errorVariable']?.toString()))) {
        return 'اسم المتغير المحلي غير صالح أو محجوز في Dart.';
      }
      if (type == 'for' &&
          ((inputs['condition']?.toString().trim().isEmpty ?? true) ||
              (inputs['initializer']?.toString().trim().isEmpty ?? true) ||
              (inputs['update']?.toString().trim().isEmpty ?? true))) {
        return 'حلقة For تحتاج التهيئة والشرط والتحديث.';
      }
      if (type == 'while' &&
          (inputs['condition'] == null ||
              _visualConditionExpression(inputs['condition']).trim().isEmpty)) {
        return 'حلقة While تحتاج شرطاً صالحاً.';
      }
      if (type == 'forEach' &&
          (inputs['iterable']?.toString().trim().isEmpty ?? true)) {
        return 'حلقة ForEach تحتاج قائمة أو تعبير Iterable.';
      }
      if (type == 'loop') {
        final count = int.tryParse(inputs['count']?.toString() ?? '');
        if (count == null || count < 0 || count > 10000) {
          return 'عدد تكرارات الحلقة يجب أن يكون بين 0 و10000.';
        }
      }
      if (type == 'await' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة Await تحتاج تعبيراً قابلاً للانتظار.';
      }
      if (type == 'callFunction' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة استدعاء الدالة تحتاج تعبيراً صالحاً.';
      }
      final nestedDepth = loopDepth +
          (const {'for', 'while', 'forEach', 'loop'}.contains(type) ? 1 : 0);
      final childError = _validateEventTree(
        _mutableEventList(block, 'children'),
        loopDepth: nestedDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (childError != null) return childError;
      for (final branch in _mutableEventList(block, 'elseIf')) {
        if (branch['condition'] == null ||
            _visualConditionExpression(branch['condition']).trim().isEmpty) {
          return 'فرع Else If يحتاج شرطاً صالحاً.';
        }
        final error = _validateEventTree(
          _mutableEventList(branch, 'children'),
          loopDepth: loopDepth,
          eventName: eventName,
          targetNodes: targetNodes,
        );
        if (error != null) return error;
      }
      final elseError = _validateEventTree(
        _mutableEventList(block, 'elseBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (elseError != null) return elseError;
      final catchError = _validateEventTree(
        _mutableEventList(block, 'catchBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (catchError != null) return catchError;
    }
    return null;
  }

  String? _validateAllVisualEvents() {
    if(target!=0&&_exportPages().expand((page)=>page.nodes).any((node)=>node.events.values.any((blocks)=>blocks.isNotEmpty)))return 'توليد الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث.';
    const supportedEventNames={'onPressed','onChanged','onInit','onDispose'};
    for(final page in _exportPages()){
      for(final node in page.nodes){
        for(final entry in node.events.entries){
          if(!supportedEventNames.contains(entry.key)) {
            return 'الحدث "${entry.key}" غير مدعوم في مولّد Flutter؛ احتفظنا به وأوقفنا التصدير لتجنب فقدانه.';
          }
          if(entry.key=='onPressed'&&node.kind!='button')return 'حدث onPressed يحتاج إلى عنصر زر.';
          if(entry.key=='onChanged'&&node.kind!='input')return 'حدث onChanged يحتاج إلى حقل إدخال.';
          final error=_validateEventTree(entry.value,eventName:entry.key,targetNodes:page.nodes);
          if(error!=null)return 'العنصر ${node.id} · ${entry.key}: $error';
        }
      }
    }
    return null;
  }

  Future<void> _export() async {
    final eventError=_validateAllVisualEvents();
    if(eventError!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(eventError)));return;}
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
    final callback=widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
  }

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
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:items.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:items.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(items[i].$1,items[i].$2,items[i].$3),
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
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
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,events:_copyVisualEvents(node.events))..actionTargetPageId=node.actionTargetPageId;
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
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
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


  List<Map<String,dynamic>> _eventBlocks(_Node node,String eventName)=>node.events.putIfAbsent(eventName,()=> <Map<String,dynamic>>[]);

  List<Map<String,dynamic>> _mutableEventList(Map<String,dynamic> owner,String key) {
    final raw=owner[key];
    if(raw is List<Map<String,dynamic>>)return raw;
    final converted=raw is List
        ? raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
        : <Map<String,dynamic>>[];
    owner[key]=converted;
    return converted;
  }

  Future<Map<String,dynamic>?> _configureVisualCondition() async {
    final kind=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('بناء شرط مرئي'),
      children:const [
        ('expression','تعبير منطقي مباشر'),
        ('compare','مقارنة قيمتين'),
        ('logical','شرط مركب AND / OR'),
        ('literal','قيمة True / False'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||kind==null)return null;
    if(kind=='literal'){
      final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('قيمة الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false')),
        ],
      ));
      if(!mounted||value==null)return null;
      return {'kind':'literal','value':value};
    }
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'التالي');
    if(kind=='expression'){
      final value=await ask('التعبير المنطقي','isLoggedIn','تعبير Dart يُرجع bool');
      if(!mounted||value==null||value.trim().isEmpty)return null;
      return {'kind':'expression','value':value};
    }
    final left=await ask('الطرف الأول',kind=='compare'?'counter':'isLoggedIn','تعبير Dart');
    if(!mounted||left==null||left.trim().isEmpty)return null;
    final operators=kind=='compare'?const ['==','!=','>','<','>=','<=']:const ['&&','||'];
    final selectedOperator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(kind=='compare'?'عامل المقارنة':'العامل المنطقي'),
      children:operators.map((value)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value))).toList(),
    ));
    if(!mounted||selectedOperator==null)return null;
    final right=await ask('الطرف الثاني',kind=='compare'?'0':'hasPermission','تعبير Dart');
    if(!mounted||right==null||right.trim().isEmpty)return null;
    return {'kind':kind,'left':left,'operator':selectedOperator,'right':right};
  }

  String _visualConditionExpression(dynamic raw) {
    if(raw is! Map)return raw?.toString()??'false';
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']){
      case 'literal':return condition['value']==true?'true':'false';
      case 'compare':return '(${condition['left']??'0'} ${condition['operator']??'=='} ${condition['right']??'0'})';
      case 'logical':return '(${condition['left']??'false'} ${condition['operator']=='||'?'||':'&&'} ${condition['right']??'false'})';
      case 'expression':return condition['value']?.toString()??'false';
      default:return 'false';
    }
  }

  Future<_Node?> _chooseVisualTargetNode(String eventType) async {
    final allowedKinds=eventType=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
    final candidates=nodes.where((node)=>allowedKinds.contains(node.kind)).toList();
    if(candidates.isEmpty)return null;
    return showDialog<_Node>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('اختيار العنصر المستهدف'),
      children:candidates.map((node)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,node),
        child:Text('${node.kind} · ${node.text.isEmpty?'عنصر بلا نص':node.text} · #${node.id}',maxLines:1,overflow:TextOverflow.ellipsis),
      )).toList(),
    ));
  }

  Future<Map<String,dynamic>?> _configureVisualEventBlock(String type) async {
    final inputs=<String,dynamic>{};
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'متابعة');
    switch(type){
      case 'setText':
      case 'setColor':
        final targetNode=await _chooseVisualTargetNode(type);
        if(!mounted||targetNode==null)return null;
        if(type=='setText'){
          final value=await ask('تغيير نص العنصر',targetNode.text,'النص الجديد');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']="'${_dEsc(value)}'";
        }else{
          final value=await ask('تغيير لون النص','0xFF2563EB','تعبير لون Dart من نوع int');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'تعبير اللون','expression',type=='setText'?"'${_dEsc(targetNode.text)}'":'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['targetId']=targetNode.id;
        updated['expression']=value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(value.trim()))return;
        updated['targetId']=targetNode.id;
        updated['expression']=type=='setText'?"'${_dEsc(value)}'":value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
).hasMatch(expression)){
          return 'لون العنصر يجب أن يكون بصيغة ARGB مثل 0xFF2563EB.';
        }
      }
      if (type == 'openUrl') {
        final parsedUrl = Uri.tryParse(inputs['url']?.toString() ?? '');
        if (parsedUrl == null || !const {'http','https'}.contains(parsedUrl.scheme) || parsedUrl.host.isEmpty) {
          return 'الرابط يجب أن يكون عنوان HTTP أو HTTPS صالحاً.';
        }
      }
      if (type == 'saveLocal' &&
          ((inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['expression']?.toString().trim().isEmpty ?? true))) {
        return 'الحفظ المحلي يحتاج مفتاحاً وقيمة.';
      }
      if (type == 'readLocal' &&
          (!_isValidVisualIdentifier(inputs['name']?.toString()) ||
           (inputs['key']?.toString().trim().isEmpty ?? true) ||
           (inputs['fallback']?.toString().trim().isEmpty ?? true))) {
        return 'القراءة المحلية تحتاج اسماً صالحاً ومفتاحاً وقيمة افتراضية.';
      }
      if ((type == 'setVariable' || type == 'readLocal') &&
          !_isValidVisualIdentifier(inputs['name']?.toString())) {
        return 'اسم المتغير غير صالح أو محجوز في Dart؛ استخدم اسماً فريداً صالحاً.';
      }
      if (type == 'navigate') {
        final destinationId=int.tryParse(inputs['pageId']?.toString()??'');
        if(destinationId==null||!_exportPages().any((page)=>page.id==destinationId)) {
          return 'كتلة التنقل تشير إلى شاشة غير موجودة؛ اختر شاشة محفوظة في المشروع.';
        }
      }
      if (type == 'setVariable' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'تعيين المتغير يحتاج قيمة أو تعبير Dart صالحاً.';
      }
      if ((type == 'forEach' &&
           !_isValidVisualIdentifier(inputs['item']?.toString())) ||
          (type == 'tryCatch' &&
           !_isValidVisualIdentifier(inputs['errorVariable']?.toString()))) {
        return 'اسم المتغير المحلي غير صالح أو محجوز في Dart.';
      }
      if (type == 'for' &&
          ((inputs['condition']?.toString().trim().isEmpty ?? true) ||
              (inputs['initializer']?.toString().trim().isEmpty ?? true) ||
              (inputs['update']?.toString().trim().isEmpty ?? true))) {
        return 'حلقة For تحتاج التهيئة والشرط والتحديث.';
      }
      if (type == 'while' &&
          (inputs['condition'] == null ||
              _visualConditionExpression(inputs['condition']).trim().isEmpty)) {
        return 'حلقة While تحتاج شرطاً صالحاً.';
      }
      if (type == 'forEach' &&
          (inputs['iterable']?.toString().trim().isEmpty ?? true)) {
        return 'حلقة ForEach تحتاج قائمة أو تعبير Iterable.';
      }
      if (type == 'loop') {
        final count = int.tryParse(inputs['count']?.toString() ?? '');
        if (count == null || count < 0 || count > 10000) {
          return 'عدد تكرارات الحلقة يجب أن يكون بين 0 و10000.';
        }
      }
      if (type == 'await' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة Await تحتاج تعبيراً قابلاً للانتظار.';
      }
      if (type == 'callFunction' &&
          (inputs['expression']?.toString().trim().isEmpty ?? true)) {
        return 'كتلة استدعاء الدالة تحتاج تعبيراً صالحاً.';
      }
      final nestedDepth = loopDepth +
          (const {'for', 'while', 'forEach', 'loop'}.contains(type) ? 1 : 0);
      final childError = _validateEventTree(
        _mutableEventList(block, 'children'),
        loopDepth: nestedDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (childError != null) return childError;
      for (final branch in _mutableEventList(block, 'elseIf')) {
        if (branch['condition'] == null ||
            _visualConditionExpression(branch['condition']).trim().isEmpty) {
          return 'فرع Else If يحتاج شرطاً صالحاً.';
        }
        final error = _validateEventTree(
          _mutableEventList(branch, 'children'),
          loopDepth: loopDepth,
          eventName: eventName,
          targetNodes: targetNodes,
        );
        if (error != null) return error;
      }
      final elseError = _validateEventTree(
        _mutableEventList(block, 'elseBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (elseError != null) return elseError;
      final catchError = _validateEventTree(
        _mutableEventList(block, 'catchBlocks'),
        loopDepth: loopDepth,
        eventName: eventName,
        targetNodes: targetNodes,
      );
      if (catchError != null) return catchError;
    }
    return null;
  }

  String? _validateAllVisualEvents() {
    if(target!=0&&_exportPages().expand((page)=>page.nodes).any((node)=>node.events.values.any((blocks)=>blocks.isNotEmpty)))return 'توليد الأحداث المرئية متاح حالياً لمشاريع Flutter فقط؛ اختر Flutter حتى لا تفقد منطق الأحداث.';
    const supportedEventNames={'onPressed','onChanged','onInit','onDispose'};
    for(final page in _exportPages()){
      for(final node in page.nodes){
        for(final entry in node.events.entries){
          if(!supportedEventNames.contains(entry.key)) {
            return 'الحدث "${entry.key}" غير مدعوم في مولّد Flutter؛ احتفظنا به وأوقفنا التصدير لتجنب فقدانه.';
          }
          if(entry.key=='onPressed'&&node.kind!='button')return 'حدث onPressed يحتاج إلى عنصر زر.';
          if(entry.key=='onChanged'&&node.kind!='input')return 'حدث onChanged يحتاج إلى حقل إدخال.';
          final error=_validateEventTree(entry.value,eventName:entry.key,targetNodes:page.nodes);
          if(error!=null)return 'العنصر ${node.id} · ${entry.key}: $error';
        }
      }
    }
    return null;
  }

  Future<void> _export() async {
    final eventError=_validateAllVisualEvents();
    if(eventError!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(eventError)));return;}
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
    final callback=widget.onExport;
    if(callback!=null){callback(result);return;}
    if(mounted)Navigator.of(context).pop(result);
  }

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
  Widget _paletteItem(String kind,IconData icon,String label)=>LongPressDraggable<String>(data:kind,feedback:Material(color:Colors.transparent,child:Chip(avatar:Icon(icon),label:Text(label),backgroundColor:violet)),child:InkWell(onTap:()=>_add(kind),child:Container(width:132,padding:const EdgeInsets.symmetric(horizontal:9,vertical:10),decoration:BoxDecoration(color:const Color(0xFF24334A),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(icon,size:17,color:cyan),const SizedBox(width:7),Expanded(child:Text(label,style:const TextStyle(color:Colors.white,fontSize:11))),const Icon(Icons.add,color:Colors.white38,size:14)]))));
  Widget _palette({bool horizontal=false}){
    const items=<(String,IconData,String)>[
      ('heading',Icons.title,'عنوان'),('text',Icons.notes,'نص'),('button',Icons.smart_button,'زر'),
      ('image',Icons.image,'صورة'),('card',Icons.credit_card,'بطاقة'),('input',Icons.input,'حقل إدخال'),
      ('icon',Icons.star,'أيقونة'),('nav',Icons.view_week,'شريط تنقل'),('divider',Icons.horizontal_rule,'فاصل'),('spacer',Icons.space_bar,'مسافة'),
    ];
    if(horizontal){
      return _panel(
        SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:Row(children:items.map((e)=>Padding(
            padding:const EdgeInsetsDirectional.only(end:7),
            child:_paletteItem(e.$1,e.$2,e.$3),
          )).toList()),
        ),
        padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
      );
    }
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('العناصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Expanded(child:ListView.separated(
        itemCount:items.length,
        separatorBuilder:(_,__)=>const SizedBox(height:7),
        itemBuilder:(_,i)=>_paletteItem(items[i].$1,items[i].$2,items[i].$3),
      )),
      const SizedBox(height:7),
      const Text('اضغط للإضافة أو اسحب إلى المعاينة',style:TextStyle(color:Colors.white54,fontSize:9)),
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
    final copies=source.map((node){
      final copy=_Node(nextId++,node.kind,node.text,color:node.color,background:node.background,size:node.size,padding:node.padding,radius:node.radius,height:node.height,width:node.width,spacing:node.spacing,alignment:node.alignment,fontFamily:node.fontFamily,events:_copyVisualEvents(node.events))..actionTargetPageId=node.actionTargetPageId;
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
  }

  Widget _previewNode(_Node n,{required int index}){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.6,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial']));break;
      case 'button':child=FilledButton(onPressed:(){if(n.actionTargetPageId!=null){_openPage(n.actionTargetPageId!);}},style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?160:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(decoration:BoxDecoration(color:Color(n.background),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily,fontFamilyFallback:const ['Noto Sans Arabic','Noto Naskh Arabic','Tahoma','Arial'])));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(8),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:n.text.split('|').asMap().entries.map((entry)=>TextButton(onPressed:entry.key<pages.length?()=>_openPage(pages[entry.key].id):null,child:Text(entry.value,style:const TextStyle(fontSize:14,color:Color(0xFF334155))))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(key:ValueKey('visual_builder_canvas_node_${n.id}'),onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:EdgeInsets.symmetric(vertical:n.spacing),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:Align(alignment:switch(n.alignment){'start'=>AlignmentDirectional.centerStart,'center'=>AlignmentDirectional.center,'end'=>AlignmentDirectional.centerEnd,_=>AlignmentDirectional.center},child:SizedBox(width:n.width>0?n.width:n.alignment=='stretch'?double.infinity:null,height:n.height>0?n.height:null,child:child)))),ReorderableDragStartListener(
      index:index,
      child:Tooltip(
        message:'اسحب لإعادة الترتيب',
        child:Icon(Icons.drag_indicator,color:active?violet:Colors.white54,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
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


  List<Map<String,dynamic>> _eventBlocks(_Node node,String eventName)=>node.events.putIfAbsent(eventName,()=> <Map<String,dynamic>>[]);

  List<Map<String,dynamic>> _mutableEventList(Map<String,dynamic> owner,String key) {
    final raw=owner[key];
    if(raw is List<Map<String,dynamic>>)return raw;
    final converted=raw is List
        ? raw.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()
        : <Map<String,dynamic>>[];
    owner[key]=converted;
    return converted;
  }

  Future<Map<String,dynamic>?> _configureVisualCondition() async {
    final kind=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('بناء شرط مرئي'),
      children:const [
        ('expression','تعبير منطقي مباشر'),
        ('compare','مقارنة قيمتين'),
        ('logical','شرط مركب AND / OR'),
        ('literal','قيمة True / False'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||kind==null)return null;
    if(kind=='literal'){
      final value=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('قيمة الشرط'),
        children:[
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('صحيح · true')),
          SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('خطأ · false')),
        ],
      ));
      if(!mounted||value==null)return null;
      return {'kind':'literal','value':value};
    }
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'التالي');
    if(kind=='expression'){
      final value=await ask('التعبير المنطقي','isLoggedIn','تعبير Dart يُرجع bool');
      if(!mounted||value==null||value.trim().isEmpty)return null;
      return {'kind':'expression','value':value};
    }
    final left=await ask('الطرف الأول',kind=='compare'?'counter':'isLoggedIn','تعبير Dart');
    if(!mounted||left==null||left.trim().isEmpty)return null;
    final operators=kind=='compare'?const ['==','!=','>','<','>=','<=']:const ['&&','||'];
    final selectedOperator=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(kind=='compare'?'عامل المقارنة':'العامل المنطقي'),
      children:operators.map((value)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,value),child:Text(value))).toList(),
    ));
    if(!mounted||selectedOperator==null)return null;
    final right=await ask('الطرف الثاني',kind=='compare'?'0':'hasPermission','تعبير Dart');
    if(!mounted||right==null||right.trim().isEmpty)return null;
    return {'kind':kind,'left':left,'operator':selectedOperator,'right':right};
  }

  String _visualConditionExpression(dynamic raw) {
    if(raw is! Map)return raw?.toString()??'false';
    final condition=Map<String,dynamic>.from(raw);
    switch(condition['kind']){
      case 'literal':return condition['value']==true?'true':'false';
      case 'compare':return '(${condition['left']??'0'} ${condition['operator']??'=='} ${condition['right']??'0'})';
      case 'logical':return '(${condition['left']??'false'} ${condition['operator']=='||'?'||':'&&'} ${condition['right']??'false'})';
      case 'expression':return condition['value']?.toString()??'false';
      default:return 'false';
    }
  }

  Future<_Node?> _chooseVisualTargetNode(String eventType) async {
    final allowedKinds=eventType=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
    final candidates=nodes.where((node)=>allowedKinds.contains(node.kind)).toList();
    if(candidates.isEmpty)return null;
    return showDialog<_Node>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('اختيار العنصر المستهدف'),
      children:candidates.map((node)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,node),
        child:Text('${node.kind} · ${node.text.isEmpty?'عنصر بلا نص':node.text} · #${node.id}',maxLines:1,overflow:TextOverflow.ellipsis),
      )).toList(),
    ));
  }

  Future<Map<String,dynamic>?> _configureVisualEventBlock(String type) async {
    final inputs=<String,dynamic>{};
    Future<String?> ask(String title,String initial,String label)=>_requestText(title:title,initialValue:initial,label:label,confirmLabel:'متابعة');
    switch(type){
      case 'setText':
      case 'setColor':
        final targetNode=await _chooseVisualTargetNode(type);
        if(!mounted||targetNode==null)return null;
        if(type=='setText'){
          final value=await ask('تغيير نص العنصر',targetNode.text,'النص الجديد');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']="'${_dEsc(value)}'";
        }else{
          final value=await ask('تغيير لون النص','0xFF2563EB','تعبير لون Dart من نوع int');
          if(!mounted||value==null||value.trim().isEmpty)return null;
          inputs['targetId']=targetNode.id;
          inputs['expression']=value.trim();
        }
        break;
      case 'showMessage':
        final message=await ask('رسالة مرئية','تم تنفيذ الإجراء','نص الرسالة');
        if(!mounted||message==null)return null;
        inputs['message']=message;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','تنبيه','العنوان');
        if(!mounted||title==null||title.trim().isEmpty)return null;
        final message=await ask('محتوى مربع الحوار','يرجى مراجعة البيانات.','الرسالة');
        if(!mounted||message==null||message.trim().isEmpty)return null;
        final buttonLabel=await ask('نص زر الإغلاق','موافق','نص الزر');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return null;
        inputs['title']=title;
        inputs['message']=message;
        inputs['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','https://example.com','رابط HTTPS');
        if(!mounted||url==null||url.trim().isEmpty)return null;
        inputs['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','user_name','مفتاح فريد');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final expression=await ask('القيمة المراد حفظها',"'Bisho'",'تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['key']=key.trim();
        inputs['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','savedValue','اسم متغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final key=await ask('مفتاح التخزين','user_name','المفتاح نفسه المستخدم عند الحفظ');
        if(!mounted||key==null||key.trim().isEmpty)return null;
        final fallback=await ask('القيمة الافتراضية','null','تعبير Dart عند عدم وجود قيمة');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['key']=key.trim();
        inputs['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return null;
        inputs['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','counter','اسم المتغير');
        if(!mounted||name==null||name.trim().isEmpty)return null;
        final expression=await ask('قيمة المتغير','0','تعبير Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['name']=name.trim();
        inputs['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return null;
        inputs['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','var i = 0','تعريف المتغير');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return null;
        final condition=await ask('شرط حلقة For','i < 10','شرط الاستمرار');
        if(!mounted||condition==null||condition.trim().isEmpty)return null;
        final update=await ask('تحديث حلقة For','i++','تعبير التحديث');
        if(!mounted||update==null||update.trim().isEmpty)return null;
        inputs['initializer']=initializer;
        inputs['condition']=condition;
        inputs['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','اسم المتغير');
        if(!mounted||item==null||item.trim().isEmpty)return null;
        final iterable=await ask('القائمة','items','تعبير Iterable');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return null;
        inputs['item']=item.trim();
        inputs['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','3','عدد صحيح من 0 إلى 10000');
        if(!mounted||raw==null)return null;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return null;
        inputs['count']=count;
        break;
      case 'await':
        final expression=await ask('تعبير Async','Future<void>.delayed(const Duration(milliseconds: 300))','تعبير Dart قابل للانتظار');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'callFunction':
        final expression=await ask('استدعاء دالة','refreshData()','استدعاء Dart');
        if(!mounted||expression==null||expression.trim().isEmpty)return null;
        inputs['expression']=expression;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','error','اسم متغير الخطأ');
        if(!mounted||variable==null||variable.trim().isEmpty)return null;
        inputs['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        break;
      default:
        return null;
    }
    final id='event-${DateTime.now().microsecondsSinceEpoch}';
    final block=<String,dynamic>{'id':id,'type':type,'inputs':inputs};
    if(const {'ifElse','while','for','forEach','loop','tryCatch'}.contains(type)){
      block['children']=<Map<String,dynamic>>[];
      if(type=='ifElse'){
        block['elseIf']=<Map<String,dynamic>>[];
        block['elseBlocks']=<Map<String,dynamic>>[];
      }
      if(type=='tryCatch')block['catchBlocks']=<Map<String,dynamic>>[];
    }
    return block;
  }

  Future<void> _addVisualEventBlock(_Node node,String eventName,{List<Map<String,dynamic>>? into}) async {
    final type=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('إضافة كتلة منطقية'),
      children:const [
        ('showMessage','عرض رسالة'),('setText','تغيير نص عنصر'),('setColor','تغيير لون نص عنصر'),('showDialog','عرض مربع حوار'),('openUrl','فتح رابط'),('navigate','الانتقال إلى شاشة'),('saveLocal','حفظ محلي'),('readLocal','قراءة محلية'),('setVariable','تعيين متغير'),('ifElse','If / Else'),('for','حلقة For'),('while','حلقة While'),('forEach','حلقة ForEach'),('loop','تكرار بعدد محدد'),('await','انتظار Async / Await'),('tryCatch','معالجة الأخطاء Try / Catch'),('callFunction','استدعاء دالة'),('break','إيقاف الحلقة Break'),('continue','تخطي التكرار Continue'),
      ].map((item)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,item.$1),child:Text(item.$2))).toList(),
    ));
    if(!mounted||type==null)return;
    final block=await _configureVisualEventBlock(type);
    if(!mounted||block==null)return;
    _snapshot();
    final destination=into??_eventBlocks(node,eventName);
    destination.add(block);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editVisualEventBlock(Map<String,dynamic> block) async {
    final type=block['type']?.toString()??'';
    final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
    Future<String?> ask(String title,String key,String fallback)=>_requestText(
      title:title,initialValue:inputs[key]?.toString()??fallback,label:title,confirmLabel:'حفظ التعديل',
    );
    final updated=Map<String,dynamic>.from(inputs);
    switch(type){
      case 'setText':
      case 'setColor':
        final targetId=int.tryParse(inputs['targetId']?.toString()??'');
        final targetKinds=type=='setText'?const {'heading','text','button','card'}:const {'heading','text','button','card'};
        _Node? targetNode;
        for(final candidate in nodes){if(candidate.id==targetId&&targetKinds.contains(candidate.kind)){targetNode=candidate;break;}}
        if(targetNode==null)return;
        final value=await ask(type=='setText'?'النص الجديد':'تعبير اللون','expression',type=='setText'?"'${_dEsc(targetNode.text)}'":'0xFF2563EB');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['targetId']=targetNode.id;
        updated['expression']=value.trim();
        break;
      case 'showMessage':
        final value=await ask('نص الرسالة','message','تم تنفيذ الإجراء');
        if(!mounted||value==null)return;
        updated['message']=value;
        break;
      case 'showDialog':
        final title=await ask('عنوان مربع الحوار','title','تنبيه');
        if(!mounted||title==null||title.trim().isEmpty)return;
        final message=await ask('محتوى مربع الحوار','message','يرجى مراجعة البيانات.');
        if(!mounted||message==null||message.trim().isEmpty)return;
        final buttonLabel=await ask('نص زر الإغلاق','buttonLabel','موافق');
        if(!mounted||buttonLabel==null||buttonLabel.trim().isEmpty)return;
        updated['title']=title;
        updated['message']=message;
        updated['buttonLabel']=buttonLabel;
        break;
      case 'openUrl':
        final url=await ask('فتح رابط','url','https://example.com');
        if(!mounted||url==null||url.trim().isEmpty)return;
        updated['url']=url.trim();
        break;
      case 'saveLocal':
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final expression=await ask('القيمة المراد حفظها','expression',"'Bisho'");
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['key']=key.trim();
        updated['expression']=expression;
        break;
      case 'readLocal':
        final name=await ask('اسم متغير النتيجة','name','savedValue');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final key=await ask('مفتاح التخزين','key','user_name');
        if(!mounted||key==null||key.trim().isEmpty)return;
        final fallback=await ask('القيمة الافتراضية','fallback','null');
        if(!mounted||fallback==null||fallback.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['key']=key.trim();
        updated['fallback']=fallback;
        break;
      case 'navigate':
        final destination=await showDialog<int>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('اختيار الشاشة للانتقال'),
          children:pages.map((page)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,page.id),child:Text(page.title))).toList(),
        ));
        if(!mounted||destination==null)return;
        updated['pageId']=destination;
        break;
      case 'setVariable':
        final name=await ask('اسم المتغير','name','counter');
        if(!mounted||name==null||name.trim().isEmpty)return;
        final expression=await ask('قيمة المتغير','expression','0');
        if(!mounted||expression==null||expression.trim().isEmpty)return;
        updated['name']=name.trim();
        updated['expression']=expression;
        break;
      case 'ifElse':
      case 'while':
        final condition=await _configureVisualCondition();
        if(!mounted||condition==null)return;
        updated['condition']=condition;
        break;
      case 'for':
        final initializer=await ask('تهيئة حلقة For','initializer','var i = 0');
        if(!mounted||initializer==null||initializer.trim().isEmpty)return;
        final condition=await ask('شرط حلقة For','condition','i < 10');
        if(!mounted||condition==null||condition.trim().isEmpty)return;
        final update=await ask('تحديث حلقة For','update','i++');
        if(!mounted||update==null||update.trim().isEmpty)return;
        updated['initializer']=initializer;
        updated['condition']=condition;
        updated['update']=update;
        break;
      case 'forEach':
        final item=await ask('متغير العنصر','item','item');
        if(!mounted||item==null||item.trim().isEmpty)return;
        final iterable=await ask('القائمة','iterable','items');
        if(!mounted||iterable==null||iterable.trim().isEmpty)return;
        updated['item']=item.trim();
        updated['iterable']=iterable;
        break;
      case 'loop':
        final raw=await ask('عدد التكرارات','count','3');
        if(!mounted||raw==null)return;
        final count=int.tryParse(raw);
        if(count==null||count<0||count>10000)return;
        updated['count']=count;
        break;
      case 'await':
      case 'callFunction':
        final value=await ask(type=='await'?'تعبير Async':'استدعاء الدالة','expression',type=='await'?'Future<void>.value()':'refreshData()');
        if(!mounted||value==null||value.trim().isEmpty)return;
        updated['expression']=value;
        break;
      case 'tryCatch':
        final variable=await ask('متغير الخطأ','errorVariable','error');
        if(!mounted||variable==null||variable.trim().isEmpty)return;
        updated['errorVariable']=variable.trim();
        break;
      case 'break':
      case 'continue':
        return;
      default:
        return;
    }
    _snapshot();
    block['inputs']=updated;
    _syncActivePage();
    setState((){});
  }

  void _moveVisualEventBlock(List<Map<String,dynamic>> blocks,int index,int delta) {
    final next=index+delta;
    if(index<0||index>=blocks.length||next<0||next>=blocks.length)return;
    _snapshot();
    final moving=blocks.removeAt(index);
    blocks.insert(next,moving);
    _syncActivePage();
    setState((){});
  }

  Future<void> _editElseIfBranch(Map<String,dynamic> branch) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    branch['condition']=condition;
    _syncActivePage();
    setState((){});
  }

  void _removeElseIfBranch(Map<String,dynamic> parent,int index) {
    final branches=_mutableEventList(parent,'elseIf');
    if(index<0||index>=branches.length)return;
    _snapshot();
    branches.removeAt(index);
    _syncActivePage();
    setState((){});
  }

  Future<void> _addElseIfBranch(Map<String,dynamic> parent) async {
    final condition=await _configureVisualCondition();
    if(!mounted||condition==null)return;
    _snapshot();
    final branches=(parent['elseIf'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
    branches.add({'id':'elseif-${DateTime.now().microsecondsSinceEpoch}','condition':condition,'children':<Map<String,dynamic>>[]});
    parent['elseIf']=branches;
    _syncActivePage();
    setState((){});
  }

  Widget _nestedEventList(_Node node,String eventName,List<Map<String,dynamic>> blocks,{required int depth}) {
    if(blocks.isEmpty)return Padding(padding:EdgeInsetsDirectional.only(start:depth*10.0),child:const Text('لا توجد كتل داخل هذا الفرع بعد',style:TextStyle(color:Colors.white38,fontSize:10)));
    return Column(children:[
      for(var i=0;i<blocks.length;i++)
        Builder(builder:(context){
          final block=blocks[i];
          final type=block['type']?.toString()??'unknown';
          final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
          final title=switch(type){
            'showMessage'=>'رسالة: ${inputs['message']??''}',
            'showDialog'=>'مربع حوار: ${inputs['title']??''}',
            'openUrl'=>'فتح رابط: ${inputs['url']??''}',
            'navigate'=>'انتقال إلى: ${pages.where((page)=>page.id==int.tryParse(inputs['pageId']?.toString()??'')).map((page)=>page.title).join()}',
            'saveLocal'=>'حفظ محلي: ${inputs['key']??''}',
            'readLocal'=>'قراءة محلية: ${inputs['name']??''}',
            'setVariable'=>'متغير ${inputs['name']??''} = ${inputs['expression']??''}',
            'ifElse'=>'شرط If / Else',
            'for'=>'حلقة For',
            'while'=>'حلقة While',
            'forEach'=>'حلقة ForEach',
            'loop'=>'تكرار × ${inputs['count']??0}',
            'await'=>'انتظار: ${inputs['expression']??''}',
            'tryCatch'=>'معالجة الأخطاء',
            'callFunction'=>'دالة: ${inputs['expression']??''}',
            _=>type,
          };
          final children=_mutableEventList(block,'children');
          final nested=<Widget>[];
          if(const {'ifElse','for','while','forEach','loop','tryCatch'}.contains(type)){
            nested.add(Row(children:[
              Expanded(child:Text('داخل ${type.toUpperCase()}',style:const TextStyle(color:cyan,fontSize:10))),
              IconButton(tooltip:'إضافة كتلة داخل الفرع',onPressed:()=>_addVisualEventBlock(node,eventName,into:children),icon:const Icon(Icons.add_circle_outline,color:cyan,size:18)),
            ]));
            nested.add(_nestedEventList(node,eventName,children,depth:depth+1));
            if(type=='ifElse'){
              final elseIf=_mutableEventList(block,'elseIf');
              for(var branchIndex=0;branchIndex<elseIf.length;branchIndex++){
                final branch=elseIf[branchIndex];
                final branchChildren=_mutableEventList(branch,'children');
                nested.add(Row(children:[
                  Expanded(child:Text('Else If: ${_visualConditionExpression(branch['condition'])}',style:const TextStyle(color:Colors.orangeAccent,fontSize:10))),
                  IconButton(tooltip:'تحرير شرط Else If',onPressed:()=>_editElseIfBranch(branch),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
                  IconButton(tooltip:'حذف فرع Else If',onPressed:()=>_removeElseIfBranch(block,branchIndex),icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:16)),
                  IconButton(tooltip:'إضافة داخل Else If',onPressed:()=>_addVisualEventBlock(node,eventName,into:branchChildren),icon:const Icon(Icons.add,color:cyan,size:17)),
                ]));
                nested.add(_nestedEventList(node,eventName,branchChildren,depth:depth+1));
              }
              final elseBlocks=_mutableEventList(block,'elseBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Else · وإلا',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Else',onPressed:()=>_addVisualEventBlock(node,eventName,into:elseBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,elseBlocks,depth:depth+1));
              nested.add(TextButton.icon(onPressed:()=>_addElseIfBranch(block),icon:const Icon(Icons.alt_route,size:15),label:const Text('إضافة Else If')));
            }
            if(type=='tryCatch'){
              final catchBlocks=_mutableEventList(block,'catchBlocks');
              nested.add(Row(children:[
                const Expanded(child:Text('Catch · عند الخطأ',style:TextStyle(color:Colors.orangeAccent,fontSize:10))),
                IconButton(tooltip:'إضافة داخل Catch',onPressed:()=>_addVisualEventBlock(node,eventName,into:catchBlocks),icon:const Icon(Icons.add,color:cyan,size:17)),
              ]));
              nested.add(_nestedEventList(node,eventName,catchBlocks,depth:depth+1));
            }
          }
          return Card(color:const Color(0xFF1E2B40),margin:EdgeInsetsDirectional.only(start:depth*8.0,top:3,bottom:3),child:Padding(padding:const EdgeInsets.all(7),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              Expanded(child:Text(title,style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              IconButton(tooltip:'تحرير الكتلة',onPressed:()=>_editVisualEventBlock(block),icon:const Icon(Icons.edit_outlined,color:cyan,size:16)),
              IconButton(tooltip:'تحريك الكتلة للأعلى',onPressed:()=>_moveVisualEventBlock(blocks,i,-1),icon:const Icon(Icons.keyboard_arrow_up,color:Colors.white70,size:17)),
              IconButton(tooltip:'تحريك الكتلة للأسفل',onPressed:()=>_moveVisualEventBlock(blocks,i,1),icon:const Icon(Icons.keyboard_arrow_down,color:Colors.white70,size:17)),
              IconButton(tooltip:'حذف الكتلة',onPressed:(){_snapshot();blocks.removeAt(i);_syncActivePage();setState((){});},icon:const Icon(Icons.delete_outline,color:Colors.redAccent,size:17)),
            ]),
            if(inputs['condition']!=null)Text('الشرط: ${inputs['condition']}',style:const TextStyle(color:Colors.white54,fontSize:9)),
            ...nested,
          ])));
        }),
    ]);
  }

  Widget _visualEventsPanel(_Node node) {
    final availableEvents=node.kind=='button'
        ? const ['onPressed','onInit','onDispose']
        : node.kind=='input'
            ? const ['onChanged','onInit','onDispose']
            : const ['onInit','onDispose'];
    final activeEvent=availableEvents.contains(_activeVisualEventName)
        ? _activeVisualEventName
        : availableEvents.first;
    return ExpansionTile(
      key:ValueKey('visual_events_${node.id}'),
      initiallyExpanded:true,
      tilePadding:EdgeInsets.zero,
      collapsedIconColor:cyan,
      iconColor:cyan,
      title:const Text('الأحداث والبرمجة المرئية',style:TextStyle(color:cyan,fontSize:12,fontWeight:FontWeight.w800)),
      children:[
        DropdownButton<String>(
          key:ValueKey('visual_event_selector_${node.id}'),
          isExpanded:true,value:activeEvent,dropdownColor:panel,
          style:const TextStyle(color:Colors.white,fontSize:11),
          items:[
            if(node.kind=='button')const DropdownMenuItem(value:'onPressed',child:Text('عند الضغط onPressed')),
            if(node.kind=='input')const DropdownMenuItem(value:'onChanged',child:Text('عند التغيير onChanged')),
            const DropdownMenuItem(value:'onInit',child:Text('عند بدء الشاشة onInit')),
            const DropdownMenuItem(value:'onDispose',child:Text('عند إغلاق الشاشة onDispose')),
          ],
          onChanged:(value){if(value!=null)setState(()=>_activeVisualEventName=value);},
        ),
        Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton.icon(
          key:const ValueKey('visual_event_add_block'),
          onPressed:()=>_addVisualEventBlock(node,activeEvent),
          icon:const Icon(Icons.add,size:16),label:const Text('إضافة كتلة'),
        )),
        _nestedEventList(node,activeEvent,_eventBlocks(node,activeEvent),depth:0),
      ],
    );
  }

  String _flutterEventStatements(List<Map<String,dynamic>> blocks,{String indent='      '}) {
    final out=StringBuffer();
    for(final block in blocks){
      final type=block['type']?.toString()??'';
      final inputs=Map<String,dynamic>.from((block['inputs'] as Map?)??const {});
      final children=(block['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
      switch(type){
        case 'setText':
        case 'setColor':
          final targetId=int.parse(inputs['targetId'].toString());
          final key=type=='setText'?'visual_text_$targetId':'visual_color_$targetId';
          out.writeln("${indent}if (mounted) setState(() { _visualState['$key'] = ${inputs['expression']}; });");
          break;
        case 'showMessage':
          out.writeln("${indent}ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_dEsc(inputs['message']?.toString()??'')}')));");
          break;
        case 'showDialog':
          out.writeln("${indent}await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: Text('${_dEsc(inputs['title']?.toString()??'تنبيه')}'), content: Text('${_dEsc(inputs['message']?.toString()??'')}'), actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text('${_dEsc(inputs['buttonLabel']?.toString()??'موافق')}'))]));");
          break;
        case 'navigate':
          final destinationId=int.parse(inputs['pageId'].toString());
          out.writeln("${indent}await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VisualScreen$destinationId()));");
          break;
        case 'openUrl':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualUri = Uri.tryParse('${_dEsc(inputs['url']?.toString()??'')}');");
          out.writeln("${indent}  if (_visualUri != null) await launchUrl(_visualUri, mode: LaunchMode.externalApplication);");
          out.writeln('${indent}}');
          break;
        case 'saveLocal':
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  await _visualPrefs.setString('${_dEsc(inputs['key']?.toString()??'')}', (${inputs['expression']??'null'}).toString());");
          out.writeln('${indent}}');
          break;
        case 'readLocal':
          final name=inputs['name']?.toString()??'savedValue';
          out.writeln('${indent}{');
          out.writeln("${indent}  final _visualPrefs = await SharedPreferences.getInstance();");
          out.writeln("${indent}  $name = _visualPrefs.getString('${_dEsc(inputs['key']?.toString()??'')}') ?? (${inputs['fallback']??'null'});");
          out.writeln("${indent}  _visualState['$name'] = $name;");
          out.writeln('${indent}}');
          break;
        case 'setVariable':
          final name=inputs['name']?.toString()??'value';
          final expression=inputs['expression']?.toString()??'null';
          out.writeln("${indent}_visualState['$name'] = $expression;");
          out.writeln('${indent}$name = $expression;');
          break;
        case 'callFunction':
          out.writeln("${indent}${inputs['expression']??''};");
          break;
        case 'await':
          out.writeln("${indent}await ${inputs['expression']??'Future<void>.value()'};");
          break;
        case 'ifElse':
          final condition=_visualConditionExpression(inputs['condition']);
          out.writeln('${indent}if ($condition) {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          final branches=(block['elseIf'] as List?)?.whereType<Map>().toList()??<Map>[];
          for(final rawBranch in branches){
            final branch=Map<String,dynamic>.from(rawBranch);
            out.writeln("${indent}} else if (${_visualConditionExpression(branch['condition'])}) {");
            final branchChildren=(branch['children'] as List?)?.whereType<Map>().map((item)=>Map<String,dynamic>.from(item)).toList()??<Map<String,dynamic>>[];
            out.write(_flutterEventStatements(branchChildren,indent:'$indent  '));
          }
          final elseBlocks=_mutableEventList(block,'elseBlocks');
          if(elseBlocks.isNotEmpty){
            out.writeln('$indent} else {');
            out.write(_flutterEventStatements(elseBlocks,indent:'$indent  '));
          }
          out.writeln('$indent}');
          break;
        case 'for':
        case 'while':
        case 'forEach':
          final guardSuffix=(block['id']?.toString()??'loop').replaceAll(RegExp(r'[^A-Za-z0-9_]'),'_');
          final guardName='_visualLoopGuard_$guardSuffix';
          out.writeln('${indent}{');
          out.writeln('${indent}  var $guardName = 0;');
          if(type=='for') {
            out.writeln("${indent}  for (${inputs['initializer']??'var i = 0'}; ${inputs['condition']??'false'}; ${inputs['update']??'i++'}) {");
          } else if(type=='while') {
            out.writeln("${indent}  while (${_visualConditionExpression(inputs['condition'])}) {");
          } else {
            out.writeln("${indent}  for (final ${inputs['item']??'item'} in (${inputs['iterable']??'const []'})) {");
          }
          out.writeln("${indent}    if (++$guardName > 10000) { debugPrint('Visual loop safety limit reached'); break; }");
          out.write(_flutterEventStatements(children,indent:'$indent    '));
          out.writeln('${indent}  }');
          out.writeln('$indent}');
          break;
        case 'loop':
          out.writeln("${indent}for (var _visualIndex = 0; _visualIndex < ${inputs['count']??0}; _visualIndex++) {");
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln('$indent}');
          break;
        case 'break':
          out.writeln('${indent}break;');
          break;
        case 'continue':
          out.writeln('${indent}continue;');
          break;
        case 'tryCatch':
          out.writeln('${indent}try {');
          out.write(_flutterEventStatements(children,indent:'$indent  '));
          out.writeln("${indent}} catch (${inputs['errorVariable']??'error'}) {");
          final catchBlocks=_mutableEventList(block,'catchBlocks');
          out.write(_flutterEventStatements(catchBlocks,indent:'$indent  '));
          out.writeln('$indent}');
          break;
      }
    }
    return out.toString();
  }

  String _flutterInputCallback(_Node node) {
    final blocks=node.events['onChanged']??const <Map<String,dynamic>>[];
    if(blocks.isEmpty)return 'null';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '(value) async {\n$statements    }';
  }

  String _flutterEventCallback(_Node node) {
    final blocks=node.events['onPressed']??const <Map<String,dynamic>>[];
    final navigation=node.actionTargetPageId==null?'':'Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${node.actionTargetPageId}()));';
    if(blocks.isEmpty)return node.actionTargetPageId==null?'() {}':'() { $navigation }';
    final statements=_flutterEventStatements(blocks,indent:'      ');
    return '() async {\n$statements      $navigation\n    }';
  }

  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[_groupTools(),_visualEventsPanel(n),Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()+'_$_propertyFieldRevision'),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onTap:()=>_editingNodeId=null,onChanged:(v){if(_editingNodeId!=n.id){_snapshot();_editingNodeId=n.id;}setState(()=>n.text=v);},onEditingComplete:()=>_editingNodeId=null,onFieldSubmitted:(_)=>_editingNodeId=null),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('المسافة الخارجية',n.spacing,0,32,(v)=>setState(()=>n.spacing=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),_slider('عرض العنصر · 0 تلقائي',n.width==0?300:n.width,80,340,(v)=>setState(()=>n.width=v)),const SizedBox(height:5),const Text('محاذاة العنصر',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.alignment,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'stretch',child:Text('تمدد بعرض المساحة')),DropdownMenuItem(value:'start',child:Text('بداية')),DropdownMenuItem(value:'center',child:Text('توسيط')),DropdownMenuItem(value:'end',child:Text('نهاية'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.alignment=v);}}),_slider('ارتفاع العنصر · 0 تلقائي',n.height==0?(n.kind=='image'?160:64):n.height,40,320,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      final normalized=recognized.replaceAll('\r
','
').replaceAll('\r','
').trim();
      if(normalized.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('لم يعثر OCR على نص واضح. جرّب صورة أوضح وبإضاءة أفضل.')),
        );
        return;
      }
      final lines=normalized.split('
').map((line)=>line.trim()).where((line)=>line.isNotEmpty).toList();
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
        final n=old.copy();
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,width:n.width,spacing:n.spacing,alignment:n.alignment,fontFamily:n.fontFamily,events:_copyVisualEvents(n.events))..actionTargetPageId=(n.actionTargetPageId!=null&&pages.any((page)=>page.id==n.actionTargetPageId)?n.actionTargetPageId:null));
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
