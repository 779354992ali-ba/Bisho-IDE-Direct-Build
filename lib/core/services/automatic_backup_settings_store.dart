import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'automatic_backup_policy.dart';

class AutomaticBackupSettingsStore {
  AutomaticBackupSettingsStore({SharedPreferences? preferences}) : _preferences = preferences;
  final SharedPreferences? _preferences;
  static const _key = 'bisho_automatic_backup_settings_v1';

  Future<SharedPreferences> get _prefs async =>
      _preferences ?? await SharedPreferences.getInstance();

  Future<AutomaticBackupSettings> read() async {
    final raw = (await _prefs).getString(_key);
    if (raw == null || raw.isEmpty) return const AutomaticBackupSettings();
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> || value['schemaVersion'] != 1 ||
        value['format'] != 'bisho-automatic-backup-settings') {
      throw const FormatException('إعدادات النسخ الاحتياطي التلقائي تالفة أو غير مدعومة.');
    }
    final settings = AutomaticBackupSettings(
      enabled: value['enabled'] == true,
      onSave: value['onSave'] != false,
      minimumSaveInterval: Duration(minutes: (value['minimumSaveMinutes'] as num?)?.toInt() ?? 5),
      periodicInterval: Duration(hours: (value['periodicIntervalHours'] as num?)?.toInt() ?? 6),
      retentionCount: (value['retentionCount'] as num?)?.toInt() ?? 20,
      minimumFreeBytes: (value['minimumFreeBytes'] as num?)?.toInt() ?? 64 * 1024 * 1024,
    );
    settings.validate();
    return settings;
  }

  Future<void> write(AutomaticBackupSettings settings) async {
    settings.validate();
    await (await _prefs).setString(_key, jsonEncode({
      'format': 'bisho-automatic-backup-settings',
      'schemaVersion': 1,
      'enabled': settings.enabled,
      'onSave': settings.onSave,
      'minimumSaveMinutes': settings.minimumSaveInterval.inMinutes,
      'periodicIntervalHours': settings.periodicInterval.inHours,
      'retentionCount': settings.retentionCount,
      'minimumFreeBytes': settings.minimumFreeBytes,
    }));
  }
}
