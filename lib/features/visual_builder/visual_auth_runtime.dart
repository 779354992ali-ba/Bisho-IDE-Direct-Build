import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

class VisualAuthConfig {
  const VisualAuthConfig({
    this.provider = 'local', this.baseUrl = '',
    this.signUpPath = '/auth/signup', this.signInPath = '/auth/login',
    this.resetPasswordPath = '/auth/reset-password',
    this.emailField = 'email', this.usernameField = 'username',
    this.passwordField = 'password', this.tokenField = 'token',
    this.roleField = 'role', this.userIdField = 'id', this.userObjectPath = '',
  });
  final String provider, baseUrl, signUpPath, signInPath, resetPasswordPath;
  final String emailField, usernameField, passwordField, tokenField, roleField, userIdField, userObjectPath;
  bool get usesApi => provider == 'api';
  Map<String, Object?> toJson() => {
    'provider':provider,'baseUrl':baseUrl,'signUpPath':signUpPath,'signInPath':signInPath,
    'resetPasswordPath':resetPasswordPath,'emailField':emailField,'usernameField':usernameField,
    'passwordField':passwordField,'tokenField':tokenField,'roleField':roleField,
    'userIdField':userIdField,'userObjectPath':userObjectPath,
  };
  factory VisualAuthConfig.fromJson(Map<String,dynamic> j) => VisualAuthConfig(
    provider:j['provider']=='api'?'api':'local',baseUrl:j['baseUrl']?.toString()??'',
    signUpPath:j['signUpPath']?.toString()??'/auth/signup',signInPath:j['signInPath']?.toString()??'/auth/login',
    resetPasswordPath:j['resetPasswordPath']?.toString()??'/auth/reset-password',
    emailField:j['emailField']?.toString()??'email',usernameField:j['usernameField']?.toString()??'username',
    passwordField:j['passwordField']?.toString()??'password',tokenField:j['tokenField']?.toString()??'token',
    roleField:j['roleField']?.toString()??'role',userIdField:j['userIdField']?.toString()??'id',
    userObjectPath:j['userObjectPath']?.toString()??'',
  );
}

class VisualAuthUser {
  const VisualAuthUser({required this.id,required this.email,required this.role,this.username='',this.token});
  final String id,email,role,username;
  final String? token;
  Map<String,Object?> toJson()=>{'id':id,'email':email,'role':role,'username':username,'token':token,'isLoggedIn':true};
  factory VisualAuthUser.fromJson(Map<String,dynamic> j)=>VisualAuthUser(
    id:j['id']?.toString()??'',email:j['email']?.toString()??'',role:j['role']?.toString()??'user',
    username:j['username']?.toString()??'',token:j['token']?.toString(),
  );
}

/// SQLite local accounts or a configurable REST provider. Session tokens are
/// stored in the platform secure-storage backend, never in plain preferences.
class VisualAuthEngine {
  VisualAuthEngine({this.config=const VisualAuthConfig(),http.Client? client}):_client=client??http.Client();
  final VisualAuthConfig config;
  final http.Client _client;
  static const _sessionKey='visual_auth_current_user_v1',_tokenKey='visual_auth_token_v1';
  static const _secure=FlutterSecureStorage();
  Database? _db;
  VisualAuthUser? currentUser;

