
enum VisualDatabaseColumnType { integer, text, real, boolean }

class VisualDatabaseColumn {
  const VisualDatabaseColumn({required this.name,this.type=VisualDatabaseColumnType.text,this.primaryKey=false,this.autoIncrement=false,this.notNull=false,this.defaultValue,this.referencesTable,this.referencesColumn});
  final String name;
  final VisualDatabaseColumnType type;
  final bool primaryKey,autoIncrement,notNull;
  final String? defaultValue,referencesTable,referencesColumn;
  String get sqlType=>switch(type){VisualDatabaseColumnType.integer||VisualDatabaseColumnType.boolean=>'INTEGER',VisualDatabaseColumnType.real=>'REAL',VisualDatabaseColumnType.text=>'TEXT'};
  Map<String,Object?> toJson()=>{'name':name,'type':type.name,'primaryKey':primaryKey,'autoIncrement':autoIncrement,'notNull':notNull,'defaultValue':defaultValue,'referencesTable':referencesTable,'referencesColumn':referencesColumn};
  factory VisualDatabaseColumn.fromJson(Map<String,Object?> j)=>VisualDatabaseColumn(name:j['name']?.toString()??'',type:VisualDatabaseColumnType.values.firstWhere((t)=>t.name==(j['type']?.toString()??'text'),orElse:()=>VisualDatabaseColumnType.text),primaryKey:j['primaryKey']==true,autoIncrement:j['autoIncrement']==true,notNull:j['notNull']==true,defaultValue:j['defaultValue']?.toString(),referencesTable:j['referencesTable']?.toString(),referencesColumn:j['referencesColumn']?.toString());
}

class VisualDatabaseTable {
  VisualDatabaseTable({required this.name,List<VisualDatabaseColumn>? columns}):columns=columns??<VisualDatabaseColumn>[];
  final String name;
  final List<VisualDatabaseColumn> columns;
  Map<String,Object?> toJson()=>{'name':name,'columns':columns.map((c)=>c.toJson()).toList()};
  factory VisualDatabaseTable.fromJson(Map<String,Object?> j)=>VisualDatabaseTable(name:j['name']?.toString()??'',columns:(j['columns'] as List? ?? const []).whereType<Map>().map((c)=>VisualDatabaseColumn.fromJson(Map<String,Object?>.from(c))).toList());
}

class VisualDatabaseSchema {
  VisualDatabaseSchema({List<VisualDatabaseTable>? tables}):tables=tables??<VisualDatabaseTable>[];
  final List<VisualDatabaseTable> tables;
  Map<String,Object?> toJson()=>{'version':1,'tables':tables.map((t)=>t.toJson()).toList()};
  factory VisualDatabaseSchema.fromJson(Map<String,Object?> j)=>VisualDatabaseSchema(tables:(j['tables'] as List? ?? const []).whereType<Map>().map((t)=>VisualDatabaseTable.fromJson(Map<String,Object?>.from(t))).toList());
  static final RegExp _identifier=RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static bool isIdentifier(String value)=>_identifier.hasMatch(value);
  List<String> validate(){
    final errors=<String>[],tableNames=<String>{};
    for(final t in tables){
      if(!isIdentifier(t.name)){errors.add('Invalid table name: '+t.name);continue;}
      if(!tableNames.add(t.name))errors.add('Duplicate table: '+t.name);
      final names=<String>{};
      if(t.columns.isEmpty)errors.add('Table '+t.name+' has no columns.');
      for(final c in t.columns){
        if(!isIdentifier(c.name)||!names.add(c.name))errors.add('Invalid or duplicate column: '+t.name+'.'+c.name);
        if(c.autoIncrement&&(!c.primaryKey||c.type!=VisualDatabaseColumnType.integer))errors.add('AUTOINCREMENT requires INTEGER PRIMARY KEY.');
        if((c.referencesTable==null)!=(c.referencesColumn==null))errors.add('Incomplete foreign key: '+t.name+'.'+c.name);
      }
    }
    for(final t in tables){for(final c in t.columns){if(c.referencesTable!=null){final target=tables.where((x)=>x.name==c.referencesTable);if(target.isEmpty||!target.first.columns.any((x)=>x.name==c.referencesColumn))errors.add('Unknown foreign key target: '+t.name+'.'+c.name);}}}
    return errors;
  }
}

