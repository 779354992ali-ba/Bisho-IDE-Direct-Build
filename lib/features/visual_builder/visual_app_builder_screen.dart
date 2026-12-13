import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VisualBuilderExport {
  const VisualBuilderExport({required this.fileName, required this.language, required this.source, this.files=const {}});
  final String fileName;
  final String language;
  final String source;
  final Map<String,String> files;
}

class _Node {
  _Node(this.id, this.kind, this.text, {this.color=0xFF1F2937,this.background=0xFF2563EB,this.size=16,this.padding=12,this.radius=12,this.height=0,this.fontFamily='Cairo'});
  final int id;
  final String kind;
  String text;
  int color, background;
  double size, padding, radius, height;
  String fontFamily;
  int? actionTargetPageId;
  _Node copy()=>_Node(id,kind,text,color:color,background:background,size:size,padding:padding,radius:radius,height:height,fontFamily:fontFamily)..actionTargetPageId=actionTargetPageId;
  Map<String,dynamic> toJson()=>{'id':id,'kind':kind,'text':text,'color':color,'background':background,'size':size,'padding':padding,'radius':radius,'height':height,'fontFamily':fontFamily,'actionTargetPageId':actionTargetPageId};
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
    fontFamily:value['fontFamily']?.toString()??'Cairo',
  )..actionTargetPageId=(value['actionTargetPageId'] as num?)?.toInt();
}

class _BuilderPage {
  _BuilderPage(this.id,this.title,this.nodes);
  final int id;
  String title;
  List<_Node> nodes;
  Map<String,dynamic> toJson()=>{'id':id,'title':title,'nodes':nodes.map((n)=>n.toJson()).toList()};
}

class VisualAppBuilderScreen extends StatefulWidget {
  const VisualAppBuilderScreen({super.key});
  @override State<VisualAppBuilderScreen> createState()=>_VisualAppBuilderScreenState();
}

class _VisualAppBuilderScreenState extends State<VisualAppBuilderScreen> {
  static const bg=Color(0xFF0B1220), panel=Color(0xFF172235), cyan=Color(0xFF38BDF8), violet=Color(0xFF8B5CF6);
  final nodes=< _Node >[];
  final pages=< _BuilderPage>[];
  int nextPageId=1, activePageId=1;
  final undoStack=<List<_Node>>[], redoStack=<List<_Node>>[];
  int nextId=1, target=0, devicePreset=1;
  int? selectedId;
  final Set<int> selectedIds=<int>{};
  bool showGrid=true;
  String screenTitle='شاشتي الجديدة';
  _Node? get selected { for (final n in nodes) { if (n.id == selectedId) return n; } return null; }

