import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:simple_icons/simple_icons.dart';
import '../../core/ui/bisho_3d_components.dart';
import '../../core/services/language_runtime_catalog.dart';
import '../../core/services/language_runtime_service.dart';
import 'language_server_packages_panel.dart';
import 'language_server_self_test_screen.dart';

class LanguageRuntimesScreen extends StatefulWidget {
  const LanguageRuntimesScreen({super.key});
  @override
  State<LanguageRuntimesScreen> createState()=>_LanguageRuntimesScreenState();
}

class _LanguageRuntimesScreenState extends State<LanguageRuntimesScreen> {
  final Map<String,String> states={};
  final TextEditingController searchController=TextEditingController();
  String searchQuery='';
  final service=LanguageRuntimeService();
  final Map<String,bool> installed={};
  bool rootfs=false,loading=true,busy=false;
  String? busyId;
  String status='المحركات الاختيارية تحفظ داخل مساحة التطبيق.';
  String? lastReport;

  @override
  void initState(){super.initState();refresh();}

  @override
  void dispose(){
    searchController.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final state=await service.inspect();
      final raw=state['installed'];
      final rawStates=state['states'];
      final values=<String,bool>{};
      final savedStates=<String,String>{};
      if(raw is Map) for(final e in raw.entries) values[e.key.toString()]=e.value==true;
      if(rawStates is Map) for(final e in rawStates.entries) savedStates[e.key.toString()]=e.value.toString();
      if(!mounted)return;
      setState((){
        installed..clear()..addAll(values);
        states.removeWhere((id,_)=>values[id]!=true);
        for(final entry in savedStates.entries){
          if(!states.containsKey(entry.key)) states[entry.key]=entry.value;
        }
        rootfs=state['rootfsInstalled']==true;
        loading=false;
      });
    } catch(e){if(mounted)setState((){loading=false;status='تعذر فحص المحركات: $e';});}
  }

  Future<void> runDiagnostics() async {
    if(busy)return;
    setState((){busy=true;busyId='diagnostics';status='جارٍ فحص بيئة محركات اللغات دون إجراء إصلاحات...';});
    try {
      final result=await service.diagnose();
      final report=result['report']?.toString()??'لا يوجد تقرير تشخيص.';
      if(!mounted)return;
      setState((){lastReport=report;status=result['success']==true?'اكتمل التشخيص دون إجراء تغييرات إصلاحية.':'اكتمل التقرير مع ملاحظات؛ راجع التفاصيل.';});
      await showDialog<void>(context:context,builder:(dialogContext)=>AlertDialog(
        title:const Text('تقرير تشخيص محركات اللغات'),
        content:ConstrainedBox(
          constraints:BoxConstraints(maxHeight:MediaQuery.of(dialogContext).size.height*.62),
          child:SingleChildScrollView(child:SelectableText(report,style:const TextStyle(fontSize:11,height:1.45))),
        ),
        actions:[
          TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:report)),child:const Text('نسخ التقرير')),
          FilledButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إغلاق')),
        ],
      ));
    } catch(e) {
      if(mounted)setState(()=>status='تعذر التشخيص: $e');
    } finally {
      if(mounted)setState((){busy=false;busyId=null;});
    }
  }

  Future<void> cancelOperation() async {
    try {
      await service.cancel();
      if(mounted)setState(()=>status='تم إرسال طلب الإلغاء. إذا بدأ فك البيئة فقد يكتمل قبل إيقافه.');
    } catch(e) {
      if(mounted)setState(()=>status='تعذر إلغاء العملية: $e');
    }
  }

  Future<void> perform(LanguageRuntimeDescriptor runtime,String action) async {
    if(busy||!runtime.canDownload)return;
    if(action=='remove') {
      final confirmed=await showDialog<bool>(
        context:context,
        builder:(dialogContext)=>AlertDialog(
          title:const Text('إزالة محرك اللغة؟'),
          content:Text('سيتم حذف ملفات ${runtime.name} المثبتة داخل مساحة التطبيق. لن تتأثر ملفات مشاريعك أو محرك Linux/PRoot.'),
          actions:[
            TextButton(
              onPressed:()=>Navigator.pop(dialogContext,false),
              child:const Text('إلغاء'),
            ),
            FilledButton(
              style:FilledButton.styleFrom(backgroundColor:Theme.of(dialogContext).colorScheme.error),
              onPressed:()=>Navigator.pop(dialogContext,true),
              child:const Text('إزالة المحرك'),
            ),
          ],
        ),
      );
      if(confirmed!=true||!mounted)return;
    }
    final verb=action=='install'?'تنزيل وتثبيت':action=='update'?'تحديث':action=='verify'?'فحص التشغيل':'حذف';
    setState((){busy=true;busyId=runtime.id;status='جارٍ '+verb+' '+runtime.name+'...';});
    try {
      if(action=='install') {
        await service.ensureEnvironment(onProgress:(message,received,total){
          if(mounted)setState(()=>status=total>0?message+' '+(received/1048576).toStringAsFixed(1)+' / '+(total/1048576).toStringAsFixed(1)+' MB':message);
        });
      }
      final result=await service.manage(runtime.id,action,onProgress:(message,received,total){
        if(mounted)setState(()=>status=total>0?message+' '+(received/1048576).toStringAsFixed(1)+' / '+(total/1048576).toStringAsFixed(1)+' MB':message);
      });
      final partial=result['state']=='partial';
      if(mounted)setState((){
        if(action=='remove') states.remove(runtime.id);
        else states[runtime.id]=result['state']?.toString()??'works';
        status=action=='remove'?'تم حذف '+runtime.name+'.':partial
          ?runtime.name+': تم فحص توفر SDK وRuntime فقط؛ لم يُختبر بناء مشروع فعلي.'
          :action=='verify'?runtime.name+': اجتاز اختبار الترجمة والتشغيل الفعلي.'
          :'تم تثبيت '+runtime.name+' واجتاز فحص التشغيل.';
      });
      await refresh();
    } catch(e){
      if(mounted)setState((){
        if(e is LanguageRuntimeException && e.report.isNotEmpty) lastReport=e.report;
        status=e is LanguageRuntimeException && e.stage.isNotEmpty
            ? 'تعذرت العملية (${e.stage} · ${e.category}): $e'
            : 'تعذرت العملية: $e';
      });
    }    finally{if(mounted)setState((){busy=false;busyId=null;});}
  }

  Future<void> installAll() async {
    if(busy)return;
    final ok=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('تثبيت جميع المحركات'),
      content:const Text('قد يتجاوز الحجم الإجمالي 2 GB. سيتم تنزيل المحركات المتاحة واحداً تلو الآخر داخل مساحة التطبيق.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('متابعة'))],
    ));
    if(ok!=true||!mounted)return;
    setState((){busy=true;busyId='all';status='جارٍ تجهيز بيئة اللغات...';});
    final failures=<String>[];
    try {
      await service.ensureEnvironment(onProgress:(m,_,__){if(mounted)setState(()=>status=m);});
      for(final runtime in LanguageRuntimeCatalog.downloadable){
        if(!mounted)return;
        final alreadyInstalled=installed[runtime.id]==true;
        final verified=states[runtime.id]=='works'||states[runtime.id]=='partial';
        if(alreadyInstalled&&verified)continue;
        setState(()=>status=(alreadyInstalled?'جارٍ فحص ':'جارٍ تثبيت ')+runtime.name+'...');
        try {
          var result=await service.manage(runtime.id,alreadyInstalled?'verify':'install',onProgress:(message,received,total){
            if(mounted)setState(()=>status=total>0?message+' '+(received/1048576).toStringAsFixed(1)+' / '+(total/1048576).toStringAsFixed(1)+' MB':message);
          });
          if(alreadyInstalled&&result['success']!=true){
            result=await service.manage(runtime.id,'update',onProgress:(message,received,total){
              if(mounted)setState(()=>status=total>0?message+' '+(received/1048576).toStringAsFixed(1)+' / '+(total/1048576).toStringAsFixed(1)+' MB':message);
            });
          }
          if(mounted)setState((){
            installed[runtime.id]=true;
            states[runtime.id]=result['state']?.toString()??'works';
          });
        } catch(error) {
          if(alreadyInstalled){
            try {
              final repaired=await service.manage(runtime.id,'update',onProgress:(message,received,total){
                if(mounted)setState(()=>status=total>0?message+' '+(received/1048576).toStringAsFixed(1)+' / '+(total/1048576).toStringAsFixed(1)+' MB':message);
              });
              if(mounted)setState((){
                installed[runtime.id]=true;
                states[runtime.id]=repaired['state']?.toString()??'works';
              });
              continue;
            } catch(updateError) {
              failures.add(runtime.name+': '+updateError.toString());
            }
          } else {
            failures.add(runtime.name+': '+error.toString());
          }
        }
      }
      if(mounted)setState(()=>status=failures.isEmpty
        ?'اكتمل فحص وتثبيت جميع المحركات المتاحة بنجاح.'
        :'اكتملت المحاولة مع تعذر '+failures.length.toString()+' محرك/محركات: '+failures.join(' | '));
    } catch(e){if(mounted)setState(()=>status='توقف تجهيز بيئة اللغات: $e');}
    finally{if(mounted){setState((){busy=false;busyId=null;});await refresh();}}
  }

  @override
  Widget build(BuildContext context){
    final allRuntimes=LanguageRuntimeCatalog.runtimes;
    final query=searchQuery.trim().toLowerCase();
    final runtimes=query.isEmpty
        ? allRuntimes
        : allRuntimes.where((runtime)=>
            runtime.name.toLowerCase().contains(query)||
            runtime.id.toLowerCase().contains(query)||
            runtime.description.toLowerCase().contains(query)).toList(growable:false);
    final count=installed.values.where((v)=>v).length;
    final colors=Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: const Color(0xFF0A1020),
      appBar: AppBar(
        title: const Text('مترجمات ومحركات اللغات',style:TextStyle(fontWeight:FontWeight.w800)),
        backgroundColor: const Color(0xFF111A2D),
        foregroundColor: Colors.white,
        elevation: 0,
        actions:[
          IconButton(tooltip:'تشخيص بيئة المحركات',onPressed:busy?null:runDiagnostics,icon:const Icon(Icons.health_and_safety_rounded)),
          IconButton(tooltip:'تحديث الحالة',onPressed:busy?null:refresh,icon:const Icon(Icons.refresh_rounded)),
        ],
      ),
      body:loading?const Center(child:CircularProgressIndicator()):Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,end: Alignment.bottomCenter,
            colors:[Color(0xFF111B31),Color(0xFF090E1B)],
          ),
        ),
        child:ListView(
          padding:const EdgeInsets.fromLTRB(16,14,16,28),
          children:[
            _runtimeHero(count:count,total:LanguageRuntimeCatalog.downloadable.length,ready:rootfs),
            const SizedBox(height:15),
            Row(children:[
              Expanded(child:_summaryTile(
                icon:Icons.verified_rounded,label:'المثبتة',value:count.toString(),
                accent:const Color(0xFF34D399))),
              const SizedBox(width:9),
              Expanded(child:_summaryTile(
                icon:Icons.download_done_rounded,label:'المتاحة',value:LanguageRuntimeCatalog.downloadable.length.toString(),
                accent:const Color(0xFF38BDF8))),
              const SizedBox(width:9),
              Expanded(child:_summaryTile(
                icon:Icons.hourglass_top_rounded,label:'قيد التجهيز',
                value:(allRuntimes.length-LanguageRuntimeCatalog.downloadable.length).toString(),
                accent:const Color(0xFFA78BFA))),
            ]),
            const SizedBox(height:14),
            _buildAllInstallButton(),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => const LanguageServerSelfTestScreen(),
                      )),
              icon: const Icon(Icons.science_rounded),
              label: const Text('اختبار خادم اللغة على هذا الهاتف'),
            ),
            const SizedBox(height:13),
            _statusPanel(colors),
            const LanguageServerPackagesPanel(),
            if(lastReport!=null&&!busy) Align(
              alignment:AlignmentDirectional.centerStart,
              child:TextButton.icon(
                onPressed:()=>Clipboard.setData(ClipboardData(text:lastReport!)),
                icon:const Icon(Icons.copy_rounded,size:16),
                label:const Text('نسخ تقرير الفشل',style:TextStyle(fontSize:11)),
              ),
            ),
            const SizedBox(height:12),
            Container(
              padding:const EdgeInsets.symmetric(horizontal:13,vertical:4),
              decoration:BoxDecoration(
                color:const Color(0xFF17243B),
                borderRadius:BorderRadius.circular(17),
                border:Border.all(color:const Color(0x4438BDF8)),
                boxShadow:const [BoxShadow(
                  color:Color(0x44000000),blurRadius:12,offset:Offset(0,5))],
              ),
              child:TextField(
                controller:searchController,
                textInputAction:TextInputAction.search,
                onChanged:(value)=>setState(()=>searchQuery=value),
                style:const TextStyle(color:Colors.white,fontSize:13),
                decoration:InputDecoration(
                  hintText:'ابحث عن لغة أو مترجم...',
                  hintStyle:const TextStyle(color:Color(0xFF8796B0),fontSize:12),
                  prefixIcon:const Icon(Icons.search_rounded,color:Color(0xFF7DD3FC)),
                  border:InputBorder.none,
                  suffixIcon:searchQuery.isEmpty?null:IconButton(
                    tooltip:'مسح البحث',
                    onPressed:()=>setState((){
                      searchController.clear();
                      searchQuery='';
                    }),
                    icon:const Icon(Icons.close_rounded,color:Colors.white70),
                  ),
                ),
              ),
            ),
            const SizedBox(height:17),
            Row(children:[
              const Expanded(child:Text('مكتبة اللغات',style:TextStyle(
                color:Colors.white,fontSize:17,fontWeight:FontWeight.w900))),
              Container(
                padding:const EdgeInsets.symmetric(horizontal:10,vertical:6),
                decoration:BoxDecoration(
                  color:const Color(0x2238BDF8),borderRadius:BorderRadius.circular(20),
                  border:Border.all(color:const Color(0x5538BDF8))),
                child:Text('${runtimes.length} / ${allRuntimes.length} لغة',
                  style:const TextStyle(color:Color(0xFF7DD3FC),fontSize:10,fontWeight:FontWeight.w800)),
              ),
            ]),
            const SizedBox(height:5),
            const Text('اختر اللغة لإدارة بيئة التشغيل والمترجم الخاص بها.',
              style:TextStyle(color:Color(0xFF9AAAC4),fontSize:11)),
            const SizedBox(height:11),
            if(runtimes.isEmpty)
              Padding(
                padding:const EdgeInsets.symmetric(vertical:28),
                child:Column(children:[
                  const Icon(Icons.search_off_rounded,size:36,color:Color(0xFF8796B0)),
                  const SizedBox(height:8),
                  const Text('لا توجد محركات تطابق البحث',style:TextStyle(color:Color(0xFFB8C5D9))),
                ]),
              )
            else
              for(final runtime in runtimes) runtimeCard(runtime),
            const SizedBox(height:8),
            _managementFooter(colors),
            const SizedBox(height:12),
            const Text(
              'تتحقق Alpine من توقيع المستودعات الرسمية وبصمات الحزم وتبعياتها قبل التثبيت. '
              'المحركات غير المتوافقة مع ARM64 تبقى معطلة. هذه البيئة مستقلة عن محرك Linux/PRoot المستخدم في بناء Flutter.',
              style:TextStyle(fontSize:10,height:1.6,color:Color(0xFF8493AC)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _runtimeHero({required int count,required int total,required bool ready}) {
    return Container(
      padding:const EdgeInsets.all(17),
      decoration:BoxDecoration(
        gradient:const LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color(0xFF28456D),Color(0xFF182B49),Color(0xFF111A2D)],
          stops:[0,.48,1],
        ),
        borderRadius:BorderRadius.circular(25),
        border:Border.all(color:const Color(0x7738BDF8),width:1.1),
        boxShadow:const [
          BoxShadow(color:Color(0x3338BDF8),blurRadius:26,offset:Offset(0,10)),
          BoxShadow(color:Color(0x99040812),blurRadius:13,offset:Offset(0,7)),
          BoxShadow(color:Color(0x22FFFFFF),blurRadius:1,offset:Offset(0,-1)),
        ],
      ),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Container(
            width:57,height:57,
            decoration:BoxDecoration(
              gradient:const LinearGradient(
                begin:Alignment.topLeft,end:Alignment.bottomRight,
                colors:[Color(0xFF67E8F9),Color(0xFF0284C7),Color(0xFF1D4ED8)]),
              borderRadius:BorderRadius.circular(19),
              border:Border.all(color:const Color(0x99BAE6FD)),
              boxShadow:const [
                BoxShadow(color:Color(0x6638BDF8),blurRadius:18,offset:Offset(0,7)),
                BoxShadow(color:Color(0x88050B18),blurRadius:7,offset:Offset(0,5)),
              ],
            ),
            child:const Icon(Icons.hub_rounded,color:Colors.white,size:31),
          ),
          const SizedBox(width:13),
          const Expanded(child:Column(
            crossAxisAlignment:CrossAxisAlignment.start,
            children:[
              Text('مركز المحركات والمترجمات',style:TextStyle(
                color:Colors.white,fontSize:16,fontWeight:FontWeight.w900)),
              SizedBox(height:4),
              Text('LANGUAGE RUNTIME STUDIO',style:TextStyle(
                color:Color(0xFF7DD3FC),fontSize:8,letterSpacing:1.4,fontWeight:FontWeight.w900)),
            ],
          )),
          Container(
            padding:const EdgeInsets.symmetric(horizontal:9,vertical:6),
            decoration:BoxDecoration(
              color:const Color(0x2234D399),borderRadius:BorderRadius.circular(12),
              border:Border.all(color:const Color(0x6634D399))),
            child:Row(mainAxisSize:MainAxisSize.min,children:[
              Icon(ready?Icons.check_circle_rounded:Icons.cloud_download_rounded,
                color:ready?const Color(0xFF6EE7B7):const Color(0xFF7DD3FC),size:13),
              const SizedBox(width:4),
              Text(ready?'ARM64 READY':'ARM64',style:TextStyle(
                color:ready?const Color(0xFF6EE7B7):const Color(0xFFBAE6FD),
                fontSize:8,fontWeight:FontWeight.w900)),
            ]),
          ),
        ]),
        const SizedBox(height:15),
        const Text(
          'بيئات تطوير مستقلة لكل لغة، بتثبيت محلي وإدارة واضحة لحالة كل مترجم.',
          style:TextStyle(color:Color(0xFFD3DDF0),fontSize:11,height:1.55)),
        const SizedBox(height:14),
        ClipRRect(
          borderRadius:BorderRadius.circular(20),
          child:LinearProgressIndicator(
            value:total==0?0.0:(count/total).clamp(0.0,1.0).toDouble(),
            minHeight:7,
            backgroundColor:const Color(0xFF0A1426),
            valueColor:const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
          ),
        ),
        const SizedBox(height:9),
        Row(children:[
          const Text('تقدم تثبيت المحركات',style:TextStyle(color:Color(0xFFAFC0D9),fontSize:10)),
          const Spacer(),
          Text('$count / $total',style:const TextStyle(
            color:Color(0xFFBAE6FD),fontSize:11,fontWeight:FontWeight.w900)),
        ]),
      ]),
    );
  }

  Widget _summaryTile({required IconData icon,required String label,
      required String value,required Color accent}) {
    return Container(
      padding:const EdgeInsets.symmetric(vertical:12,horizontal:8),
      decoration:BoxDecoration(
        gradient:const LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color(0xFF202F4A),Color(0xFF121C30)]),
        borderRadius:BorderRadius.circular(17),
        border:Border.all(color:accent.withValues(alpha:.35)),
        boxShadow:[BoxShadow(color:accent.withValues(alpha:.10),
          blurRadius:14,offset:const Offset(0,5)),
          const BoxShadow(color:Color(0x77050912),blurRadius:7,offset:Offset(0,4))],
      ),
      child:Column(children:[
        Icon(icon,color:accent,size:19),
        const SizedBox(height:5),
        Text(value,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),
        const SizedBox(height:2),
        Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
          style:const TextStyle(color:Color(0xFFAAB9D0),fontSize:9)),
      ]),
    );
  }

  Widget _buildAllInstallButton() {
    return Container(
      decoration:BoxDecoration(
        gradient:const LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color(0xFF38BDF8),Color(0xFF2563EB),Color(0xFF4F46E5)]),
        borderRadius:BorderRadius.circular(17),
        border:Border.all(color:const Color(0xFFBAE6FD),width:.8),
        boxShadow:const [
          BoxShadow(color:Color(0x5538BDF8),blurRadius:18,offset:Offset(0,7)),
          BoxShadow(color:Color(0x77040914),blurRadius:8,offset:Offset(0,5)),
        ],
      ),
      child:FilledButton.icon(
        style:FilledButton.styleFrom(
          backgroundColor:Colors.transparent,foregroundColor:Colors.white,
          shadowColor:Colors.transparent,minimumSize:const Size.fromHeight(52),
          shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(17))),
        onPressed:busy?null:installAll,
        icon:const Icon(Icons.downloading_rounded,size:21),
        label:const Text('تثبيت جميع المحركات المتاحة',
          style:TextStyle(fontSize:12,fontWeight:FontWeight.w900)),
      ),
    );
  }

  Widget _statusPanel(ColorScheme colors) {
    return Container(
      padding:const EdgeInsets.all(12),
      decoration:BoxDecoration(
        color:const Color(0xFF17243A),
        borderRadius:BorderRadius.circular(15),
        border:Border.all(color:(busy?const Color(0xFF38BDF8):const Color(0xFF64748B)).withValues(alpha:.4)),
        boxShadow:const [BoxShadow(color:Color(0x55040710),blurRadius:9,offset:Offset(0,4))],
      ),
      child:Row(children:[
        Icon(busy?Icons.sync_rounded:Icons.info_outline_rounded,
          color:busy?const Color(0xFF7DD3FC):const Color(0xFF9AAAC4),size:19),
        const SizedBox(width:9),
        Expanded(child:Semantics(
          liveRegion:true,label:'حالة عمليات المحركات',
          child:Text(status,style:const TextStyle(
            fontSize:10.5,height:1.5,color:Color(0xFFD0D9E8))),
        )),
        if(busy) TextButton.icon(
          onPressed:cancelOperation,
          icon:const Icon(Icons.close_rounded,size:15),
          label:const Text('إلغاء',style:TextStyle(fontSize:10)),
          style:TextButton.styleFrom(foregroundColor:const Color(0xFFFDA4AF))),
      ]),
    );
  }

  Widget _managementFooter(ColorScheme colors) {
    return Container(
      padding:const EdgeInsets.all(14),
      decoration:BoxDecoration(
        gradient:const LinearGradient(
          begin:Alignment.topRight,end:Alignment.bottomLeft,
          colors:[Color(0xFF202E49),Color(0xFF121B2E)]),
        borderRadius:BorderRadius.circular(19),
        border:Border.all(color:const Color(0x4438BDF8)),
        boxShadow:const [BoxShadow(color:Color(0x66040710),blurRadius:10,offset:Offset(0,5))],
      ),
      child:Row(children:[
        const RuntimeBrandMark(runtimeId:'bash',size:45),
        const SizedBox(width:11),
        const Expanded(child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,
          children:[
            Text('إدارة المحركات',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900)),
            SizedBox(height:4),
            Text('تشخيص بيئة التشغيل ومراجعة حالة اللغات المثبتة',
              style:TextStyle(fontSize:10,color:Color(0xFF9AAAC4))),
          ],
        )),
        FilledButton.tonalIcon(
          onPressed:busy?null:runDiagnostics,
          icon:const Icon(Icons.health_and_safety_rounded,size:17),
          label:const Text('تشخيص',style:TextStyle(fontSize:10)),
        ),
      ]),
    );
  }

  Widget stateChip(String state){
    final colors=Theme.of(context).colorScheme;
    switch(state){
      case 'works':
        return Chip(visualDensity:VisualDensity.compact,label:const Text('يعمل',style:TextStyle(fontSize:10)),
          avatar:Icon(Icons.check_circle,size:14,color:colors.tertiary));
      case 'partial':
        return Chip(visualDensity:VisualDensity.compact,label:const Text('فحص جزئي',style:TextStyle(fontSize:10)),
          avatar:Icon(Icons.info_outline_rounded,size:14,color:colors.secondary));
      case 'failed':
        return Chip(visualDensity:VisualDensity.compact,label:const Text('فشل الاختبار',style:TextStyle(fontSize:10)),
          avatar:Icon(Icons.error_rounded,size:14,color:colors.error));
      default:
        return Chip(visualDensity:VisualDensity.compact,label:const Text('مثبت (لم يُختبر)',style:TextStyle(fontSize:10)),
          avatar:Icon(Icons.help_outline_rounded,size:14,color:colors.onSurfaceVariant));
    }
  }

  Widget runtimeCard(LanguageRuntimeDescriptor runtime) {
    final isInstalled=installed[runtime.id]==true;
    final active=busy&&(busyId==runtime.id||busyId=='all');
    final accent=RuntimeBrandMark.accentFor(runtime.id);
    return Container(
      margin:const EdgeInsets.only(bottom:12),
      decoration:BoxDecoration(
        gradient:LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[
            Color.lerp(const Color(0xFF26344F),accent.withValues(alpha:.15),.25)!,
            const Color(0xFF172238),
            const Color(0xFF10192B),
          ],
        ),
        borderRadius:BorderRadius.circular(21),
        border:Border.all(
          color:isInstalled?const Color(0x8834D399):accent.withValues(alpha:.48),
          width:1.05,
        ),
        boxShadow:[
          BoxShadow(color:accent.withValues(alpha:.13),blurRadius:18,offset:const Offset(0,7)),
          const BoxShadow(color:Color(0x99030812),blurRadius:9,offset:Offset(0,6)),
          const BoxShadow(color:Color(0x1AFFFFFF),blurRadius:1,offset:Offset(0,-1)),
        ],
      ),
      child:Padding(
        padding:const EdgeInsets.all(14),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            RuntimeBrandMark(runtimeId:runtime.id,size:58),
            const SizedBox(width:12),
            Expanded(child:Column(
              crossAxisAlignment:CrossAxisAlignment.start,
              children:[
                Text(runtime.name,style:const TextStyle(
                  color:Colors.white,fontSize:14,fontWeight:FontWeight.w900)),
                const SizedBox(height:4),
                Text(runtime.description,style:const TextStyle(
                  color:Color(0xFFB3C1D6),fontSize:10,height:1.45)),
                const SizedBox(height:7),
                Wrap(spacing:6,runSpacing:5,children:[
                  _runtimeTag(runtime.estimatedSize,Icons.storage_rounded,accent),
                  _runtimeTag(runtime.canDownload?'ARM64':'قيد التجهيز',
                    runtime.canDownload?Icons.memory_rounded:Icons.hourglass_top_rounded,accent),
                ]),
              ],
            )),
            const SizedBox(width:5),
            if(isInstalled)
              stateChip(states[runtime.id]??'installed')
            else if(!runtime.canDownload)
              const _RuntimeStatusPill(label:'قيد التجهيز',color:Color(0xFFA78BFA)),
          ]),
          const SizedBox(height:12),
          Container(
            height:1,
            decoration:BoxDecoration(
              gradient:LinearGradient(colors:[
                accent.withValues(alpha:.0),accent.withValues(alpha:.45),
                const Color(0x2238BDF8),
              ]),
            ),
          ),
          const SizedBox(height:9),
          Row(children:[
            Icon(isInstalled?Icons.verified_rounded:Icons.inventory_2_outlined,
              size:15,color:isInstalled?const Color(0xFF6EE7B7):const Color(0xFF91A4C1)),
            const SizedBox(width:6),
            Expanded(child:Text(
              isInstalled?'المحرك موجود داخل مساحة التطبيق':'حزمة مستقلة • لا تعدّل محرك بناء Flutter',
              style:const TextStyle(color:Color(0xFF9EADC4),fontSize:9.5))),
            if(runtime.canDownload&&!isInstalled)
              FilledButton.icon(
                style:FilledButton.styleFrom(
                  backgroundColor:accent.withValues(alpha:.18),
                  foregroundColor:Colors.white,
                  side:BorderSide(color:accent.withValues(alpha:.7)),
                  padding:const EdgeInsets.symmetric(horizontal:12,vertical:9),
                  shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),
                  elevation:0,
                ),
                onPressed:busy?null:()=>perform(runtime,'install'),
                icon:active
                  ?const SizedBox(width:14,height:14,child:CircularProgressIndicator(strokeWidth:2))
                  :const Icon(Icons.download_rounded,size:16),
                label:const Text('تثبيت',style:TextStyle(fontSize:10,fontWeight:FontWeight.w800)),
              ),
            if(runtime.canDownload&&isInstalled)
              Wrap(spacing:1,children:[
                TextButton(
                  onPressed:busy?null:()=>perform(runtime,'verify'),
                  style:TextButton.styleFrom(foregroundColor:const Color(0xFF7DD3FC)),
                  child:const Text('فحص',style:TextStyle(fontSize:10))),
                PopupMenuButton<String>(
                  tooltip:'خيارات المحرك',enabled:!busy,
                  onSelected:(value)=>perform(runtime,value),
                  itemBuilder:(_)=>const [
                    PopupMenuItem(value:'update',child:Text('تحديث')),
                    PopupMenuItem(value:'remove',child:Text('إزالة')),
                  ],
                  icon:const Icon(Icons.more_vert_rounded,color:Color(0xFFB6C5DA),size:19),
                ),
              ]),
          ]),
        ]),
      ),
    );
  }

  Widget _runtimeTag(String label,IconData icon,Color accent) {
    return Container(
      padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),
      decoration:BoxDecoration(
        color:accent.withValues(alpha:.10),
        borderRadius:BorderRadius.circular(8),
        border:Border.all(color:accent.withValues(alpha:.27)),
      ),
      child:Row(mainAxisSize:MainAxisSize.min,children:[
        Icon(icon,size:11,color:accent),
        const SizedBox(width:4),
        Text(label,style:TextStyle(color:accent,fontSize:8.5,fontWeight:FontWeight.w700)),
      ]),
    );
  }
}


