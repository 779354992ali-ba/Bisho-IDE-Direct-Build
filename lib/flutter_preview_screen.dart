import 'dart:convert';

import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'core/ui/bisho_3d_components.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:saf/saf.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'core/services/flutter_pubspec_validator.dart';

import 'core/services/saf_file_service.dart';
import 'core/services/github_repository_service.dart';
import 'core/services/project_scaffold_repair_service.dart';
import 'core/services/project_health_analyzer.dart';
import 'core/services/local_build_environment.dart';
import 'core/services/engine_health_report.dart';
import 'core/services/local_build_runner.dart';
import 'core/services/local_build_engine_installer.dart';
import 'core/services/alpine_rootfs_installer.dart';
import 'core/services/build_history_store.dart';
import 'core/services/remote_build_settings.dart';
import 'core/services/github_workflow_progress.dart';
import 'features/tools/ide_tool_sheets.dart';

class FlutterPreviewScreen extends StatefulWidget {
  final String projectName;
  final String? projectUri;
  final bool autoRunAndroid;
  final SafFileService safFiles;
  final Future<void> Function() onPickProject;
  final String? Function() projectUriProvider;
  final String Function() projectNameProvider;

  const FlutterPreviewScreen({
    super.key,
    this.projectName = 'لا يوجد مشروع',
    required this.projectUri,
    this.autoRunAndroid = false,
    required this.safFiles,
    required this.onPickProject,
    required this.projectUriProvider,
    required this.projectNameProvider,
  });

  @override
  State<FlutterPreviewScreen> createState() => _FlutterPreviewScreenState();
}

class _FlutterPreviewScreenState extends State<FlutterPreviewScreen> {
  static const _background = Color(0xFF070812);
  static const _panelColor = Color(0xFF131629);
  static const _cyan = Color(0xFF38BDF8);
  static const _muted = Color(0xFF94A3B8);

  final _repoController = TextEditingController();
  final _workflowController = TextEditingController(text: 'main.yml');
  final _branchController = TextEditingController(text: 'main');
  final _versionController = TextEditingController(text: '3.47.9');
  final _tokenController = TextEditingController();
  final _githubService = GitHubRepositoryService();
  final _localBuildService = LocalBuildEnvironmentService();
  late final _localBuildRunner = LocalBuildRunner();
  final _engineInstaller = LocalBuildEngineInstaller();
  final _alpineInstaller = AlpineRootfsInstaller();
  bool _alpineInstalling = false;
  final _engineUrlController = TextEditingController();
  final _engineShaController = TextEditingController();
  StreamSubscription<EngineInstallProgress>? _engineInstallSubscription;
  bool _engineInstalling = false;
  int _engineProgressPercent = 0;
  String _engineProgressMessage = 'بانتظار بدء تثبيت المحرك';
  bool _engineProgressFinished = false;
  bool _engineProgressSucceeded = false;
  bool _probingLocalEngine = false;
  StreamSubscription<LocalBuildProgress>? _localBuildSubscription;
  bool _localBuildRunning = false;
  bool _webPreviewStarting = false;
  bool _webPreviewRestoring = true;
  String? _webPreviewUrl;
  String? _webPreviewProjectPath;
  String? _webPreviewSourceUri;
  WebViewController? _webPreviewController;
  Completer<String>? _previewMaintenanceCompleter;
  String _webPreviewStatus = 'المعاينة متوقفة';
  String _webPreviewLog = '';
  StreamSubscription<LocalBuildProgress>? _webPreviewSubscription;
  String? _lastBuiltApkPath;
  String? _lastBuiltApkUri;
  bool _cleaningBuildStorage = false;
  int _buildProgressStageIndex = 0;
  int _buildProgressPercent = 0;
  String _buildProgressMessage = 'بانتظار بدء العملية';
  String _buildCurrentActivity = 'بانتظار بدء البناء';
  String _buildLatestOutput = '';
  bool _buildProgressFinished = false;
  bool _buildProgressSucceeded = false;
  static const List<String> _buildProgressStages = [
    'تجهيز المشروع', 'تهيئة Flutter وأدوات Android', 'حل اعتمادات المشروع',
    'تجميع التطبيق عبر Gradle', 'إنشاء ملف APK', 'التحقق من APK وسلامته',
    'اختبار النتيجة وحفظها',
  ];
  static const _localBuildModePreferenceKey = 'bisho_local_build_mode';
  String _localBuildMode = 'debug';
  bool _localBuildModeChanged = false;
  bool _remoteSettingsChanged = false;
  Future<void> _remoteSettingsWrite = Future<void>.value();
  String _localBuildLog = '';
  final StringBuffer _fullBuildLog = StringBuffer();
  final ValueNotifier<String> _localBuildLogNotifier = ValueNotifier<String>('');
  final StringBuffer _engineCheckLog = StringBuffer();
  BuildHistoryStore? _buildHistoryStore;

  Future<BuildHistoryStore?> _ensureBuildHistoryStore() async {
    if (_buildHistoryStore != null) return _buildHistoryStore;
    try {
      final base = await getApplicationDocumentsDirectory();
      _buildHistoryStore =
          BuildHistoryStore(Directory('${base.path}/bisho_build_history'));
    } catch (_) {
      return null;
    }
    return _buildHistoryStore;
  }

  Future<void> _recordBuildHistory({required bool success}) async {
    try {
      final store = await _ensureBuildHistoryStore();
      if (store == null || _fullBuildLog.isEmpty) return;
      await store.record(
        log: _fullBuildLog.toString(),
        success: success,
        mode: _localBuildMode,
        projectName: _projectName,
      );
    } catch (_) {
      // Build history is optional and must not affect the build result.
    }
  }

  Future<void> _openBuildAnalysis() async {
    if (_fullBuildLog.isEmpty) {
      _showMessage('لا يوجد سجل لمحاولة بناء مشروع محلي لتحليله بعد.');
      return;
    }
    final store = await _ensureBuildHistoryStore();
    if (!mounted) return;
    await showBuildAnalysisSheet(
      context,
      log: _fullBuildLog.toString(),
      store: store,
    );
  }
  LocalBuildEnvironment? _localBuildEnvironment;
  bool _checkingLocalBuild = false;
  int _selectedBuildTab = 0;
  GitHubAccount? _githubAccount;
  bool _connectingGitHub = false;

  String? _projectUri;
  String _projectName = 'لا يوجد مشروع';
  bool _checkingProject = false;
  bool _repairingProject = false;
  bool _repairAndroidFiles = true;
  bool _repairEntryPoint = true;
  bool _isFlutterSource = false;
  bool _hasAndroidPlatform = false;
  bool _isFlutterProject = false;
  List<ProjectHealthIssue> _projectIssues = const [];
  String _projectMessage = 'اختر مجلد مشروع Flutter لفحصه';
  bool _busy = false;
  String _status = 'لم يبدأ أي بناء';
  String _log = 'سيظهر هنا رد GitHub وحالة عملية البناء عند الاتصال.';
  String? _runUrl;
  String? _runId;
  DateTime? _dispatchTime;
  String? _workflowStatus;
  String? _workflowConclusion;
  GitHubWorkflowProgress _workflowProgressSnapshot = const GitHubWorkflowProgress(
    completedJobs: 0, totalJobs: 0, progress: 0, jobLines: [],
  );

  @override
  void initState() {
    super.initState();
    _projectUri = widget.projectUri;
    _projectName = widget.projectName;
    _repoController.text = _projectName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
    if (widget.autoRunAndroid) {
      // A project-level Run request targets the native Android app. Wait for
      // both project validation and the verified local build environment
      // before starting the APK build/install flow.
      Future.wait<void>([
        _checkProject(),
        _inspectLocalBuildEnvironment(),
      ]).then((_) {
        if (mounted) _startLocalBuild(installAfterBuild: true);
      }).catchError((Object error) {
        if (mounted) {
          _showMessage('تعذر تجهيز تشغيل Flutter على Android: $error');
        }
      });
    } else {
      _checkProject();
      _inspectLocalBuildEnvironment();
      _restoreFlutterWebPreview();
    }
    _loadGitHubSession();
    _restoreLocalBuildMode();
    _restoreRemoteBuildSettings();
  }

  Future<void> _restoreRemoteBuildSettings() async {
    try {
      final settings = await RemoteBuildSettings.load();
      if (!mounted || _remoteSettingsChanged) return;
      setState(() {
        if (settings.repository.isNotEmpty) {
          _repoController.text = settings.repository;
        }
        _workflowController.text = settings.workflow;
        _branchController.text = settings.branch;
        _versionController.text = settings.flutterVersion;
      });
    } catch (_) {
      // Saved cloud settings are optional; keep the current defaults.
    }
  }

  void _saveRemoteBuildSettings() {
    _remoteSettingsChanged = true;
    final settings = RemoteBuildSettings(
      repository: _repoController.text.trim(),
      workflow: _workflowController.text.trim().isEmpty
          ? 'main.yml' : _workflowController.text.trim(),
      branch: _branchController.text.trim().isEmpty
          ? 'main' : _branchController.text.trim(),
      flutterVersion: _versionController.text.trim().isEmpty
          ? '3.47.9' : _versionController.text.trim(),
    );
    _remoteSettingsWrite = _remoteSettingsWrite.then((_) async {
      try {
        await settings.save();
      } catch (_) {
        // Persistence failure must never block a remote build.
      }
    });
  }

