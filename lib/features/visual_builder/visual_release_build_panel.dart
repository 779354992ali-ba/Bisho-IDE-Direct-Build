import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum VisualBuildTarget { debugApk, releaseApk, appBundle, flutterProject }

class VisualReleaseBuildConfig {
  const VisualReleaseBuildConfig({required this.appName,required this.applicationId,required this.versionName,required this.versionCode,required this.target,required this.useReleaseSigning,this.keystoreName='',this.keystoreBytes,this.keyAlias='',this.storePassword='',this.keyPassword='',this.iconName='',this.iconBytes});
  final String appName,applicationId,versionName;
  final int versionCode;
  final VisualBuildTarget target;
  final bool useReleaseSigning;
  final String keystoreName,keyAlias,storePassword,keyPassword,iconName;
  final Uint8List? keystoreBytes,iconBytes;
  static final RegExp _id=RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$');
  static final RegExp _version=RegExp(r'^[0-9]+(\.[0-9]+){1,3}([+-][A-Za-z0-9.-]+)?$');
  static bool isValidApplicationId(String v)=>_id.hasMatch(v.trim());
  static bool isValidVersion(String v)=>_version.hasMatch(v.trim());
  List<String> validate(){
    final e=<String>[];
    if(appName.trim().isEmpty)e.add('اسم التطبيق مطلوب.');
    if(!isValidApplicationId(applicationId))e.add('معرّف الحزمة غير صالح.');
    if(!isValidVersion(versionName))e.add('Version Name غير صالح.');
    if(versionCode<1||versionCode>2100000000)e.add('Version Code يجب أن يكون بين 1 و2,100,000,000.');
    if(target==VisualBuildTarget.releaseApk||target==VisualBuildTarget.appBundle){
      if(!useReleaseSigning)e.add('مخرج Release يحتاج توقيع إصدار.');
      if(keystoreBytes==null||keystoreBytes!.isEmpty)e.add('اختر ملف Keystore صالحاً.');
      if(keyAlias.trim().isEmpty||storePassword.isEmpty||keyPassword.isEmpty)e.add('أكمل بيانات التوقيع.');
    }
    return e;
  }
  Map<String,Object?> toJson()=>{'appName':appName,'applicationId':applicationId,'versionName':versionName,'versionCode':versionCode,'target':target.name,'useReleaseSigning':useReleaseSigning,'keystoreName':keystoreName,'keyAlias':keyAlias,'iconName':iconName};
}