class _RuntimeStatusPill extends StatelessWidget {
  final String label;
  final Color color;
  const _RuntimeStatusPill({required this.label,required this.color});
  @override
  Widget build(BuildContext context)=>Container(
    padding:const EdgeInsets.symmetric(horizontal:7,vertical:5),
    decoration:BoxDecoration(
      color:color.withValues(alpha:.12),
      borderRadius:BorderRadius.circular(9),
      border:Border.all(color:color.withValues(alpha:.4)),
    ),
    child:Text(label,style:TextStyle(color:color,fontSize:8,fontWeight:FontWeight.w800)),
  );
}

/// Offline, brand-coloured 3D wordmarks for each runtime. The raised,
/// beveled treatment keeps every language identifiable without network assets.
class RuntimeBrandMark extends StatelessWidget {
  final String runtimeId;
  final double size;
  const RuntimeBrandMark({super.key,required this.runtimeId,this.size=52});

  static Color accentFor(String id)=>switch(id){
    'python'=>const Color(0xFFFFD43B),
    'node'=>const Color(0xFF68A063),
    'java'=>const Color(0xFFF89820),
    'php'=>const Color(0xFF8993BE),
    'ruby'=>const Color(0xFFCC342D),
    'go'=>const Color(0xFF00ADD8),
    'rust'=>const Color(0xFFDEA584),
    'clang'=>const Color(0xFF8C7BFF),
    'dotnet'=>const Color(0xFF9B75FF),
    'lua'=>const Color(0xFF5B8DEF),
    'perl'=>const Color(0xFF8EA5D8),
    'bash'=>const Color(0xFF4EAA25),
    'dart'=>const Color(0xFF0175C2),
    'kotlin'=>const Color(0xFFB184F8),
    'swift'=>const Color(0xFFF05138),
    'powershell'=>const Color(0xFF5391FE),
    _=>const Color(0xFF38BDF8),
  };

