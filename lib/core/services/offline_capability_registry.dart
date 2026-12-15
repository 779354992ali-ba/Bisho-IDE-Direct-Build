enum BishoCapability {
  codeEditor, localProjectFiles, visualDesigner, installedLanguageRuntimes,
  bundledLessons, bundledTemplates, savedComponents, localBackup,
  githubSync, pubDevSearch, remoteTemplateUpdates,
}

class CapabilityAvailability {
  const CapabilityAvailability({required this.capability, required this.availableOffline, required this.reason});
  final BishoCapability capability;
  final bool availableOffline;
  final String reason;
}

class OfflineCapabilityRegistry {
  const OfflineCapabilityRegistry();

  static const Map<BishoCapability, String> _offlineReasons = {
    BishoCapability.codeEditor: 'المحرر المحلي متاح دون اتصال.',
    BishoCapability.localProjectFiles: 'ملفات المشروع المحلية متاحة دون اتصال.',
    BishoCapability.visualDesigner: 'مصمم الواجهات المحلي متاح دون اتصال.',
    BishoCapability.bundledLessons: 'الدروس المضمّنة متاحة دون اتصال.',
    BishoCapability.bundledTemplates: 'القوالب المحفوظة محلياً متاحة دون اتصال.',
    BishoCapability.savedComponents: 'مكتبة المكونات المحلية متاحة دون اتصال.',
    BishoCapability.localBackup: 'النسخ المحلي متاح دون اتصال.',
  };
  static const Map<BishoCapability, String> _onlineReasons = {
    BishoCapability.githubSync: 'مزامنة GitHub تحتاج إلى اتصال بالإنترنت.',
    BishoCapability.pubDevSearch: 'البحث في pub.dev يحتاج إلى اتصال بالإنترنت.',
    BishoCapability.remoteTemplateUpdates: 'تحديثات السوق البعيدة تحتاج إلى اتصال بالإنترنت.',
  };

  CapabilityAvailability status(
    BishoCapability capability, {
    required bool connected,
    bool hasInstalledLanguageRuntime = false,
  }) {
    if (capability == BishoCapability.installedLanguageRuntimes) {
      return CapabilityAvailability(
        capability: capability,
        availableOffline: hasInstalledLanguageRuntime,
        reason: hasInstalledLanguageRuntime
            ? 'تعمل حزم اللغات المثبتة محلياً دون اتصال.'
            : 'لا توجد حزمة تشغيل مثبتة؛ يلزم تثبيتها أولاً.',
      );
    }
    final offlineReason = _offlineReasons[capability];
    if (offlineReason != null) {
      return CapabilityAvailability(
        capability: capability, availableOffline: true, reason: offlineReason,
      );
    }
    final reason = _onlineReasons[capability]!;
    return CapabilityAvailability(
      capability: capability, availableOffline: false,
      reason: connected ? 'متصل بالإنترنت. $reason' : reason,
    );
  }

  List<CapabilityAvailability> all({
    required bool connected,
    bool hasInstalledLanguageRuntime = false,
  }) => BishoCapability.values.map((item) => status(
    item, connected: connected,
    hasInstalledLanguageRuntime: hasInstalledLanguageRuntime,
  )).toList();
}
