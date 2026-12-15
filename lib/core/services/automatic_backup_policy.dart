enum BackupTrigger { onSave, interval, manual }

class AutomaticBackupSettings {
  const AutomaticBackupSettings({
    this.enabled = true, this.onSave = true,
    this.minimumSaveInterval = const Duration(minutes: 5),
    this.periodicInterval = const Duration(hours: 6),
    this.retentionCount = 20,
    this.minimumFreeBytes = 64 * 1024 * 1024,
  });
  final bool enabled, onSave;
  final Duration minimumSaveInterval, periodicInterval;
  final int retentionCount, minimumFreeBytes;

  void validate() {
    if (minimumSaveInterval < Duration.zero || periodicInterval <= Duration.zero ||
        retentionCount < 1 || retentionCount > 100 || minimumFreeBytes < 0) {
      throw const FormatException('إعدادات النسخ الاحتياطي التلقائي غير صالحة.');
    }
  }
}

/// Pure scheduling policy. The storage adapter must persist and verify a new
/// snapshot before pruning old snapshots; project files are never deleted here.
class AutomaticBackupPolicy {
  const AutomaticBackupPolicy();

  BackupTrigger? decide({required AutomaticBackupSettings settings, required DateTime now,
    DateTime? lastBackupAt, required bool projectChanged, required int availableBytes}) {
    settings.validate();
    if (!settings.enabled || !projectChanged || availableBytes < settings.minimumFreeBytes) return null;
    if (lastBackupAt == null) return BackupTrigger.onSave;
    final elapsed = now.difference(lastBackupAt);
    if (settings.onSave && elapsed >= settings.minimumSaveInterval) return BackupTrigger.onSave;
    if (elapsed >= settings.periodicInterval) return BackupTrigger.interval;
    return null;
  }

  List<T> retainNewest<T>(List<T> snapshots, DateTime Function(T) createdAt, int retentionCount) {
    if (retentionCount < 1) throw ArgumentError.value(retentionCount);
    final ordered = [...snapshots]..sort((a, b) => createdAt(b).compareTo(createdAt(a)));
    return List.unmodifiable(ordered.take(retentionCount));
  }
}