  static String markFor(String id)=>switch(id){
    'python'=>'Py',
    'node'=>'JS',
    'java'=>'J',
    'php'=>'php',
    'ruby'=>'♦',
    'go'=>'Go',
    'rust'=>'R',
    'clang'=>'C++',
    'dotnet'=>'.NET',
    'lua'=>'Lua',
    'perl'=>'Pl',
    'bash'=>'>_',
    'dart'=>'D',
    'kotlin'=>'K',
    'swift'=>'Sw',
    'powershell'=>'PS',
    _=>id.toUpperCase(),
  };

  static IconData? logoFor(String id)=>switch(id){
    'python'=>SimpleIcons.python,
    'node'=>SimpleIcons.nodedotjs,
    'java'=>SimpleIcons.openjdk,
    'php'=>SimpleIcons.php,
    'ruby'=>SimpleIcons.ruby,
    'go'=>SimpleIcons.go,
    'rust'=>SimpleIcons.rust,
    'clang'=>SimpleIcons.cplusplus,
    'dotnet'=>SimpleIcons.dotnet,
    'lua'=>SimpleIcons.lua,
    'perl'=>SimpleIcons.perl,
    'bash'=>SimpleIcons.gnubash,
    'dart'=>SimpleIcons.dart,
    'kotlin'=>SimpleIcons.kotlin,
    'swift'=>SimpleIcons.swift,
    _=>null,
  };