  @override void initState(){
    super.initState();
    nodes.addAll([_addModel('heading','مرحباً بك 👋',size:25),_addModel('text','ابدأ ببناء تطبيقك بطريقة مرئية وسهلة.',color:0xFF64748B,size:14),_addModel('button','ابدأ الآن',color:0xFFFFFFFF)]);
    selectedId=nodes.first.id;
    pages.add(_BuilderPage(nextPageId++,screenTitle,nodes.map((n)=>n.copy()).toList()));
  }
  void _syncActivePage(){final i=pages.indexWhere((p)=>p.id==activePageId);if(i>=0){pages[i].title=screenTitle;pages[i].nodes=nodes.map((n)=>n.copy()).toList();}}
  List<_BuilderPage> _exportPages(){_syncActivePage();return pages;}
  void _openPage(int id){if(id==activePageId)return;_syncActivePage();final i=pages.indexWhere((p)=>p.id==id);if(i<0)return;final p=pages[i];setState((){activePageId=id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});}
  Future<void> _createPage() async {final c=TextEditingController(text:'شاشة ${pages.length+1}');final title=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('إنشاء شاشة جديدة'),content:TextField(controller:c,autofocus:true,decoration:const InputDecoration(labelText:'اسم الشاشة')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('إنشاء'))]));c.dispose();if(!mounted||title==null||title.isEmpty)return;_syncActivePage();final p=_BuilderPage(nextPageId++,title,[]);setState((){pages.add(p);activePageId=p.id;screenTitle=p.title;nodes.clear();selectedId=null;selectedIds.clear();undoStack.clear();redoStack.clear();});}
  void _deletePage(){if(pages.length<=1){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('يجب الإبقاء على شاشة واحدة على الأقل.')));return;}_syncActivePage();final removedId=activePageId;final i=pages.indexWhere((p)=>p.id==removedId);for(final page in pages){for(final node in page.nodes){if(node.actionTargetPageId==removedId)node.actionTargetPageId=null;}}setState((){pages.removeAt(i);final p=pages[i.clamp(0,pages.length-1).toInt()];activePageId=p.id;screenTitle=p.title;nodes..clear()..addAll(p.nodes.map((n)=>n.copy()));selectedId=nodes.isEmpty?null:nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});}
  _Node _addModel(String kind,String text,{int color=0xFF1F2937,double size=16})=>_Node(nextId++,kind,text,color:color,size:size);
  void _snapshot(){undoStack.add(nodes.map((n)=>n.copy()).toList());if(undoStack.length>30)undoStack.removeAt(0);redoStack.clear();}
  void _restore(List<_Node> list)=>setState((){nodes..clear()..addAll(list.map((n)=>n.copy()));if(!nodes.any((n)=>n.id==selectedId))selectedId=nodes.isEmpty?null:nodes.last.id;});
  void _undo(){if(undoStack.isEmpty)return;redoStack.add(nodes.map((n)=>n.copy()).toList());_restore(undoStack.removeLast());}
  void _redo(){if(redoStack.isEmpty)return;undoStack.add(nodes.map((n)=>n.copy()).toList());_restore(redoStack.removeLast());}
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
  String _dEsc(String s)=>s.replaceAll('\\\\','\\\\\\\\').replaceAll("'", "\\\\'").replaceAll(r'

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=_swiftEsc(n.text);
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${_swiftEsc(label)}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${_swiftEsc(page.title)}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=_kotlinEsc(n.text);
        final navItems=n.text.split('|').map((label)=>'Text("${_kotlinEsc(label)}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${_kotlinEsc(page.title)}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
,r'\\

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
).replaceAll('\\r',r'\\r').replaceAll('\\n',r'\\n');
  String _swiftEsc(String s)=>s.replaceAll('\\\\','\\\\\\\\').replaceAll('"',r'\\"').replaceAll(r'

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
,r'\\

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
).replaceAll('\\r',r'\\r').replaceAll('\\n',r'\\n').replaceAll('\\t',r'\\t');
  String _kotlinEsc(String s)=>s.replaceAll('\\\\','\\\\\\\\').replaceAll('"',r'\\"').replaceAll(r'

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
,r'\\

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
).replaceAll('\\r',r'\\r').replaceAll('\\n',r'\\n').replaceAll('\\t',r'\\t');

  String _flutterNode(_Node n){
    final t=_dEsc(n.text), c='0x'+n.color.toRadixString(16).padLeft(8,'0'), b='0x'+n.background.toRadixString(16).padLeft(8,'0');
    final p=n.padding.toString(), sz=n.size.toString(), r=n.radius.toString(), font=n.fontFamily;
    final navItems=n.text.split('|').map((label)=>"NavigationDestination(icon: const Icon(Icons.circle_outlined), label: '${_dEsc(label)}')").join(', ');
    switch(n.kind){
      case 'heading':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, fontWeight: FontWeight.w800, color: Color($c), fontFamily: '$font'))),";
      case 'text':return "      Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontSize: $sz, color: Color($c), fontFamily: '$font'))),";
      case 'button':return "      Padding(padding: EdgeInsets.all($p), child: FilledButton(onPressed: ${n.actionTargetPageId==null?'null':'() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VisualScreen${n.actionTargetPageId}()))'}, style: FilledButton.styleFrom(backgroundColor: Color($b), foregroundColor: Color($c), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular($r))), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'image':
        final image=n.text.startsWith('data:image/') ? "Image.memory(base64Decode('${n.text.split(',').last}'), height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)" : "Image.network('$t', height: ${n.height==0?160:n.height}, width: double.infinity, fit: BoxFit.cover)";
        return "      ClipRRect(borderRadius: BorderRadius.circular($r), child: $image),";
      case 'card':return "      Card(child: Padding(padding: EdgeInsets.all($p), child: Text('$t', style: TextStyle(fontFamily: '$font')))),";
      case 'input':return "      Padding(padding: EdgeInsets.all($p), child: TextField(decoration: InputDecoration(hintText: '$t'))),";
      case 'icon':return "      Icon(Icons.star_rounded, color: Color($c), size: 32),";
      case 'divider':return '      const Divider(),';
      case 'nav':return '      NavigationBar(selectedIndex: 0, onDestinationSelected: (_) {}, destinations: [$navItems]),';
      default:return '      const SizedBox(height: 18),';
    }
  }
  String _flutterCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map(_flutterNode).join('\n');
      final title=_dEsc(page.title);
      return '''class VisualScreen${page.id} extends StatelessWidget {
  const VisualScreen${page.id}({super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$title')),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 768), child: ListView(padding: const EdgeInsets.all(20), children: [
$body
    ])))),
  );
}''';
    }).join('\n\n');
    return '''
import 'dart:convert';
import 'package:flutter/material.dart';
void main() => runApp(const VisualApp());
class VisualApp extends StatelessWidget {
  const VisualApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF2563EB)),
    home: const VisualScreen${all.first.id}(),
  );
}
$screenCode
''';
  }
  String _webNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString(), font=n.fontFamily;
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;align-items:center;padding:14px;background:#F8FAFC;border-top:1px solid #E2E8F0">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;font-family:'+font+',sans-serif">'+t+'</h1>';
    if(n.kind=='text')return '<p style="font-size:'+sz+'px;color:'+c+';padding:'+p+'px;line-height:1.6;font-family:'+font+',sans-serif">'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>':'<button onclick="showScreen('+n.actionTargetPageId.toString()+')" style="background:'+b+';color:'+c+';border:0;border-radius:'+r+'px;padding:12px 20px;font-family:'+font+',sans-serif">'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style="width:100%;height:170px;object-fit:cover;border-radius:'+r+'px">';
    if(n.kind=='card')return '<article style="padding:'+p+'px;border-radius:'+r+'px;background:#F1F5F9;color:'+c+';font-family:'+font+',sans-serif">'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style="width:100%;padding:12px;border:1px solid #CBD5E1;border-radius:'+r+'px">';
    if(n.kind=='icon')return '<span style="font-size:30px;color:'+c+'">★</span>';
    if(n.kind=='divider')return '<hr>';
    return '<div style="height:18px"></div>';
  }
  String _htmlCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_webNode).join('\n');return '<section id="screen_${page.id}" class="screen" style="display:${page.id==all.first.id?'block':'none'}"><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n');
    return '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_esc(all.first.title)}</title><style>*{box-sizing:border-box}body{margin:0;background:#f8fafc;color:#0f172a;font-family:system-ui}.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:white}button,input{font:inherit}</style></head>