class VisualDatabasePreviewEngine {
  VisualDatabasePreviewEngine(this.schema){final e=schema.validate();if(e.isNotEmpty)throw FormatException(e.first);for(final t in schema.tables){_rows[t.name]=[];_ids[t.name]=1;}}
  final VisualDatabaseSchema schema;
  final Map<String,List<Map<String,Object?>>> _rows={};
  final Map<String,int> _ids={};
  VisualDatabaseTable _table(String name){for(final t in schema.tables){if(t.name==name)return t;}throw ArgumentError('Unknown table: '+name);}
  Future<int> insert(String name,Map<String,Object?> values) async {
    final t=_table(name),row=<String,Object?>{};
    for(final c in t.columns){var v=values[c.name];if(v==null&&c.defaultValue!=null)v=_default(c);if(v==null&&c.autoIncrement)v=_ids[name];if(v==null&&c.notNull)throw ArgumentError('NOT NULL: '+c.name);if(v!=null)row[c.name]=_convert(c,v);}
    for(final k in values.keys){if(!t.columns.any((c)=>c.name==k))throw ArgumentError('Unknown column: '+k);}
    _foreign(t,row);
    for(final c in t.columns.where((c)=>c.primaryKey)){if(_rows[name]!.any((r)=>r[c.name]==row[c.name]))throw StateError('Duplicate primary key: '+c.name);}
    final auto=t.columns.where((c)=>c.autoIncrement);if(auto.isNotEmpty)_ids[name]=(row[auto.first.name] as int)+1;
    _rows[name]!.add(row);
    final pk=t.columns.where((c)=>c.primaryKey);return pk.isEmpty?_rows[name]!.length:(row[pk.first.name] as num?)?.toInt()??_rows[name]!.length;
  }
  Future<List<Map<String,Object?>>> query(String name,{Map<String,Object?> where=const {},String? orderBy,bool descending=false}) async {
    final t=_table(name);final result=_rows[name]!.where((r)=>_matches(r,where)).map((r)=>Map<String,Object?>.from(r)).toList();
    if(orderBy!=null&&orderBy.isNotEmpty){if(!t.columns.any((c)=>c.name==orderBy))throw ArgumentError('Unknown order column: '+orderBy);result.sort((a,b){final x=a[orderBy],y=b[orderBy];final n=x is num&&y is num?x.compareTo(y):(x?.toString()??'').compareTo(y?.toString()??'');return descending?-n:n;});}
    return result;
  }
  Future<int> update(String name,Map<String,Object?> values,{Map<String,Object?> where=const {}}) async {
    final t=_table(name);var count=0;for(final row in _rows[name]!){if(!_matches(row,where))continue;for(final e in values.entries){final cols=t.columns.where((c)=>c.name==e.key);if(cols.isEmpty)throw ArgumentError('Unknown column: '+e.key);if(e.value==null&&cols.first.notNull)throw ArgumentError('NOT NULL: '+e.key);row[e.key]=_convert(cols.first,e.value);}_foreign(t,row);count++;}return count;
  }
  Future<int> delete(String name,{Map<String,Object?> where=const {}}) async {
    _table(name);final selected=_rows[name]!.where((r)=>_matches(r,where)).toList();
    for(final row in selected){for(final t in schema.tables){for(final c in t.columns){if(c.referencesTable==name&&_rows[t.name]!.any((r)=>r[c.name]==row[c.referencesColumn]))throw StateError('Referenced row exists in '+t.name);}}}
    _rows[name]!.removeWhere((r)=>_matches(r,where));return selected.length;
  }
  int clearTable(String name) {
    _table(name);
    final removed=_rows[name]!.length;
    _rows[name]!.clear();
    _ids[name]=1;
    return removed;
  }
  bool _matches(Map<String,Object?> row,Map<String,Object?> where){for(final e in where.entries){final a=row[e.key],v=e.value;if(v is Map&&v.length==1){final op=v.keys.first.toString(),x=v.values.first;final n=a is num&&x is num?a.compareTo(x):(a?.toString()??'').compareTo(x?.toString()??'');final ok=switch(op){'gt'=>n>0,'gte'=>n>=0,'lt'=>n<0,'lte'=>n<=0,'ne'=>a!=x,'contains'=>(a?.toString()??'').contains(x?.toString()??''),_=>a==x};if(!ok)return false;}else if(a!=v)return false;}return true;}
  Object? _default(VisualDatabaseColumn c)=>switch(c.type){VisualDatabaseColumnType.integer=>int.tryParse(c.defaultValue??''),VisualDatabaseColumnType.real=>double.tryParse(c.defaultValue??''),VisualDatabaseColumnType.boolean=>(c.defaultValue??'').toLowerCase()=='true'||c.defaultValue=='1'?1:0,VisualDatabaseColumnType.text=>c.defaultValue};
  Object? _convert(VisualDatabaseColumn c,Object? v){if(v==null)return null;return switch(c.type){VisualDatabaseColumnType.integer=>v is num?v.toInt():int.parse(v.toString()),VisualDatabaseColumnType.real=>v is num?v.toDouble():double.parse(v.toString()),VisualDatabaseColumnType.boolean=>v==true||v==1||v.toString().toLowerCase()=='true'?1:0,VisualDatabaseColumnType.text=>v.toString()};}
  void _foreign(VisualDatabaseTable t,Map<String,Object?> row){for(final c in t.columns){final value=row[c.name],target=c.referencesTable,key=c.referencesColumn;if(value!=null&&target!=null&&key!=null&&!(_rows[target]??const <Map<String,Object?>>[]).any((r)=>r[key]==value))throw StateError('Foreign key violation: '+c.name);}}
  Map<String,List<Map<String,Object?>>> snapshot()=>{for(final e in _rows.entries)e.key:e.value.map((r)=>Map<String,Object?>.from(r)).toList()};
}