  Future<void> _restoreLocalBuildMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_localBuildModePreferenceKey);
      if (!mounted || _localBuildModeChanged) return;
      if (saved == 'debug' || saved == 'release') {
        setState(() => _localBuildMode = saved!);
      }
    } catch (_) {
      // A missing preference must not block local build setup.
    }
  }

  void _resetBuildProgress(String message) {
    _buildProgressStageIndex = 0;
    _buildProgressPercent = 0;
    _buildProgressMessage = message;
    _buildCurrentActivity = message;
    _buildLatestOutput = '';
    _buildProgressFinished = false;
    _buildProgressSucceeded = false;
  }

  String _describeBuildActivity(String message) {
    final value = message.toLowerCase();
    if (value.contains('downloading from') ||
        (value.contains('gradle-') && value.contains('.zip'))) {
      return 'تنزيل Gradle من الإنترنت؛ قد يستغرق حسب سرعة الشبكة.';
    }
    if (value.contains('read timed out') || value.contains('sockettimeoutexception') ||
        value.contains('connection timed out')) {
      return 'انتهت مهلة الاتصال أثناء تنزيل Gradle؛ أعد المحاولة بعد استقرار الشبكة.';
    }
    if (value.contains('running gradle task') || value.contains('gradle task')) {
      return 'Gradle ينفذ مهام تجميع تطبيق Android.';
    }
    if (value.contains('resolving dependencies') || value.contains('downloading packages')) {
      return 'Flutter يحل اعتمادات المشروع ويتحقق من الحزم المطلوبة.';
    }
    if (value.contains('got dependencies') ||
        (value.contains('changed ') && value.contains('dependencies'))) {
      return 'اكتمل تجهيز اعتمادات المشروع.';
    }
    if (value.contains('kotlin') || value.contains('compile') || value.contains('compiling')) {
      return 'ترجمة كود Android وKotlin وتجهيز الموارد.';
    }
    if (value.contains('aapt2') || value.contains('resource')) {
      return 'معالجة موارد Android والصور والواجهات.';
    }
    if (value.contains('flutter precache')) return 'تجهيز ملفات Flutter الخاصة بمنصة Android.';
    if (value.contains('flutter build apk')) return 'Flutter بدأ بناء APK ويجهز Gradle للتجميع.';
    if (value.contains('apksigner') || value.contains('zipalign')) {
      return 'فحص توقيع APK ومحاذاة ZIP وسلامة الملف الناتج.';
    }
    if (value.contains('bisho_stage_failure:')) {
      return 'توقفت العملية عند: ${message.trim()}';
    }
    return '';
  }

  void _applyBuildProgressMessage(String message) {
    final value = message.toLowerCase();
    int? stage;
    int? percent;
    if (value.contains('stage project') || value.contains('staging project') ||
        value.contains('إنشاء مشروع flutter') || value.contains('تم تجهيز المشروع') ||
        value.contains('نسخ ملفات المشروع')) {
      stage = 0; percent = 8;
    } else if (value.contains('precache') || value.contains('flutter --version') ||
        value.contains('flutter doctor') || value.contains('تهيئة flutter') ||
        value.contains('android sdk')) {
      stage = 1; percent = 20;
    } else if (value.contains('pub get') || value.contains('resolving dependencies') ||
        value.contains('got dependencies') || value.contains('حل الاعتمادات')) {
      stage = 2; percent = 36;
    } else if (value.contains('running gradle') || value.contains('gradle task') ||
        value.contains('assembledebug') || value.contains('compile') ||
        value.contains('flutter build') || value.contains('تجميع')) {
      stage = 3; percent = 58;
    } else if (value.contains('built build/') || (value.contains('built ') && value.contains('.apk')) ||
        value.contains('تم إنتاج apk') || value.contains('app-debug.apk') ||
        value.contains('app-release.apk')) {
      stage = 4; percent = 80;
    } else if (value.contains('apksigner') || value.contains('zipalign') ||
        value.contains('badging') || value.contains('التحقق من التوقيع') ||
        value.contains('التحقق من apk')) {
      stage = 5; percent = 92;
    } else if (value.contains('install') || value.contains('launch') ||
        value.contains('حفظ') || value.contains('تم تثبيت') ||
        value.contains('تشغيل تطبيق')) {
      stage = 6; percent = 97;
    }
    final nextStage = stage;
    final nextPercent = percent;
    if (nextStage == null || nextPercent == null || !mounted) return;
    setState(() {
      if (nextStage >= _buildProgressStageIndex) {
        _buildProgressStageIndex = nextStage;
        _buildProgressPercent = nextPercent;
        _buildProgressMessage = _buildProgressStages[nextStage];
      }
    });
  }

  void _finishBuildProgress({required bool success, required String message}) {
    if (!mounted) return;
    setState(() {
      _buildProgressFinished = true;
      _buildProgressSucceeded = success;
      if (success) {
        _buildProgressStageIndex = _buildProgressStages.length - 1;
        _buildProgressPercent = 100;
        _buildProgressMessage = 'اكتمل البناء والتحقق بنجاح';
      } else {
        _buildProgressMessage = message;
      }
    });
  }

  Future<void> _setLocalBuildMode(String mode) async {
    if (mode != 'debug' && mode != 'release') return;
    setState(() {
      _localBuildModeChanged = true;
      _localBuildMode = mode;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localBuildModePreferenceKey, mode);
    } catch (_) {
      // Keep the current selection even if preference storage is unavailable.
    }
  }

  Future<void> _pausePreviewDuringDispose() async {
    try {
      await _localBuildRunner.pauseWebPreview();
    } catch (_) {
      // The Activity may already be shutting down.
    }
  }

  @override
  void dispose() {
    _repoController.dispose();
    _workflowController.dispose();
    _branchController.dispose();
    _versionController.dispose();
    _tokenController.dispose();
    _githubService.close();
    _localBuildSubscription?.cancel();
    _webPreviewSubscription?.cancel();
    if (_webPreviewProjectPath != null) {
      unawaited(_pausePreviewDuringDispose());
    }
    _localBuildLogNotifier.dispose();
    _engineInstallSubscription?.cancel();
    _engineInstaller.dispose();
    unawaited(_alpineInstaller.cancel());
    _engineUrlController.dispose();
    _engineShaController.dispose();
    super.dispose();
  }

  Future<void> _startLocalBuild({bool installAfterBuild = false}) async {
    final projectUri = _projectUri;
    final environment = _localBuildEnvironment;
    if (projectUri == null || projectUri.isEmpty || !_isFlutterProject) {
      _showMessage('افتح مشروع Flutter أولاً.');
      return;
    }
    if (environment == null || !environment.canBuildLocally) {
      _showMessage(environment?.message ??
          'لم يجتز محرك البناء اختبار Debug الفعلي على هذا الهاتف بعد.');
      return;
    }
    _fullBuildLog.clear();
    _fullBuildLog.writeln('بدء بناء Flutter محلي للمشروع: $_projectName');
    _localBuildLogNotifier.value = _fullBuildLog.toString();
    setState(() {
      _localBuildRunning = true;
      _lastBuiltApkPath = null;
      _lastBuiltApkUri = null;
      _resetBuildProgress('جارٍ تجهيز ملفات المشروع');
      _localBuildLog = 'جارٍ نسخ ملفات المشروع إلى مساحة البناء الخاصة بالتطبيق...';
    });
    _localBuildSubscription?.cancel();
    _localBuildSubscription = _localBuildRunner.progress.listen((event) {
      if (_fullBuildLog.length < 400000) _fullBuildLog.writeln(event.message);
      _localBuildLogNotifier.value = _fullBuildLog.toString();
      if (!mounted) return;
      _applyBuildProgressMessage(event.message);
      setState(() {
        final activity = _describeBuildActivity(event.message);
        if (activity.isNotEmpty) _buildCurrentActivity = activity;
        if (event.message.trim().isNotEmpty) _buildLatestOutput = event.message.trim();
        final lines = <String>[..._localBuildLog.split('\n'), event.message];
        _localBuildLog = lines.length > 120
            ? lines.sublist(lines.length - 120).join('\n')
            : lines.join('\n');
      });
    }, onError: (Object error) {
      if (mounted) setState(() => _localBuildLog = 'تعذر استقبال سجل البناء: $error');
    });
    String? staged;
    var buildSucceeded = false;
    try {
      staged = await _localBuildRunner.stageProject(projectUri, _projectName);
      if (!mounted) return;
      _fullBuildLog.writeln('اكتمل تجهيز المشروع. جارٍ تشغيل Flutter محليًا...');
      _localBuildLogNotifier.value = _fullBuildLog.toString();
      setState(() => _localBuildLog = 'اكتمل تجهيز المشروع. جارٍ تشغيل Flutter محليًا...');
      final buildMode = _localBuildMode;
      final apkPath = await _localBuildRunner.build(staged, mode: buildMode);
      final apkName = 'app-$buildMode.apk';
      final savedApkUri = await _localBuildRunner.saveArtifactToSaf(
        artifactPath: apkPath,
        parentUri: projectUri,
        fileName: apkName,
      );
      _lastBuiltApkPath = apkPath;
      _lastBuiltApkUri = savedApkUri;
      buildSucceeded = true;
      if (!mounted) return;
      _fullBuildLog.writeln('نجح البناء المحلي وحُفظ $apkName');
      _localBuildLogNotifier.value = _fullBuildLog.toString();
      setState(() => _localBuildLog = 'نجح البناء المحلي وحُفظ $apkName داخل مجلد المشروع.');
      _finishBuildProgress(success: true, message: 'اكتمل البناء المحلي وحُفظ $apkName.');
      _showMessage('اكتمل البناء المحلي وحُفظ $apkName.');
      if (installAfterBuild) await _installLastBuiltApk();
    } catch (error) {
      _fullBuildLog.writeln('فشل البناء المحلي: $error');
      _localBuildLogNotifier.value = _fullBuildLog.toString();
      if (!mounted) return;
      setState(() {
        final previous = _localBuildLog.trim();
        _localBuildLog = previous.isEmpty
            ? 'فشل البناء المحلي: $error'
            : '$previous\nفشل البناء المحلي: $error';
      });
      _finishBuildProgress(success: false, message: 'فشل البناء المحلي: $error');
      _showMessage('تعذر إكمال البناء المحلي: $error');
    } finally {
      if (staged != null) {
        try { await _localBuildRunner.removeStagedProject(staged); } catch (_) { /* best-effort cleanup */ }
      }
      await _recordBuildHistory(success: buildSucceeded);
      if (mounted) setState(() => _localBuildRunning = false);
      await _inspectLocalBuildEnvironment();
    }
  }

  Future<void> _installLastBuiltApk() async {
    final artifactPath = _lastBuiltApkPath;
    final apkUri = _lastBuiltApkUri;
    if (artifactPath == null || apkUri == null) {
      _showMessage('أنشئ APK محليًا أولاً ثم أعد المحاولة.');
      return;
    }
    try {
      final result = await _localBuildRunner.installArtifact(
        artifactPath: artifactPath,
        apkUri: apkUri,
      );
      if (result['permissionRequired'] == true) {
        _showMessage(
          'افتح إعداد Android واسمح لـBisho IDE بتثبيت التطبيقات. '
          'بعد الرجوع إلى التطبيق اضغط «تثبيت APK» مرة أخرى.',
        );
        return;
      }
      final targetPackage = result['packageName']?.toString() ?? '';
      _showMessage(
        'فتح Android مثبت التطبيق للحزمة $targetPackage. '
        'راجع اسم التطبيق ووافق على التثبيت؛ بعد نجاح التثبيت سيحاول Bisho IDE تشغيل التطبيق تلقائيًا. '
        'لن يتم التثبيت بصمت.',
      );
    } catch (error) {
      _showMessage('تعذر فتح مثبت APK: $error');
    }
  }

  String _formatCleanedBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes بايت';
  }

  Future<void> _cleanLocalBuildStorage() async {
    if (_localBuildRunning || _cleaningBuildStorage || _engineInstalling ||
        _alpineInstalling || _probingLocalEngine) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تنظيف مخلفات البناء'),
        content: const Text(
          'سيحذف التطبيق نسخ المشاريع المرحلية القديمة، وملفات البناء الفاشل، '
          'وذاكرة Gradle وPub وملفات PRoot المؤقتة. قد يعيد تنزيل بعض الاعتمادات '
          'في البناء القادم. سيحتفظ بمشاريعك الأصلية، والمحرك وRootFS، وملفات '
          'إثبات المحرك، ومفتاح التوقيع وملفات APK المحفوظة في مجلد المشروع.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.cleaning_services_rounded),
            label: const Text('تنظيف الآن'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cleaningBuildStorage = true);
    try {
      final report = await _localBuildRunner.cleanStorage();
      final rawBytes = report['freedBytes'];
      var freedBytes = rawBytes is num ? rawBytes.toInt() : 0;
      final rawItems = report['removedItems'];
      final removedItems = rawItems is num ? rawItems.toInt() : 0;
      final history = await _ensureBuildHistoryStore();
      if (history != null) freedBytes += await history.removeFailedEntries();
      await _inspectLocalBuildEnvironment();
      if (!mounted) return;
      _showMessage(
        'اكتمل التنظيف: تم تحرير ${_formatCleanedBytes(freedBytes)} '
        'من ${removedItems} عنصرًا مؤقتًا. المحرك وRootFS محفوظان.',
      );
    } catch (error) {
      if (mounted) _showMessage('تعذر تنظيف مخلفات البناء: $error');
    } finally {
      if (mounted) setState(() => _cleaningBuildStorage = false);
    }
  }


  void _listenToWebPreviewEvents() {
    _webPreviewSubscription?.cancel();
    _webPreviewSubscription = _localBuildRunner.progress.listen((event) {
      if (!mounted) return;
      setState(() {
        _webPreviewLog = (event.message + '\n' + _webPreviewLog).trim();
        if (_webPreviewLog.length > 12000) {
          _webPreviewLog = _webPreviewLog.substring(0, 12000);
        }
      });
    });
  }

  void _appendFlutterWebPreviewDiagnostic(String diagnostic) {
    if (!mounted) return;
    setState(() {
      _webPreviewLog = '$diagnostic\n$_webPreviewLog';
      if (_webPreviewLog.length > 12000) {
        _webPreviewLog = _webPreviewLog.substring(0, 12000);
      }
    });
  }

  /// Prevent a previous Flutter Web session on the fixed localhost origin
  /// from serving a stale app shell or cached JavaScript bundle.
  Future<void> _loadFreshFlutterPreview(
    WebViewController controller,
    String url,
  ) async {
    final origin = Uri.parse(url);
    if (origin.scheme != 'http' || origin.host != '127.0.0.1') {
      throw StateError('رابط معاينة Flutter ليس عنوان localhost المتوقع.');
    }

    await controller.clearCache();
    await controller.clearLocalStorage();

    // Load a harmless document on the preview origin first so its service
    // workers can be unregistered before Flutter's entry point is requested.
    await controller.loadHtmlString(
      '<!doctype html><html><head><meta name="viewport" '
      'content="width=device-width,initial-scale=1"></head><body></body></html>',
      baseUrl: origin.toString(),
    );

    final completion = Completer<String>();
    _previewMaintenanceCompleter = completion;
    try {
      await controller.runJavaScript(r'''
        (async () => {
          try {
            const registrations = 'serviceWorker' in navigator
              ? await navigator.serviceWorker.getRegistrations()
              : [];
            const removed = await Promise.all(
              registrations.map((registration) => registration.unregister())
            );
            const cacheNames = 'caches' in window ? await caches.keys() : [];
            if ('caches' in window) {
              await Promise.all(cacheNames.map((name) => caches.delete(name)));
            }
            BishoPreviewMaintenance.postMessage(JSON.stringify({
              serviceWorkersFound: registrations.length,
              serviceWorkersRemoved: removed.filter(Boolean).length,
              cachesFound: cacheNames.length
            }));
          } catch (error) {
            BishoPreviewMaintenance.postMessage('maintenance error: ' + String(error));
          }
        })();
      ''');
      final result = await completion.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => 'انتهت مهلة تنظيف Service Worker؛ سيتم تحميل الصفحة بعد مسح ذاكرة WebView.',
      );
      _appendFlutterWebPreviewDiagnostic('تنظيف ذاكرة المعاينة: $result');
    } catch (error) {
      _appendFlutterWebPreviewDiagnostic(
        'تعذر تنظيف Service Worker/Cache Storage؛ تمت محاولة مسح ذاكرة WebView: $error',
      );
    } finally {
      if (identical(_previewMaintenanceCompleter, completion)) {
        _previewMaintenanceCompleter = null;
      }
    }

    final freshUri = origin.replace(queryParameters: {
      ...origin.queryParameters,
      'bisho_preview_session':
          DateTime.now().microsecondsSinceEpoch.toString(),
    });
    _appendFlutterWebPreviewDiagnostic(
      'تحميل Flutter Web من $freshUri بعد تحديث ذاكرة المعاينة.',
    );
    await controller.loadRequest(freshUri);
  }

  Future<void> _restoreFlutterWebPreview() async {
    try {
      final state = await _localBuildRunner.webPreviewState();
      final stagedPath = state['projectDirectory']?.toString() ?? '';
      if (state['running'] != true) {
        if (stagedPath.isNotEmpty) {
          await _localBuildRunner.removeStagedProject(stagedPath);
        }
        return;
      }
      final sourceUri = state['projectUri']?.toString() ?? '';
      final url = state['url']?.toString() ?? '';
      if (stagedPath.isEmpty || sourceUri.isEmpty || url.isEmpty) {
        await _localBuildRunner.stopWebPreview();
        if (stagedPath.isNotEmpty) {
          await _localBuildRunner.removeStagedProject(stagedPath);
        }
        return;
      }
      _listenToWebPreviewEvents();
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF070812))
        ..addJavaScriptChannel(
          'BishoPreviewMaintenance',
          onMessageReceived: (message) {
            final pending = _previewMaintenanceCompleter;
            if (pending != null && !pending.isCompleted) {
              pending.complete(message.message);
            }
          },
        )
        ..setNavigationDelegate(NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _webPreviewStatus = 'جارٍ استعادة المعاينة...');
          },
          onPageFinished: (pageUrl) {
            if (!mounted) return;
            setState(() => _webPreviewStatus = 'تم تحميل صفحة المعاينة؛ جارٍ فحص واجهة Flutter...');
            unawaited(_webPreviewController!.runJavaScriptReturningResult(r'''
              JSON.stringify({
                readyState: document.readyState,
                title: document.title,
                bodyPresent: !!document.body,
                bodyTextLength: document.body ? document.body.innerText.length : 0,
                flutterViewPresent: !!document.querySelector('flt-glass-pane, flutter-view, flt-scene-host')
              })
            ''').then((value) {
              _appendFlutterWebPreviewDiagnostic('فحص صفحة WebView: $value');
              if (mounted) {
                setState(() => _webPreviewStatus = 'تم تحميل صفحة المعاينة داخل WebView');
              }
            }).catchError((Object error) {
              _appendFlutterWebPreviewDiagnostic('تعذر فحص DOM بعد التحميل: $error');
            }));
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              setState(() => _webPreviewStatus = 'تعذر تحميل صفحة المعاينة: ${error.description}');
            }
          },
        ));
      await controller.setOnConsoleMessage((message) {
        if (!mounted) return;
        final diagnostic =
            'JavaScript ${message.level.name}: ${message.message}';
        _appendFlutterWebPreviewDiagnostic(diagnostic);
        if (message.level == JavaScriptLogLevel.error) {
          setState(() {
            _webPreviewStatus =
                'خطأ JavaScript داخل Flutter Web؛ راجع سجل التشخيص.';
          });
        }
      });
      await _loadFreshFlutterPreview(controller, url);
      if (!mounted) {
        await _localBuildRunner.pauseWebPreview();
        return;
      }
      setState(() {
        _webPreviewProjectPath = stagedPath;
        _webPreviewSourceUri = sourceUri;
        _webPreviewUrl = url;
        _webPreviewController = controller;
        _webPreviewStatus = sourceUri == _projectUri
            ? 'تمت استعادة جلسة المعاينة السابقة'
            : 'معاينة مشروع آخر نشطة؛ أوقفها قبل تشغيل مشروع مختلف';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _webPreviewStatus = 'تعذر استعادة جلسة المعاينة';
          _webPreviewLog = '$error\n$_webPreviewLog';
        });
      }
    } finally {
      if (mounted) setState(() => _webPreviewRestoring = false);
    }
  }

  Future<void> _startFlutterWebPreview() async {
    if (_webPreviewStarting || _webPreviewRestoring || _webPreviewUrl != null) return;
    final sourceUri = _projectUri;
    if (sourceUri == null || sourceUri.isEmpty || !_isFlutterProject) {
      _showMessage('اختر جذر مشروع Flutter صالحًا أولاً.');
      return;
    }
    if (_localBuildEnvironment?.debugEngineVerified != true) {
      _showMessage('يلزم تثبيت محرك Flutter واجتياز اختبار Debug على هذا الهاتف أولاً.');
      return;
    }
    setState(() {
      _webPreviewStarting = true;
      _webPreviewStatus = 'جارٍ تجهيز نسخة معاينة مستقلة...';
      _webPreviewLog = '';
    });
    String? stagedPath;
    _listenToWebPreviewEvents();
    try {
      stagedPath = await _localBuildRunner.stageProject(sourceUri, _projectName);
      if (!mounted) {
        await _localBuildRunner.removeStagedProject(stagedPath);
        return;
      }
      setState(() => _webPreviewStatus = 'جارٍ تهيئة Flutter Web وتشغيل الخادم...');
      final url = await _localBuildRunner.startWebPreview(
        stagedPath,
        projectUri: sourceUri,
      );
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF070812))
        ..addJavaScriptChannel(
          'BishoPreviewMaintenance',
          onMessageReceived: (message) {
            final pending = _previewMaintenanceCompleter;
            if (pending != null && !pending.isCompleted) {
              pending.complete(message.message);
            }
          },
        )
        ..setNavigationDelegate(NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _webPreviewStatus = 'جارٍ تحميل المعاينة...');
          },
          onPageFinished: (pageUrl) {
            if (!mounted) return;
            setState(() => _webPreviewStatus = 'تم تحميل صفحة المعاينة؛ جارٍ فحص واجهة Flutter...');
            unawaited(_webPreviewController!.runJavaScriptReturningResult(r'''
              JSON.stringify({
                readyState: document.readyState,
                title: document.title,
                bodyPresent: !!document.body,
                bodyTextLength: document.body ? document.body.innerText.length : 0,
                flutterViewPresent: !!document.querySelector('flt-glass-pane, flutter-view, flt-scene-host')
              })
            ''').then((value) {
              _appendFlutterWebPreviewDiagnostic('فحص صفحة WebView: $value');
              if (mounted) {
                setState(() => _webPreviewStatus = 'تم تحميل صفحة المعاينة داخل WebView');
              }
            }).catchError((Object error) {
              _appendFlutterWebPreviewDiagnostic('تعذر فحص DOM بعد التحميل: $error');
            }));
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              setState(() => _webPreviewStatus = 'تعذر تحميل صفحة المعاينة: ${error.description}');
            }
          },
        ));
      await controller.setOnConsoleMessage((message) {
        if (!mounted) return;
        final diagnostic =
            'JavaScript ${message.level.name}: ${message.message}';
        _appendFlutterWebPreviewDiagnostic(diagnostic);
        if (message.level == JavaScriptLogLevel.error) {
          setState(() {
            _webPreviewStatus =
                'خطأ JavaScript داخل Flutter Web؛ راجع سجل التشخيص.';
          });
        }
      });
      await _loadFreshFlutterPreview(controller, url);
      if (!mounted) {
        await _localBuildRunner.stopWebPreview();
        await _localBuildRunner.removeStagedProject(stagedPath);
        return;
      }
      setState(() {
        _webPreviewProjectPath = stagedPath;
        _webPreviewSourceUri = sourceUri;
        _webPreviewUrl = url;
        _webPreviewController = controller;
        _webPreviewStatus = 'تم تشغيل خادم Flutter Web';
      });
    } catch (error) {
      if (stagedPath != null) {
        try {
          await _localBuildRunner.removeStagedProject(stagedPath);
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _webPreviewStatus = 'فشل تشغيل المعاينة';
          _webPreviewLog = '$error\n$_webPreviewLog';
        });
        _showMessage('تعذر تشغيل معاينة Flutter Web: $error');
      }
    } finally {
      if (mounted) setState(() => _webPreviewStarting = false);
    }
  }

  Future<void> _hotReloadFlutterWebPreview() async {
    try {
      final sourceUri = _webPreviewSourceUri;
      final stagedPath = _webPreviewProjectPath;
      if (sourceUri == null || stagedPath == null) {
        throw StateError('بيانات مشروع المعاينة غير متاحة.');
      }
      await _localBuildRunner.hotReloadWebPreview(
        projectUri: sourceUri,
        projectDirectory: stagedPath,
      );
      if (mounted) setState(() => _webPreviewStatus = 'أُرسل طلب Hot Reload؛ انتظر تحديث الصفحة.');
    } catch (error) {
      if (mounted) _showMessage('تعذر تنفيذ Hot Reload: $error');
    }
  }

  Future<void> _stopFlutterWebPreview() async {
    final stagedPath = _webPreviewProjectPath;
    try {
      await _localBuildRunner.stopWebPreview();
      if (stagedPath != null) {
        await _localBuildRunner.removeStagedProject(stagedPath);
      }
      if (mounted) {
        setState(() {
          _webPreviewProjectPath = null;
          _webPreviewSourceUri = null;
          _webPreviewUrl = null;
          _webPreviewController = null;
          _webPreviewStatus = 'المعاينة متوقفة';
        });
      }
      await _webPreviewSubscription?.cancel();
      _webPreviewSubscription = null;
    } catch (error) {
      if (mounted) _showMessage('تعذر إيقاف المعاينة: $error');
    }
  }

  Widget _buildFlutterWebPreviewPanel() {
    final engineReady = _localBuildEnvironment?.debugEngineVerified == true;
    final active = _webPreviewUrl != null && _webPreviewController != null;
    return _panel(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.web_rounded, color: _cyan, size: 25),
          const SizedBox(width: 9),
          const Expanded(child: Text('معاينة Flutter المباشرة',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
          Icon(active ? Icons.circle : Icons.circle_outlined,
            color: active ? Colors.greenAccent : _muted, size: 10),
        ]),
        const SizedBox(height: 6),
        Text(_webPreviewStatus,
          style: const TextStyle(color: _muted, fontSize: 11)),
        const SizedBox(height: 10),
        if (active) ...[
          SizedBox(
            height: 430,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: WebViewWidget(controller: _webPreviewController!),
            ),
          ),
          const SizedBox(height: 9),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: _hotReloadFlutterWebPreview,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Hot Reload'),
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(
              onPressed: _stopFlutterWebPreview,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('إيقاف المعاينة'),
            )),
          ]),
        ] else
          SizedBox(
            height: 46,
            child: FilledButton.icon(
              onPressed: !engineReady || _webPreviewStarting ||
                      _webPreviewRestoring || !_isFlutterProject
                  ? null : _startFlutterWebPreview,
              icon: _webPreviewStarting || _webPreviewRestoring
                  ? const SizedBox(width: 17, height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(_webPreviewRestoring
                  ? 'جارٍ استعادة المعاينة...'
                  : _webPreviewStarting
                      ? 'جارٍ تجهيز المعاينة...'
                      : 'تشغيل معاينة Flutter Web'),
            ),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'هذه معاينة Flutter Web داخل التطبيق، وليست تشغيلًا أصليًا لواجهة Android. تحتاج دعم Web في المشروع وإضافاته. يمكنك الرجوع للمحرر ثم فتح المعاينة مجددًا؛ تبقى الجلسة محفوظة مؤقتًا لعشر دقائق لتطبيق Hot Reload على الملفات المحفوظة. يظل بناء APK متاحًا للمشاريع التي تستخدم إضافات Android الأصلية.',
            style: TextStyle(color: _muted, fontSize: 10, height: 1.45),
          ),
        ),
        if (_webPreviewLog.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 130),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: const Color(0xFF080D18),
              borderRadius: BorderRadius.circular(9),
            ),
            child: SingleChildScrollView(
              child: SelectableText(_webPreviewLog,
                style: const TextStyle(fontSize: 10, height: 1.4, color: _muted)),
            ),
          ),
        ],
      ],
    ));
  }

  Future<void> _cancelLocalBuild() async {
    try {
      await _localBuildRunner.cancel();
      if (mounted) setState(() => _localBuildLog = 'تم إرسال طلب إلغاء البناء.');
    } catch (error) {
      _showMessage('تعذر إلغاء البناء: $error');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _installLocalBuildEngine() async {
    _engineUrlController.clear();
    _engineShaController.text = '8723baddc33fb92f033b142120add25d8ce7c037bd85a4af2b0cb4aba34dc8f8';
    String? selectedArchiveUri;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('تثبيت محرك البناء المحلي'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('يمكنك اختيار ملف GitHub الموجود على الهاتف Bisho-Flutter-Local-Engine-ARM64.zip مباشرة دون تنزيله أو فك الملف الداخلي يدويًا؛ سيقرأ التطبيق المحرك من داخله مباشرة. يمكنك أيضًا اختيار ZIP الداخلي أو استخدام رابط HTTPS مع بصمته الصحيحة.'),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF181C32),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x14FFFFFF)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('خطوات التثبيت الآمن',
                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 5),
                  const Text(
                    '1) اختر ملف ZIP أو رابط الحزمة وبصمة SHA-256 الصحيحة.\n'
                    '2) يتحقق التطبيق من البصمة والمساحة، ثم يفك RootFS داخل مجلد مؤقت.\n'
                    '3) يختبر التطبيق المحرك قبل اعتماده، ويحتفظ بالنسخة السابقة عند الفشل.',
                    style: TextStyle(fontSize: 11, height: 1.5, color: _muted),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'المساحة المتاحة الآن: ${_localBuildEnvironment?.availableStorageLabel ?? 'غير متاحة'}. يلزم 2.5 GB لبدء التثبيت مع بقاء احتياطي لا يقل عن 1 GB أثناء فك الملفات. اترك مساحة إضافية لأن RootFS يحتوي آلاف الملفات والروابط.',
                    style: const TextStyle(fontSize: 11, height: 1.45, color: Colors.orangeAccent),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  final uri = await _engineInstaller.pickLocalArchive();
                  if (uri != null && dialogContext.mounted) {
                    updateDialog(() => selectedArchiveUri = uri);
                  }
                } catch (error) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(content: Text('تعذر اختيار ملف المحرك: $error')),
                    );
                  }
                }
              },
              icon: const Icon(Icons.folder_open),
              label: Text(selectedArchiveUri == null
                  ? 'اختيار ملف ZIP موجود على الهاتف'
                  : 'تم اختيار ملف ZIP محلي'),
            ),
            if (selectedArchiveUri != null)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('سيُقرأ الملف مباشرة دون نسخه إلى مساحة التطبيق.',
                  style: TextStyle(fontSize: 11, color: Colors.greenAccent)),
              ),
            const SizedBox(height: 12),
            TextField(controller: _engineUrlController, keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'رابط HTTPS (اختياري عند اختيار ملف محلي)', hintText: 'https://.../engine.zip')),
            const SizedBox(height: 8),
            TextField(controller: _engineShaController,
              decoration: const InputDecoration(labelText: 'SHA-256 للحزمة المحددة (64 خانة)', hintText: 'a1b2...')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(selectedArchiveUri == null ? 'تنزيل وتثبيت' : 'تثبيت الملف المحلي'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() {
      _engineInstalling = true;
      _engineProgressPercent = 0;
      _engineProgressMessage = 'بدء تجهيز تثبيت محرك البناء...';
      _engineProgressFinished = false;
      _engineProgressSucceeded = false;
      _localBuildLog = _engineProgressMessage;
    });
    await _engineInstallSubscription?.cancel();
    _engineInstallSubscription = _engineInstaller.progress.listen((event) {
      if (!mounted) return;
      final nextPercent = event.progressPercent ??
          (event.fraction == null ? null : (event.fraction! * 100).round());
      setState(() {
        if (nextPercent != null && !event.isError) {
          _engineProgressPercent = nextPercent.clamp(0, 100).toInt();
        }
        _engineProgressMessage = event.message;
        _localBuildLog = '${event.message}${nextPercent == null ? '' : ' ${nextPercent.clamp(0, 100)}%'}';
      });
    });
    try {
      if (selectedArchiveUri != null) {
        await _engineInstaller.installFromUri(
          archiveUri: selectedArchiveUri!,
          sha256: _engineShaController.text,
        );
      } else {
        await _engineInstaller.install(
          archiveUrl: _engineUrlController.text,
          sha256: _engineShaController.text,
        );
      }
      if (mounted) setState(() {
        _engineProgressPercent = 100;
        _engineProgressMessage = 'اكتمل فحص المحرك واختبار PRoot وبناء APK التجريبي بنجاح.';
        _engineProgressFinished = true;
        _engineProgressSucceeded = true;
        _localBuildLog = _engineProgressMessage;
      });
      _showMessage('تم تثبيت المحرك واجتاز اختبار الهاتف بنجاح.');
    } catch (error) {
      if (mounted) setState(() {
        _engineProgressFinished = true;
        _engineProgressSucceeded = false;
        _engineProgressMessage = 'فشل تثبيت أو فحص المحرك: $error';
        _localBuildLog = _engineProgressMessage;
      });
      _showMessage('تعذر تثبيت محرك البناء: $error');
    } finally {
      if (mounted) setState(() => _engineInstalling = false);
      await _inspectLocalBuildEnvironment();
    }
  }

  Future<void> _installAlpineRootfs() async {
    if (_alpineInstalling || _engineInstalling || _localBuildRunning || _probingLocalEngine) return;
    final free = _localBuildEnvironment?.availableBytes ?? 0;
    if (free < 1024 * 1024 * 1024) {
      _showMessage('يلزم توفر 1 GB على الأقل قبل تثبيت Alpine.');
      return;
    }
    setState(() {
      _alpineInstalling = true;
      _localBuildLog = 'بدء تنزيل Alpine ARM64 والتحقق من بصمته الرسمية...';
    });
    try {
      final result = await _alpineInstaller.install(onProgress: (message, received, total) {
        if (!mounted) return;
        final progress = total > 0 ? ' ${(received * 100 / total).clamp(0, 100).toStringAsFixed(1)}%' : '';
        setState(() => _localBuildLog = '$message$progress');
      });
      if (!mounted) return;
      setState(() => _localBuildLog = result['message']?.toString() ?? 'اكتمل تثبيت Alpine.');
      _showMessage('تم تثبيت Alpine والتحقق من ملفات النظام الأساسية.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _localBuildLog = 'فشل تثبيت Alpine: $error');
      _showMessage('تعذر تثبيت Alpine: $error');
    } finally {
      if (mounted) setState(() => _alpineInstalling = false);
      await _inspectLocalBuildEnvironment();
    }
  }

  Future<void> _cancelAlpineInstall() async {
    await _alpineInstaller.cancel();
    if (mounted) setState(() => _localBuildLog = 'تم طلب إلغاء تنزيل Alpine.');
  }

  Future<void> _probeLocalBuildEngine() async {
    if (_probingLocalEngine || _engineInstalling || _localBuildRunning) return;
    setState(() {
      _probingLocalEngine = true;
      _engineCheckLog.clear();
      _resetBuildProgress('جارٍ إنشاء مشروع Flutter تجريبي');
      _localBuildLog = 'جارٍ إنشاء مشروع Flutter تجريبي وبناء APK Debug حقيقي داخل المحرك؛ قد تستغرق العملية وقتًا...';
    });
    await _localBuildSubscription?.cancel();
    _localBuildSubscription = _localBuildRunner.progress.listen((event) {
      if (_engineCheckLog.length < 400000) _engineCheckLog.writeln(event.message);
      _applyBuildProgressMessage(event.message);
      if (!mounted) return;
      setState(() {
        final activity = _describeBuildActivity(event.message);
        if (activity.isNotEmpty) _buildCurrentActivity = activity;
        if (event.message.trim().isNotEmpty) _buildLatestOutput = event.message.trim();
        final lines = <String>[..._localBuildLog.split('\n'), event.message];
        _localBuildLog = lines.length > 120
            ? lines.sublist(lines.length - 120).join('\n')
            : lines.join('\n');
      });
    }, onError: (Object error) {
      if (mounted) setState(() => _buildProgressMessage = 'تعذر استقبال تقدم الاختبار: $error');
    });
    try {
      final result = await _localBuildService.probeEngine();
      final message = result['message']?.toString() ?? 'انتهى اختبار المحرك.';
      final log = result['log']?.toString() ?? '';
      _engineCheckLog.writeln(message);
      if (log.isNotEmpty) _engineCheckLog.writeln(log);
      if (mounted) {
        setState(() => _localBuildLog = log.isEmpty ? message : '$message\n$log');
        _finishBuildProgress(success: result['success'] == true, message: message);
        _showMessage(message);
      }
    } catch (error) {
      if (mounted) {
        _engineCheckLog.writeln('فشل اختبار المحرك: $error');
        setState(() => _localBuildLog = 'فشل اختبار المحرك: $error');
        _finishBuildProgress(success: false, message: 'فشل اختبار المحرك: $error');
        _showMessage('فشل اختبار المحرك: $error');
      }
    } finally {
      await _localBuildSubscription?.cancel();
      _localBuildSubscription = null;
      if (mounted) setState(() => _probingLocalEngine = false);
      await _inspectLocalBuildEnvironment();
    }
  }

  Future<void> _inspectLocalBuildEnvironment() async {
    if (mounted) setState(() => _checkingLocalBuild = true);
    final environment = await _localBuildService.inspect();
    if (!mounted) return;
    setState(() {
      _localBuildEnvironment = environment;
      _checkingLocalBuild = false;
    });
  }

  Future<void> _checkProject() async {
    final uri = _projectUri;
    if (uri == null || uri.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isFlutterProject = false;
        _projectIssues = const [];
        _isFlutterSource = false;
        _hasAndroidPlatform = false;
        _projectMessage = 'لا يوجد مجلد مشروع مفتوح';
      });
      return;
    }
    setState(() {
      _checkingProject = true;
      _projectMessage = 'جارٍ فحص ملفات المشروع...';
    });
    try {
      final root = await widget.safFiles.getItem(uri);
      if (root == null || !root.isDir) {
        throw StateError('المجلد المحدد لم يعد متاحاً');
      }
      final children = await widget.safFiles.listDirectory(uri);
      final androidFolders = children.where((item) =>
          item.isDir && item.name.toLowerCase() == 'android').toList();
      final androidFolder = androidFolders.isEmpty ? null : androidFolders.first;
      final hasAndroidDirectory = androidFolder != null &&
          await _hasCompleteAndroidPlatform(androidFolder.uri);
      SafDocumentFile? pubspec;
      for (final item in children) {
        if (!item.isDir && item.name.toLowerCase() == 'pubspec.yaml') {
          pubspec = item;
          break;
        }
      }
      if (pubspec == null) {
        if (!mounted) return;
        setState(() {
          _isFlutterProject = false;
          _isFlutterSource = false;
          _hasAndroidPlatform = false;
          _projectIssues = const [];
          _projectMessage = 'المجلد لا يحتوي على pubspec.yaml؛ ليس جذر مشروع Flutter.';
        });
        return;
      }
      final content = utf8.decode(
        await widget.safFiles.readFile(pubspec.uri),
        allowMalformed: true,
      );
      // Parse YAML instead of searching text: comments or unrelated strings
      // must not make a non-Flutter folder pass the build preflight.
      final hasFlutterSdk =
          FlutterPubspecValidator.hasFlutterSdkDependency(content);
      final issues = hasFlutterSdk
          ? await ProjectScaffoldRepairService(widget.safFiles).inspectProject(uri)
          : const <ProjectHealthIssue>[];
      if (!mounted) return;
      setState(() {
        _projectIssues = issues;
        _isFlutterSource = hasFlutterSdk;
        _hasAndroidPlatform = hasAndroidDirectory;
        _isFlutterProject = hasFlutterSdk && hasAndroidDirectory;
        _projectMessage = !hasFlutterSdk
            ? 'تم العثور على pubspec.yaml، لكن لم يتم تأكيد اعتماد Flutter SDK.'
            : issues.isEmpty
                ? 'مشروع Flutter سليم بنيويًا وفق الفحوص المتاحة.'
                : 'تم العثور على ${issues.length} ملاحظة بنيوية؛ راجع التقرير أدناه.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isFlutterProject = false;
        _isFlutterSource = false;
        _hasAndroidPlatform = false;
        _projectIssues = const [];
        _projectMessage = 'تعذر فحص المشروع: $error';
      });
    } finally {
      if (mounted) setState(() => _checkingProject = false);
    }
  }

  Future<void> _repairProjectFiles() async {
    final uri = _projectUri;
    if (uri == null || uri.isEmpty || !_isFlutterSource || _repairingProject) return;
    setState(() => _repairingProject = true);
    try {
      final report = await ProjectScaffoldRepairService(widget.safFiles)
          .repairFlutterAndroid(
            projectRootUri: uri,
            projectName: _projectName,
            includeAndroid: _repairAndroidFiles,
            includeEntryPoint: _repairEntryPoint,
          );
      await _checkProject();
      if (!mounted) return;
      final message = StringBuffer()
        ..writeln('اكتملت عملية الفحص والإصلاح.')
        ..writeln('ملفات ومجلدات أُضيفت: ${report.created.length}')
        ..writeln('عناصر كانت موجودة: ${report.alreadyPresent.length}')
        ..writeln('الملاحظات قبل الإصلاح: ${report.beforeIssues.length}')
        ..writeln('الملاحظات بعد الإصلاح: ${report.afterIssues.length}');
      if (report.beforeIssues.isNotEmpty) {
        message.writeln('\nقبل الإصلاح:');
        for (final issue in report.beforeIssues) {
          message.writeln('- ${issue.path}: ${issue.message}');
        }
      }
      if (report.afterIssues.isNotEmpty) {
        message.writeln('\nما بقي بعد الإصلاح:');
        for (final issue in report.afterIssues) {
          message.writeln('- ${issue.path}: ${issue.message}');
        }
      }
      if (report.conflicts.isNotEmpty) {
        message.writeln('تعارضات تحتاج مراجعة: ${report.conflicts.length}');
        message.writeln(report.conflicts.join('\n'));
      }
      if (report.created.isNotEmpty) {
        message.writeln('\nالعناصر المضافة:\n${report.created.join('\n')}');
      }
      if (report.conflicts.isNotEmpty) {
        message.writeln('\nلم يتم استبدال أي عنصر متعارض أو موجود مسبقًا.');
      }
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('تقرير إصلاح المشروع'),
            content: SingleChildScrollView(child: SelectableText(message.toString())),
            actions: [TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('حسنًا'),
            )],
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إكمال المشروع: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _repairingProject = false);
    }
  }

  Future<bool> _containsMainActivity(String directoryUri, {int depth = 0}) async {
    if (depth > 12) return false;
    final children = await widget.safFiles.listDirectory(directoryUri);
    for (final child in children) {
      if (child.isDir) {
        if (await _containsMainActivity(child.uri, depth: depth + 1)) return true;
      } else if (child.name == 'MainActivity.kt' ||
          child.name == 'MainActivity.java') {
        return true;
      }
    }
    return false;
  }

  Future<bool> _hasCompleteAndroidPlatform(String androidUri) async {
    try {
      final settings = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'settings.gradle',
      );
      final app = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'app',
      );
      final gradle = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'gradle',
      );
      if (settings == null || app == null || !app.isDir ||
          gradle == null || !gradle.isDir) return false;
      final appBuild = await widget.safFiles.findChild(
        parentUri: app.uri, name: 'build.gradle',
      );
      if (appBuild == null) return false;
      final src = await widget.safFiles.findChild(parentUri: app.uri, name: 'src');
      if (src == null || !src.isDir) return false;
      final main = await widget.safFiles.findChild(parentUri: src.uri, name: 'main');
      if (main == null || !main.isDir) return false;
      final manifest = await widget.safFiles.findChild(
        parentUri: main.uri, name: 'AndroidManifest.xml',
      );
      final res = await widget.safFiles.findChild(parentUri: main.uri, name: 'res');
      final kotlin = await widget.safFiles.findChild(parentUri: main.uri, name: 'kotlin');
      final java = await widget.safFiles.findChild(parentUri: main.uri, name: 'java');
      if (res == null || !res.isDir) return false;
      final hasKotlinActivity = kotlin != null && kotlin.isDir &&
          await _containsMainActivity(kotlin.uri);
      final hasJavaActivity = java != null && java.isDir &&
          await _containsMainActivity(java.uri);
      if (!hasKotlinActivity && !hasJavaActivity) return false;
      final values = await widget.safFiles.findChild(parentUri: res.uri, name: 'values');
      if (values == null || !values.isDir) return false;
      final styles = await widget.safFiles.findChild(parentUri: values.uri, name: 'styles.xml');
      final wrapper = await widget.safFiles.findChild(
        parentUri: gradle.uri, name: 'wrapper',
      );
      if (wrapper == null || !wrapper.isDir || manifest == null) return false;
      final wrapperJar = await widget.safFiles.findChild(
        parentUri: wrapper.uri, name: 'gradle-wrapper.jar',
      );
      final wrapperProperties = await widget.safFiles.findChild(
        parentUri: wrapper.uri, name: 'gradle-wrapper.properties',
      );
      final gradlew = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'gradlew',
      );
      final rootBuild = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'build.gradle',
      );
      final gradleProperties = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'gradle.properties',
      );
      final gradlewBat = await widget.safFiles.findChild(
        parentUri: androidUri, name: 'gradlew.bat',
      );
      return wrapperJar != null && !wrapperJar.isDir &&
          wrapperProperties != null && !wrapperProperties.isDir &&
          styles != null && !styles.isDir &&
          gradlew != null && !gradlew.isDir &&
          gradlewBat != null && !gradlewBat.isDir &&
          rootBuild != null && !rootBuild.isDir &&
          gradleProperties != null && !gradleProperties.isDir;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadGitHubSession() async {
    try {
      final token = await _githubService.readToken();
      if (token == null || token.isEmpty || !mounted) return;
      _tokenController.text = token;
      final account = await _githubService.verifyToken(token);
      if (!mounted) return;
      setState(() => _githubAccount = account);
    } catch (_) {
      if (!mounted) return;
      setState(() => _githubAccount = null);
    }
  }

  Future<void> _connectGitHub() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      final uri = Uri.parse('https://github.com/settings/tokens/new?scopes=repo,workflow&description=Bisho%20IDE');
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      _show('أنشئ Classic Personal Access Token بصلاحيات repo وworkflow ثم الصقه هنا.');
      return;
    }
    setState(() => _connectingGitHub = true);
    try {
      final account = await _githubService.verifyToken(token);
      await _githubService.saveToken(token);
      if (!mounted) return;
      setState(() => _githubAccount = account);
      _show('تم ربط حساب GitHub: ${account.login} وحفظ الاتصال بشكل آمن على الجهاز.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _githubAccount = null);
      _show('تعذر ربط GitHub: $error');
    } finally {
      if (mounted) setState(() => _connectingGitHub = false);
    }
  }

  Future<void> _disconnectGitHub() async {
    await _githubService.disconnect();
    if (!mounted) return;
    setState(() {
      _githubAccount = null;
      _tokenController.clear();
    });
    _show('تم فصل حساب GitHub وحذف الرمز المحفوظ من التخزين الآمن.');
  }

  Future<void> _createRepositoryAndBuild() async {
    if (!_isFlutterProject) {
      _show('افتح مجلد مشروع Flutter صحيحًا أولاً.');
      return;
    }
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      _show('اربط حساب GitHub أولاً.');
      return;
    }
    final repoName = _repoController.text.trim().replaceAll(RegExp(r'^.*/'), '');
    if (repoName.isEmpty) {
      _show('أدخل اسم المستودع المطلوب إنشاؤه.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'جارٍ إنشاء مستودع GitHub ورفع المشروع...';
      _log = 'بدء ربط المشروع بحساب GitHub.\n';
      _runUrl = null;
      _runId = null;
      _workflowStatus = null;
      _workflowConclusion = null;
      _workflowProgressSnapshot = const GitHubWorkflowProgress(
        completedJobs: 0, totalJobs: 0, progress: 0, jobLines: [],
      );
    });
    try {
      final account = _githubAccount ?? await _githubService.verifyToken(token);
      await _githubService.saveToken(token);
      if (mounted) setState(() => _githubAccount = account);
      final result = await _githubService.createAndPushProject(
        token: token,
        projectUri: _projectUri!,
        repositoryName: repoName,
        description: 'Flutter project created with Bisho IDE',
        isPrivate: true,
        workflowFile: _workflowController.text.trim(),
        safFiles: widget.safFiles,
        onProgress: (message) {
          if (mounted) setState(() {
            _status = message;
            _log += '$message\n';
          });
        },
      );
      _repoController.text = '${result.owner}/${result.repository}';
      _branchController.text = result.branch;
      _workflowController.text = result.workflowFile;
      _dispatchTime = DateTime.now().toUtc();
      await _githubService.dispatchBuild(
        token: token,
        owner: result.owner,
        repository: result.repository,
        workflow: result.workflowFile,
        branch: result.branch,
        flutterVersion: _versionController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _status = 'تم إنشاء المستودع ورفع ${result.uploadedFiles} ملف وإرسال طلب البناء.';
        _log += '\nالمستودع: ${result.htmlUrl}\nالفرع: ${result.branch}\nعدد الملفات: ${result.uploadedFiles}\nتم إرسال workflow_dispatch بنجاح.';
        _runUrl = 'https://github.com/${result.owner}/${result.repository}/actions';
      });
      await _refreshBuildStatus();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = 'تعذر إنشاء المستودع أو بدء البناء';
        _log += '\nالخطأ: $error\nتحقق من صلاحيات الرمز واسم المستودع واتصال الإنترنت.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, String> get _headers => {
    'Accept': 'application/vnd.github+json',
    'Authorization': 'Bearer ${_tokenController.text.trim()}',
    'X-GitHub-Api-Version': '2022-11-28',
    'Content-Type': 'application/json',
  };

  String get _repo => _repoController.text.trim().replaceAll(
    RegExp(r'^https?://github\.com/'), '',
  ).replaceAll(RegExp(r'\.git$'), '').replaceAll('/', '/');

  bool get _credentialsValid {
    final parts = _repo.split('/');
    return parts.length == 2 &&
        parts.every((part) => part.trim().isNotEmpty) &&
        _tokenController.text.trim().isNotEmpty &&
        _workflowController.text.trim().isNotEmpty &&
        _branchController.text.trim().isNotEmpty;
  }

  Future<void> _startRemoteBuild() async {
    if (!_isFlutterProject) {
      _show('افتح مجلد مشروع Flutter صحيحاً أولاً');
      return;
    }
    if (!_credentialsValid) {
      _show('أدخل المستودع بصيغة owner/repo وبيانات الاتصال المطلوبة');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'جارٍ إرسال طلب البناء إلى GitHub...';
      _log = 'POST workflow_dispatch\nالمستودع: $_repo\nالفرع: ${_branchController.text.trim()}\n';
      _runUrl = null;
      _runId = null;
      _workflowStatus = null;
      _workflowConclusion = null;
      _workflowProgressSnapshot = const GitHubWorkflowProgress(
        completedJobs: 0, totalJobs: 0, progress: 0, jobLines: [],
      );
      _dispatchTime = DateTime.now().toUtc();
    });
    try {
      final workflow = _workflowController.text.trim();
      final uri = Uri.https(
        'api.github.com',
        '/repos/$_repo/actions/workflows/${Uri.encodeComponent(workflow)}/dispatches',
      );
      final response = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode({
          'ref': _branchController.text.trim(),
          'inputs': {'flutter_version': _versionController.text.trim()},
        }),
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode != 204) {
        throw StateError(
          'GitHub رفض الطلب (${response.statusCode}): ${_safeBody(response.body)}',
        );
      }
      if (!mounted) return;
      setState(() {
        _status = 'تم قبول طلب البناء';
        _log += '\nGitHub API: HTTP 204\nتم إرسال workflow_dispatch بنجاح.\n'
            'سيتم العثور على رقم التشغيل عند تحديث الحالة.';
      });
      await _refreshBuildStatus();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = 'تعذر بدء البناء';
        _log += '\nخطأ: $error\nتحقق من اسم المستودع والـ workflow والفرع وصلاحيات الرمز.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _safeBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['message'] != null) {
        return decoded['message'].toString();
      }
    } catch (_) {}
    return body.length > 400 ? body.substring(0, 400) : body;
  }

  Future<void> _downloadBuildDiagnostics() async {
    final runId = int.tryParse(_runId ?? '');
    final repoParts = _repo.split('/');
    final token = _tokenController.text.trim();
    final projectUri = _projectUri;
    if (runId == null || repoParts.length != 2 || token.isEmpty || projectUri == null) {
      _show('لا توجد عملية بناء أو بيانات تنزيل تقرير صالحة.');
      return;
    }
    setState(() { _busy = true; _status = 'جارٍ تنزيل تقرير تشخيص GitHub Actions...'; });
    try {
      final bytes = await _githubService.downloadBuildDiagnostics(
        token: token, owner: repoParts[0], repository: repoParts[1], runId: runId,
      );
      final saved = await widget.safFiles.saveFile(
        parentUri: projectUri,
        fileName: 'bisho-build-diagnostics-$runId.zip',
        bytes: bytes,
        mimeType: 'application/zip',
        overwrite: true,
      );
      if (!mounted) return;
      setState(() {
        _status = 'تم تنزيل تقرير التشخيص وحفظه داخل مجلد المشروع.';
        _log += '\nتقرير التشخيص: ${saved.name}\nالحجم: ${bytes.length} bytes';
      });
      _show('تم حفظ تقرير تشخيص البناء.');
    } catch (error) {
      if (!mounted) return;
      setState(() { _status = 'تعذر تنزيل تقرير التشخيص'; _log += '\n$error'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadRemoteApk() async {
    final runId = int.tryParse(_runId ?? '');
    final repoParts = _repo.split('/');
    final token = _tokenController.text.trim();
    final projectUri = _projectUri;
    if (runId == null || repoParts.length != 2 || token.isEmpty || projectUri == null) {
      _show('لا توجد عملية بناء مكتملة أو بيانات تنزيل صالحة.');
      return;
    }
    if (_workflowStatus != 'completed' || _workflowConclusion != 'success') {
      _show('لا يمكن تنزيل APK قبل نجاح عملية البناء.');
      return;
    }
    setState(() { _busy = true; _status = 'جارٍ تنزيل APK والتحقق من بصمة SHA-256...'; });
    try {
      final bytes = await _githubService.downloadReleaseApk(
        token: token,
        owner: repoParts[0],
        repository: repoParts[1],
        runId: runId,
      );
      final saved = await widget.safFiles.saveFile(
        parentUri: projectUri,
        fileName: 'app-release.apk',
        bytes: bytes,
        mimeType: 'application/vnd.android.package-archive',
        overwrite: true,
      );
      if (!mounted) return;
      setState(() {
        _status = 'تم تنزيل APK والتحقق منه وحفظه داخل مجلد المشروع.';
        _log += '\nAPK: ${saved.name}\nالحجم: ${bytes.length} bytes\nSHA-256: اجتاز التحقق من ملف SHA256SUMS.txt.';
      });
      _show('تم حفظ app-release.apk داخل مجلد المشروع.');
    } catch (error) {
      if (!mounted) return;
      setState(() { _status = 'فشل تنزيل APK'; _log += '\n$error'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshBuildStatus() async {
    if (!_credentialsValid) {
      _show('أدخل بيانات GitHub أولاً');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'جارٍ جلب حالة البناء...';
    });
    try {
      final uri = Uri.https(
        'api.github.com',
        '/repos/$_repo/actions/runs',
        {
          'branch': _branchController.text.trim(),
          'event': 'workflow_dispatch',
          'per_page': '10',
        },
      );
      final response = await http.get(uri, headers: _headers)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw StateError('GitHub API HTTP ${response.statusCode}: ${_safeBody(response.body)}');
      }
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final runs = (payload['workflow_runs'] as List? ?? const [])
          .whereType<Map<String, dynamic>>();
      final since = _dispatchTime;
      final matching = runs.where((run) {
        final created = DateTime.tryParse(run['created_at']?.toString() ?? '');
        final correctWorkflow = (run['path']?.toString() ?? '')
            .endsWith(_workflowController.text.trim());
        final recentEnough = since == null || (created != null &&
            !created.isBefore(since.subtract(const Duration(minutes: 3))));
        return correctWorkflow && recentEnough;
      }).toList();
      if (matching.isEmpty) {
        if (!mounted) return;
        setState(() {
          _status = 'تم إرسال الطلب؛ ننتظر ظهور عملية البناء';
          _log += '\nلم تظهر العملية في قائمة GitHub بعد. أعد تحديث الحالة بعد قليل.';
        });
        return;
      }
      final run = matching.first;
      final status = run['status']?.toString() ?? 'unknown';
      final conclusion = run['conclusion']?.toString();
      final runId = run['id']?.toString();
      var progressSnapshot = const GitHubWorkflowProgress(
        completedJobs: 0, totalJobs: 0, progress: 0, jobLines: [],
      );
      if (runId != null) {
        try {
          final jobsUri = Uri.https(
            'api.github.com',
            '/repos/$_repo/actions/runs/$runId/jobs',
            {'per_page': '100'},
          );
          final jobsResponse = await http.get(jobsUri, headers: _headers)
              .timeout(const Duration(seconds: 20));
          if (jobsResponse.statusCode == 200) {
            progressSnapshot = GitHubWorkflowProgress.fromApiPayload(
              jsonDecode(jobsResponse.body),
            );
          }
        } catch (_) {
          // Job-level progress is supplementary; keep the run status usable.
        }
      }
      if (!mounted) return;
      setState(() {
        _workflowProgressSnapshot = progressSnapshot;
        _runId = runId;
        _runUrl = run['html_url']?.toString();
        _workflowStatus = status;
        _workflowConclusion = conclusion;
        _status = status == 'completed'
            ? 'انتهى البناء: ${_conclusionArabic(conclusion)}'
            : 'البناء قيد التنفيذ: ${_statusArabic(status)}';
        _log = 'Workflow: ${_workflowController.text.trim()}\n'
            'Run ID: ${_runId ?? '-'}\n'
            'الحالة: ${_statusArabic(status)}\n'
            'النتيجة: ${_conclusionArabic(conclusion)}\n'
            'Commit: ${run['head_sha'] ?? '-'}\n'
            'الفرع: ${run['head_branch'] ?? '-'}\n'
            'تاريخ الإنشاء: ${run['created_at'] ?? '-'}\n'
            'رابط التشغيل: ${_runUrl ?? '-'}\n';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = 'تعذر تحديث الحالة';
        _log = 'خطأ في قراءة GitHub Actions:\n$error';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildJobCount(
    IconData icon,
    String label,
    int count,
    Color color,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text('$label: $count',
            style: TextStyle(color: color, fontSize: 10)),
      ],
    );
  }

  String _statusArabic(String? status) {
    switch (status) {
      case 'queued': return 'في قائمة الانتظار';
      case 'in_progress': return 'قيد التنفيذ';
      case 'completed': return 'مكتمل';
      default: return status ?? 'غير معروف';
    }
  }

  String _conclusionArabic(String? value) {
    switch (value) {
      case 'success': return 'نجاح';
      case 'failure': return 'فشل';
      case 'cancelled': return 'أُلغي';
      case 'timed_out': return 'انتهت المهلة';
      case null: return 'لم تنتهِ بعد';
      default: return value;
    }
  }

  Future<void> _openRun() async {
    final value = _runUrl;
    if (value == null) return;
    final uri = Uri.tryParse(value);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _copyGitHubBuildLog() async {
    final log = _log.trim();
    if (log.isEmpty) {
      _show('لا يوجد سجل GitHub لنسخه بعد.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: log));
    _show('تم نسخ سجل بناء GitHub Actions فقط.');
  }

  Future<void> _openLocalBuildLogScreen() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LocalBuildLogScreen(
        projectName: _projectName,
        log: _localBuildLogNotifier,
        onCopy: _copyLocalBuildLog,
      ),
    ));
  }

  Future<void> _copyLocalBuildLog() async {
    final log = _fullBuildLog.toString().trim();
    if (log.isEmpty) {
      _showMessage('لا يوجد سجل بناء مشروع محلي لنسخه بعد؛ سجلات فحص المحرك وGitHub لا تُضمّن هنا.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: log));
    _showMessage('تم نسخ سجل بناء Flutter المحلي الكامل فقط.');
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Widget _field(String label, TextEditingController controller, {
    String? hint, bool secret = false, ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: !secret,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          filled: true,
          fillColor: const Color(0xFF070812),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0x14FFFFFF)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0x14FFFFFF)),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        ),
      ),
    );
  }

  Widget _sectionHeading(String title, IconData icon) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(children: [
      Icon(icon, color: _cyan, size: 17),
      const SizedBox(width: 8),
      Text(title, style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w800,
      )),
    ]),
  );

  Widget _localBuildInfoRow(String label, String value) => Container(
    margin: const EdgeInsets.symmetric(vertical: 3),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFF181C32),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: const Color(0x12FFFFFF)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 4,
          child: Text(
            label,
            style: const TextStyle(color: _muted, fontSize: 10, height: 1.4),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.start,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              height: 1.4,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _panel({required Widget child}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xFF29395D), Color(0xFF1A2541), Color(0xFF11182B)],
        stops: [0, .48, 1],
      ),
      borderRadius: BorderRadius.circular(21),
      border: Border.all(color: const Color(0x5538BDF8), width: 1.05),
      boxShadow: const [
        BoxShadow(color: Color(0x2238BDF8), blurRadius: 22, offset: Offset(0, 8)),
        BoxShadow(color: Color(0x88060914), blurRadius: 10, offset: Offset(0, 6)),
        BoxShadow(color: Color(0x1AFFFFFF), blurRadius: 1, offset: Offset(0, -1)),
      ],
    ),
    child: child,
  );

  Widget _buildModeTabs() {
    Widget tab({
      required int index,
      required IconData icon,
      required Color accent,
      required String title,
      required String subtitle,
    }) {
      final selected = _selectedBuildTab == index;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => setState(() => _selectedBuildTab = index),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                decoration: BoxDecoration(
                  gradient: selected
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(accent, Colors.white, .13)!,
                            const Color(0xFF18243B),
                            const Color(0xFF111827),
                          ],
                        )
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF171D31), Color(0xFF101525)],
                        ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: selected ? accent.withValues(alpha: .75) : Colors.white12,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: .30),
                            blurRadius: 22,
                            spreadRadius: 1,
                            offset: const Offset(0, 8),
                          ),
                          const BoxShadow(
                            color: Color(0x77060A16),
                            blurRadius: 8,
                            offset: Offset(0, 5),
                          ),
                          BoxShadow(
                            color: Colors.white.withValues(alpha: .07),
                            blurRadius: 1,
                            offset: const Offset(0, -1),
                          ),
                        ]
                      : const [
                          BoxShadow(
                            color: Color(0x66060A16),
                            blurRadius: 8,
                            offset: Offset(0, 4),
                          ),
                        ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            accent.withValues(alpha: selected ? .24 : .12),
                            const Color(0xFF101827),
                          ],
                        ),
                        border: Border.all(color: accent.withValues(alpha: selected ? .55 : .22)),
                        boxShadow: selected ? [
                          BoxShadow(color: accent.withValues(alpha: .22),
                            blurRadius: 14, offset: const Offset(0, 4)),
                        ] : const [],
                      ),
                      child: Bisho3DIcon(icon: icon, color: accent, size: 40),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: selected ? Colors.white : const Color(0xFFCBD5E1),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: selected ? accent : _muted,
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [Color(0xFF263B62), Color(0xFF17243F), Color(0xFF0B1020)],
              stops: [0, .48, 1],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0x7738BDF8), width: 1.15),
            boxShadow: const [
              BoxShadow(color: Color(0x3338BDF8), blurRadius: 28, offset: Offset(0, 10)),
              BoxShadow(color: Color(0x88060914), blurRadius: 12, offset: Offset(0, 7)),
              BoxShadow(color: Color(0x22FFFFFF), blurRadius: 1, offset: Offset(0, -1)),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                    colors: [Color(0x6638BDF8), Color(0x221A2A49)],
                  ),
                  border: Border.all(color: const Color(0x5538BDF8)),
                  boxShadow: const [BoxShadow(
                    color: Color(0x4438BDF8), blurRadius: 16, offset: Offset(0, 5))],
                ),
                child: const Bisho3DIcon(
                  icon: Icons.rocket_launch_rounded,
                  color: Color(0xFF38BDF8),
                  size: 50,
                ),
              ),
              const SizedBox(width: 13),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'مركز بناء التطبيقات',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        letterSpacing: .1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 5),
                    Text(
                      'بيئة بناء ذكية • محليًا أو عبر السحابة',
                      style: TextStyle(color: Color(0xFFB8C8E2), fontSize: 10, height: 1.5),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'BISHO BUILD STUDIO',
                      style: TextStyle(
                        color: Color(0xFF7DD3FC), fontSize: 8,
                        letterSpacing: 1.8, fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0x4438BDF8), Color(0x221A2A49)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x6638BDF8)),
                  boxShadow: const [BoxShadow(
                    color: Color(0x2238BDF8), blurRadius: 10, offset: Offset(0, 3))],
                ),
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, color: Color(0xFF7DD3FC), size: 17),
                    SizedBox(height: 2),
                    Text('BUILD', style: TextStyle(
                      color: Color(0xFFBAE6FD), fontSize: 8,
                      fontWeight: FontWeight.w900, letterSpacing: 1,
                    )),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            tab(
              index: 0,
              icon: Icons.memory_rounded,
              accent: const Color(0xFF38BDF8),
              title: 'البناء المحلي',
              subtitle: 'على الهاتف • ARM64',
            ),
            const SizedBox(width: 9),
            tab(
              index: 1,
              icon: Icons.cloud_sync_rounded,
              accent: const Color(0xFFA78BFA),
              title: 'البناء السحابي',
              subtitle: 'GitHub Actions',
            ),
          ],
        ),
      ],
    );
  }


  Future<void> _pickProjectForBuild() async {
    if (_busy || _localBuildRunning) return;
    await widget.onPickProject();
    _projectUri = widget.projectUriProvider();
    _projectName = widget.projectNameProvider();
    _repoController.text = _projectName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
    await _checkProject();
  }

  Widget _buildLocalBuildPanel() {
    final env = _localBuildEnvironment;
    final hasProject = _isFlutterProject && (_projectUri?.isNotEmpty ?? false);
    final engineInstalled = env?.engineInstalled == true;
    final debugVerified = env?.debugBuildVerified == true;
    final engineReady = env?.debugEngineVerified == true;
    final storageReady = env?.hasSufficientStorage == true;
    final canStartBuild = env?.canBuildLocally == true && hasProject;
    final busy = _engineInstalling || _alpineInstalling || _localBuildRunning ||
        _cleaningBuildStorage || _probingLocalEngine || _checkingLocalBuild ||
        _webPreviewStarting || _webPreviewRestoring || _webPreviewUrl != null;
    final reason = env == null || _checkingLocalBuild
        ? 'جارٍ فحص بيئة البناء المحلية.'
        : !env.deviceSupported
            ? 'الجهاز لا يحقق متطلبات البناء المحلي.'
            : !engineInstalled
                ? 'ثبّت حزمة محرك البناء الموثوقة أولاً.'
                : !debugVerified
                    ? (env.debugVerificationFailure.isNotEmpty
                        ? 'لم يُعتمد اختبار Debug: ${env.debugVerificationFailure}'
                        : 'اختبر المحرك ببناء Debug تجريبي على هذا الهاتف أولاً.')
                    : !hasProject
                        ? 'المحرك موثّق وجاهز؛ اختر مشروع Flutter لبدء البناء.'
                        : !storageReady
                            ? 'المحرك موثّق وجاهز؛ المساحة الحرة غير كافية لبدء البناء حالياً.'
                            : 'المحرك موثّق، والبيئة جاهزة للبناء المحلي.';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topRight, end: Alignment.bottomLeft,
          colors: [Color(0xFF243858), Color(0xFF17233D), Color(0xFF0B1020)],
          stops: [0, .42, 1],
        ),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: const Color(0x7738BDF8), width: 1.15),
        boxShadow: const [
          BoxShadow(color: Color(0x3338BDF8), blurRadius: 26, offset: Offset(0, 10)),
          BoxShadow(color: Color(0x99050912), blurRadius: 12, offset: Offset(0, 7)),
          BoxShadow(color: Color(0x1AFFFFFF), blurRadius: 1, offset: Offset(0, -1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0x5538BDF8), Color(0x22121D32)],
                ),
                border: Border.all(color: const Color(0x6638BDF8)),
                boxShadow: const [BoxShadow(
                  color: Color(0x4438BDF8), blurRadius: 18, offset: Offset(0, 6))],
              ),
              child: const Bisho3DIcon(icon: Icons.memory_rounded, color: _cyan, size: 49),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('معاينة Android الأصلية', style: TextStyle(
                    color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
                SizedBox(height: 3),
                Text('بناء APK وتثبيته وتشغيله على الهاتف',
                    style: TextStyle(color: _muted, fontSize: 10)),
              ],
            )),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    (engineReady ? const Color(0xFF34D399) : const Color(0xFFFBBF24)).withValues(alpha: .22),
                    (engineReady ? const Color(0xFF34D399) : const Color(0xFFFBBF24)).withValues(alpha: .06),
                  ],
                ),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: (engineReady
                    ? const Color(0xFF34D399) : const Color(0xFFFBBF24)).withValues(alpha: .65)),
                boxShadow: [BoxShadow(
                  color: (engineReady ? const Color(0xFF34D399) : const Color(0xFFFBBF24))
                      .withValues(alpha: .12),
                  blurRadius: 12, offset: const Offset(0, 4),
                )],
              ),
              child: Text(engineReady ? 'المحرك جاهز' : 'المحرك غير جاهز', style: TextStyle(
                  color: engineReady ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                  fontSize: 10, fontWeight: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFF0B1020).withValues(alpha: .72),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0x2238BDF8)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.folder_special_rounded, color: _cyan, size: 19),
                const SizedBox(width: 7),
                const Expanded(child: Text('المشروع الحالي', style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12))),
                TextButton.icon(
                  onPressed: busy ? null : _pickProjectForBuild,
                  icon: const Icon(Icons.drive_folder_upload_outlined, size: 16),
                  label: Text(hasProject ? 'تغيير' : 'اختيار مشروع'),
                ),
              ]),
              Text(hasProject ? _projectName : 'لم يتم اختيار مشروع بعد',
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(hasProject ? _projectMessage :
                  'اختر المجلد الذي يحتوي pubspec.yaml ومجلد android.',
                  style: const TextStyle(color: _muted, fontSize: 11, height: 1.45)),
            ]),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0B1020).withValues(alpha: .62),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: const Color(0x3338BDF8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('صيغة ملف APK', style: TextStyle(
                    color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _localBuildMode,
                  isExpanded: true,
                  icon: const Icon(Icons.expand_more_rounded, color: _cyan),
                  style: const TextStyle(color: Colors.white, fontSize: 13,
                      fontWeight: FontWeight.w700),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFF151D33),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: const BorderSide(color: Color(0x5538BDF8)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: const BorderSide(color: _cyan, width: 1.4),
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'debug',
                      child: Text('Debug — للاختبار', maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                    DropdownMenuItem(
                      value: 'release',
                      child: Text('Release — للإصدار', maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ],
                  onChanged: _localBuildRunning ? null : (value) {
                    if (value != null) _setLocalBuildMode(value);
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  _localBuildMode == 'debug'
                      ? 'نسخة اختبار وتشخيص، وليست تحديثًا للتطبيق المثبّت.'
                      : 'نسخة إصدار؛ تتطلب اكتمال أدوات AOT والتوقيع قبل التثبيت.',
                  style: const TextStyle(color: _muted, fontSize: 10, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          const Text('متطلبات البناء', style: TextStyle(
              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 9),
          if (env == null)
            const Text('جارٍ قراءة حالة الجهاز والمحرك...',
                style: TextStyle(color: _muted, fontSize: 11))
          else
            LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth >= 520 ? 3 : 2;
              final tileWidth = (constraints.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(width: tileWidth,
                    child: _buildReadinessTile('الجهاز', env.deviceAbi, env.deviceSupported)),
                  SizedBox(width: tileWidth,
                    child: _buildReadinessTile('محرك Flutter',
                        engineReady ? 'موثّق وجاهز' : (engineInstalled ? 'مثبّت' : 'غير مثبت'), engineReady)),
                  SizedBox(width: tileWidth,
                    child: _buildReadinessTile('اختبار Debug',
                        debugVerified ? 'تم التحقق' : 'لم يُختبر', debugVerified)),
                  SizedBox(width: tileWidth,
                    child: _buildReadinessTile('التخزين', env.availableStorageLabel, storageReady)),
                ],
              );
            }),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: canStartBuild ? const Color(0xFF0B3028) : const Color(0xFF302719),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: canStartBuild
                  ? const Color(0x5534D399) : const Color(0x55FBBF24)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(canStartBuild ? Icons.verified_rounded : Icons.info_outline_rounded,
                  color: canStartBuild ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                  size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(reason, style: const TextStyle(
                  color: Colors.white, fontSize: 11, height: 1.45))),
            ]),
          ),
          if (env?.missingRequirements.isNotEmpty == true) ...[
            const SizedBox(height: 9),
            ...env!.missingRequirements.take(5).map((item) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber_rounded,
                    color: Color(0xFFFBBF24), size: 14),
                const SizedBox(width: 6),
                Expanded(child: Text(item, style: const TextStyle(
                    color: _muted, fontSize: 10, height: 1.35))),
              ]),
            )),
          ],
          if (_engineInstalling || _engineProgressFinished) ...[
            const SizedBox(height: 14),
            _buildEngineInstallProgressPanel(),
          ],
          if (_probingLocalEngine || _localBuildRunning || _buildProgressFinished) ...[
            const SizedBox(height: 14),
            _buildProgressPanel(),
          ],
          if (_lastBuiltApkPath != null && _lastBuiltApkUri != null &&
              !_localBuildRunning) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                onPressed: _installLastBuiltApk,
                icon: const Icon(Icons.install_mobile_rounded),
                label: const Text('تثبيت APK التجريبي على الهاتف'),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 5),
              child: Text(
                'سيعرض Android شاشة التثبيت للموافقة. يُرفض تلقائيًا أي APK يحمل معرّف Bisho IDE نفسه.',
                style: TextStyle(color: _muted, fontSize: 10, height: 1.4),
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(height: 52, child: FilledButton.icon(
            onPressed: !busy && canStartBuild ? _startLocalBuild : null,
            style: FilledButton.styleFrom(
              backgroundColor: _cyan, foregroundColor: const Color(0xFF06111E),
              disabledBackgroundColor: const Color(0xFF30384D),
              disabledForegroundColor: const Color(0xFF9AA6BC),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
            ),
            icon: _localBuildRunning
                ? const SizedBox(width: 19, height: 19,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.rocket_launch_rounded),
            label: Text(_localBuildRunning ? 'جارٍ إنشاء APK...' : 'ابدأ البناء المحلي',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
          )),
          const SizedBox(height: 8),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: !busy && canStartBuild
                  ? () => _startLocalBuild(installAfterBuild: true)
                  : null,
              icon: const Icon(Icons.install_mobile_rounded),
              label: const Text('تشغيل تطبيق Flutter على Android (بناء وتثبيت)'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 5),
            child: Text(
              'سيُبنى المشروع أولاً، ثم يفتح Android شاشة التثبيت لموافقتك. لا يوجد تثبيت صامت.',
              style: TextStyle(color: _muted, fontSize: 10, height: 1.4),
            ),
          ),
          const SizedBox(height: 9),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: busy ? null : _cleanLocalBuildStorage,
              icon: _cleaningBuildStorage
                  ? const SizedBox(
                      width: 17, height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cleaning_services_rounded),
              label: Text(_cleaningBuildStorage
                  ? 'جارٍ تنظيف مخلفات البناء...'
                  : 'تنظيف مخلفات البناء وتحرير المساحة'),
            ),
          ),
          if (_fullBuildLog.isNotEmpty) ...[
            const SizedBox(height: 9),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: _openLocalBuildLogScreen,
              icon: const Icon(Icons.article_outlined),
              label: const Text('فتح سجل البناء المحلي في شاشة منفصلة'),
            )),
          ],
          if (!debugVerified && engineInstalled) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : _probeLocalBuildEngine,
              icon: const Icon(Icons.health_and_safety_rounded),
              label: const Text('اختبار المحرك وبناء APK تجريبي'),
            ),
          ],
          if (!engineInstalled && env?.deviceSupported == true) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : _installLocalBuildEngine,
              icon: const Icon(Icons.download_for_offline_rounded),
              label: const Text('تثبيت محرك البناء من حزمة موثوقة'),
            ),
          ],
          const SizedBox(height: 9),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 6),
              iconColor: _cyan, collapsedIconColor: _muted,
              title: const Text('إدارة المحرك والتشخيص المتقدم',
                  style: TextStyle(color: Colors.white, fontSize: 12,
                      fontWeight: FontWeight.w800)),
              subtitle: const Text('Alpine • اختبار المحرك • تقرير الصحة • السجلات',
                  style: TextStyle(color: _muted, fontSize: 10)),
              children: [
                SizedBox(width: double.infinity, child: OutlinedButton.icon(
                  onPressed: busy ? null : _installAlpineRootfs,
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('تثبيت / تجهيز Alpine ARM64'),
                )),
                SizedBox(width: double.infinity, child: OutlinedButton.icon(
                  onPressed: busy || !engineReady ? null : _probeLocalBuildEngine,
                  icon: const Icon(Icons.science_outlined),
                  label: const Text('إعادة اختبار المحرك'),
                )),
                if (env != null) ...[
                  const SizedBox(height: 8),
                  Builder(builder: (context) {
                    final report = EngineHealthReport.fromEnvironment(env);
                    return Container(
                      width: double.infinity, padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(color: const Color(0xFF0B1020),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: const Color(0x2238BDF8))),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(report.headline, style: const TextStyle(
                            color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 7),
                        ...report.checks.map((check) {
                          final ok = check.state == EngineCheckState.passed;
                          final fail = check.state == EngineCheckState.failed;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(ok ? Icons.check_circle : fail ? Icons.error : Icons.info,
                                  size: 14, color: ok ? const Color(0xFF34D399)
                                      : fail ? const Color(0xFFFB7185) : const Color(0xFFFBBF24)),
                              const SizedBox(width: 7),
                              Expanded(child: Text('${check.title}: ${check.detail}',
                                  style: const TextStyle(color: _muted, fontSize: 10))),
                            ]),
                          );
                        }),
                      ]),
                    );
                  }),
                ],
                if (_fullBuildLog.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: Text(
                      _localBuildRunning ? 'سجل البناء المحلي — مباشر' : 'سجل البناء المحلي',
                      style: const TextStyle(color: Colors.white, fontSize: 11,
                          fontWeight: FontWeight.w800))),
                    IconButton(onPressed: _openBuildAnalysis,
                        tooltip: 'تحليل سجل البناء المحلي',
                        icon: const Icon(Icons.analytics_outlined, size: 18)),
                    IconButton(onPressed: _copyLocalBuildLog,
                        tooltip: 'نسخ سجل Flutter المحلي الكامل فقط',
                        icon: const Icon(Icons.copy_rounded, size: 18)),
                  ]),
                ],
              ],
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            'ينقل Bisho IDE نسخة مؤقتة من المشروع إلى مساحة التطبيق، يشغّل Flutter داخل محرك Linux، ثم يحفظ APK الناتج في مجلد المشروع.',
            style: TextStyle(color: _muted, fontSize: 10, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _buildEngineInstallProgressPanel() {
    final active = _engineInstalling;
    final success = _engineProgressFinished && _engineProgressSucceeded;
    final failed = _engineProgressFinished && !_engineProgressSucceeded;
    final accent = success ? const Color(0xFF34D399)
        : failed ? const Color(0xFFFB7185) : _cyan;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFF091323),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: accent.withValues(alpha: .45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(success ? Icons.verified_rounded
              : failed ? Icons.error_rounded : Icons.downloading_rounded,
              color: accent, size: 19),
          const SizedBox(width: 7),
          const Expanded(child: Text('تقدم تثبيت وفحص محرك البناء',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12))),
          Text('$_engineProgressPercent%',
              style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.w900)),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: _engineProgressPercent / 100,
            minHeight: 9,
            backgroundColor: const Color(0xFF26334A),
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
        const SizedBox(height: 9),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (active) ...[
            SizedBox(width: 13, height: 13,
                child: CircularProgressIndicator(strokeWidth: 1.7, color: accent)),
            const SizedBox(width: 8),
          ],
          Expanded(child: Text(_engineProgressMessage,
              style: TextStyle(color: accent, fontSize: 11, height: 1.45,
                  fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 5),
        const Text(
          'تشمل النسبة تنزيل الحزمة أو قراءتها، والتحقق من SHA-256، واستخراج RootFS، وفحص الملفات، ثم اختبار PRoot وبناء APK تجريبي. لا تصل إلى 100% إلا بعد نجاح الاختبار.',
          style: TextStyle(color: _muted, fontSize: 9, height: 1.4),
        ),
      ]),
    );
  }

  Widget _buildProgressPanel() {
    final active = _probingLocalEngine || _localBuildRunning;
    final success = _buildProgressFinished && _buildProgressSucceeded;
    final failed = _buildProgressFinished && !_buildProgressSucceeded;
    final accent = success ? const Color(0xFF34D399)
        : failed ? const Color(0xFFFB7185) : _cyan;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFF091323),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: accent.withValues(alpha: .45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(success ? Icons.check_circle_rounded
              : failed ? Icons.error_rounded : Icons.speed_rounded,
              color: accent, size: 19),
          const SizedBox(width: 7),
          const Expanded(child: Text('تقدم عملية البناء',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12))),
          Text('$_buildProgressPercent%',
              style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.w900)),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: _buildProgressPercent / 100,
            minHeight: 9,
            backgroundColor: const Color(0xFF26334A),
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
        const SizedBox(height: 8),
        Text(_buildProgressMessage,
            style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700)),
        if (active || _buildProgressFinished) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF111D31),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: .22)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.memory_rounded, color: accent, size: 15),
                const SizedBox(width: 6),
                const Text('ما الذي يحدث الآن؟',
                    style: TextStyle(color: Colors.white, fontSize: 10,
                        fontWeight: FontWeight.w800)),
              ]),
              const SizedBox(height: 5),
              Text(_buildCurrentActivity,
                  style: TextStyle(color: accent, fontSize: 11,
                      fontWeight: FontWeight.w700, height: 1.35)),
              if (_buildLatestOutput.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(_buildLatestOutput, maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 9,
                        height: 1.3, fontFamily: 'monospace')),
              ],
            ]),
          ),
        ],
        const SizedBox(height: 8),
        ...List.generate(_buildProgressStages.length, (index) {
          final complete = ( _buildProgressFinished && success) || index < _buildProgressStageIndex;
          final current = !complete && index == _buildProgressStageIndex && active;
          final color = complete ? const Color(0xFF34D399) : current ? _cyan : _muted;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Icon(complete ? Icons.check_circle_rounded
                  : current ? Icons.radio_button_checked_rounded : Icons.circle_outlined,
                  color: color, size: 14),
              const SizedBox(width: 7),
              Expanded(child: Text(_buildProgressStages[index],
                  style: TextStyle(color: color, fontSize: 10,
                      fontWeight: current ? FontWeight.w800 : FontWeight.w500))),
              if (current && active)
                const SizedBox(width: 13, height: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.7)),
            ]),
          );
        }),
        const SizedBox(height: 6),
        const Text(
          'النسبة تقديرية حسب مراحل وأحداث البناء الفعلية؛ لا تمثل قياسًا دقيقًا للوقت المتبقي.',
          style: TextStyle(color: _muted, fontSize: 9, height: 1.4),
        ),
      ]),
    );
  }

  Widget _buildReadinessTile(String title, String detail, bool passed) {
    final color = passed ? const Color(0xFF34D399) : const Color(0xFFFBBF24);
    return Container(
      constraints: const BoxConstraints(minWidth: 0, maxWidth: double.infinity),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1428),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: .25)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(passed ? Icons.check_circle_rounded : Icons.pending_rounded,
            color: color, size: 16),
        const SizedBox(width: 6),
        Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 10,
              fontWeight: FontWeight.w700)),
          Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted, fontSize: 9)),
        ])),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final success = _workflowConclusion == 'success';
    final failed = _workflowConclusion == 'failure';
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface,
          elevation: 0,
          scrolledUnderElevation: 0,
          shape: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          title: const Text('أدوات بناء Flutter',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          actions: [
            if (_selectedBuildTab == 1)
              IconButton(onPressed: _copyGitHubBuildLog,
                icon: const Icon(Icons.copy_rounded),
                tooltip: 'نسخ سجل GitHub Actions فقط'),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth > 900
                ? (constraints.maxWidth - 860) / 2
                : constraints.maxWidth > 600 ? 24.0 : 14.0;
            return ListView(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 14),
          children: [
            _panel(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Bisho3DIcon(icon: Icons.folder_special_rounded, color: _cyan, size: 42),
                  const SizedBox(width: 9),
                  const Expanded(child: Text('فحص المشروع',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                  if (_checkingProject)
                    const SizedBox(width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                ]),
                const SizedBox(height: 12),
                Text(_projectName, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 7),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(_isFlutterProject ? Icons.check_circle : Icons.info_outline,
                    color: _isFlutterProject ? Colors.greenAccent : Colors.orangeAccent,
                    size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_projectMessage,
                    style: const TextStyle(color: _muted, height: 1.4, fontSize: 12))),
                ]),
                if (_projectIssues.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF202541),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ملاحظات الفحص (${_projectIssues.length})',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        const SizedBox(height: 6),
                        ..._projectIssues.take(8).map((issue) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text('• ${issue.path}: ${issue.message}',
                            style: const TextStyle(color: _muted, fontSize: 11)),
                        )),
                        if (_projectIssues.length > 8)
                          Text('و ${_projectIssues.length - 8} ملاحظات أخرى',
                            style: const TextStyle(color: _muted, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: (_busy || _webPreviewStarting || _webPreviewUrl != null)
                      ? null : () async {
                    await widget.onPickProject();
                    _projectUri = widget.projectUriProvider();
                    _projectName = widget.projectNameProvider();
                    _repoController.text = _projectName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
                    await _checkProject();
                  },
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('اختيار مجلد مشروع'),
                ),
                if (_isFlutterSource && (!_hasAndroidPlatform || _projectIssues.any((issue) => issue.repairable))) ...[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    dense: true, contentPadding: EdgeInsets.zero,
                    value: _repairAndroidFiles,
                    onChanged: _repairingProject ? null : (value) => setState(() => _repairAndroidFiles = value ?? false),
                    title: const Text('إصلاح ملفات Android وGradle الناقصة', style: TextStyle(fontSize: 12)),
                  ),
                  CheckboxListTile(
                    dense: true, contentPadding: EdgeInsets.zero,
                    value: _repairEntryPoint,
                    onChanged: _repairingProject ? null : (value) => setState(() => _repairEntryPoint = value ?? false),
                    title: const Text('استعادة lib/main.dart إذا كان مفقودًا', style: TextStyle(fontSize: 12)),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy || _repairingProject || (!_repairAndroidFiles && !_repairEntryPoint) ? null : _repairProjectFiles,
                      icon: _repairingProject
                          ? const SizedBox(width: 18, height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.build_circle_outlined),
                      label: Text(_repairingProject
                          ? 'جارٍ إصلاح المشروع...'
                          : 'إصلاح المشروع بالكامل'),
                    ),
                  ),
                ],
              ],
            )),
            const SizedBox(height: 12),
            if (_selectedBuildTab == 0) ...[
              // Native Android is the primary Flutter preview target. Web is
              // kept as an optional preview for projects that support it.
              _buildLocalBuildPanel(),
              const SizedBox(height: 12),
              _buildFlutterWebPreviewPanel(),
            ],
            _buildModeTabs(),
            const SizedBox(height: 12),
            if (_selectedBuildTab == 1) ...[
            _panel(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(children: [
                  Bisho3DIcon(icon: Icons.cloud_sync_rounded, color: const Color(0xFFA78BFA), size: 42),
                  SizedBox(width: 9),
                  Expanded(child: Text('البناء السحابي عبر GitHub Actions',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                ]),
                const SizedBox(height: 8),
                const Text(
                  'يمكن للتطبيق إنشاء مستودع خاص تلقائيًا، ورفع ملفات المشروع المحلية كاملة، ثم تشغيل GitHub Actions. كما يمكنك استخدام مستودع موجود يدويًا.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 14),
                _sectionHeading('اتصال GitHub الآمن', Icons.verified_user_rounded),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131629),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x14FFFFFF)),
                  ),
                  child: Row(children: [
                  Icon(_githubAccount == null ? Icons.link_off : Icons.verified_user,
                    color: _githubAccount == null ? Colors.orangeAccent : Colors.greenAccent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    _githubAccount == null ? 'حساب GitHub غير مربوط' : 'متصل: ${_githubAccount!.login}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  )),
                  if (_githubAccount != null)
                    IconButton(onPressed: _busy ? null : _disconnectGitHub,
                      tooltip: 'فصل الحساب', icon: const Icon(Icons.logout_rounded)),
                  ]),
                ),
                const SizedBox(height: 8),
                _field('رمز GitHub الشخصي (PAT)', _tokenController,
                  hint: 'الصق الرمز ثم اضغط ربط الحساب', secret: true),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy || _connectingGitHub ? null : _connectGitHub,
                    icon: _connectingGitHub
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.link_rounded),
                    label: Text(_connectingGitHub ? 'جارٍ التحقق...' : 'ربط حساب GitHub / حفظ الاتصال'),
                  ),
                ),
                const Text(
                  'استخدم Classic Personal Access Token مع تحديد repo وworkflow. يُخزّن الرمز في Android Keystore عبر التخزين الآمن، ولا يُكتب في سجل البناء. لا ترسل الرمز لأي شخص.',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 11, height: 1.5),
                ),
                const SizedBox(height: 16),
                _sectionHeading('إعدادات المستودع والبناء', Icons.settings_ethernet_rounded),
                _field('اسم المستودع الجديد / أو owner/repo للبناء اليدوي', _repoController, hint: 'my-flutter-app', onChanged: (_) => _saveRemoteBuildSettings()),
                _field('ملف Workflow', _workflowController, hint: 'build-android.yml أو main.yml', onChanged: (_) => _saveRemoteBuildSettings()),
                Row(children: [
                  Expanded(child: _field('الفرع', _branchController, hint: 'main', onChanged: (_) => _saveRemoteBuildSettings())),
                  const SizedBox(width: 8),
                  Expanded(child: _field('إصدار Flutter', _versionController, onChanged: (_) => _saveRemoteBuildSettings())),
                ]),
                const SizedBox(height: 14),
                _sectionHeading('تشغيل وإدارة البناء السحابي', Icons.rocket_launch_rounded),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _createRepositoryAndBuild,
                    icon: const Icon(Icons.rocket_launch_rounded),
                    label: Text(_busy ? 'جارٍ إنشاء المستودع والرفع...' : 'إنشاء مستودع تلقائيًا ورفع المشروع وبدء البناء'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _startRemoteBuild,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('بناء مستودع موجود يدويًا'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _refreshBuildStatus,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('تحديث حالة البناء'),
                  ),
                ),
              ],
            )),
            const SizedBox(height: 12),
            _panel(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(success ? Icons.check_circle : failed ? Icons.error : Icons.timelapse,
                    color: success ? Colors.greenAccent : failed ? Colors.redAccent : _cyan),
                  const SizedBox(width: 8),
                  const Text('حالة العملية',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: success ? const Color(0xFF0D2B25)
                        : failed ? const Color(0xFF321A24) : const Color(0xFF131629),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: success ? const Color(0xFF167A5B)
                        : failed ? const Color(0xFF8D3448) : const Color(0x14FFFFFF)),
                  ),
                  child: Row(children: [
                    Icon(success ? Icons.check_circle_rounded
                        : failed ? Icons.error_rounded : Icons.hourglass_top_rounded,
                      color: success ? Colors.greenAccent : failed ? Colors.redAccent : _cyan),
                    const SizedBox(width: 9),
                    Expanded(child: Text(_status,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                  ]),
                ),
                if (_workflowProgressSnapshot.totalJobs > 0) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('تقدم مهام البناء',
                        style: TextStyle(color: _muted, fontSize: 11)),
                      Text(
                        '${(_workflowProgressSnapshot.progress * 100).round()}%  '
                        '(${_workflowProgressSnapshot.completedJobs}/${_workflowProgressSnapshot.totalJobs})',
                        style: const TextStyle(color: _cyan, fontSize: 11,
                          fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _workflowProgressSnapshot.progress,
                      minHeight: 7,
                      backgroundColor: const Color(0x14FFFFFF),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 10,
                    runSpacing: 5,
                    children: [
                      if (_workflowProgressSnapshot.activeJobs > 0)
                        _buildJobCount(Icons.play_circle_outline, 'قيد التنفيذ',
                            _workflowProgressSnapshot.activeJobs, _cyan),
                      if (_workflowProgressSnapshot.queuedJobs > 0)
                        _buildJobCount(Icons.schedule, 'بالانتظار',
                            _workflowProgressSnapshot.queuedJobs, _muted),
                      if (_workflowProgressSnapshot.failedJobs > 0)
                        _buildJobCount(Icons.error_outline, 'فاشلة',
                            _workflowProgressSnapshot.failedJobs, Colors.redAccent),
                      if (_workflowProgressSnapshot.skippedJobs > 0)
                        _buildJobCount(Icons.skip_next, 'متجاوزة',
                            _workflowProgressSnapshot.skippedJobs, Colors.orangeAccent),
                    ],
                  ),
                  if (_workflowProgressSnapshot.jobLines.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ..._workflowProgressSnapshot.jobLines.map((line) => Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(line, maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _muted, fontSize: 10)),
                    )),
                  ],
                ],
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 100, maxHeight: 230),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070812),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(_log,
                      style: const TextStyle(fontFamily: 'monospace',
                        fontSize: 11, color: Colors.white70, height: 1.5)),
                  ),
                ),
                if (_runId != null) ...[
                  const SizedBox(height: 10),
                  Text('Run ID: $_runId',
                    style: const TextStyle(color: _muted, fontSize: 11)),
                ],
                if (_runUrl != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _openRun,
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('فتح تفاصيل البناء وتنزيل APK'),
                    )),
                ],
                if (_runId != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _downloadBuildDiagnostics,
                      icon: const Icon(Icons.bug_report_outlined),
                      label: const Text('تنزيل تقرير التشخيص (حتى عند فشل البناء)'),
                    )),
                ],
                if (success) ...[
                  const SizedBox(height: 10),
                  SizedBox(width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _downloadRemoteApk,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('تنزيل APK إلى مجلد المشروع'),
                    )),
                ],
                if (success)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('اكتمل البناء بنجاح. يمكنك تنزيل APK مباشرةً إلى مجلد المشروع من الزر أعلاه.',
                      style: TextStyle(color: Colors.greenAccent, fontSize: 12)),
                  ),
              ],
            )),
            ],
            const SizedBox(height: 12),
            _panel(child: const Text(
              'معاينة Android الأصلية تبني APK من المشروع ثم تفتح مثبت Android؛ بعد موافقتك يحاول Bisho IDE تشغيل التطبيق تلقائيًا. '
              'معاينة Flutter Web اختيارية للمشاريع التي تدعم Web، ولا تستبدل تشغيل تطبيق Android.',
              style: TextStyle(color: _muted, fontSize: 12, height: 1.6),
            )),
          ],
            );
          },
        ),
      ),
    );
  }
}