  @override
  Widget build(BuildContext context){
    final accent=accentFor(runtimeId);
    final mark=markFor(runtimeId);
    final logo=logoFor(runtimeId);
    return Container(
      width:size,height:size,
      padding:const EdgeInsets.all(3),
      decoration:BoxDecoration(
        gradient:LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color.lerp(Colors.white,accent,.55)!,accent,Color.lerp(accent,const Color(0xFF080E1B),.68)!],
        ),
        borderRadius:BorderRadius.circular(size*.29),
        border:Border.all(color:Colors.white.withValues(alpha:.55),width:1),
        boxShadow:[
          BoxShadow(color:accent.withValues(alpha:.36),blurRadius:size*.30,offset:Offset(0,size*.10)),
          BoxShadow(color:const Color(0xCC050A14),blurRadius:size*.12,offset:Offset(0,size*.09)),
        ],
      ),
      child:Container(
        alignment:Alignment.center,
        decoration:BoxDecoration(
          gradient:LinearGradient(
            begin:Alignment.topLeft,end:Alignment.bottomRight,
            colors:[Colors.white.withValues(alpha:.24),Colors.black.withValues(alpha:.23)],
          ),
          borderRadius:BorderRadius.circular(size*.23),
          border:Border.all(color:Colors.white.withValues(alpha:.18)),
        ),
        child:Stack(alignment:Alignment.center,children:[
          Positioned(
            top:size*.06,right:size*.10,
            child:Container(width:size*.22,height:size*.07,
              decoration:BoxDecoration(color:Colors.white.withValues(alpha:.26),
                borderRadius:BorderRadius.circular(10))),
          ),
          if(logo!=null)
            Icon(logo,size:size*.48,color:Colors.white,
              shadows:const [
                Shadow(color:Color(0x99000000),blurRadius:3,offset:Offset(0,2)),
                Shadow(color:Color(0x55FFFFFF),blurRadius:1,offset:Offset(0,-1)),
              ])
          else
            FittedBox(
              fit:BoxFit.scaleDown,
              child:Text(mark,maxLines:1,
                style:TextStyle(
                  color:Colors.white,
                  fontSize:size * (mark.length > 3 ? 0.22 : mark.length > 2 ? 0.28 : 0.39),
                  fontWeight:FontWeight.w900,
                  letterSpacing:-.8,
                  shadows:const [
                    Shadow(color:Color(0x88000000),blurRadius:3,offset:Offset(0,2)),
                    Shadow(color:Color(0x55FFFFFF),blurRadius:1,offset:Offset(0,-1)),
                  ],
                )),
            ),
        ]),
      ),
    );
  }
}