  Future<void> initialize({bool seedPreviewUsers=false}) async {
    if(!config.usesApi){
      _db=await openDatabase(p.join(await getDatabasesPath(),'visual_auth_users_v1.db'),version:1,onCreate:(db,_) async {
        await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, username TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, password_salt TEXT NOT NULL, role TEXT NOT NULL)');
      });
      if(seedPreviewUsers) await seedDemoUsers();
    }
    await restoreSession();
  }

  Future<void> seedDemoUsers() async {
    final db=_db;if(db==null)return;
    await _insert(db,'admin@example.com','admin','admin123','admin');
    await _insert(db,'user@example.com','user','user123','user');
  }

  Future<void> _insert(Database db,String email,String username,String password,String role) async {
    final salt=_salt();
    await db.insert('users',{'id':username,'email':email,'username':username,
      'password_hash':_hash(password,salt),'password_salt':salt,'role':role},conflictAlgorithm:ConflictAlgorithm.ignore);
  }
  String _salt()=>List<int>.generate(16,(_)=>Random.secure().nextInt(256)).map((value)=>value.toRadixString(16).padLeft(2,'0')).join();
  String _hash(String value,String salt)=>sha256.convert(utf8.encode(salt+':'+value)).toString();

  Future<VisualAuthUser> signUp({required String email,required String password,String username='',String role='user'}) async {
    if(email.trim().isEmpty||password.length<6)throw const FormatException('أدخل بريداً صحيحاً وكلمة مرور من 6 أحرف على الأقل.');
    if(config.usesApi){
      final response=await _request(config.signUpPath,{config.emailField:email.trim(),config.usernameField:username.trim(),config.passwordField:password,config.roleField:role});
      return _accept(response);
    }
    final db=_db;if(db==null)throw StateError('يجب تهيئة محرك المصادقة أولاً.');
    final id=DateTime.now().microsecondsSinceEpoch.toString();
    final salt=_salt();
    final accountName=username.trim().isEmpty?email.trim().split('@').first:username.trim();
    await db.insert('users',{'id':id,'email':email.trim().toLowerCase(),
      'username':accountName,'password_hash':_hash(password,salt),'password_salt':salt,'role':role});
    final user=VisualAuthUser(id:id,email:email.trim().toLowerCase(),username:accountName,role:role);
    await _save(user);return user;
  }

  Future<VisualAuthUser> signIn({required String identity,required String password}) async {
    if(config.usesApi){
      final response=await _request(config.signInPath,{config.emailField:identity.trim(),config.usernameField:identity.trim(),config.passwordField:password});
      return _accept(response);
    }
    final db=_db;if(db==null)throw StateError('يجب تهيئة محرك المصادقة أولاً.');
    final rows=await db.query('users',where:'email = ? OR username = ?',whereArgs:[identity.trim().toLowerCase(),identity.trim()],limit:1);
    if(rows.isEmpty||rows.first['password_hash']!=_hash(password,rows.first['password_salt']?.toString()??''))throw const FormatException('بيانات تسجيل الدخول غير صحيحة.');
    final row=rows.first;
    final user=VisualAuthUser(id:row['id'].toString(),email:row['email'].toString(),username:row['username'].toString(),role:row['role'].toString());
    await _save(user);return user;
  }

  Future<void> resetPassword({required String identity,required String newPassword}) async {
    if(newPassword.length<6)throw const FormatException('كلمة المرور الجديدة قصيرة جداً.');
    if(config.usesApi){await _request(config.resetPasswordPath,{config.emailField:identity.trim(),config.passwordField:newPassword});return;}
    final db=_db;if(db==null)throw StateError('يجب تهيئة محرك المصادقة أولاً.');
    final salt=_salt();
    final count=await db.update('users',{'password_hash':_hash(newPassword,salt),'password_salt':salt},where:'email = ? OR username = ?',whereArgs:[identity.trim().toLowerCase(),identity.trim()]);
    if(count==0)throw const FormatException('لم يتم العثور على المستخدم.');
  }

  Future<void> signOut() async {
    currentUser=null;final prefs=await SharedPreferences.getInstance();
    await prefs.remove(_sessionKey);await _secure.delete(key:_tokenKey);
  }
  Future<VisualAuthUser?> restoreSession() async {
    final prefs=await SharedPreferences.getInstance(),raw=prefs.getString(_sessionKey);
    if(raw==null||raw.isEmpty)return currentUser=null;
    try{
      final map=Map<String,dynamic>.from(jsonDecode(raw) as Map);
      return currentUser=VisualAuthUser.fromJson({...map,'token':await _secure.read(key:_tokenKey)});
    }catch(_){await signOut();return currentUser=null;}
  }

  Future<Map<String,dynamic>> _request(String path,Map<String,Object?> body) async {
    final base=Uri.tryParse(config.baseUrl);
    if(base==null||!base.hasScheme||!{'http','https'}.contains(base.scheme))throw const FormatException('أدخل عنوان REST API صحيحاً.');
    final response=await _client.post(base.resolve(path),headers:const {'Accept':'application/json','Content-Type':'application/json'},
      body:jsonEncode(body)).timeout(const Duration(seconds:20));
    final decoded=jsonDecode(response.body);
    if(response.statusCode<200||response.statusCode>=300||decoded is! Map)throw HttpException('Auth API failed: '+response.statusCode.toString());
    return Map<String,dynamic>.from(decoded);
  }
  Object? _path(Object? value,String path){
    for(final part in path.split('.').where((v)=>v.isNotEmpty)){if(value is Map)value=value[part];else return null;}
    return value;
  }
  Future<VisualAuthUser> _accept(Map<String,dynamic> response) async {
    final raw=config.userObjectPath.isEmpty?response:_path(response,config.userObjectPath);
    if(raw is! Map)throw const FormatException('استجابة المصادقة لا تحتوي على كائن المستخدم.');
    final userMap=Map<String,dynamic>.from(raw);
    final user=VisualAuthUser(id:userMap[config.userIdField]?.toString()??'',
      email:userMap[config.emailField]?.toString()??'',username:userMap[config.usernameField]?.toString()??'',
      role:userMap[config.roleField]?.toString()??'user',
      token:response[config.tokenField]?.toString()??userMap[config.tokenField]?.toString());
    if(user.id.isEmpty)throw const FormatException('حقل معرّف المستخدم غير موجود في استجابة API.');
    await _save(user);return user;
  }
  Future<void> _save(VisualAuthUser user) async {
    currentUser=user;final prefs=await SharedPreferences.getInstance();
    final json=user.toJson()..remove('token');await prefs.setString(_sessionKey,jsonEncode(json));
    if(user.token?.isNotEmpty==true)await _secure.write(key:_tokenKey,value:user.token);
    else await _secure.delete(key:_tokenKey);
  }
  Future<void> dispose() async {await _db?.close();_client.close();}
}
