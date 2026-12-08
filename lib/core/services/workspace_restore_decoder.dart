import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Decodes editor recovery snapshots away from the UI isolate when they grow
/// large enough to cause noticeable startup work.
class WorkspaceRestoreDecoder {
  const WorkspaceRestoreDecoder._();

  static const int isolateThresholdBytes = 64 * 1024;

  static Future<List<dynamic>> decode(String source) {
    if (source.length < isolateThresholdBytes) {
      return Future<List<dynamic>>.value(_decodeWorkspaceRecords(source));
    }
    return compute(_decodeWorkspaceRecords, source);
  }
}

List<dynamic> _decodeWorkspaceRecords(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! List) {
    throw const FormatException('بيانات مساحة العمل المحفوظة ليست قائمة صالحة.');
  }
  return decoded;
}
