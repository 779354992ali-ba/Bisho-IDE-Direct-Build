import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/services/language_runtime_catalog.dart';
import '../../core/services/language_runtime_service.dart';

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
      backgroundColor:colors.surface,
      appBar:AppBar(title:const Text('مترجمات ومحركات اللغات'),
        actions:[
          IconButton(tooltip:'تشخيص بيئة المحركات',onPressed:busy?null:runDiagnostics,icon:const Icon(Icons.health_and_safety_rounded)),
          IconButton(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh_rounded)),
        ]),
      body:loading?const Center(child:CircularProgressIndicator()):ListView(
        padding:const EdgeInsets.all(16),
        children:[
          Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(
            borderRadius:BorderRadius.circular(18),gradient:LinearGradient(colors:[colors.primary.withValues(alpha:.18),colors.surfaceContainerHigh]),
            border:Border.all(color:colors.primary.withValues(alpha:.35))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[Icon(Icons.memory_rounded,color:colors.primary,size:28),const SizedBox(width:10),
                Expanded(child:Text('مركز المترجمات وبيئات التشغيل',style:TextStyle(fontSize:17,fontWeight:FontWeight.w800)))]),
              const SizedBox(height:9),
              Text('نزّل كل محرك على حدة أو ثبّت جميع المحركات المتاحة. تعمل المحركات محلياً دون إنترنت بعد اكتمال التنزيل.',
                style:TextStyle(color:colors.onSurfaceVariant,height:1.5,fontSize:12)),
              const SizedBox(height:8),
              Text('بيئة اللغات مستقلة عن محرك Linux/PRoot وFlutter المستخدم في بناء التطبيقات.',
                style:TextStyle(color:colors.primary,fontSize:11,fontWeight:FontWeight.w700)),
              const SizedBox(height:12),
              Row(children:[Icon(rootfs?Icons.verified_rounded:Icons.cloud_download_outlined,color:rootfs?Colors.greenAccent:Colors.amber),
                const SizedBox(width:7),Expanded(child:Text(rootfs?'بيئة ARM64 الأساسية جاهزة':'سيتم تنزيل بيئة ARM64 عند أول تثبيت',style:const TextStyle(fontSize:11))),
                Text(count.toString()+' / '+LanguageRuntimeCatalog.downloadable.length.toString(),style:TextStyle(color:colors.primary,fontWeight:FontWeight.w800))]),
            ])),
          const SizedBox(height:12),
          SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:busy?null:installAll,
            icon:const Icon(Icons.download_for_offline_rounded),label:const Text('تثبيت جميع المحركات المتاحة'))),
          const SizedBox(height:12),
          Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:colors.surfaceContainerHigh,
            borderRadius:BorderRadius.circular(12),border:Border.all(color:colors.outlineVariant)),
            child:Row(children:[Icon(busy?Icons.sync_rounded:Icons.info_outline_rounded,color:colors.primary,size:19),const SizedBox(width:9),
              Expanded(child:Semantics(
                liveRegion:true,
                label:'حالة عمليات المحركات',
                child:Text(status,style:TextStyle(fontSize:11,height:1.5,color:colors.onSurfaceVariant)),
              )),
              if(busy) TextButton.icon(onPressed:cancelOperation,icon:const Icon(Icons.close_rounded,size:16),
                label:const Text('إلغاء',style:TextStyle(fontSize:10)),style:TextButton.styleFrom(foregroundColor:Colors.redAccent))])),
          if(lastReport!=null&&!busy) Align(alignment:AlignmentDirectional.centerStart,child:TextButton.icon(
            onPressed:()=>Clipboard.setData(ClipboardData(text:lastReport!)),
            icon:const Icon(Icons.copy_rounded,size:16),label:const Text('نسخ تقرير الفشل',style:TextStyle(fontSize:11)))),
          const SizedBox(height:16),
          TextField(
            controller:searchController,
            textInputAction:TextInputAction.search,
            onChanged:(value)=>setState(()=>searchQuery=value),
            decoration:InputDecoration(
              hintText:'ابحث عن لغة أو محرك...',
              prefixIcon:const Icon(Icons.search_rounded),
              suffixIcon:searchQuery.isEmpty?null:IconButton(
                tooltip:'مسح البحث',
                onPressed:()=>setState((){
                  searchController.clear();
                  searchQuery='';
                }),
                icon:const Icon(Icons.close_rounded),
              ),
            ),
          ),
          const SizedBox(height:12),
          Row(children:[const Expanded(child:Text('قائمة المحركات',style:TextStyle(fontSize:15,fontWeight:FontWeight.w800))),
            Text(runtimes.length.toString()+' / '+allRuntimes.length.toString()+' لغة',style:TextStyle(color:colors.onSurfaceVariant,fontSize:11))]),
          const SizedBox(height:8),
          if(runtimes.isEmpty)
            Padding(
              padding:const EdgeInsets.symmetric(vertical:28),
              child:Column(children:[
                Icon(Icons.search_off_rounded,size:34,color:colors.onSurfaceVariant),
                const SizedBox(height:8),
                Text('لا توجد محركات تطابق البحث',style:TextStyle(color:colors.onSurfaceVariant)),
              ]),
            )
          else
            for(final runtime in runtimes) runtimeCard(runtime),
          const SizedBox(height:12),
          Container(
            padding:const EdgeInsets.all(14),
            decoration:BoxDecoration(
              borderRadius:BorderRadius.circular(16),
              gradient:LinearGradient(
                begin:Alignment.topRight,
                end:Alignment.bottomLeft,
                colors:[colors.primary.withValues(alpha:.16),colors.surfaceContainerHigh],
              ),
              border:Border.all(color:colors.primary.withValues(alpha:.28)),
            ),
            child:Row(children:[
              Container(
                width:42,height:42,
                decoration:BoxDecoration(
                  color:colors.primary.withValues(alpha:.12),
                  borderRadius:BorderRadius.circular(12),
                ),
                child:Icon(Icons.tune_rounded,color:colors.primary),
              ),
              const SizedBox(width:11),
              Expanded(child:Column(
                crossAxisAlignment:CrossAxisAlignment.start,
                children:[
                  const Text('إدارة المحركات',style:TextStyle(fontWeight:FontWeight.w800)),
                  const SizedBox(height:3),
                  Text('تشخيص بيئة التشغيل ومراجعة حالة اللغات المثبتة',
                    style:TextStyle(fontSize:10,color:colors.onSurfaceVariant)),
                ],
              )),
              FilledButton.tonalIcon(
                onPressed:busy?null:runDiagnostics,
                icon:const Icon(Icons.health_and_safety_rounded,size:17),
                label:const Text('تشخيص',style:TextStyle(fontSize:10)),
              ),
            ]),
          ),
          const SizedBox(height:12),
          Text('تتحقق Alpine من توقيع المستودعات الرسمية وبصمات الحزم وتبعياتها قبل التثبيت. المحركات غير المتوافقة مع ARM64 تبقى معطلة.',
            style:TextStyle(fontSize:10,height:1.5,color:colors.onSurfaceVariant)),
        ],
      ),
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
    final colors = Theme.of(context).colorScheme;
    final isInstalled = installed[runtime.id] == true;
    final active = busy && (busyId == runtime.id || busyId == 'all');
    final accent = switch (runtime.id) {
      'python' => const Color(0xFFFBBF24),
      'node' => const Color(0xFF4ADE80),
      'java' => const Color(0xFFF97316),
      'php' => const Color(0xFF60A5FA),
      'ruby' => const Color(0xFFFB7185),
      'go' => const Color(0xFF38BDF8),
      'rust' => const Color(0xFFFB923C),
      'clang' => const Color(0xFFA78BFA),
      'dotnet' => const Color(0xFF818CF8),
      'lua' => const Color(0xFF22D3EE),
      'perl' => const Color(0xFF93C5FD),
      'bash' => const Color(0xFF34D399),
      _ => colors.primary,
    };
    final languageIcon = switch (runtime.id) {
      'python' => Icons.terminal_rounded,
      'node' => Icons.code_rounded,
      'java' => Icons.memory_rounded,
      'php' => Icons.code_rounded,
      'ruby' => Icons.settings_rounded,
      'go' => Icons.speed_rounded,
      'rust' => Icons.settings_rounded,
      'clang' => Icons.memory_rounded,
      'dotnet' => Icons.storage_rounded,
      'lua' => Icons.code_rounded,
      'perl' => Icons.storage_rounded,
      'bash' => Icons.keyboard_rounded,
      _ => Icons.code_rounded,
    };
    return Card(
      color: colors.surfaceContainerHigh,
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isInstalled
              ? colors.tertiary.withValues(alpha: .55)
              : accent.withValues(alpha: .25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: .28)),
                  ),
                  child: Icon(languageIcon, color: accent, size: 25),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(runtime.name,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                      const SizedBox(height: 4),
                      Text(runtime.description,
                        style: TextStyle(fontSize: 10, height: 1.4, color: colors.onSurfaceVariant)),
                    ],
                  ),
                ),
                if (isInstalled)
                  stateChip(states[runtime.id] ?? 'installed')
                else if (!runtime.canDownload)
                  const Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('قيد التجهيز', style: TextStyle(fontSize: 9)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant.withValues(alpha: .65))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.storage_rounded, size: 15, color: colors.onSurfaceVariant),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text('الحجم التقريبي: ${runtime.estimatedSize}',
                          style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant)),
                      ),
                    ],
                  ),
                  if (runtime.canDownload && !isInstalled) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.tonalIcon(
                        onPressed: busy ? null : () => perform(runtime, 'install'),
                        icon: active
                            ? const SizedBox(width: 14, height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.download_rounded, size: 16),
                        label: const Text('تنزيل وتثبيت', style: TextStyle(fontSize: 10)),
                      ),
                    ),
                  ],
                  if (runtime.canDownload && isInstalled) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: busy ? null : () => perform(runtime, 'verify'),
                          child: const Text('فحص', style: TextStyle(fontSize: 10)),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'خيارات المحرك',
                          enabled: !busy,
                          onSelected: (value) => perform(runtime, value),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'update', child: Text('تحديث')),
                            PopupMenuItem(value: 'remove', child: Text('إزالة')),
                          ],
                          icon: const Icon(Icons.more_vert_rounded, size: 19),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