class LocalBuildLogScreen extends StatelessWidget {
  const LocalBuildLogScreen({
    super.key,
    required this.projectName,
    required this.log,
    required this.onCopy,
  });

  final String projectName;
  final ValueListenable<String> log;
  final Future<void> Function() onCopy;

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF070812);
    const cyan = Color(0xFF38BDF8);
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text('سجل البناء المحلي'),
        backgroundColor: background,
        actions: [
          IconButton(
            tooltip: 'نسخ سجل البناء المحلي فقط',
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const Icon(Icons.memory_rounded, color: cyan, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(projectName,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white,
                        fontWeight: FontWeight.w800, fontSize: 13))),
                const Text('تحديث تلقائي', style: TextStyle(color: cyan, fontSize: 10)),
              ]),
              const SizedBox(height: 10),
              const Text(
                'هذا السجل خاص ببناء Flutter المحلي على الهاتف، ولا يحتوي سجلات GitHub Actions أو فحوصات المحرك.',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11,
                    height: 1.45),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1020),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0x3338BDF8)),
                  ),
                  child: ValueListenableBuilder<String>(
                    valueListenable: log,
                    builder: (context, value, _) => SingleChildScrollView(
                      reverse: true,
                      child: SelectableText(
                        value.isEmpty ? 'لم يبدأ أي بناء محلي بعد.' : value,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          height: 1.5,
                          color: Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: onCopy,
                icon: const Icon(Icons.copy_rounded),
                label: const Text('نسخ سجل البناء المحلي'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