class VisualDatabaseFlutterGenerator {
  const VisualDatabaseFlutterGenerator();
  String imports()=> "import 'package:sqflite/sqflite.dart';\nimport 'package:path/path.dart';";
  String generate(VisualDatabaseSchema schema){
    final errors=schema.validate();if(errors.isNotEmpty)throw FormatException(errors.first);
    final creates=<String>[],wrappers=<String>[];
    for(final t in schema.tables){
      final defs=<String>[];
      for(final c in t.columns){final p=<String>['"'+c.name+'" '+c.sqlType];if(c.primaryKey)p.add('PRIMARY KEY');if(c.autoIncrement)p.add('AUTOINCREMENT');if(c.notNull)p.add('NOT NULL');if(c.defaultValue!=null&&c.defaultValue!.isNotEmpty){final d=switch(c.type){VisualDatabaseColumnType.text=>"'"+c.defaultValue!.replaceAll("'","''")+"'",VisualDatabaseColumnType.boolean=>(c.defaultValue!.toLowerCase()=='true'||c.defaultValue=='1')?'1':'0',_=>num.tryParse(c.defaultValue!)?.toString()??'0'};p.add('DEFAULT '+d);}if(c.referencesTable!=null&&c.referencesColumn!=null)p.add('REFERENCES "'+c.referencesTable!+'"("'+c.referencesColumn!+'")');defs.add(p.join(' '));}
      creates.add("await db.execute('CREATE TABLE \""+t.name+"\" ("+defs.join(', ')+")');");
      final method=t.name.split(RegExp(r'[^A-Za-z0-9]+')).where((x)=>x.isNotEmpty).map((x)=>x[0].toUpperCase()+x.substring(1)).join();
      wrappers.add("Future<int> insert"+method+"(Map<String,Object?> values)=>insert('"+t.name+"',values);\nFuture<List<Map<String,Object?>>> query"+method+"({Map<String,Object?> where=const <String,Object?>{},String? orderBy,bool descending=false})=>query('"+t.name+"',where:where,orderBy:orderBy,descending:descending);\nFuture<int> update"+method+"(Map<String,Object?> values,{Map<String,Object?> where=const <String,Object?>{}})=>update('"+t.name+"',values,where:where);\nFuture<int> delete"+method+"({Map<String,Object?> where=const <String,Object?>{}})=>delete('"+t.name+"',where:where);");
    }
    const prefix='class VisualLocalDatabase {\n  VisualLocalDatabase._();\n  static final VisualLocalDatabase instance=VisualLocalDatabase._();\n  Database? _database;\n  Future<Database> get database async {\n    final old=_database;if(old!=null)return old;\n    final root=await getDatabasesPath();\n    final db=await openDatabase(join(root,\'bisho_app.db\'),version:1,onConfigure:(db) async { await db.execute(\'PRAGMA foreign_keys = ON\'); },onCreate:(db,version) async {\n@@CREATE@@\n    });\n    _database=db;return db;\n  }\n  String _safe(String value){if(!RegExp(r\'^[A-Za-z_][A-Za-z0-9_]*\$\').hasMatch(value))throw ArgumentError.value(value,\'identifier\');return value;}\n  Map<String,Object?> _safeMap(Map<String,Object?> values){for(final key in values.keys){_safe(key);}return values;}\n  Future<int> insert(String table,Map<String,Object?> values) async=>(await database).insert(_safe(table),_safeMap(values));\n  Future<List<Map<String,Object?>>> query(String table,{Map<String,Object?> where=const <String,Object?>{},String? orderBy,bool descending=false}) async {final order=orderBy==null||orderBy.isEmpty?null:_safe(orderBy)+(descending?\' DESC\':\' ASC\');return (await database).query(_safe(table),where:where.isEmpty?null:_safeMap(where),orderBy:order); }\n  Future<int> update(String table,Map<String,Object?> values,{Map<String,Object?> where=const <String,Object?>{}}) async=>(await database).update(_safe(table),_safeMap(values),where:where.isEmpty?null:_safeMap(where));\n  Future<int> delete(String table,{Map<String,Object?> where=const <String,Object?>{}}) async=>(await database).delete(_safe(table),where:where.isEmpty?null:_safeMap(where));\n  Future<void> close() async {final db=_database;_database=null;if(db!=null)await db.close();}\n@@WRAPPERS@@\n}';
    return prefix.replaceAll('@@CREATE@@',creates.join('\n      ')).replaceAll('@@WRAPPERS@@',wrappers.join('\n'));
  }
}