class VisualReleaseBuildPanel extends StatefulWidget {
  const VisualReleaseBuildPanel({super.key,required this.onSave,this.initial,this.preflightChecks=const []});
  final ValueChanged<VisualReleaseBuildConfig> onSave;
  final VisualReleaseBuildConfig? initial;
  final List<({String title,bool passed,String detail})> preflightChecks;
  @override State<VisualReleaseBuildPanel> createState()=>_VisualReleaseBuildPanelState();
}
class _VisualReleaseBuildPanelState extends State<VisualReleaseBuildPanel>{
  static const _secure=FlutterSecureStorage();
  final _form=GlobalKey<FormState>();
  late final TextEditingController name,appId,version,code,alias,storePass,keyPass;
  VisualBuildTarget target=VisualBuildTarget.debugApk;
  bool signing=false,loading=true;
  Uint8List? keyBytes,iconBytes;
  String keyName='',iconName='';
  @override void initState(){
    super.initState();final c=widget.initial;
    name=TextEditingController(text:c?.appName??'تطبيقي');
    appId=TextEditingController(text:c?.applicationId??'com.bisho.mystore');
    version=TextEditingController(text:c?.versionName??'1.0.0');
    code=TextEditingController(text:(c?.versionCode??1).toString());
    alias=TextEditingController(text:c?.keyAlias??'');
    storePass=TextEditingController();keyPass=TextEditingController();
    target=c?.target??VisualBuildTarget.debugApk;signing=c?.useReleaseSigning??false;
    keyBytes=c?.keystoreBytes;keyName=c?.keystoreName??'';iconBytes=c?.iconBytes;iconName=c?.iconName??'';
    _restore();
  }
  Future<void> _restore()async{
    try{
      final p=await SharedPreferences.getInstance();
      final ip=p.getString('visual_release_icon_path'),kp=p.getString('visual_release_keystore_path');\n      final saved=p.getString('visual_release_config');\n      if(saved!=null){final v=jsonDecode(saved);if(v is Map){name.text=v['appName']?.toString()??name.text;appId.text=v['applicationId']?.toString()??appId.text;version.text=v['versionName']?.toString()??version.text;code.text=v['versionCode']?.toString()??code.text;target=VisualBuildTarget.values.firstWhere((x)=>x.name==v['target'],orElse:()=>target);signing=v['useReleaseSigning']==true;alias.text=v['keyAlias']?.toString()??alias.text;}}\n      iconName=p.getString('visual_release_icon_name')??iconName;keyName=p.getString('visual_release_keystore_name')??keyName;
      if(iconBytes==null&&ip!=null&&await File(ip).exists())iconBytes=await File(ip).readAsBytes();
      if(keyBytes==null&&kp!=null&&await File(kp).exists())keyBytes=await File(kp).readAsBytes();
      storePass.text=await _secure.read(key:'visual_release_store_password')??'';
      keyPass.text=await _secure.read(key:'visual_release_key_password')??'';
      if(alias.text.isEmpty)alias.text=await _secure.read(key:'visual_release_key_alias')??'';
    }catch(_){}
    if(mounted)setState(()=>loading=false);
  }
  Future<void> _pick(bool icon)async{
    final r=await FilePicker.platform.pickFiles(type:icon?FileType.image:FileType.custom,allowedExtensions:icon?null:const ['jks','keystore'],withData:true);
    if(r==null||r.files.isEmpty)return;final f=r.files.single,b=f.bytes;
    if(b==null||b.isEmpty){_notice('تعذر قراءة الملف.');return;}
    if(icon&&f.extension?.toLowerCase()!='png'){_notice('أيقونة Android يجب أن تكون PNG.');return;}
    if(!icon&&!['jks','keystore'].contains(f.extension?.toLowerCase())){_notice('اختر JKS أو keystore.');return;}
    try{
      final d=await getApplicationSupportDirectory();
      final dest=File('${d.path}/${icon?'visual_app_icon':'visual_release_key'}.${f.extension}');
      await dest.writeAsBytes(b,flush:true);
      final p=await SharedPreferences.getInstance();
      await p.setString(icon?'visual_release_icon_path':'visual_release_keystore_path',dest.path);\n      await p.setString(icon?'visual_release_icon_name':'visual_release_keystore_name',f.name);
      if(!mounted)return;setState((){if(icon){iconBytes=b;iconName=f.name;}else{keyBytes=b;keyName=f.name;}});
    }catch(e){_notice('تعذر حفظ الملف: $e');}
  }
  void _notice(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> _save()async{
    if(!_form.currentState!.validate())return;
    final c=VisualReleaseBuildConfig(appName:name.text.trim(),applicationId:appId.text.trim(),versionName:version.text.trim(),versionCode:int.parse(code.text),target:target,useReleaseSigning:signing,keystoreName:keyName,keystoreBytes:keyBytes,keyAlias:alias.text.trim(),storePassword:storePass.text,keyPassword:keyPass.text,iconName:iconName,iconBytes:iconBytes);
    final errors=c.validate();if(errors.isNotEmpty){_notice(errors.join('\n'));return;}
    await _secure.write(key:'visual_release_store_password',value:storePass.text);
    await _secure.write(key:'visual_release_key_password',value:keyPass.text);
    await _secure.write(key:'visual_release_key_alias',value:alias.text.trim());
    final p=await SharedPreferences.getInstance();await p.setString('visual_release_config',jsonEncode(c.toJson()));
    if(mounted)widget.onSave(c);
  }
  @override void dispose(){for(final c in [name,appId,version,code,alias,storePass,keyPass]){c.dispose();}super.dispose();}
  InputDecoration _dec(String s)=>InputDecoration(labelText:s,filled:true,fillColor:const Color(0xFF0B1120),border:OutlineInputBorder(borderRadius:BorderRadius.circular(12)),isDense:true);
  Widget _field(TextEditingController c,String label,{String? Function(String?)? validator,bool secret=false,TextInputType? keyboard})=>Padding(padding:const EdgeInsets.only(bottom:9),child:TextFormField(controller:c,obscureText:secret,keyboardType:keyboard,decoration:_dec(label),validator:validator));
  @override Widget build(BuildContext context){
    final wide=MediaQuery.sizeOf(context).width>=620,checks=widget.preflightChecks;
    return Directionality(textDirection:TextDirection.rtl,child:Dialog(backgroundColor:const Color(0xFF151F32),insetPadding:const EdgeInsets.all(12),child:ConstrainedBox(constraints:BoxConstraints(maxWidth:760,maxHeight:MediaQuery.sizeOf(context).height*.92),child:loading?const Center(child:CircularProgressIndicator()):Form(key:_form,child:Column(children:[
      Padding(padding:const EdgeInsets.all(12),child:Row(children:[const Icon(Icons.rocket_launch,color:Color(0xFF38BDF8)),const SizedBox(width:8),const Expanded(child:Text('إعدادات البناء والإصدار',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white70))])),
      const Divider(height:1),
      Expanded(child:SingleChildScrollView(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('هوية التطبيق',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
        const SizedBox(height:9),
        if(wide)Row(children:[Expanded(child:_field(name,'اسم التطبيق',validator:(v)=>(v?.trim().isEmpty??true)?'مطلوب':null)),const SizedBox(width:8),Expanded(child:_field(appId,'Application ID',validator:(v)=>!VisualReleaseBuildConfig.isValidApplicationId(v??'')?'معرّف غير صالح':null))]) else ...[_field(name,'اسم التطبيق',validator:(v)=>(v?.trim().isEmpty??true)?'مطلوب':null),_field(appId,'Application ID',validator:(v)=>!VisualReleaseBuildConfig.isValidApplicationId(v??'')?'معرّف غير صالح':null)],
        if(wide)Row(children:[Expanded(child:_field(version,'Version Name',validator:(v)=>!VisualReleaseBuildConfig.isValidVersion(v??'')?'صيغة غير صالحة':null)),const SizedBox(width:8),Expanded(child:_field(code,'Version Code',keyboard:TextInputType.number,validator:(v)=>(int.tryParse(v??'')??0)<1?'رقم موجب مطلوب':null))]) else ...[_field(version,'Version Name',validator:(v)=>!VisualReleaseBuildConfig.isValidVersion(v??'')?'صيغة غير صالحة':null),_field(code,'Version Code',keyboard:TextInputType.number,validator:(v)=>(int.tryParse(v??'')??0)<1?'رقم موجب مطلوب':null)],
        OutlinedButton.icon(onPressed:()=>_pick(true),icon:const Icon(Icons.image),label:Text(iconName.isEmpty?'اختيار أيقونة التطبيق':'الأيقونة: $iconName')),
        const SizedBox(height:14),const Text('نوع المخرج',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
        DropdownButtonFormField<VisualBuildTarget>(value:target,isExpanded:true,decoration:_dec('Build Target'),items:const [
          DropdownMenuItem(value:VisualBuildTarget.debugApk,child:Text('Debug APK')),
          DropdownMenuItem(value:VisualBuildTarget.releaseApk,child:Text('Release APK')),
          DropdownMenuItem(value:VisualBuildTarget.appBundle,child:Text('Android App Bundle (AAB)')),
          DropdownMenuItem(value:VisualBuildTarget.flutterProject,child:Text('مجلد مشروع Flutter كامل')),
        ],onChanged:(v)=>setState(()=>target=v??target)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('تفعيل توقيع الإصدار',style:TextStyle(color:Colors.white)),subtitle:const Text('Debug يستخدم توقيع Android الافتراضي.',style:TextStyle(color:Colors.white60,fontSize:11)),value:signing,onChanged:(v)=>setState(()=>signing=v)),
        if(signing)...[OutlinedButton.icon(onPressed:()=>_pick(false),icon:const Icon(Icons.key),label:Text(keyName.isEmpty?'اختيار Keystore (.jks / .keystore)':keyName)),_field(alias,'Key Alias'),_field(storePass,'Store Password',secret:true),_field(keyPass,'Key Password',secret:true)],
        const SizedBox(height:16),Row(children:[const Icon(Icons.fact_check,color:Color(0xFF38BDF8)),const SizedBox(width:8),const Expanded(child:Text('فحص الجاهزية قبل البناء',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800))),Text('\${checks.where((c)=>c.passed).length}/\${checks.length}',style:const TextStyle(color:Colors.white70))]),
        for(final c in checks)Padding(padding:const EdgeInsets.only(top:8),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(c.passed?Icons.check_circle:Icons.cancel,color:c.passed?Colors.green:Colors.red,size:18),const SizedBox(width:8),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(c.title,style:const TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w700)),Text(c.detail,style:const TextStyle(color:Colors.white60,fontSize:11))]))])),
      ]))),
      const Divider(height:1),
      Padding(padding:const EdgeInsets.all(10),child:Row(children:[Expanded(child:OutlinedButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء'))),const SizedBox(width:8),Expanded(child:FilledButton.icon(onPressed:_save,icon:const Icon(Icons.save),label:const Text('حفظ الإعدادات')))])),
    ])))));
  }
}
