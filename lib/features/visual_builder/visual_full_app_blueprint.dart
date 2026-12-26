import 'dart:convert';
import 'visual_ai_prompt_generator.dart';
import 'visual_database_runtime.dart';

class VisualFullAppPageBlueprint {
  const VisualFullAppPageBlueprint({required this.title,required this.nodes,this.accessLevel='public',this.requiredRole='',this.redirectPageIndex});
  final String title,accessLevel,requiredRole;
  final List<Map<String,dynamic>> nodes;
  final int? redirectPageIndex;
  Map<String,dynamic> toJson()=>{'title':title,'nodes':nodes,'accessLevel':accessLevel,'requiredRole':requiredRole,'redirectPageIndex':redirectPageIndex};
}
class VisualFullAppBlueprint {
  const VisualFullAppBlueprint({required this.title,required this.intent,required this.pages,required this.databaseSchema,required this.seedData,required this.variables,required this.auth,required this.mode});
  final String title,intent;
  final List<VisualFullAppPageBlueprint> pages;
  final VisualDatabaseSchema databaseSchema;
  final Map<String,List<Map<String,Object?>>> seedData;
  final List<Map<String,dynamic>> variables;
  final Map<String,Object?> auth;
  final VisualAiGenerationMode mode;
  Map<String,dynamic> toJson()=>{'schemaVersion':1,'kind':'fullApp','title':title,'intent':intent,'mode':mode.name,'pages':pages.map((p)=>p.toJson()).toList(),'databaseSchema':databaseSchema.toJson(),'seedData':seedData,'variables':variables,'auth':auth};
}
class VisualFullAppBlueprintSynthesizer {
  const VisualFullAppBlueprintSynthesizer();
  Future<VisualFullAppBlueprint> generate(String prompt,{int firstNodeId=1,VisualAiCloudProvider? cloudProvider,String? apiKey}) async {
    final value=prompt.trim();
    if(value.isEmpty)throw const FormatException('اكتب وصف التطبيق أولاً.');
    if(value.length>2000)throw const FormatException('وصف التطبيق طويل جداً (الحد 2000 حرف).');
    if(cloudProvider!=null)return _fromCloud(await cloudProvider.generateAst(value,apiKey:apiKey),firstNodeId);
    return _offline(value,firstNodeId);
  }
  VisualFullAppBlueprint _fromCloud(Map<String,dynamic> json,int firstNodeId){
    if(json['schemaVersion']!=1||json['kind']!='fullApp')throw const FormatException('إصدار Project Blueprint JSON غير مدعوم.');
    final raw=json['pages'];
    if(raw is! List||raw.isEmpty||raw.length>30)throw const FormatException('يجب أن يحتوي المخطط على شاشة واحدة إلى 30 شاشة.');
    final ids=<int>{};
    var generatedId=firstNodeId;
    const allowed={'column','row','container','card','listView','drawer','padding','center','expanded','heading','text','button','image','input','icon','divider','spacer','nav'};
    List<Map<String,dynamic>> nodes(List source)=>source.map((v){
      if(v is! Map)throw const FormatException('عنصر واجهة غير صالح.');
      final n=Map<String,dynamic>.from(v),sourceId=(n['id'] as num?)?.toInt();
      if(sourceId==null||!ids.add(sourceId)||!allowed.contains(n['type']))throw const FormatException('معرّف أو نوع عنصر واجهة غير صالح.');
      n['id']=generatedId++;
      n['properties']=Map<String,dynamic>.from((n['properties'] as Map?)??const {});
      n['events']=Map<String,dynamic>.from((n['events'] as Map?)??const {});
      n['children']=nodes((n['children'] as List?)??const []);
      return n;
    }).toList();
    final pages=raw.whereType<Map>().map((v){
      final p=Map<String,dynamic>.from(v),access=p['accessLevel']?.toString()??'public';
      if(!{'public','authenticated','role'}.contains(access)||p['nodes'] is! List)throw const FormatException('إعدادات الشاشة أو حمايتها غير صالحة.');
      return VisualFullAppPageBlueprint(title:p['title']?.toString()??'شاشة جديدة',nodes:nodes(p['nodes'] as List),accessLevel:access,requiredRole:p['requiredRole']?.toString()??'',redirectPageIndex:(p['redirectPageIndex'] as num?)?.toInt());
    }).toList();
    if(json['databaseSchema'] is! Map)throw const FormatException('مخطط قاعدة البيانات مفقود.');
    final schema=VisualDatabaseSchema.fromJson(Map<String,Object?>.from(json['databaseSchema'] as Map));
    final errors=schema.validate();if(errors.isNotEmpty)throw FormatException(errors.first);
    final seeds=<String,List<Map<String,Object?>>>{};
    if(json['seedData'] is Map){for(final e in (json['seedData'] as Map).entries){
      if(!schema.tables.any((t)=>t.name==e.key)||e.value is! List)throw const FormatException('بيانات أولية تشير إلى جدول غير موجود.');
      seeds[e.key.toString()]=(e.value as List).whereType<Map>().map((r)=>Map<String,Object?>.from(r)).toList();
    }}
    return VisualFullAppBlueprint(title:json['title']?.toString()??'تطبيق جديد',intent:json['intent']?.toString()??'custom',pages:pages,databaseSchema:schema,seedData:seeds,variables:(json['variables'] as List? ?? const []).whereType<Map>().map((v)=>Map<String,dynamic>.from(v)).toList(),auth:Map<String,Object?>.from((json['auth'] as Map?)??const {}),mode:VisualAiGenerationMode.cloud);
  }
  VisualFullAppBlueprint _offline(String prompt,int firstId){
    final t=prompt.toLowerCase();
    final shop=_has(t,['shop','store','product','cart','متجر','منتج','السلة','التسوق']);
    final tasks=_has(t,['task','todo','مهام','مهمة','إدارة المهام']);
    final admin=_has(t,['admin','dashboard','management','إدارة','مدير','لوحة التحكم']);
    final auth=admin||_has(t,['login','sign in','auth','account','تسجيل الدخول','دخول','حساب']);
    final intent=shop?'shop':tasks?'tasks':'custom';
    final title=shop?'تطبيق متجر إلكتروني':tasks?'تطبيق إدارة المهام':'تطبيق '+_shortTitle(prompt);
    var id=firstId;
    Map<String,dynamic> n(String type,String text,{List<Map<String,dynamic>> children=const [],Map<String,String> events=const {},Map<String,dynamic> props=const {}})=>{'schemaVersion':1,'id':id++,'type':type,'properties':{'text':text,'color':0xFF1F2937,'background':0xFFFFFFFF,'size':type=='heading'?24:15,'padding':10,'radius':14,'height':0,'width':0,'spacing':8,'marginHorizontal':0,'alignment':'stretch','fontFamily':'Cairo',...props},'events':events,'children':children};
    Map<String,dynamic> b(String type,Map<String,Object?> inputs,{Map<String,dynamic>? next})=>{'id':'full_app_'+id.toString()+'_'+type,'type':type,'inputs':inputs,if(next!=null)'next':next};
    Map<String,dynamic> msg(String text)=>b('showMessage',{'message':text});
    Map<String,String> tap(List<Map<String,dynamic>> blocks)=>{'__visualBlocks_onPressed':jsonEncode(blocks)};
    final tables=<VisualDatabaseTable>[],seed=<String,List<Map<String,Object?>>>{};
    if(shop){
      tables.addAll([
        VisualDatabaseTable(name:'products',columns:const [VisualDatabaseColumn(name:'id',type:VisualDatabaseColumnType.integer,primaryKey:true,autoIncrement:true),VisualDatabaseColumn(name:'name',notNull:true),VisualDatabaseColumn(name:'price',type:VisualDatabaseColumnType.real,notNull:true),VisualDatabaseColumn(name:'description'),VisualDatabaseColumn(name:'stock',type:VisualDatabaseColumnType.integer,defaultValue:'10')]),
        VisualDatabaseTable(name:'cart_items',columns:const [VisualDatabaseColumn(name:'id',type:VisualDatabaseColumnType.integer,primaryKey:true,autoIncrement:true),VisualDatabaseColumn(name:'product_id',type:VisualDatabaseColumnType.integer,notNull:true,referencesTable:'products',referencesColumn:'id'),VisualDatabaseColumn(name:'quantity',type:VisualDatabaseColumnType.integer,defaultValue:'1')]),
        VisualDatabaseTable(name:'orders',columns:const [VisualDatabaseColumn(name:'id',type:VisualDatabaseColumnType.integer,primaryKey:true,autoIncrement:true),VisualDatabaseColumn(name:'total',type:VisualDatabaseColumnType.real,notNull:true),VisualDatabaseColumn(name:'status',defaultValue:'pending'),VisualDatabaseColumn(name:'created_at')]),
      ]);
      seed['products']=[{'name':'سماعات لاسلكية','price':25.0,'description':'صوت نقي واتصال سريع','stock':12},{'name':'ساعة ذكية','price':40.0,'description':'متابعة النشاط اليومي','stock':8},{'name':'حقيبة عملية','price':18.5,'description':'تصميم خفيف وأنيق','stock':20}];
      seed['cart_items']=[];seed['orders']=[];
    }else if(tasks){
      tables.add(VisualDatabaseTable(name:'tasks',columns:const [VisualDatabaseColumn(name:'id',type:VisualDatabaseColumnType.integer,primaryKey:true,autoIncrement:true),VisualDatabaseColumn(name:'title',notNull:true),VisualDatabaseColumn(name:'done',type:VisualDatabaseColumnType.boolean,defaultValue:'0'),VisualDatabaseColumn(name:'created_at')]));
      seed['tasks']=[{'title':'مراجعة المهام اليومية','done':0,'created_at':'اليوم'},{'title':'إعداد خطة العمل','done':0,'created_at':'اليوم'}];
    }
    tables.add(VisualDatabaseTable(name:'app_users',columns:const [VisualDatabaseColumn(name:'id',type:VisualDatabaseColumnType.integer,primaryKey:true,autoIncrement:true),VisualDatabaseColumn(name:'email',notNull:true),VisualDatabaseColumn(name:'role',defaultValue:'user')]));
    seed['app_users']=[{'email':'admin@example.com','role':'admin'},{'email':'user@example.com','role':'user'}];
    final login=<Map<String,dynamic>>[
      n('heading','تسجيل الدخول'),n('text','أدخل بيانات حسابك للمتابعة.'),
      n('input','البريد الإلكتروني',props:{'textVariable':'authEmail'}),n('input','كلمة المرور',props:{'textVariable':'authPassword'}),
      n('button','دخول',events:tap([b('authSignIn',{'identity':'authEmail','password':'authPassword','variable':'currentUser'}),b('setVariable',{'name':'isAuthenticated','expression':'true'},next:msg('تم تسجيل الدخول بنجاح.'))])),
    ];
    final home=<Map<String,dynamic>>[
      n('heading',shop?'متجر المنتجات':tasks?'مهامي':'الرئيسية'),
      n('text',shop?'تصفح المنتجات وأضف ما تحتاجه إلى السلة.':tasks?'تابع أعمالك اليومية وأنجزها.':prompt),
      if(shop)n('listView','products',props:{'textVariable':'database.products','sharedValueKey':'database.products'},children:[
        n('card','',children:[n('heading','{{item.name}}',props:{'textVariable':'item.name'}),n('text','{{item.price}}',props:{'textVariable':'item.price'}),n('button','إضافة للسلة',events:tap([b('dbInsert',{'table':'cart_items','values':{'product_id':'item.id','quantity':1},'variable':'lastCartItemId'}),msg('تمت إضافة المنتج إلى السلة.')]))]),
      ]),
      if(tasks)n('listView','tasks',props:{'textVariable':'database.tasks'},children:[n('row','',children:[n('text','{{item.title}}',props:{'textVariable':'item.title'}),n('button','تم',events:tap([b('dbUpdate',{'table':'tasks','values':{'done':1},'where':{'id':'item.id'},'variable':'updatedTaskCount'}),msg('تم تحديث المهمة.') ])),n('button','حذف',events:tap([b('dbDelete',{'table':'tasks','where':{'id':'item.id'},'variable':'deletedTaskCount'}),msg('تم حذف المهمة.')]))])]),
      if(shop)n('button','عرض السلة',events:tap([b('navigate',{'screenId':auth?3:2})])),
      if(tasks)n('button','إضافة مهمة',events:tap([b('dbInsert',{'table':'tasks','values':{'title':'مهمة جديدة','done':0},'variable':'newTaskId'}),msg('تمت إضافة المهمة.')])),
      if(admin)n('button','لوحة الإدارة',events:tap([b('navigate',{'screenId':shop?4:3})])),
    ];
    final cart=<Map<String,dynamic>>[
      n('heading','سلة المشتريات'),n('listView','cart_items',props:{'textVariable':'database.cart_items'},children:[
        n('text','المنتج رقم {{item.product_id}} × {{item.quantity}}'),
        n('button','إزالة',events:tap([b('dbDelete',{'table':'cart_items','where':{'id':'item.id'},'variable':'removedCartItems'}),msg('تم حذف العنصر من السلة.')]))
      ]),
      n('button','إتمام الطلب',events:tap([b('dbInsert',{'table':'orders','values':{'total':0.0,'status':'pending','created_at':'now'},'variable':'newOrderId'}),msg('تم تسجيل الطلب تجريبياً.')]))
    ];
    final dash=<Map<String,dynamic>>[
      n('heading','لوحة الإدارة'),n('text','إدارة بيانات التطبيق ومراجعة النشاط.'),
      n('button','تحديث البيانات',events:tap([b('dbQuery',{'table':shop?'products':tasks?'tasks':'app_users','variable':'adminRecords'}),msg('تم تحديث بيانات لوحة الإدارة.')])),
      n('button','العودة للرئيسية',events:tap([b('navigate',{'screenId':auth?2:1})]))
    ];
    final pages=<VisualFullAppPageBlueprint>[];
    if(auth)pages.add(VisualFullAppPageBlueprint(title:'تسجيل الدخول',nodes:[n('column','',children:login,props:{'padding':18,'spacing':12})],redirectPageIndex:1));
    pages.add(VisualFullAppPageBlueprint(title:shop?'الرئيسية':tasks?'المهام':'الرئيسية',nodes:[n('column','',children:home,props:{'padding':16,'spacing':12})],accessLevel:auth?'authenticated':'public',redirectPageIndex:auth?0:null));
    if(shop)pages.add(VisualFullAppPageBlueprint(title:'سلة المشتريات',nodes:[n('column','',children:cart,props:{'padding':16,'spacing':12})],accessLevel:auth?'authenticated':'public',redirectPageIndex:auth?0:null));
    if(admin)pages.add(VisualFullAppPageBlueprint(title:'لوحة الإدارة',nodes:[n('column','',children:dash,props:{'padding':16,'spacing':12})],accessLevel:'role',requiredRole:'admin',redirectPageIndex:auth?0:1));
    return VisualFullAppBlueprint(title:title,intent:intent,pages:pages,databaseSchema:VisualDatabaseSchema(tables:tables),seedData:seed,variables:[
      {'name':'isAuthenticated','type':'bool','value':auth?'false':'true'},{'name':'authEmail','type':'String','value':''},{'name':'authPassword','type':'String','value':''},{'name':'currentUser','type':'Map','value':'{}'},
      if(shop){'name':'lastCartItemId','type':'int','value':'0'},if(tasks){'name':'newTaskId','type':'int','value':'0'}
    ],auth:{'provider':'local','enabled':auth,'roles':['user','admin'],'defaultRole':'user','adminRole':'admin','loginPageIndex':auth?0:null},mode:VisualAiGenerationMode.offline);
  }
  bool _has(String value,List<String> words)=>words.any(value.contains);
  String _shortTitle(String prompt){final clean=prompt.replaceAll(RegExp(r'[\n\r]+'),' ').trim();return clean.length>28?clean.substring(0,28)+'…':clean;}
}