<body>$screens<script>function showScreen(id){document.querySelectorAll('.screen').forEach(s=>s.style.display=s.id==='screen_'+id?'block':'none');window.scrollTo(0,0)}</script></body></html>''';
  }
  String _reactNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style={{display:"flex",justifyContent:"space-around",padding:14,background:"#F8FAFC"}}>'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    if(n.kind=='heading')return '<h1 style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</h1>';
    if(n.kind=='text')return '<p style={{fontSize:'+sz+',color:"'+c+'",padding:'+p+',fontFamily:"'+n.fontFamily+'"}}>'+t+'</p>';
    if(n.kind=='button')return n.actionTargetPageId==null?'<button style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>':'<button onClick={() => setActiveScreen('+n.actionTargetPageId.toString()+')} style={{background:"'+b+'",color:"'+c+'",border:0,borderRadius:'+r+',padding:12,fontFamily:"'+n.fontFamily+'"}}>'+t+'</button>';
    if(n.kind=='image')return '<img src="'+t+'" alt="" style={{width:"100%",height:170,objectFit:"cover",borderRadius:'+r+'}} />';
    if(n.kind=='card')return '<article style={{padding:'+p+',borderRadius:'+r+',background:"#F1F5F9",color:"'+c+'",fontFamily:"'+n.fontFamily+'"}}>'+t+'</article>';
    if(n.kind=='input')return '<input placeholder="'+t+'" style={{width:"100%",padding:12,borderRadius:'+r+'}} />';
    if(n.kind=='icon')return '<span style={{fontSize:30,color:"'+c+'"}}>★</span>';
    if(n.kind=='divider')return '<hr />';
    return '<div style={{height:18}} />';
  }
  String _reactCode(){
    final all=_exportPages();
    final screens=all.map((page){final body=page.nodes.map(_reactNode).join('\n      ');return '<section style={{display:activeScreen===${page.id}?"block":"none"}}><h2>${_esc(page.title)}</h2>$body</section>';}).join('\n      ');
    return '''import React from 'react';
export default function App() {
  const [activeScreen, setActiveScreen] = React.useState(${all.first.id});
  return <main dir="rtl" style={{maxWidth:768,minHeight:'100vh',margin:'0 auto',padding:24,background:'#fff',fontFamily:'system-ui'}}>
      $screens
  </main>;
}
''';
  }
  String _vueNode(_Node n){
    final t=_esc(n.text), c=_hex(n.color), b=_hex(n.background);
    final sz=n.size.toString(), p=n.padding.toString(), r=n.radius.toString();
    if(n.kind=='nav')return '<nav style="display:flex;justify-content:space-around;padding:14px;background:#F8FAFC">'+n.text.split('|').map((label)=>'<span>'+_esc(label)+'</span>').join('')+'</nav>';
    switch(n.kind){
      case 'heading': return '<h1 style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</h1>';
      case 'text': return '<p style="font-size:${sz}px;color:${c};padding:${p}px;font-family:${n.fontFamily},sans-serif">${t}</p>';
      case 'button': return n.actionTargetPageId==null?'<button style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>':'<button @click="activeScreen = ${n.actionTargetPageId}" style="background:${b};color:${c};border:0;border-radius:${r}px;padding:12px 20px">${t}</button>';
      case 'image': return '<img src="${t}" alt="" style="width:100%;height:${n.height==0?160:n.height}px;object-fit:cover;border-radius:${r}px">';
      case 'input': return '<input placeholder="${t}" />';
      case 'divider': return '<hr />';
      case 'icon': return '<span style="font-size:30px;color:${c}">★</span>';
      default: return '<article style="padding:${p}px;border-radius:${r}px;background:${b};color:${c}">${t}</article>';
    }
  }
  String _vueCode(){
    final all=_exportPages();
    final screens=all.map((page)=>'<section v-show="activeScreen === ${page.id}"><h2>${_esc(page.title)}</h2>${page.nodes.map(_vueNode).join('\n    ')}</section>').join('\n    ');
    return '''<template>
  <main dir="rtl" class="screen">
    $screens
  </main>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const activeScreen = ref(${all.first.id})
</script>
<style scoped>
.screen{max-width:768px;min-height:100vh;margin:auto;padding:24px;background:#fff;font-family:system-ui}
button,input{font:inherit}
</style>
''';
  }

  String _swiftCode(){
    final all=_exportPages();
    final screenCode=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('\\\\','\\\\\\\\').replaceAll('"','\\\\"');
        final c=_hex(n.color), bg=_hex(n.background);
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t").font(.system(size: ${n.size}, weight: .bold, design: .rounded)).foregroundColor(Color(hex: "$c"))';
          case 'text': return '            Text("$t").font(.system(size: ${n.size})).foregroundColor(Color(hex: "$c"))';
          case 'button': return n.actionTargetPageId==null?'            Button("$t") {}':'            NavigationLink("$t", destination: VisualScreen${n.actionTargetPageId}())';
          case 'image': return '            AsyncImage(url: URL(string: "$t")).frame(maxWidth: .infinity).frame(height: ${n.height==0?160:n.height}).clipped()';
          case 'input': return '            TextField("$t", text: .constant("" )).textFieldStyle(.roundedBorder)';
          case 'divider': return '            Divider()';
          case 'nav': return '            HStack { $navItems }.frame(maxWidth: .infinity).padding().background(Color(hex: "#F8FAFC"))';
          default: return '            Text("$t").padding(${n.padding}).background(Color(hex: "$bg")).clipShape(RoundedRectangle(cornerRadius: ${n.radius}))';
        }
      }).join('\n');
      return '''struct VisualScreen${page.id}: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
$body
        }.padding().frame(maxWidth: 768) }
        .frame(maxWidth: .infinity)
        .navigationTitle("${page.title.replaceAll('"','\\\\"')}")
    }
}''';
    }).join('\n\n');
    return '''import SwiftUI
extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}
@main
struct VisualApp: App {
    var body: some Scene { WindowGroup { NavigationStack { VisualScreen${all.first.id}() } } }
}
$screenCode
''';
  }

  String _composeCode(){
    final all=_exportPages();
    final branches=all.map((page){
      final body=page.nodes.map((n){
        final t=n.text.replaceAll('"','\\\\"');
        final navItems=n.text.split('|').map((label)=>'Text("${label.replaceAll('"','\\\\"')}")').join('\n                ');
        switch(n.kind){
          case 'heading': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp, fontWeight = FontWeight.Bold))';
          case 'text': return '            Text("$t", style = TextStyle(fontSize = ${n.size}.sp))';
          case 'button': return n.actionTargetPageId==null?'            Button(onClick = {}) { Text("$t") }':'            Button(onClick = { activeScreen = ${n.actionTargetPageId} }) { Text("$t") }';
          case 'image': return '            // Add image asset for: $t';
          case 'input': return '            OutlinedTextField(value = "", onValueChange = {}, label = { Text("$t") })';
          case 'divider': return '            HorizontalDivider()';
          case 'nav': return '            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) { $navItems }';
          default: return '            Card { Text("$t", modifier = Modifier.padding(${n.padding}.dp)) }';
        }
      }).join('\n');
      return '        ${page.id} -> {\n            Text(" ${page.title}", style = MaterialTheme.typography.titleLarge)\n$body\n        }';
    }).join('\n');
    return '''package com.example.visualapp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VisualScreen() {
    var activeScreen by remember { mutableIntStateOf(${all.first.id}) }
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(modifier = Modifier.widthIn(max = 768.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (activeScreen) {
$branches
                else -> { Text("الشاشة غير موجودة") }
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
''',
        'README.md': '''# Flutter visual app

Run flutter pub get, then flutter run. Main entry: lib/main.dart.
''',
        'lib/main.dart':source,
      };
      case 1:return {'index.html':source};
      case 2:return {
        'package.json':jsonEncode({'name':'bisho-visual-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'react':'^18.3.1','react-dom':'^18.3.1'},'devDependencies':{'vite':'^5.4.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Visual App</title></head><body><div id="root"></div><script type="module" src="/src/main.jsx"></script></body></html>
''',
        'src/main.jsx':'''import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App.jsx";
createRoot(document.getElementById("root")).render(<React.StrictMode><App /></React.StrictMode>);
''',
        'vite.config.js':'import { defineConfig } from "vite";\nexport default defineConfig({});\n',
        'src/App.jsx':source,
      };
      case 3:return {
        'package.json':jsonEncode({'name':'bisho-visual-vue-app','private':true,'version':'1.0.0','type':'module','scripts':{'dev':'vite','build':'vite build','preview':'vite preview'},'dependencies':{'vue':'^3.5.0'},'devDependencies':{'vite':'^6.0.0','@vitejs/plugin-vue':'^5.2.0'}}),
        'index.html':'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Bisho Vue App</title></head><body><div id="app"></div><script type="module" src="/src/main.js"></script></body></html>
''',
        'src/main.js':'import { createApp } from "vue";\nimport App from "./App.vue";\ncreateApp(App).mount("#app");\n',
        'vite.config.js':'import { defineConfig } from "vite";\nimport vue from "@vitejs/plugin-vue";\nexport default defineConfig({ plugins: [vue()] });\n',
        'src/App.vue':source,
      };
      case 4:return {
        'Package.swift':'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "VisualApp", platforms: [.macOS(.v13)], products: [.executable(name: "VisualApp", targets: ["VisualApp"])], targets: [.executableTarget(name: "VisualApp", path: "Sources/VisualApp")])
''',
        'README.md':'''# SwiftUI visual app

Open Package.swift on macOS to run the generated SwiftUI app. For iOS, add VisualScreen.swift to an Xcode App target.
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
        'app/build.gradle.kts':'''plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
android {
    namespace = "com.example.visualapp"
    compileSdk = 35
    defaultConfig { applicationId = "com.example.visualapp"; minSdk = 23; targetSdk = 35; versionCode = 1; versionName = "1.0" }
    buildFeatures { compose = true }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
''',
        'app/src/main/AndroidManifest.xml':'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Bisho Visual App">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
        </activity>
    </application>
</manifest>
''',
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
  void _export(){final files=_projectFiles();Navigator.of(context).pop(VisualBuilderExport(fileName:fileName,language:language,source:files[fileName]??_generate(),files:files));}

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
    setState((){pages..clear()..addAll([home,catalog,profile]);activePageId=home.id;screenTitle=home.title;nodes..clear()..addAll(home.nodes.map((n)=>n.copy()));selectedId=nodes.first.id;selectedIds.clear();undoStack.clear();redoStack.clear();});
  }

  Widget _top()=>_panel(Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:6,runSpacing:5,children:[
    const Icon(Icons.dashboard_customize,color:cyan),const Text('المصمم المرئي',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
    PopupMenuButton<int>(tooltip:'الشاشات والتنقل',icon:const Icon(Icons.layers_outlined,color:cyan),onSelected:_openPage,itemBuilder:(_)=>pages.map((page)=>PopupMenuItem(value:page.id,child:Text(page.title))).toList()),IconButton(tooltip:'إضافة شاشة',onPressed:_createPage,icon:const Icon(Icons.add_box_outlined,color:cyan)),IconButton(tooltip:'حذف الشاشة الحالية',onPressed:_deletePage,icon:const Icon(Icons.delete_sweep_outlined,color:Colors.redAccent)),PopupMenuButton<String>(tooltip:'قوالب جاهزة',icon:const Icon(Icons.auto_awesome,color:cyan),onSelected:_applyTemplate,itemBuilder:(_)=>const [PopupMenuItem(value:'landing',child:Text('صفحة تعريفية')),PopupMenuItem(value:'login',child:Text('تسجيل الدخول')),PopupMenuItem(value:'store',child:Text('متجر إلكتروني')),PopupMenuItem(value:'dashboard',child:Text('لوحة تحكم')),PopupMenuItem(value:'profile',child:Text('ملف شخصي')),PopupMenuItem(value:'products',child:Text('قائمة منتجات')),PopupMenuItem(value:'navigation',child:Text('تنقل سفلي')),PopupMenuItem(value:'app_store',child:Text('تطبيق متجر متكامل · 3 شاشات')),PopupMenuItem(value:'app_dashboard',child:Text('تطبيق إدارة · 3 شاشات'))]),
    DropdownButton<int>(value:target,dropdownColor:panel,underline:const SizedBox.shrink(),style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:0,child:Text('Flutter')),DropdownMenuItem(value:1,child:Text('HTML / CSS')),DropdownMenuItem(value:2,child:Text('React')),DropdownMenuItem(value:3,child:Text('Vue 3')),DropdownMenuItem(value:4,child:Text('SwiftUI')),DropdownMenuItem(value:5,child:Text('Jetpack Compose'))],onChanged:(v)=>setState(()=>target=v??target)),
    IconButton(tooltip:'استيراد صورة / لقطة شاشة',onPressed:_pickImage,icon:const Icon(Icons.add_photo_alternate_outlined,color:cyan)),
    IconButton(tooltip:'رسم تخطيطي إلى عناصر',onPressed:_openSketchImporter,icon:const Icon(Icons.draw_outlined,color:cyan)),
    IconButton(tooltip:'حفظ كمكوّن قابل لإعادة الاستخدام',onPressed:_saveAsCustomWidget,icon:const Icon(Icons.widgets_outlined,color:cyan)),
    IconButton(tooltip:'إدراج مكوّن محفوظ',onPressed:_loadCustomWidget,icon:const Icon(Icons.widgets_rounded,color:cyan)),
    PopupMenuButton<String>(tooltip:'لوحات ألوان جاهزة',icon:const Icon(Icons.color_lens_outlined,color:cyan),onSelected:_applyPalette,itemBuilder:(_)=>const [PopupMenuItem(value:'ocean',child:Text('محيط أزرق')),PopupMenuItem(value:'violet',child:Text('بنفسجي')),PopupMenuItem(value:'emerald',child:Text('زمردي')),PopupMenuItem(value:'sunset',child:Text('غروب'))]),
    IconButton(tooltip:'تراجع',onPressed:undoStack.isEmpty?null:_undo,icon:const Icon(Icons.undo,color:Colors.white70)),
    IconButton(tooltip:'إعادة',onPressed:redoStack.isEmpty?null:_redo,icon:const Icon(Icons.redo,color:Colors.white70)),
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

  void _toggleGroupNode(_Node n){
    setState((){
      if(selectedIds.contains(n.id)){selectedIds.remove(n.id);}else{selectedIds.add(n.id);}
      selectedId=n.id;
    });
  }

  void _reorderNode(int draggedId,int targetId){
    if(draggedId==targetId)return;
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||!nodes.any((n)=>n.id==targetId))return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      final targetIndex=nodes.indexWhere((n)=>n.id==targetId);
      nodes.insert(targetIndex<0?nodes.length:targetIndex,moving);
    });
  }

  void _moveNodeToEnd(int draggedId){
    final from=nodes.indexWhere((n)=>n.id==draggedId);
    if(from<0||from==nodes.length-1)return;
    _snapshot();
    setState((){
      final moving=nodes.removeAt(from);
      nodes.add(moving);
    });
  }

  Widget _reorderDropTarget(_Node node)=>DragTarget<int>(
    onWillAcceptWithDetails:(details)=>details.data!=node.id,
    onAcceptWithDetails:(details)=>_reorderNode(details.data,node.id),
    builder:(context,candidates,rejected)=>AnimatedContainer(
      duration:const Duration(milliseconds:120),
      decoration:BoxDecoration(
        border:Border(top:BorderSide(
          color:candidates.isNotEmpty?cyan:Colors.transparent,
          width:candidates.isNotEmpty?3:0,
        )),
      ),
      child:_previewNode(node),
    ),
  );

  Widget _previewNode(_Node n){
    final c=Color(n.color);Widget child;
    switch(n.kind){
      case 'heading':child=Text(n.text,style:TextStyle(fontSize:n.size,fontWeight:FontWeight.w800,color:c,fontFamily:n.fontFamily));break;
      case 'text':child=Text(n.text,style:TextStyle(fontSize:n.size,color:c,height:1.45,fontFamily:n.fontFamily));break;
      case 'button':child=FilledButton(onPressed:n.actionTargetPageId==null?null:()=>_openPage(n.actionTargetPageId!),style:FilledButton.styleFrom(backgroundColor:Color(n.background),foregroundColor:c,padding:EdgeInsets.all(n.padding),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(n.radius))),child:Text(n.text,style:TextStyle(fontFamily:n.fontFamily)));break;
      case 'image':child=ClipRRect(borderRadius:BorderRadius.circular(n.radius),child:n.text.startsWith('data:image/')?Image.memory(base64Decode(n.text.substring(n.text.indexOf(',')+1)),height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover):Image.network(n.text,height:n.height==0?140:n.height,width:double.infinity,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:100,child:Center(child:Icon(Icons.image_outlined,size:35)))));break;
      case 'card':child=Container(width:double.infinity,padding:EdgeInsets.all(n.padding),decoration:BoxDecoration(color:const Color(0xFFF1F5F9),borderRadius:BorderRadius.circular(n.radius)),child:Text(n.text,style:TextStyle(color:c,fontSize:n.size,fontFamily:n.fontFamily)));break;
      case 'nav':child=Container(padding:const EdgeInsets.all(10),decoration:const BoxDecoration(color:Color(0xFFF8FAFC),border:Border(top:BorderSide(color:Color(0xFFE2E8F0)))),child:Row(children:n.text.split('|').map((label)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.circle_outlined,color:c,size:17),Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF334155)))]))).toList()));break;
      case 'input':child=TextField(enabled:false,decoration:InputDecoration(hintText:n.text,border:OutlineInputBorder(borderRadius:BorderRadius.circular(n.radius))));break;
      case 'icon':child=Icon(Icons.star,color:c,size:32);break;
      case 'divider':child=const Divider();break;
      default:child=const SizedBox(height:18);
    }
    final active=n.id==selectedId||selectedIds.contains(n.id);
    return GestureDetector(onLongPress:()=>_toggleGroupNode(n),onTap:()=>_selectNode(n),child:Container(margin:const EdgeInsets.symmetric(vertical:3),padding:EdgeInsets.all(active?4:1),decoration:BoxDecoration(border:Border.all(color:active?violet:Colors.transparent,width:1.5),borderRadius:BorderRadius.circular(9),color:active?violet.withValues(alpha:.06):Colors.transparent),child:Row(children:[Expanded(child:Padding(padding:EdgeInsets.all(n.kind=='image'||n.kind=='divider'||n.kind=='spacer'?0:n.padding),child:child)),if(active)Tooltip(
      message:'اسحب لإعادة الترتيب',
      child:Draggable<int>(
        data:n.id,
        maxSimultaneousDrags:1,
        feedback:const Material(color:Colors.transparent,child:Icon(Icons.drag_indicator,color:cyan,size:24)),
        childWhenDragging:const Icon(Icons.drag_indicator,color:Colors.white24,size:16),
        child:const Icon(Icons.drag_indicator,color:violet,size:16),
      ),
    )])));
  }
  Widget _canvas()=>DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidates,rejected)=>Container(decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?cyan:const Color(0x2638BDF8),width:candidates.isNotEmpty?2:1)),child:Column(children:[
    Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),child:Row(children:[const Icon(Icons.phone_iphone,color:cyan,size:17),const SizedBox(width:7),const Expanded(child:Text('المعاينة الفورية',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),PopupMenuButton<int>(tooltip:'حجم المعاينة',initialValue:devicePreset,onSelected:(v)=>setState(()=>devicePreset=v),icon:const Icon(Icons.devices_rounded,color:Colors.white70,size:18),itemBuilder:(_)=>const [PopupMenuItem(value:0,child:Text('هاتف صغير · 320px')),PopupMenuItem(value:1,child:Text('هاتف كبير · 390px')),PopupMenuItem(value:2,child:Text('جهاز لوحي · 768px'))]),IconButton(tooltip:'شبكة المحاذاة',onPressed:()=>setState(()=>showGrid=!showGrid),icon:Icon(Icons.grid_4x4,color:showGrid?cyan:Colors.white38,size:18))])),
    Expanded(child:LayoutBuilder(builder:(context,box){final tablet=devicePreset==2;final desiredWidth=devicePreset==0?320.0:devicePreset==1?390.0:768.0;final w=tablet?(box.maxWidth-16).clamp(180.0,768.0):desiredWidth.clamp(180.0,box.maxWidth-22);final h=tablet?box.maxHeight-12:(box.maxHeight-18).clamp(280.0,590.0);return Center(child:Container(width:w,height:h,padding:EdgeInsets.all(tablet?0:7),decoration:BoxDecoration(color:tablet?Colors.white:const Color(0xFF020617),borderRadius:BorderRadius.circular(tablet?8:30),border:tablet?null:Border.all(color:Colors.blueGrey,width:2)),child:ClipRRect(borderRadius:BorderRadius.circular(tablet?7:23),child:Container(color:Colors.white,child:Stack(children:[
      if(showGrid)Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_GridPainter()))),
      Column(children:[Container(height:34,color:const Color(0xFFF8FAFC),padding:const EdgeInsets.symmetric(horizontal:10),child:Row(children:[const Icon(Icons.circle,size:7,color:Color(0xFFFB7185)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFFFBBF24)),const SizedBox(width:4),const Icon(Icons.circle,size:7,color:Color(0xFF34D399)),const Spacer(),Text(screenTitle,style:const TextStyle(fontSize:9,color:Colors.blueGrey))])),Expanded(child:DragTarget<String>(onAcceptWithDetails:(d)=>_add(d.data),builder:(context,candidate,rejected)=>ListView(padding:const EdgeInsets.fromLTRB(13,12,13,20),children:[for(final n in nodes)_reorderDropTarget(n),DragTarget<int>(onAcceptWithDetails:(d)=>_moveNodeToEnd(d.data),builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:120),height:24,alignment:Alignment.center,decoration:BoxDecoration(color:candidates.isNotEmpty?cyan.withValues(alpha:.12):Colors.transparent,borderRadius:BorderRadius.circular(8)),child:candidates.isNotEmpty?const Text('إفلات لإضافة العنصر في النهاية',style:TextStyle(color:cyan,fontSize:10)):const SizedBox.shrink())),if(nodes.isEmpty)const Padding(padding:EdgeInsets.only(top:110),child:Center(child:Text('اسحب عنصراً إلى هنا')))])))])
    ]))))); })),const Padding(padding:EdgeInsets.only(bottom:7),child:Text('اضغط لاختيار عنصر، واضغط مطولاً لتحديد مجموعة وحفظها كمكوّن',style:TextStyle(color:Colors.white54,fontSize:9)))])));
  Widget _colors(ValueChanged<int> tap,int current){const colors=<int>[0xFF111827,0xFF2563EB,0xFF7C3AED,0xFF059669,0xFFEA580C,0xFFDB2777,0xFFFFFFFF,0xFF64748B];return Wrap(spacing:6,runSpacing:6,children:colors.map((v)=>InkWell(onTap:(){_snapshot();tap(v);},child:Container(width:24,height:24,decoration:BoxDecoration(color:Color(v),shape:BoxShape.circle,border:Border.all(color:current==v?cyan:Colors.white24,width:current==v?2.5:1))))).toList());}
  Widget _slider(String label,double value,double min,double max,ValueChanged<double> change)=>Column(children:[Row(children:[Expanded(child:Text(label,style:const TextStyle(color:Colors.white70,fontSize:10))),Text(value.round().toString(),style:const TextStyle(color:cyan,fontSize:10))]),Slider(value:value.clamp(min,max),min:min,max:max,onChangeStart:(_)=>_snapshot(),onChanged:change)]);
  Widget _properties(){final n=selected;return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('خصائص العنصر',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(tooltip:'للأعلى',onPressed:n==null?null:()=>_move(-1),icon:const Icon(Icons.arrow_upward,color:Colors.white70,size:17)),IconButton(tooltip:'للأسفل',onPressed:n==null?null:()=>_move(1),icon:const Icon(Icons.arrow_downward,color:Colors.white70,size:17)),IconButton(tooltip:'حذف',onPressed:n==null?null:_delete,icon:const Icon(Icons.delete_outline,color:Color(0xFFF87171),size:18))]),
    if(n==null)const Expanded(child:Center(child:Text('حدد عنصراً لتعديل خصائصه',style:TextStyle(color:Colors.white54,fontSize:11))))
    else Expanded(child:ListView(children:[Text(n.kind.toUpperCase(),style:const TextStyle(color:cyan,fontSize:10,fontWeight:FontWeight.w800)),const SizedBox(height:7),TextFormField(key:ValueKey('node_'+n.id.toString()),initialValue:n.text,minLines:1,maxLines:3,style:const TextStyle(color:Colors.white,fontSize:12),decoration:const InputDecoration(labelText:'النص أو رابط الصورة',isDense:true),onChanged:(v){_snapshot();setState(()=>n.text=v);}),const SizedBox(height:8),_slider('حجم الخط',n.size,10,36,(v)=>setState(()=>n.size=v)),_slider('المسافة الداخلية',n.padding,0,32,(v)=>setState(()=>n.padding=v)),_slider('استدارة الحواف',n.radius,0,30,(v)=>setState(()=>n.radius=v)),if(n.kind=='image')_slider('ارتفاع الصورة',n.height==0?140:n.height,60,300,(v)=>setState(()=>n.height=v)),if(n.kind=='button')... [const SizedBox(height:9),const Text('الانتقال عند الضغط',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<int>(isExpanded:true,value:n.actionTargetPageId??-1,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:[const DropdownMenuItem(value:-1,child:Text('بدون انتقال')),for(final page in pages)if(page.id!=activePageId)DropdownMenuItem(value:page.id,child:Text(page.title))],onChanged:(v){_snapshot();setState(()=>n.actionTargetPageId=v==null||v==-1?null:v);})],const Text('الخط العربي',style:TextStyle(color:Colors.white70,fontSize:10)),DropdownButton<String>(isExpanded:true,value:n.fontFamily,dropdownColor:panel,style:const TextStyle(color:Colors.white,fontSize:12),items:const [DropdownMenuItem(value:'Cairo',child:Text('Cairo')),DropdownMenuItem(value:'Tajawal',child:Text('Tajawal')),DropdownMenuItem(value:'Almarai',child:Text('Almarai')),DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('Noto Naskh Arabic')),DropdownMenuItem(value:'Arial',child:Text('Arial'))],onChanged:(v){if(v!=null){_snapshot();setState(()=>n.fontFamily=v);}}),const Text('لون النص',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.color=v),n.color),if(n.kind=='button'||n.kind=='card')... [const SizedBox(height:9),const Text('لون الخلفية',style:TextStyle(color:Colors.white70,fontSize:10)),const SizedBox(height:6),_colors((v)=>setState(()=>n.background=v),n.background)]]))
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
      title:const Text('استيراد لقطة الشاشة'),
      content:const Text('يمكنك إضافتها كصورة مرجعية، أو تحليل مناطقها وتحويلها إلى عناصر واجهة أولية قابلة للتعديل.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إضافة كصورة')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تحويل إلى عناصر'))],
    ));
    if(!mounted||convert==null)return;
    if(convert){await _convertScreenshotToLayout(bytes);return;}
    final ext=file.extension?.toLowerCase()??'png';
    final mime=ext=='jpg'||ext=='jpeg'?'jpeg':ext=='webp'?'webp':ext=='gif'?'gif':'png';
    _snapshot();
    final node=_addModel('image','data:image/$mime;base64,${base64Encode(bytes)}');
    node.height=160;
    setState((){nodes.add(node);selectedId=node.id;selectedIds.clear();});
  }

  Future<void> _convertScreenshotToLayout(Uint8List bytes) async {
    try{
      final codec=await ui.instantiateImageCodec(bytes,targetWidth:96);
      final frame=await codec.getNextFrame();
      final image=frame.image;
      final width=image.width,height=image.height;
      final raw=await image.toByteData(format:ui.ImageByteFormat.rawRgba);
      codec.dispose();image.dispose();
      if(!mounted||raw==null||width==0||height==0)return;
      final pixels=raw.buffer.asUint8List();
      final density=List<double>.filled(height,0);
      final colors=List<int>.filled(height,0xFFF8FAFC);
      for(var y=0;y<height;y++){
        var ink=0,rr=0,gg=0,bb=0;
        for(var x=0;x<width;x++){
          final i=(y*width+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
          rr+=r;gg+=g;bb+=b;
          if(r<238||g<238||b<238)ink++;
        }
        density[y]=ink/width;
        colors[y]=0xFF000000|((rr~/width)<<16)|((gg~/width)<<8)|(bb~/width);
      }
      final bands=<({int top,int bottom})>[];
      int? start,lastInk;
      for(var y=0;y<height;y++){
        if(density[y]>.018){start??=y;lastInk=y;}
        else if(start!=null&&y-(lastInk??y)>5){final top=start,end=lastInk;if(top!=null&&end!=null&&end-top>=3)bands.add((top:top,bottom:end));start=null;lastInk=null;}
      }
      final tailStart=start,tailEnd=lastInk;if(tailStart!=null&&tailEnd!=null&&tailEnd-tailStart>=3)bands.add((top:tailStart,bottom:tailEnd));
      final chosen=bands.where((b)=>b.bottom-b.top>=4).take(12).toList();
      _snapshot();
      setState((){
        nodes.clear();
        nodes.add(_addModel('heading','واجهة مستخرجة من لقطة الشاشة',size:22));
        for(var index=0;index<chosen.length;index++){
          final band=chosen[index],h=band.bottom-band.top+1,ratio=h/height;
          final sample=colors[((band.top+band.bottom)~/2).clamp(0,height-1).toInt()];
          final kind=ratio<.035?'text':ratio<.085&&density.sublist(band.top,band.bottom+1).any((v)=>v>.16)?'button':ratio>.16?'card':'text';
          final label=kind=='button'?'زر مستخرج ${index+1}':kind=='card'?'بطاقة مستخرجة ${index+1}':'نص مستخرج ${index+1}';
          final node=_addModel(kind,label,color:kind=='button'?0xFFFFFFFF:0xFF334155,size:kind=='button'?14:kind=='card'?15:13);
          if(kind=='button')node.background=(sample&0x00FFFFFF)==0x00FFFFFF?0xFF2563EB:sample;
          if(kind=='card')node.background=sample;
          node.padding=kind=='text'?5:10;
          nodes.add(node);
        }
        if(chosen.isEmpty){nodes.add(_addModel('card','منطقة محتوى مستخرجة · عدّلها يدوياً'));nodes.add(_addModel('button','زر جديد'));}
        selectedId=nodes.first.id;selectedIds.clear();screenTitle='تصميم مستخرج من صورة';
      });
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم إنشاء ${nodes.length} عناصر تقريبية. راجع النصوص والأحجام يدوياً.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تحليل الصورة. جرّب إضافتها كصورة مرجعية أو استخدم الرسم اليدوي.')));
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
        undoStack.clear();redoStack.clear();
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر قراءة التصميم المحفوظ.')));
    }
  }

  Future<void> _saveAsCustomWidget() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ كمكوّن قابل لإعادة الاستخدام'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'اسم المكوّن',hintText:'بطاقة المنتج')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('حفظ'))],
    ));
    controller.dispose();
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
        nodes.add(_Node(nextId++,n.kind,n.text,color:n.color,background:n.background,size:n.size,padding:n.padding,radius:n.radius,height:n.height,fontFamily:n.fontFamily));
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

  Future<void> _rename()async{final c=TextEditingController(text:screenTitle);final v=await showDialog<String>(context:context,builder:(context)=>AlertDialog(title:const Text('اسم الشاشة'),content:TextField(controller:c,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,c.text.trim()),child:const Text('حفظ'))]));c.dispose();if(!mounted||v==null||v.isEmpty)return;setState(()=>screenTitle=v);_syncActivePage();}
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
