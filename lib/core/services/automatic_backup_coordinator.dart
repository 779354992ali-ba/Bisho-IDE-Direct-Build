import 'automatic_backup_policy.dart';

/// Adapter implemented by the SAF project layer. createVerifiedSnapshot must
/// write a new immutable snapshot and verify its checksum before returning.
abstract interface class AutomaticBackupAdapter {
  Future<bool> get projectChanged;
  Future<int> get availableBytes;
  Future<DateTime?> get lastBackupAt;
  Future<void> createVerifiedSnapshot();
  Future<void> pruneOldSnapshots(int retentionCount);
}

class AutomaticBackupResult {
  const AutomaticBackupResult({required this.created, this.trigger, this.message = ''});
  final bool created;
  final BackupTrigger? trigger;
  final String message;
}

class AutomaticBackupCoordinator {
  const AutomaticBackupCoordinator({
    this.policy = const AutomaticBackupPolicy(),
  });

  final AutomaticBackupPolicy policy;

  Future<AutomaticBackupResult> run({
    required AutomaticBackupSettings settings,
    required DateTime now,
    required AutomaticBackupAdapter adapter,
  }) async {
    final changed = await adapter.projectChanged;
    final freeBytes = await adapter.availableBytes;
    final last = await adapter.lastBackupAt;
    final trigger = policy.decide(
      settings: settings,
      now: now,
      lastBackupAt: last,
      projectChanged: changed,
      availableBytes: freeBytes,
    );
    if (trigger == null) {
      return const AutomaticBackupResult(
        created: false,
        message: 'لا توجد تغييرات تستدعي نسخة جديدة أو المساحة غير كافية.',
      );
    }
    // Pruning is deliberately after successful snapshot creation and verification.
    await adapter.createVerifiedSnapshot();
    await adapter.pruneOldSnapshots(settings.retentionCount);
    return AutomaticBackupResult(
      created: true, trigger: trigger, message: 'تم حفظ النسخة والتحقق منها.',
    );
  }
}
