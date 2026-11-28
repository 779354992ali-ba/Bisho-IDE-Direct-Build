import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class LanguageRuntimeService {
  static const _channel = MethodChannel('com.bisho.ide/language_runtimes');
  static const _rootfsUrl = 'https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/alpine-minirootfs-3.24.4-aarch64.tar.gz';
  static const _rootfsName = 'alpine-minirootfs-3.24.4-aarch64.tar.gz';

  Future<Map<Object?, Object?>> inspect() async =>
      await _channel.invokeMapMethod<Object?, Object?>('inspect') ?? const {};

  Future<void> ensureEnvironment({void Function(String,int,int)? onProgress}) async {
    if ((await inspect())['rootfsInstalled'] == true) return;
    final support = await getApplicationSupportDirectory();
    final downloads = Directory('${support.path}/bisho-language-runtimes-downloads');
    await downloads.create(recursive:true);
    final archive = File('${downloads.path}/$_rootfsName');
    final client = HttpClient()..connectionTimeout = const Duration(seconds:30);
    try {
      onProgress?.call('جلب بصمة Alpine الرسمية...',0,0);
      final checksumText = await _getText(client,'$_rootfsUrl.sha256');
      final matches = RegExp(r'^\s*([a-fA-F0-9]{64})\s+\*?([^\s]+)\s*
        .allMatches(checksumText).where((m)=>m.group(2)==_rootfsName).toList();
      if(matches.length!=1) throw const FormatException('ملف SHA-256 الرسمي لا يحتوي بصمة مطابقة.');
      final expected=matches.single.group(1)!.toLowerCase();
      onProgress?.call('تنزيل بيئة اللغات ARM64...',0,0);
      final req=await client.getUrl(Uri.parse(_rootfsUrl));
      req.followRedirects=false;
      req.headers.set(HttpHeaders.acceptHeader,'application/gzip, application/octet-stream');
      final response=await req.close();
      if(response.statusCode!=HttpStatus.ok) throw HttpException('تعذر تنزيل Alpine: HTTP ${response.statusCode}.');
      final total=response.contentLength;
      if(total<=0||total>256*1024*1024) throw StateError('حجم بيئة اللغات غير معروف أو يتجاوز 256 MB.');
      final sink=archive.openWrite(); var received=0;
      try {
        await for(final chunk in response) {
          received+=chunk.length;
          if(received>total||received>256*1024*1024) throw StateError('تجاوز تنزيل Alpine الحجم المعلن.');
          sink.add(chunk); onProgress?.call('تنزيل بيئة اللغات...',received,total);
        }
        await sink.flush();
      } finally { await sink.close(); }
      if(received!=total) throw StateError('حجم تنزيل Alpine غير مطابق للحجم المعلن.');
      onProgress?.call('التحقق من SHA-256 وتجهيز بيئة اللغات...',received,total);
      final actual=(await sha256.bind(archive.openRead()).first).toString();
      if(actual!=expected) throw const FormatException('فشلت مطابقة SHA-256 لأرشيف Alpine.');
      final result=await _channel.invokeMapMethod<Object?,Object?>('installRootfs',{'archivePath':archive.path,'sha256':expected});
      if(result?['success']!=true) throw StateError(result?['message']?.toString()??'فشل تجهيز بيئة محركات اللغات.');
    } finally {
      client.close(force:true);
      if(await archive.exists()) await archive.delete();
    }
  }

  Future<Map<Object?,Object?>> manage(String runtimeId,String action) async {
    final result=await _channel.invokeMapMethod<Object?,Object?>('manage',{'runtimeId':runtimeId,'action':action});
    if(result?['success']!=true) throw StateError(result?['message']?.toString()??'فشلت عملية محرك اللغة.');
    return result!;
  }

  Future<void> cancel()=>_channel.invokeMethod<void>('cancel');

  Future<String> _getText(HttpClient client,String url) async {
    final request=await client.getUrl(Uri.parse(url));
    request.followRedirects=false;
    final response=await request.close();
    if(response.statusCode!=HttpStatus.ok) throw HttpException('تعذر جلب بصمة Alpine: HTTP ${response.statusCode}.');
    if(response.contentLength>16*1024) throw const FormatException('ملف بصمة Alpine أكبر من المتوقع.');
    return utf8.decode(await response.fold<List<int>>(<int>[],(a,b)=>a..addAll(b)));
  }
}
,multiLine:true)
        .allMatches(checksumText).where((m)=>m.group(2)==_rootfsName).toList();
      if(matches.length!=1) throw const FormatException('ملف SHA-256 الرسمي لا يحتوي بصمة مطابقة.');
      final expected=matches.single.group(1)!.toLowerCase();
      onProgress?.call('تنزيل بيئة اللغات ARM64...',0,0);
      final req=await client.getUrl(Uri.parse(_rootfsUrl));
      req.followRedirects=false;
      req.headers.set(HttpHeaders.acceptHeader,'application/gzip, application/octet-stream');
      final response=await req.close();
      if(response.statusCode!=HttpStatus.ok) throw HttpException('تعذر تنزيل Alpine: HTTP ${response.statusCode}.');
      final total=response.contentLength;
      if(total<=0||total>256*1024*1024) throw StateError('حجم بيئة اللغات غير معروف أو يتجاوز 256 MB.');
      final sink=archive.openWrite(); var received=0;
      try {
        await for(final chunk in response) {
          received+=chunk.length;
          if(received>total||received>256*1024*1024) throw StateError('تجاوز تنزيل Alpine الحجم المعلن.');
          sink.add(chunk); onProgress?.call('تنزيل بيئة اللغات...',received,total);
        }
        await sink.flush();
      } finally { await sink.close(); }
      if(received!=total) throw StateError('حجم تنزيل Alpine غير مطابق للحجم المعلن.');
      onProgress?.call('التحقق من SHA-256 وتجهيز بيئة اللغات...',received,total);
      final actual=(await sha256.bind(archive.openRead()).first).toString();
      if(actual!=expected) throw const FormatException('فشلت مطابقة SHA-256 لأرشيف Alpine.');
      final result=await _channel.invokeMapMethod<Object?,Object?>('installRootfs',{'archivePath':archive.path,'sha256':expected});
      if(result?['success']!=true) throw StateError(result?['message']?.toString()??'فشل تجهيز بيئة محركات اللغات.');
    } finally {
      client.close(force:true);
      if(await archive.exists()) await archive.delete();
    }
  }

  Future<Map<Object?,Object?>> manage(String runtimeId,String action) async {
    final result=await _channel.invokeMapMethod<Object?,Object?>('manage',{'runtimeId':runtimeId,'action':action});
    if(result?['success']!=true) throw StateError(result?['message']?.toString()??'فشلت عملية محرك اللغة.');
    return result!;
  }

  Future<void> cancel()=>_channel.invokeMethod<void>('cancel');

  Future<String> _getText(HttpClient client,String url) async {
    final request=await client.getUrl(Uri.parse(url));
    request.followRedirects=false;
    final response=await request.close();
    if(response.statusCode!=HttpStatus.ok) throw HttpException('تعذر جلب بصمة Alpine: HTTP ${response.statusCode}.');
    if(response.contentLength>16*1024) throw const FormatException('ملف بصمة Alpine أكبر من المتوقع.');
    return utf8.decode(await response.fold<List<int>>(<int>[],(a,b)=>a..addAll(b)));
  }
}
