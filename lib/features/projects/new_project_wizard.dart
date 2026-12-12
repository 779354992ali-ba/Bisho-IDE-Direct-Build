
import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/ui/bisho_3d_components.dart';
import 'package:flutter/services.dart';

import '../../core/services/project_input_validator.dart';
import '../../core/services/project_file_plan_validator.dart';
import '../../core/languages/language_identity.dart';

/// معلومات مجلد الحفظ الذي يختاره المستخدم عبر SAF.
class ProjectSaveLocation {
  final String uri;
  final String name;

  const ProjectSaveLocation({
    required this.uri,
    required this.name,
  });
}

/// معلومات المشروع بعد إنشائه.
class CreatedProjectInfo {
  final String name;
  final String rootUri;
  final String language;
  final String entryFile;
  final bool isFlutterSourceOnly;

  const CreatedProjectInfo({
    required this.name,
    required this.rootUri,
    required this.language,
    required this.entryFile,
    this.isFlutterSourceOnly = false,
  });
}

/// معالج إنشاء المشاريع.
class NewProjectWizard extends StatefulWidget {
  final Future<ProjectSaveLocation?> Function() pickLocation;

  final Future<String> Function(
    String parentUri,
    String directoryName,
  ) createDirectory;

  final Future<void> Function(
    String parentUri,
    String fileName,
    String mimeType,
    List<int> bytes,
  ) writeFile;

  final Future<void> Function(CreatedProjectInfo project) onCreated;
  final Future<void> Function(String rootUri)? deleteDirectoryTree;

  const NewProjectWizard({
    super.key,
    required this.pickLocation,
    required this.createDirectory,
    required this.writeFile,
    required this.onCreated,
    this.deleteDirectoryTree,
  });

  static Future<void> show(
    BuildContext context, {
    required Future<ProjectSaveLocation?> Function() pickLocation,
    required Future<String> Function(
      String parentUri,
      String directoryName,
    ) createDirectory,
    required Future<void> Function(
      String parentUri,
      String fileName,
      String mimeType,
      List<int> bytes,
    ) writeFile,
    required Future<void> Function(CreatedProjectInfo project) onCreated,
    Future<void> Function(String rootUri)? deleteDirectoryTree,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return NewProjectWizard(
          pickLocation: pickLocation,
          createDirectory: createDirectory,
          writeFile: writeFile,
          onCreated: onCreated,
          deleteDirectoryTree: deleteDirectoryTree,
        );
      },
    );
  }

  @override
  State<NewProjectWizard> createState() => _NewProjectWizardState();
}

class _NewProjectWizardState extends State<NewProjectWizard> {
  final PageController _pageController = PageController();

  final TextEditingController _nameController = TextEditingController();

  final TextEditingController _descriptionController =
      TextEditingController();

  final TextEditingController _packageController = TextEditingController();

  final TextEditingController _versionController =
      TextEditingController(text: '1.0.0');

  final TextEditingController _authorController = TextEditingController();

  final TextEditingController _entryController = TextEditingController();

  final TextEditingController _pythonVersionController =
      TextEditingController(text: '3.11');

  final TextEditingController _nodeVersionController =
      TextEditingController(text: '20');

  final TextEditingController _goModuleController = TextEditingController();

  final TextEditingController _rustEditionController =
      TextEditingController(text: '2021');

  final TextEditingController _sdkConstraintController =
      TextEditingController(text: '>=3.0.0 <4.0.0');

  int _currentStep = 0;

  bool _includeReadme = true;
  bool _includeGitignore = true;
  bool _isCreating = false;
  bool _isPickingLocation = false;

  String? _errorMessage;

  ProjectSaveLocation? _saveLocation;

  String _selectedLanguage = 'Flutter';
  String _projectMode = 'basic';
  String _selectedTemplate = 'basic';

  List<String> get _availableTemplates {
    switch (_selectedLanguage) {
      case 'Flutter':
        return const [
          'basic', 'multi_page', 'login', 'firebase', 'multilingual',
          'dashboard', 'todo', 'web_app', 'task_manager', 'calculator',
        ];
      case 'HTML':
        return const ['basic', 'multi_page', 'dashboard', 'landing', 'portfolio', 'task_manager', 'calculator'];
      case 'JavaScript':
      case 'TypeScript':
      case 'CSS':
        return const ['basic', 'multi_page', 'dashboard', 'landing', 'portfolio', 'task_manager', 'calculator'];
      case 'Python':
        return const [
          'basic', 'cli', 'flask', 'fastapi', 'automation', 'data_science',
          'task_manager', 'calculator',
        ];
      case 'Java':
      case 'Kotlin':
        return const ['basic', 'multi_file', 'android', 'task_manager', 'calculator'];
      default:
        return const ['basic', 'multi_file', 'task_manager', 'calculator'];
    }
  }

  String _templateLabel(String value) {
    const labels = <String, String>{
      'basic': 'أساسي', 'multi_page': 'متعدد الصفحات', 'login': 'تسجيل دخول',
      'firebase': 'Firebase', 'multilingual': 'متعدد اللغات',
      'dashboard': 'لوحة تحكم', 'cli': 'سطر أوامر', 'flask': 'Flask',
      'fastapi': 'FastAPI', 'multi_file': 'متعدد الملفات', 'android': 'Android',
      'todo': 'إدارة المهام', 'web_app': 'تطبيق Flutter Web',
      'landing': 'صفحة هبوط', 'portfolio': 'معرض أعمال',
      'automation': 'أتمتة المهام', 'data_science': 'تحليل البيانات',
      'task_manager': 'تطبيق إدارة المهام', 'calculator': 'آلة حاسبة متكاملة',
    };
    return labels[value] ?? value;
  }

  static const List<String> _languages = [
    'Flutter',
    'Dart',
    'Python',
    'JavaScript',
    'TypeScript',
    'Java',
    'Kotlin',
    'Swift',
    'C',
    'C++',
    'HTML',
    'CSS',
    'JSON',
    'SQL',
    'Bash',
    'Go',
    'Rust',
    'PHP',
    'C#',
    'Ruby',
    'XML',
    'YAML',
    'PowerShell',
    'Haskell',
    'Julia',
    'R',
    'Elixir',
    'Perl',
    'Lua',
  ];

  String get _projectName => _nameController.text.trim();

  /// اسم صالح للاستخدام في أسماء الحزم والمجلدات البرمجية.
  ///
  /// نستخدم الشرطة السفلية بدل الشرطة العادية حتى يكون الاسم
  /// مناسبًا أيضًا لأسماء حزم Dart وFlutter.
  String get _safeProjectName =>
      ProjectInputValidator.safeProjectName(_projectName);

  bool get _isFlutter => _selectedLanguage == 'Flutter';

  /// مسار ملف البداية الحقيقي الذي سيتم إنشاؤه.
  ///
  /// Java يعتمد على اسم الحزمة، لذلك لا نستخدم المسار العام
  /// الموجود في حقل ملف البداية لتحديد موقع Main.java.
  String get _actualEntryFile {
    if (_selectedLanguage == 'Java' || _selectedLanguage == 'Kotlin') {
      final packagePath = _packageController.text.trim().replaceAll('.', '/');
      if (_selectedTemplate == 'android') {
        return 'app/src/main/java/$packagePath/MainActivity.${_selectedLanguage == 'Java' ? 'java' : 'kt'}';
      }
      if (_selectedLanguage == 'Java') return 'src/$packagePath/Main.java';
    }

    return _entryController.text.trim();
  }

  String get _defaultEntryFile {
    switch (_selectedLanguage) {
      case 'Flutter':
      case 'Dart':
        return 'lib/main.dart';
      case 'Python':
        return 'main.py';
      case 'JavaScript':
        return 'src/index.js';
      case 'TypeScript':
        return 'src/index.ts';
      case 'Java':
        return 'src/Main.java';
      case 'Kotlin':
        return 'src/Main.kt';
      case 'Swift':
        return 'Sources/main.swift';
      case 'C':
        return 'src/main.c';
      case 'C++':
        return 'src/main.cpp';
      case 'HTML':
        return 'index.html';
      case 'CSS':
        return 'styles.css';
      case 'JSON':
        return 'data.json';
      case 'SQL':
        return 'database.sql';
      case 'Bash':
        return 'scripts/main.sh';
      case 'Go':
        return 'main.go';
      case 'Rust':
        return 'src/main.rs';
      case 'PHP':
        return 'public/index.php';
      case 'C#':
        return 'src/Program.cs';
      case 'Ruby':
        return 'main.rb';
      case 'XML':
        return 'document.xml';
      case 'YAML':
        return 'config.yaml';
      case 'PowerShell':
        return 'main.ps1';
      case 'Haskell':
        return 'app/Main.hs';
      case 'Julia':
        return 'main.jl';
      case 'R':
        return 'main.R';
      case 'Elixir':
        return 'main.exs';
      case 'Perl':
        return 'main.pl';
      case 'Lua':
        return 'main.lua';
      default:
        return 'README.md';
    }
  }

  @override
  void initState() {
    super.initState();

    _entryController.text = _defaultEntryFile;
    _packageController.text = 'com.example.app';
  }

  @override
  void dispose() {
    _pageController.dispose();

    _nameController.dispose();
    _descriptionController.dispose();
    _packageController.dispose();
    _versionController.dispose();
    _authorController.dispose();
    _entryController.dispose();
    _pythonVersionController.dispose();
    _nodeVersionController.dispose();
    _goModuleController.dispose();
    _rustEditionController.dispose();
    _sdkConstraintController.dispose();

    super.dispose();
  }

  void _selectLanguage(String language) {
    setState(() {
      _selectedLanguage = language;
      _selectedTemplate = 'basic';
      _entryController.text = _defaultEntryFile;
      _errorMessage = null;

      if (language == 'Java' || language == 'Kotlin' || language == 'Flutter') {
        _packageController.text = 'com.example.$_safeProjectName';
      } else {
        _packageController.text = _safeProjectName;
      }

      if (language == 'Go') {
        _goModuleController.text =
            'example.com/$_safeProjectName';
      }
    });
  }

  bool _isValidProjectName(String name) =>
      ProjectInputValidator.isValidProjectName(name);

  bool _isValidRelativePath(String path) =>
      ProjectInputValidator.isValidRelativePath(path);

  bool _isValidPackageName(String value) =>
      ProjectInputValidator.isValidPackageName(value);

  bool _isValidVersion(String value) =>
      ProjectInputValidator.isValidVersion(value);

  bool _isValidSdkConstraint(String value) =>
      ProjectInputValidator.isValidSdkConstraint(value);

  bool _isValidGoModule(String value) =>
      ProjectInputValidator.isValidGoModule(value);

  bool _isValidPythonVersion(String value) =>
      ProjectInputValidator.isValidPythonVersion(value);

  bool _isValidNodeVersion(String value) =>
      ProjectInputValidator.isValidNodeVersion(value);

  void _showError(String message) {
    if (!mounted) return;

    setState(() {
      _errorMessage = message;
    });
  }

  Future<void> _nextStep() async {
    if (_currentStep == 0) {
      if (!_isValidProjectName(_nameController.text)) {
        _showError('اسم المشروع غير صالح. أدخل اسمًا صحيحًا.');
        return;
      }
      if (_isFlutter && (_packageController.text.trim().isEmpty ||
          _packageController.text.trim() == 'com.example.app')) {
        _packageController.text = 'com.example.$_safeProjectName';
      }
    }

    if (_currentStep == 1) {
      _entryController.text = _defaultEntryFile;
    }

    if (_currentStep == 2) {
      // Java يستخدم مسارًا مشتقًا من اسم الحزمة.
      if (_selectedLanguage != 'Java') {
        final entry = _entryController.text.trim();

        if (!_isValidRelativePath(entry)) {
          _showError('مسار ملف البداية غير صالح.');
          return;
        }
      }

      if (!_isValidVersion(_versionController.text.trim())) {
        _showError('صيغة إصدار المشروع غير صحيحة. مثال: 1.0.0');
        return;
      }

      if (_isFlutter || _selectedLanguage == 'Dart') {
        if (!_isValidSdkConstraint(
          _sdkConstraintController.text.trim(),
        )) {
          _showError('قيد إصدار Dart SDK غير صالح.');
          return;
        }
      }

      if (_selectedLanguage == 'Python') {
        if (!_isValidPythonVersion(
          _pythonVersionController.text.trim(),
        )) {
          _showError('أدخل إصدار Python بالشكل 3.11.');
          return;
        }
      }

      if (_selectedLanguage == 'JavaScript' ||
          _selectedLanguage == 'TypeScript') {
        if (!_isValidNodeVersion(
          _nodeVersionController.text.trim(),
        )) {
          _showError('أدخل إصدار Node.js بالشكل 20.');
          return;
        }
      }

      if (_selectedLanguage == 'Java' || _isFlutter) {
        if (!_isValidPackageName(
          _packageController.text.trim(),
        )) {
          _showError(
            'اسم حزمة Java غير صالح. مثال: com.example.app',
          );
          return;
        }
      }

      if (_selectedLanguage == 'Go') {
        if (!_isValidGoModule(
          _goModuleController.text.trim(),
        )) {
          _showError('اسم Go module غير صالح.');
          return;
        }
      }

      if (_selectedLanguage == 'Rust') {
        if (!['2015', '2018', '2021', '2024'].contains(
          _rustEditionController.text.trim(),
        )) {
          _showError('إصدار Rust edition غير مدعوم.');
          return;
        }
      }

      if (_selectedLanguage == 'PHP') {
        final author = _authorController.text.trim();

        if (author.isNotEmpty &&
            !RegExp(r'^[a-z0-9_.-]+$').hasMatch(author)) {
          _showError('اسم ناشر PHP غير صالح.');
          return;
        }
      }
    }

    if (_currentStep < 3) {
      setState(() {
        _currentStep++;
        _errorMessage = null;
      });

      await _pageController.animateToPage(
        _currentStep,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    } else {
      await _chooseLocation();
    }
  }

  Future<void> _previousStep() async {
    if (_currentStep <= 0 || _isCreating || _isPickingLocation) {
      return;
    }

    setState(() {
      _currentStep--;
      _errorMessage = null;
    });

    await _pageController.animateToPage(
      _currentStep,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _chooseLocation() async {
    if (_isCreating || _isPickingLocation) return;

    setState(() {
      _isPickingLocation = true;
      _errorMessage = null;
    });

    try {
      final location = await widget.pickLocation();

      if (!mounted || location == null) return;

      setState(() {
        _saveLocation = location;
      });

      await _createProject();
    } catch (e) {
      _showError('تعذر اختيار مكان الحفظ: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isPickingLocation = false;
        });
      }
    }
  }

  String _mimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower == 'gradlew') return 'application/octet-stream';
    if (lower.endsWith('.jar')) return 'application/java-archive';
    if (lower.endsWith('.gradle') ||
        lower.endsWith('.bat') ||
        lower.endsWith('.properties') ||
        lower.endsWith('.sh')) {
      return 'application/octet-stream';
    }

    if (lower.endsWith('.dart')) return 'text/x-dart';
    if (lower.endsWith('.py')) return 'text/x-python';
    if (lower.endsWith('.js')) return 'application/javascript';
    if (lower.endsWith('.ts')) return 'application/typescript';
    if (lower.endsWith('.html')) return 'text/html';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.css')) return 'text/css';
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.xml')) return 'application/xml';
    if (lower.endsWith('.sql')) return 'application/sql';
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.java')) return 'text/x-java';
    if (lower.endsWith('.kt')) return 'text/x-kotlin';
    if (lower.endsWith('.swift')) return 'text/x-swift';

    if (lower.endsWith('.c') || lower.endsWith('.h')) {
      return 'text/x-c';
    }

    if (lower.endsWith('.cpp') || lower.endsWith('.hpp')) {
      return 'text/x-c++';
    }

    if (lower.endsWith('.go')) return 'text/x-go';
    if (lower.endsWith('.rs')) return 'text/x-rust';
    if (lower.endsWith('.php')) return 'application/x-httpd-php';
    if (lower.endsWith('.cs')) return 'text/plain';
    if (lower.endsWith('.rb')) return 'text/x-ruby';
    if (lower.endsWith('.toml')) return 'application/toml';
    if (lower.endsWith('.yaml') || lower.endsWith('.yml')) {
      return 'application/yaml';
    }

    if (lower.endsWith('.gitignore')) return 'text/plain';

    return 'text/plain';
  }

  Future<void> _writeRelativeBytes(
    String rootUri,
    String relativePath,
    List<int> bytes,
  ) async {
    if (!_isValidRelativePath(relativePath)) {
      throw Exception('مسار ملف غير آمن: $relativePath');
    }
    final segments = relativePath.split('/');
    var currentUri = rootUri;
    for (var i = 0; i < segments.length - 1; i++) {
      currentUri = await widget.createDirectory(currentUri, segments[i]);
    }
    await widget.writeFile(
      currentUri,
      segments.last,
      _mimeType(segments.last),
      bytes,
    );
  }

  Future<void> _writeRelativeFile(
    String rootUri,
    String relativePath,
    String content,
  ) async {
    if (!_isValidRelativePath(relativePath)) {
      throw Exception('مسار ملف غير آمن: $relativePath');
    }

    final segments = relativePath.split('/');

    var currentUri = rootUri;

    for (var i = 0; i < segments.length - 1; i++) {
      currentUri = await widget.createDirectory(
        currentUri,
        segments[i],
      );
    }

    final fileName = segments.last;

    await widget.writeFile(
      currentUri,
      fileName,
      _mimeType(fileName),
      utf8.encode(content),
    );
  }

  Future<void> _createProject() async {
    final location = _saveLocation;
    String? createdRootUri;
    var projectFilesCommitted = false;

    if (location == null || _isCreating) return;

    setState(() {
      _isCreating = true;
      _errorMessage = null;
    });

    try {
      final files = _generateProjectFiles();

      // تتم إضافة README من هنا فقط حتى نحترم اختيار المستخدم
      // لجميع اللغات، بما فيها Java.
      if (_includeReadme) {
        files['README.md'] = _generateReadme();
      }

      if (_includeGitignore) {
        files['.gitignore'] = _generateGitignore();
      }

      // تحقق من شجرة الملفات كاملة قبل إنشاء أي مجلد عبر SAF؛
      // يمنع المسارات المتعارضة أو ملف بداية غير موجود من ترك مشروع جزئي.
      ProjectFilePlanValidator.validate(
        files: files,
        entryFile: _actualEntryFile,
      );

      final rootUri = await widget.createDirectory(
        location.uri,
        _projectName,
      );
      createdRootUri = rootUri;

      for (final entry in files.entries) {
        await _writeRelativeFile(rootUri, entry.key, entry.value);
      }

      final needsAndroidWrapper = _isFlutter ||
          ((_selectedLanguage == 'Java' || _selectedLanguage == 'Kotlin') &&
              _selectedTemplate == 'android');
      if (needsAndroidWrapper) {
        final wrapperAssets = _isFlutter
            ? <String, String>{
                'assets/templates/android/gradle/wrapper/gradle-wrapper.jar': 'android/gradle/wrapper/gradle-wrapper.jar',
                'assets/templates/android/gradlew': 'android/gradlew',
                'assets/templates/android/gradlew.bat': 'android/gradlew.bat',
              }
            : <String, String>{
                'assets/templates/android/gradle/wrapper/gradle-wrapper.jar': 'gradle/wrapper/gradle-wrapper.jar',
                'assets/templates/android/gradlew': 'gradlew',
                'assets/templates/android/gradlew.bat': 'gradlew.bat',
              };
        for (final asset in wrapperAssets.entries) {
          final data = await rootBundle.load(asset.key);
          await _writeRelativeBytes(
            rootUri,
            asset.value,
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        }
      }

      projectFilesCommitted = true;

      final project = CreatedProjectInfo(
        name: _projectName,
        rootUri: rootUri,
        language: _selectedLanguage,
        entryFile: _actualEntryFile,
        isFlutterSourceOnly: _isFlutter,
      );

      await widget.onCreated(project);

      if (!mounted) return;

      Navigator.of(context).pop();
    } catch (e) {
      var recoveryMessage =
          'قد يكون قد تم إنشاء بعض الملفات قبل حدوث الخطأ.';
      if (createdRootUri != null && !projectFilesCommitted) {
        final cleanup = widget.deleteDirectoryTree;
        if (cleanup != null) {
          try {
            await cleanup(createdRootUri);
            recoveryMessage = 'تم حذف مجلد المشروع الجزئي بعد فشل الإنشاء.';
          } catch (cleanupError) {
            recoveryMessage = 'تعذر حذف المجلد الجزئي تلقائيًا: $cleanupError';
          }
        }
      }
      _showError('فشل إنشاء المشروع: $e\n$recoveryMessage');
    } finally {
      if (mounted) {
        setState(() {
          _isCreating = false;
        });
      }
    }
  }

  Map<String, String> _generateFlutterAndroidFiles() {
    final appId = _packageController.text.trim();
    final namespacePath = appId.replaceAll('.', '/');
    return {
      'android/settings.gradle': '''
pluginManagement {
    def flutterSdkPath = {
        def properties = new Properties()
        file("local.properties").withInputStream { properties.load(it) }
        def flutterSdkPath = properties.getProperty("flutter.sdk")
        assert flutterSdkPath != null, "flutter.sdk not set in local.properties"
        return flutterSdkPath
    }()
    includeBuild("\${flutterSdkPath}/packages/flutter_tools/gradle")
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
plugins {
    id "dev.flutter.flutter-plugin-loader" version "1.0.0"
    id "com.android.application" version "8.11.1" apply false
    id "org.jetbrains.kotlin.android" version "2.2.20" apply false
}
include ":app"
''',
      'android/build.gradle': '''
allprojects { repositories { google(); mavenCentral() } }
rootProject.buildDir = "../build"
subprojects { project.buildDir = "\${rootProject.buildDir}/\${project.name}" }
subprojects { project.evaluationDependsOn(":app") }
tasks.register("clean", Delete) { delete rootProject.buildDir }
''',
      'android/gradle.properties': '''
org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=2G -XX:ReservedCodeCacheSize=512m -XX:+HeapDumpOnOutOfMemoryError
android.useAndroidX=true
android.enableJetifier=true
''',
      'android/gradle/wrapper/gradle-wrapper.properties': '''
distributionBase=GRADLE_USER_HOME
distributionPath=wrapper/dists
distributionUrl=https\\://services.gradle.org/distributions/gradle-8.14-bin.zip
networkTimeout=10000
validateDistributionUrl=true
zipStoreBase=GRADLE_USER_HOME
zipStorePath=wrapper/dists
''',
      'android/app/build.gradle': '''
plugins {
    id "com.android.application"
    id "kotlin-android"
    id "dev.flutter.flutter-gradle-plugin"
}
android {
    namespace = "$appId"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    defaultConfig {
        applicationId = "$appId"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    buildTypes { release { signingConfig = signingConfigs.debug } }
}
flutter { source = "../.." }
''',
      'android/app/src/main/AndroidManifest.xml': '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <application android:label="${_xmlEscape(_projectName)}" android:name="${r'${applicationName}'}">
        <activity android:name=".MainActivity" android:exported="true"
            android:launchMode="singleTop" android:taskAffinity=""
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true" android:windowSoftInputMode="adjustResize">
            <meta-data android:name="io.flutter.embedding.android.NormalTheme" android:resource="@style/NormalTheme" />
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <meta-data android:name="flutterEmbedding" android:value="2" />
    </application>
</manifest>
''',
      'android/app/src/main/kotlin/$namespacePath/MainActivity.kt': '''
package $appId

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity()
''',
      'android/app/src/main/res/values/styles.xml': '''
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="LaunchTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowBackground">?android:colorBackground</item>
    </style>
    <style name="NormalTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowBackground">?android:colorBackground</item>
    </style>
</resources>
''',
    };
  }

  String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  Map<String, String> _generateProjectFiles() {
    final files = <String, String>{};

    final entry = _selectedLanguage == 'Java'
        ? _actualEntryFile
        : _entryController.text.trim();

    final version = _versionController.text.trim();
    final description = _descriptionController.text.trim();

    final jsonDescription = jsonEncode(description);
    final jsonProjectName = jsonEncode(_projectName);

    switch (_selectedLanguage) {
      case 'Flutter':
        files['pubspec.yaml'] = '''
name: $_safeProjectName
description: ${_yamlString(description.isEmpty ? 'A Flutter application.' : description)}
publish_to: 'none'
version: $version+1

environment:
  sdk: '${_sdkConstraintController.text.trim()}'

dependencies:
  flutter:
    sdk: flutter

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^5.0.0

flutter:
  uses-material-design: true
''';

        files[entry] = '''
import 'package:flutter/material.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: $jsonProjectName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text($jsonProjectName),
      ),
      body: const Center(
        child: Text(
          'Welcome to your new Flutter project!',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
''';
        // Android platform files are generated locally from a bundled template.
        files['.github/workflows/build-android.yml'] = r'''name: Build Android APK

on:
  workflow_dispatch:
    inputs:
      flutter_version:
        description: Flutter SDK version
        required: true
        default: '3.47.9'
        type: string

permissions:
  contents: read

jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - name: Checkout
        uses: actions/checkout@v5

      - name: Setup Java 17
        uses: actions/setup-java@v5
        with:
          distribution: temurin
          java-version: '17'

      - name: Setup Flutter
        uses: subosito/flutter-action@v2
        with:
          channel: stable
          flutter-version: ${{ inputs.flutter_version || '3.47.9' }}
          cache: true

      - name: Cache Pub packages
        uses: actions/cache@v5
        with:
          path: ~/.pub-cache
          key: ${{ runner.os }}-pub-${{ hashFiles('pubspec.yaml') }}
          restore-keys: |
            ${{ runner.os }}-pub-

      - name: Cache Gradle
        uses: actions/cache@v5
        with:
          path: |
            ~/.gradle/caches
            ~/.gradle/wrapper
          key: ${{ runner.os }}-gradle-${{ hashFiles('android/**/*.gradle*', 'android/gradle/wrapper/gradle-wrapper.properties') }}
          restore-keys: |
            ${{ runner.os }}-gradle-

      - name: Verify local Android platform
        run: test -f android/app/src/main/AndroidManifest.xml && test -f android/settings.gradle

      - name: Ensure Internet permission
        run: |
          python3 - <<'PYTHON'
          from pathlib import Path
          manifest = Path('android/app/src/main/AndroidManifest.xml')
          text = manifest.read_text()
          permission = '<uses-permission android:name="android.permission.INTERNET" />'
          if permission not in text:
              text = text.replace('<application', permission + '\n    <application', 1)
          manifest.write_text(text)
          PYTHON

      - name: Get dependencies
        run: flutter pub get

      - name: Analyze
        run: flutter analyze

      - name: Test
        run: flutter test

      - name: Build release APK
        run: flutter build apk --release

      - name: Upload APK
        uses: actions/upload-artifact@v4
        with:
          name: ${{ github.event.repository.name }}-apk
          path: build/app/outputs/flutter-apk/app-release.apk
          if-no-files-found: error
          retention-days: 14
''';
        files.addAll(_generateFlutterAndroidFiles());
        files['.metadata'] = '''
version:
  revision: ''
  channel: stable
project_type: app
''';
        files['analysis_options.yaml'] = '''
include: package:flutter_lints/flutter.yaml

linter:
  rules:
    avoid_print: false
''';
        break;

      case 'Dart':
        files['pubspec.yaml'] = '''
name: $_safeProjectName
description: ${_yamlString(description)}
version: $version

environment:
  sdk: '${_sdkConstraintController.text.trim()}'
''';

        files[entry] = '''
void main() {
  print('Hello from ${_dartString(_projectName)}!');
}
''';
        break;

      case 'Python':
        files['pyproject.toml'] = '''
[project]
name = "$_safeProjectName"
version = "$version"
description = ${_tomlString(description)}
requires-python = ">=${_pythonVersionController.text.trim()}"
''';

        files[entry] = '''
def main():
    print("Hello from ${_pythonString(_projectName)}!")


if __name__ == "__main__":
    main()
''';
        break;

      case 'JavaScript':
        files['package.json'] = '''
{
  "name": ${jsonEncode(_safeProjectName)},
  "version": ${jsonEncode(version)},
  "description": $jsonDescription,
  "main": ${jsonEncode(entry)},
  "scripts": {
    "start": "node ${_jsonSafeCommand(entry)}"
  },
  "engines": {
    "node": ">=${_nodeVersionController.text.trim()}"
  }
}
''';

        files[entry] = '''
console.log("Hello from ${_jsString(_projectName)}!");
''';
        break;

      case 'TypeScript':
        files['package.json'] = '''
{
  "name": ${jsonEncode(_safeProjectName)},
  "version": ${jsonEncode(version)},
  "description": $jsonDescription,
  "scripts": {
    "build": "tsc",
    "start": "node dist/index.js"
  },
  "devDependencies": {
    "typescript": "^5.0.0",
    "@types/node": "^20.0.0"
  }
}
''';

        files['tsconfig.json'] = '''
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "CommonJS",
    "rootDir": "src",
    "outDir": "dist",
    "strict": true,
    "esModuleInterop": true
  }
}
''';

        files[entry] = '''
function main(): void {
  console.log("Hello from ${_jsString(_projectName)}!");
}

main();
''';
        break;

      case 'Java':
        final packageName = _packageController.text.trim();

        files[entry] = '''
package $packageName;

public class Main {
    public static void main(String[] args) {
        System.out.println("Hello from ${_javaString(_projectName)}!");
    }
}
''';
        break;

      case 'Kotlin':
        files[entry] = '''
fun main() {
    println("Hello from ${_kotlinString(_projectName)}!")
}
''';
        break;

      case 'Swift':
        files[entry] = '''
import Foundation

print("Hello from ${_swiftString(_projectName)}!")
''';
        break;

      case 'C':
        files[entry] = '''
#include <stdio.h>

int main(void) {
    printf("Hello from ${_cString(_projectName)}!\\n");
    return 0;
}
''';
        break;

      case 'C++':
        files[entry] = '''
#include <iostream>

int main() {
    std::cout << "Hello from ${_cppString(_projectName)}!" << std::endl;
    return 0;
}
''';
        break;

      case 'HTML':
        files[entry] = '''
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>${_htmlEscape(_projectName)}</title>
    <link rel="stylesheet" href="style.css">
</head>
<body>
    <main>
        <h1>Welcome to ${_htmlEscape(_projectName)}</h1>
        <p>Your new HTML project is ready.</p>
    </main>
    <script src="script.js"></script>
</body>
</html>
''';

        files['style.css'] = '''
body {
    font-family: Arial, sans-serif;
    margin: 0;
    padding: 40px;
    background: #f5f5f5;
    color: #222;
}

main {
    max-width: 700px;
    margin: auto;
}
''';

        files['script.js'] = '''
console.log("${_jsString(_projectName)} is ready!");
''';
        break;

      case 'CSS':
        files[entry] = '''
:root {
    font-family: Arial, sans-serif;
    color: #222;
    background: #f5f5f5;
}

body {
    margin: 0;
    padding: 24px;
}

.container {
    max-width: 900px;
    margin: auto;
}
''';
        break;

      case 'JSON':
        files[entry] = '''
{
  "name": ${jsonEncode(_safeProjectName)},
  "version": ${jsonEncode(version)},
  "description": $jsonDescription,
  "created": true
}
''';
        break;

      case 'SQL':
        files[entry] = '''
-- ${_sqlComment(_projectName)} database

CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) UNIQUE
);

-- Add your SQL queries below.
''';
        break;

      case 'Bash':
        files[entry] = '''
#!/usr/bin/env bash

set -e

echo '${_shellString('Hello from $_projectName!')}'
''';
        break;

      case 'Go':
        final module = _goModuleController.text.trim();

        files['go.mod'] = '''
module $module

go 1.23
''';

        files[entry] = '''
package main

import "fmt"

func main() {
    fmt.Println("${_goString('Hello from $_projectName!')}")
}
''';
        break;

      case 'Rust':
        files['Cargo.toml'] = '''
[package]
name = "$_safeProjectName"
version = "$version"
edition = "${_rustEditionController.text.trim()}"

[dependencies]
''';

        files[entry] = '''
fn main() {
    println!("Hello from ${_rustString(_projectName)}!");
}
''';
        break;

      case 'PHP':
        final author = _authorController.text.trim().isEmpty
            ? 'app'
            : _authorController.text.trim().toLowerCase();

        files['composer.json'] = '''
{
    "name": ${jsonEncode('$author/$_safeProjectName')},
    "description": $jsonDescription,
    "type": "project",
    "require": {
        "php": ">=8.1"
    }
}
''';

        files[entry] = '''
<?php

echo "${_phpString('Hello from $_projectName!')}";

''';
        break;

      case 'C#':
        files['$_safeProjectName.csproj'] = '''
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
</Project>
''';
        files[entry] = '''
Console.WriteLine("${_jsString('Hello from $_projectName!')}");
''';
        break;

      case 'Ruby':
        files['Gemfile'] = '''
source 'https://rubygems.org'

# Add project dependencies here.
''';
        files[entry] = '''
puts ${jsonEncode('Hello from $_projectName!')}
''';
        break;

      case 'XML':
        files[entry] = '''
<?xml version="1.0" encoding="UTF-8"?>
<project name="${_htmlEscape(_projectName)}">
  <description>${_htmlEscape(description)}</description>
</project>
''';
        break;

      case 'YAML':
        files[entry] = '''
name: ${jsonEncode(_safeProjectName)}
version: ${jsonEncode(version)}
description: ${jsonEncode(description)}
''';
        break;
      case 'PowerShell':
        files[entry] = "Write-Output 'Hello from your PowerShell project.'\n";
        break;
      case 'Haskell':
        files[entry] = 'module Main where\nmain :: IO ()\nmain = putStrLn "Hello from Haskell"\n';
        break;
      case 'Julia':
        files[entry] = 'println("Hello from Julia")\n';
        break;
      case 'R':
        files[entry] = 'cat("Hello from R\\\n")\n';
        break;
      case 'Elixir':
        files[entry] = 'IO.puts("Hello from Elixir")\n';
        break;
      case 'Perl':
        files[entry] = "use strict;\nuse warnings;\nprint \\\"Hello from Perl\\\n\\\";\n";
        break;
      case 'Lua':
        files[entry] = 'print("Hello from Lua")\n';
        break;
    }

    _appendTemplateFiles(files, entry: entry, version: version);
    _appendEssentialBuildFiles(files);
    if (_projectMode == 'integrated') {
      files.putIfAbsent('.vscode/settings.json', () => '''{\n  \"files.trimTrailingWhitespace\": true,\n  \"editor.insertSpaces\": true,\n  \"editor.tabSize\": 2\n}\n''');
      files.putIfAbsent('docs/PROJECT_OVERVIEW.md', () => '# $_projectName\n\nProject overview and development notes.\n');
      files.putIfAbsent('.editorconfig', () => 'root = true\n\n[*]\ncharset = utf-8\nend_of_line = lf\ninsert_final_newline = true\n');
    }
    return files;
  }

  /// Adds the base folders/files every project needs to build and preview.
  /// Existing entries are never replaced and case-insensitive collisions are
  /// skipped so the file-plan preflight keeps passing.
  void _appendEssentialBuildFiles(Map<String, String> files) {
    final existing = files.keys.map((key) => key.toLowerCase()).toSet();
    void add(String path, String content) {
      if (existing.add(path.toLowerCase())) files[path] = content;
    }

    add('.editorconfig',
        'root = true\n\n[*]\ncharset = utf-8\nend_of_line = lf\ninsert_final_newline = true\ntrim_trailing_whitespace = true\nindent_style = space\nindent_size = 2\n');

    switch (_selectedLanguage) {
      case 'Flutter':
        add('analysis_options.yaml',
            'include: package:flutter_lints/flutter.yaml\n\nlinter:\n  rules:\n    avoid_print: false\n');
        add('test/widget_test.dart', r'''import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('smoke test renders a Material app', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Center(child: Text('ok')))),
    );
    expect(find.text('ok'), findsOneWidget);
  });
}
''');
        add('assets/images/.gitkeep', '');
        add('.gitattributes',
            '* text=auto\nandroid/gradlew text eol=lf\nandroid/gradlew.bat text eol=crlf\n*.jar binary\n');
        add('android/.gitignore',
            '/.gradle\n/captures/\n/local.properties\nGeneratedPluginRegistrant.java\nkey.properties\n**/*.keystore\n**/*.jks\n');
        const debugManifest =
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n    <uses-permission android:name="android.permission.INTERNET"/>\n</manifest>\n';
        add('android/app/src/debug/AndroidManifest.xml', debugManifest);
        add('android/app/src/profile/AndroidManifest.xml', debugManifest);
        add('android/app/src/main/res/drawable/launch_background.xml',
            '<?xml version="1.0" encoding="utf-8"?>\n<layer-list xmlns:android="http://schemas.android.com/apk/res/android">\n    <item android:drawable="@android:color/white" />\n</layer-list>\n');
        add('android/app/src/main/res/drawable/ic_launcher.xml',
            '<?xml version="1.0" encoding="utf-8"?>\n<vector xmlns:android="http://schemas.android.com/apk/res/android"\n    android:width="108dp" android:height="108dp"\n    android:viewportWidth="108" android:viewportHeight="108">\n    <path android:fillColor="#0EA5E9" android:pathData="M0,0h108v108h-108z" />\n    <path android:fillColor="#FFFFFF" android:pathData="M36,38l-14,16l14,16l5,-5l-9,-11l9,-11zM72,38l-5,5l9,11l-9,11l5,5l14,-16zM58,32l-8,44l6,1l8,-44z" />\n</vector>\n');
        const manifestKey = 'android/app/src/main/AndroidManifest.xml';
        final manifest = files[manifestKey];
        if (manifest != null && !manifest.contains('android:icon=')) {
          files[manifestKey] = manifest.replaceFirst(
            '<application ',
            '<application android:icon="@drawable/ic_launcher" ',
          );
        }
        break;
      case 'HTML':
      case 'CSS':
      case 'JavaScript':
      case 'TypeScript':
        add('assets/images/.gitkeep', '');
        break;
      case 'Python':
        add('requirements.txt', '# Add project dependencies here\n');
        break;
    }
  }

  void _appendTemplateFiles(Map<String, String> files, {required String entry, required String version}) {
    switch (_selectedLanguage) {
      case 'Flutter':
        if (_selectedTemplate == 'multi_page') {
          files['lib/main.dart'] = '''import 'package:flutter/material.dart';\nimport 'screens/home_screen.dart';\nimport 'screens/settings_screen.dart';\n\nvoid main() => runApp(const ProjectApp());\nclass ProjectApp extends StatelessWidget {\n  const ProjectApp({super.key});\n  @override Widget build(BuildContext context) => MaterialApp(\n    title: '$_projectName', initialRoute: '/', routes: {\n      '/': (_) => const HomeScreen(), '/settings': (_) => const SettingsScreen(),\n    },\n  );\n}\n''';
          files['lib/screens/home_screen.dart'] = '''import 'package:flutter/material.dart';\n\nclass HomeScreen extends StatelessWidget {\n  const HomeScreen({super.key});\n  @override\n  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Home')), body: const Center(child: Text('Home screen')));\n}\n''';
          files['lib/screens/settings_screen.dart'] = '''import 'package:flutter/material.dart';\n\nclass SettingsScreen extends StatelessWidget {\n  const SettingsScreen({super.key});\n  @override\n  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Settings')), body: const Center(child: Text('Settings screen')));\n}\n''';
          files['lib/routes/app_routes.dart'] = '''class AppRoutes {\n  static const home = '/';\n  static const settings = '/settings';\n}\n''';
        } else if (_selectedTemplate == 'login') {
          files['lib/main.dart'] = '''import 'package:flutter/material.dart';\nimport 'screens/login_screen.dart';\nvoid main() => runApp(const MaterialApp(home: LoginScreen()));\n''';
          files['lib/screens/login_screen.dart'] = '''import 'package:flutter/material.dart';\n\nclass LoginScreen extends StatelessWidget {\n  const LoginScreen({super.key});\n  @override\n  Widget build(BuildContext context) => Scaffold(body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: const Padding(padding: EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text('Welcome back'), TextField(decoration: InputDecoration(labelText: 'Email')), TextField(obscureText: true, decoration: InputDecoration(labelText: 'Password')), SizedBox(height: 16), FilledButton(onPressed: null, child: Text('Sign in'))])))));\n}\n''';
          files['lib/services/auth_service.dart'] = '''abstract interface class AuthService {\n  Future<bool> signIn(String email, String password);\n}\n''';
        } else if (_selectedTemplate == 'firebase') {
          files['lib/firebase_options.dart'] = '''// Replace this placeholder with generated Firebase options from FlutterFire CLI.\nclass DefaultFirebaseOptions {\n  static const configured = false;\n}\n''';
          files['FIREBASE_SETUP.md'] = 'Run `flutterfire configure`, add Firebase packages, then initialize Firebase in main.dart.\n';
        } else if (_selectedTemplate == 'multilingual') {
          files['pubspec.yaml'] = files['pubspec.yaml']!.replaceFirst(
            '  uses-material-design: true',
            '  uses-material-design: true\n  generate: true',
          );
          files['lib/l10n/app_en.arb'] = jsonEncode({'@@locale': 'en', 'appTitle': _projectName});
          files['lib/l10n/app_ar.arb'] = jsonEncode({'@@locale': 'ar', 'appTitle': _projectName});
          files['l10n.yaml'] = 'arb-dir: lib/l10n\ntemplate-arb-file: app_en.arb\noutput-localization-file: app_localizations.dart\n';
        } else if (_selectedTemplate == 'dashboard') {
          files['lib/main.dart'] = "import 'package:flutter/material.dart';\nimport 'screens/dashboard_screen.dart';\nvoid main() => runApp(const MaterialApp(home: DashboardScreen()));\n";
          files['lib/screens/dashboard_screen.dart'] = '''import 'package:flutter/material.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(${jsonEncode(_projectName)})),
    body: GridView.count(
      padding: const EdgeInsets.all(16),
      crossAxisCount: 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      children: const [
        _MetricCard(label: 'Projects', value: '12', icon: Icons.folder),
        _MetricCard(label: 'Tasks', value: '28', icon: Icons.task_alt),
        _MetricCard(label: 'Completed', value: '19', icon: Icons.check_circle),
        _MetricCard(label: 'Updates', value: '4', icon: Icons.update),
      ],
    ),
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 10),
          Text(value, style: Theme.of(context).textTheme.headlineMedium),
          Text(label),
        ],
      ),
    ),
  );
}
''';
        } else if (_selectedTemplate == 'todo') {
          files['lib/main.dart'] = "import 'package:flutter/material.dart';\nimport 'screens/todo_screen.dart';\nvoid main() => runApp(const MaterialApp(home: TodoScreen()));\n";
          files['lib/screens/todo_screen.dart'] = '''import 'package:flutter/material.dart';

class TodoScreen extends StatefulWidget {
  const TodoScreen({super.key});

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends State<TodoScreen> {
  final _input = TextEditingController();
  final List<String> _tasks = ['Plan the project', 'Build the first screen'];

  void _addTask() {
    final value = _input.text.trim();
    if (value.isEmpty) return;
    setState(() {
      _tasks.add(value);
      _input.clear();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(${jsonEncode('$_projectName · Tasks')})),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _input,
            onSubmitted: (_) => _addTask(),
            decoration: InputDecoration(
              labelText: 'New task',
              suffixIcon: IconButton(
                onPressed: _addTask,
                icon: const Icon(Icons.add),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _tasks.length,
            itemBuilder: (context, index) => CheckboxListTile(
              value: false,
              title: Text(_tasks[index]),
              onChanged: (checked) {
                if (checked == true) setState(() => _tasks.removeAt(index));
              },
            ),
          ),
        ),
      ],
    ),
  );
}
''';
        } else if (_selectedTemplate == 'web_app') {
          files['web/index.html'] = '''<!DOCTYPE html>
<html>
<head>
  <base href="\$FLUTTER_BASE_HREF">
  <meta charset="UTF-8">
  <meta content="IE=Edge" http-equiv="X-UA-Compatible">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="description" content="${_htmlEscape(_projectName)}">
  <meta name="theme-color" content="#6750A4">
  <link rel="manifest" href="manifest.json">
  <link rel="icon" type="image/svg+xml" href="favicon.svg">
  <title>${_htmlEscape(_projectName)}</title>
</head>
<body>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
''';
          files['web/manifest.json'] = jsonEncode({
            'name': _projectName,
            'short_name': _projectName,
            'start_url': '.',
            'display': 'standalone',
            'background_color': '#ffffff',
            'theme_color': '#6750A4',
            'description': _descriptionController.text.trim(),
            'icons': [
              {'src': 'favicon.svg', 'sizes': 'any', 'type': 'image/svg+xml'}
            ],
          });
          files['web/favicon.svg'] = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
<rect width="64" height="64" rx="16" fill="#6750A4"/>
<path d="M18 20l-10 12 10 12m28-24l10 12-10 12M37 14L27 50" fill="none" stroke="#fff" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
''';
        }
        break;
      case 'HTML': case 'JavaScript': case 'TypeScript': case 'CSS':
        if (_selectedTemplate == 'multi_page') {
          if (_selectedLanguage == 'HTML') {
            files[entry] = '''<!doctype html>\n<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${_htmlEscape(_projectName)}</title><link rel="stylesheet" href="style.css"></head><body><nav><a href="index.html">Home</a> <a href="pages/about.html">About</a> <a href="pages/contact.html">Contact</a></nav><main><h1>$_projectName</h1><p>Multi-page starter project.</p></main><script src="script.js"></script></body></html>\n''';
          }
          files['pages/about.html'] = '<!doctype html>\n<html lang="en"><meta charset="utf-8"><title>About</title><body><main><h1>About</h1><p>About this project.</p></main></body></html>\n';
          files['pages/contact.html'] = '<!doctype html>\n<html lang="en"><meta charset="utf-8"><title>Contact</title><body><main><h1>Contact</h1><p>Contact information.</p></main></body></html>\n';
          files['assets/css/pages.css'] = 'main { max-width: 960px; margin: 2rem auto; padding: 1rem; }\n';
        } else if (_selectedTemplate == 'dashboard') {
          if (_selectedLanguage == 'HTML') {
            files[entry] = '''<!doctype html>\n<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$_projectName Dashboard</title><link rel="stylesheet" href="assets/css/dashboard.css"></head><body><main id="dashboard" class="dashboard-grid"></main><script src="src/dashboard.js"></script></body></html>\n''';
            files['src/dashboard.js'] = 'document.getElementById("dashboard").innerHTML = "<section><h1>Dashboard</h1><p>Welcome to your workspace.</p></section>";\n';
          } else {
            files['src/dashboard.js'] = 'export function renderDashboard(root) {\n  root.innerHTML = \"<section><h1>Dashboard</h1><p>Welcome to your workspace.</p></section>\";\n}\n';
          }
          files['assets/css/dashboard.css'] = '.dashboard-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 1rem; }\n';
        } else if (_selectedTemplate == 'landing') {
          files[entry] = '''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${_htmlEscape(_projectName)}</title>
  <link rel="stylesheet" href="style.css">
  <script src="script.js" defer></script>
</head>
<body>
  <header class="site-header"><a class="brand" href="#">${_htmlEscape(_projectName)}</a><a href="#features">Features</a></header>
  <main class="hero">
    <p class="eyebrow">A fresh start</p>
    <h1>Build something meaningful.</h1>
    <p class="intro">A clean, responsive landing page ready for your next idea.</p>
    <a class="button" href="#features">Explore the project</a>
  </main>
  <section id="features" class="features"><h2>Designed to grow</h2><p>Organize your content, share your work, and keep improving.</p></section>
</body>
</html>
''';
          files['style.css'] = '''* { box-sizing: border-box; }
body { margin: 0; font-family: system-ui, sans-serif; color: #172033; background: #f5f7fb; }
.site-header { display: flex; justify-content: space-between; padding: 20px 7%; background: white; }
.brand { font-weight: 800; color: #4f46e5; text-decoration: none; }
.hero { max-width: 850px; margin: 10vh auto; padding: 32px; text-align: center; }
.eyebrow { color: #4f46e5; font-weight: 700; text-transform: uppercase; letter-spacing: .12em; }
h1 { font-size: clamp(2.4rem, 7vw, 5rem); margin: 12px 0; }
.intro { color: #64748b; font-size: 1.15rem; }
.button { display: inline-block; margin-top: 20px; padding: 13px 22px; border-radius: 12px; background: #4f46e5; color: white; text-decoration: none; }
.features { max-width: 760px; margin: auto; padding: 28px; background: white; border-radius: 20px; }
''';
          files['script.js'] = '''document.querySelector('.button')?.addEventListener('click', () => {
  console.log('Welcome to ${_jsString(_projectName)}');
});
''';
        } else if (_selectedTemplate == 'portfolio') {
          files[entry] = '''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${_htmlEscape(_projectName)} · Portfolio</title>
  <link rel="stylesheet" href="style.css">
  <script src="script.js" defer></script>
</head>
<body>
  <header><a class="brand" href="#">${_htmlEscape(_projectName)}</a><nav><a href="#work">Work</a><a href="#about">About</a><a href="mailto:hello@example.com">Contact</a></nav></header>
  <main>
    <section class="intro"><p>Designer · Developer · Creator</p><h1>Turning ideas into useful digital experiences.</h1><a href="#work">View selected work</a></section>
    <section id="work" class="work"><article><span>01 / Web</span><h2>Product website</h2><p>A clear, responsive web experience.</p></article><article><span>02 / App</span><h2>Mobile workspace</h2><p>A focused interface for everyday work.</p></article><article><span>03 / Brand</span><h2>Visual identity</h2><p>A consistent system across platforms.</p></article></section>
    <section id="about"><h2>About</h2><p>Replace this section with your story and experience.</p></section>
  </main>
</body>
</html>
''';
          files['style.css'] = '''* { box-sizing: border-box; }
body { margin: 0; background: #101827; color: #f8fafc; font-family: system-ui, sans-serif; }
header { display: flex; justify-content: space-between; align-items: center; padding: 22px 7%; border-bottom: 1px solid #263449; }
header a { color: inherit; text-decoration: none; margin-left: 18px; }
.brand { font-weight: 800; color: #67e8f9; }
main { max-width: 1100px; margin: auto; padding: 36px 24px 80px; }
.intro { padding: 9vh 0; max-width: 820px; }
.intro p, .work span { color: #67e8f9; }
h1 { font-size: clamp(2.5rem, 7vw, 5.5rem); line-height: 1.05; }
.work { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; }
article { padding: 24px; background: #1c293b; border: 1px solid #34445c; border-radius: 16px; }
#about { margin-top: 56px; color: #cbd5e1; }
''';
          files['script.js'] = "document.title = ${jsonEncode('$_projectName · Portfolio')};\n";
        }
        break;
      case 'Python':
        if (_selectedTemplate == 'cli') {
          files[entry] = '''from src.commands import build_parser\n\ndef main():\n    args = build_parser().parse_args()\n    if args.version:\n        print("$_projectName 1.0.0")\n    else:\n        print("Hello from $_projectName!")\n\nif __name__ == "__main__":\n    main()\n''';
          files['src/commands.py'] = 'import argparse\n\ndef build_parser():\n    parser = argparse.ArgumentParser(description=${jsonEncode(_projectName)})\n    parser.add_argument("--version", action="store_true")\n    return parser\n';
          files['tests/test_commands.py'] = 'from src.commands import build_parser\n\ndef test_parser_accepts_version():\n    assert build_parser().parse_args(["--version"]).version is True\n';
        } else if (_selectedTemplate == 'flask') {
          files[entry] = 'from app import app\n\nif __name__ == "__main__":\n    app.run(debug=True)\n';
          files['requirements.txt'] = 'Flask>=3.0,<4.0\n';
          files['app.py'] = 'from flask import Flask, jsonify\n\napp = Flask(__name__)\n\n@app.get("/")\ndef index():\n    return jsonify(message="Hello from $_projectName")\n\nif __name__ == "__main__":\n    app.run(debug=True)\n';
        } else if (_selectedTemplate == 'fastapi') {
          files[entry] = 'import uvicorn\nfrom app.main import app\n\nif __name__ == "__main__":\n    uvicorn.run(app, host="127.0.0.1", port=8000)\n';
          files['requirements.txt'] = 'fastapi>=0.110,<1.0\nuvicorn[standard]>=0.27,<1.0\n';
          files['app/main.py'] = 'from fastapi import FastAPI\n\napp = FastAPI(title=${jsonEncode(_projectName)})\n\n@app.get("/")\ndef read_root():\n    return {"message": "Hello from $_projectName"}\n';
        } else if (_selectedTemplate == 'automation') {
          files[entry] = '''from src.tasks import create_report

def main():
    report = create_report(${jsonEncode(_projectName)})
    print(report)

if __name__ == "__main__":
    main()
''';
          files['src/__init__.py'] = '';
          files['src/tasks.py'] = '''from datetime import datetime

def create_report(project_name: str) -> str:
    return f"{project_name}: automation report created at {datetime.now():%Y-%m-%d %H:%M}"
''';
          files['tests/test_tasks.py'] = '''from src.tasks import create_report

def test_create_report_contains_project_name():
    assert ${jsonEncode(_projectName)} in create_report(${jsonEncode(_projectName)})
''';
        } else if (_selectedTemplate == 'data_science') {
          files[entry] = '''import csv
from pathlib import Path

def main():
    data_path = Path(__file__).parent / "data" / "sample.csv"
    with data_path.open(newline="", encoding="utf-8") as source:
        rows = list(csv.DictReader(source))
    average = sum(float(row["value"]) for row in rows) / len(rows)
    print(f"Loaded {len(rows)} records; average value: {average:.2f}")

if __name__ == "__main__":
    main()
''';
          files['data/sample.csv'] = 'day,value\nMon,12\nTue,18\nWed,15\nThu,21\nFri,24\n';
          files['requirements.txt'] = '# This starter uses only the Python standard library.\n# Add pandas, numpy or matplotlib when you need them.\n';
          files['README_DATA.md'] = 'Sample CSV analysis starter. Run with python main.py.\n';
        }
        break;
      case 'Java': case 'Kotlin':
        if (_selectedTemplate == 'multi_file') {
          final isJava = _selectedLanguage == 'Java';
          final packageName = _packageController.text.trim();
          final sourcePrefix = isJava ? 'src/${packageName.replaceAll('.', '/')}/' : 'src/';
          files['${sourcePrefix}AppConfig.${isJava ? 'java' : 'kt'}'] = isJava
              ? 'package $packageName;\n\npublic final class AppConfig {\n    public static final String APP_NAME = "${_javaString(_projectName)}";\n    private AppConfig() {}\n}\n'
              : 'object AppConfig {\n    const val APP_NAME = "${_kotlinString(_projectName)}"\n}\n';
          files['${sourcePrefix}GreetingService.${isJava ? 'java' : 'kt'}'] = isJava
              ? 'package $packageName;\n\npublic class GreetingService {\n    public String greeting() { return "Hello from ${_javaString(_projectName)}!"; }\n}\n'
              : 'class GreetingService {\n    fun greeting() = "Hello from ${_kotlinString(_projectName)}!"\n}\n';
        } else if (_selectedTemplate == 'android') {
          final isJava = _selectedLanguage == 'Java';
          final appId = _packageController.text.trim();
          final packagePath = appId.replaceAll('.', '/');
          files['settings.gradle'] = '''pluginManagement {\n    repositories { google(); mavenCentral(); gradlePluginPortal() }\n}\ndependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }\nrootProject.name = "$_safeProjectName"\ninclude ':app'\n''';
          files['build.gradle'] = '''plugins {\n    id 'com.android.application' version '8.7.3' apply false\n}\n''';
          files['gradle.properties'] = 'org.gradle.jvmargs=-Xmx2G\nandroid.useAndroidX=true\n';
          files['gradle/wrapper/gradle-wrapper.properties'] = 'distributionBase=GRADLE_USER_HOME\ndistributionPath=wrapper/dists\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-8.9-bin.zip\nzipStoreBase=GRADLE_USER_HOME\nzipStorePath=wrapper/dists\n';
          files['app/build.gradle'] = '''plugins { id 'com.android.application' }\n\nandroid {\n    namespace '$appId'\n    compileSdk 35\n    defaultConfig { applicationId '$appId'; minSdk 23; targetSdk 35; versionCode 1; versionName '$version' }\n}\n''';
          files['app/src/main/AndroidManifest.xml'] = '''<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="${_xmlEscape(_projectName)}" android:theme="@android:style/Theme.Material.Light.NoActionBar"><activity android:name=".MainActivity" android:exported="true"><intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter></activity></application></manifest>\n''';
          files['app/src/main/java/$packagePath/MainActivity.${isJava ? 'java' : 'kt'}'] = isJava
              ? '''package $appId;\n\nimport android.app.Activity;\nimport android.os.Bundle;\nimport android.widget.TextView;\n\npublic class MainActivity extends Activity {\n    @Override public void onCreate(Bundle state) {\n        super.onCreate(state);\n        TextView view = new TextView(this);\n        view.setText("Welcome to ${_javaString(_projectName)}");\n        view.setTextSize(22);\n        setContentView(view);\n    }\n}\n'''
              : '''package $appId\n\nimport android.app.Activity\nimport android.os.Bundle\nimport android.widget.TextView\n\nclass MainActivity : Activity() {\n    override fun onCreate(state: Bundle?) {\n        super.onCreate(state)\n        val view = TextView(this).apply { text = "Welcome to ${_kotlinString(_projectName)}"; textSize = 22f }\n        setContentView(view)\n    }\n}\n''';
          files['README_ANDROID.md'] = 'Native Android starter generated with Gradle and a real Activity entry point. Open the project root in Android Studio or build with a compatible Android SDK.\n';
        }
        break;

    }
    if (_selectedTemplate == 'task_manager' || _selectedTemplate == 'calculator') {
      _appendUniversalStarter(files, entry);
    }
  }

  void _appendUniversalStarter(Map<String, String> files, String entry) {
    final isTasks = _selectedTemplate == 'task_manager';
    switch (_selectedLanguage) {
      case 'Flutter':
        files['lib/main.dart'] = isTasks ? '''import 'package:flutter/material.dart';
void main() => runApp(const MaterialApp(home: TaskHome()));
class TaskHome extends StatefulWidget {
  const TaskHome({super.key});
  @override State<TaskHome> createState() => _TaskHomeState();
}
class _TaskHomeState extends State<TaskHome> {
  final input = TextEditingController();
  final tasks = <String>['Plan the project', 'Build the first feature'];
  final done = <bool>[false, true];
  void addTask() {
    final value = input.text.trim();
    if (value.isEmpty) return;
    setState(() { tasks.add(value); done.add(false); input.clear(); });
  }
  @override void dispose() { input.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Task manager')),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: Row(children: [
        Expanded(child: TextField(controller: input, onSubmitted: (_) => addTask(), decoration: const InputDecoration(labelText: 'New task'))),
        IconButton(onPressed: addTask, icon: const Icon(Icons.add)),
      ])),
      Expanded(child: ListView.builder(itemCount: tasks.length, itemBuilder: (_, i) => CheckboxListTile(
        value: done[i], title: Text(tasks[i]), onChanged: (v) => setState(() => done[i] = v ?? false),
      ))),
    ]),
  );
}
''' : '''import 'package:flutter/material.dart';
void main() => runApp(const MaterialApp(home: CalculatorHome()));
class CalculatorHome extends StatefulWidget {
  const CalculatorHome({super.key});
  @override State<CalculatorHome> createState() => _CalculatorHomeState();
}
class _CalculatorHomeState extends State<CalculatorHome> {
  final a = TextEditingController(text: '12');
  final b = TextEditingController(text: '8');
  String op = '+';
  String result = '20';
  void calculate() {
    final x = double.tryParse(a.text) ?? 0;
    final y = double.tryParse(b.text) ?? 0;
    setState(() => result = (op == '+' ? x + y : op == '-' ? x - y : op == '*' ? x * y : y == 0 ? double.nan : x / y).toString());
  }
  @override void dispose() { a.dispose(); b.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Calculator')),
    body: Padding(padding: const EdgeInsets.all(20), child: Column(children: [
      TextField(controller: a, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'First number')),
      TextField(controller: b, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Second number')),
      DropdownButton<String>(value: op, items: const ['+', '-', '*', '/'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => op = v ?? '+')),
      FilledButton(onPressed: calculate, child: const Text('Calculate')),
      Text('Result: \$result'),
    ])),
  );
}
''';
        break;
      case 'Dart':
        files[entry] = isTasks ? '''class Task { Task(this.title); final String title; bool done = false; }
void main() {
  final tasks = <Task>[Task('Plan the project'), Task('Build the first feature')];
  tasks.add(Task('Review the result'));
  tasks.first.done = true;
  for (final task in tasks) { print((task.done ? '[x] ' : '[ ] ') + task.title); }
}
''' : '''double calculate(double a, double b, String op) {
  switch (op) {
    case '+': return a + b;
    case '-': return a - b;
    case '*': return a * b;
    case '/': if (b == 0) throw ArgumentError('Cannot divide by zero'); return a / b;
    default: throw ArgumentError('Unsupported operator');
  }
}
void main() { print(calculate(12, 8, '+')); print(calculate(12, 4, '/')); }
''';
        break;
      case 'Python':
        files[entry] = isTasks ? '''tasks = [
    {"title": "Plan the project", "done": False},
    {"title": "Build the first feature", "done": True},
]
def add_task(title):
    if title.strip():
        tasks.append({"title": title.strip(), "done": False})
def complete_task(index):
    if 0 <= index < len(tasks):
        tasks[index]["done"] = True
def main():
    add_task("Review the result")
    complete_task(0)
    for task in tasks:
        print("[{}] {}".format("x" if task["done"] else " ", task["title"]))
if __name__ == "__main__":
    main()
''' : '''def calculate(a, b, operator):
    if operator == "+": return a + b
    if operator == "-": return a - b
    if operator == "*": return a * b
    if operator == "/":
        if b == 0: raise ZeroDivisionError("Cannot divide by zero")
        return a / b
    raise ValueError("Unsupported operator")
if __name__ == "__main__":
    print("12 + 8 =", calculate(12, 8, "+"))
    print("12 / 4 =", calculate(12, 4, "/"))
''';
        break;
      case 'JavaScript':
      case 'TypeScript':
        files['package.json'] = _selectedLanguage == 'TypeScript'
          ? '{"name":"starter-app","version":"1.0.0","private":true,"scripts":{"build":"tsc","start":"node dist/index.js"},"devDependencies":{"typescript":"^5.0.0"}}\n'
          : '{"name":"starter-app","version":"1.0.0","private":true,"scripts":{"start":"node ' + entry + '"}}\n';
        files[entry] = isTasks ? '''const tasks = [
  { title: "Plan the project", done: false },
  { title: "Build the first feature", done: true },
];
function addTask(title) { if (title.trim()) tasks.push({ title: title.trim(), done: false }); }
function completeTask(index) { if (tasks[index]) tasks[index].done = true; }
addTask("Review the result");
completeTask(0);
tasks.forEach(task => console.log("[" + (task.done ? "x" : " ") + "] " + task.title));
''' : '''function calculate(a, b, operator) {
  if (operator === "+") return a + b;
  if (operator === "-") return a - b;
  if (operator === "*") return a * b;
  if (operator === "/") { if (b === 0) throw new Error("Cannot divide by zero"); return a / b; }
  throw new Error("Unsupported operator");
}
console.log("12 + 8 =", calculate(12, 8, "+"));
console.log("12 / 4 =", calculate(12, 4, "/"));
''';
        if (_selectedLanguage == 'TypeScript') {
          files[entry] = files[entry]!.replaceAll('function addTask(title)', 'function addTask(title: string): void').replaceAll('function completeTask(index)', 'function completeTask(index: number): void').replaceAll('function calculate(a, b, operator)', 'function calculate(a: number, b: number, operator: string): number');
          files['tsconfig.json'] = '{"compilerOptions":{"target":"ES2022","module":"CommonJS","strict":true,"rootDir":"src","outDir":"dist"},"include":["src/**/*.ts"]}\n';
        }
        break;
      case 'Java':
        files[entry] = isTasks ? '''import java.util.ArrayList;
import java.util.List;
public class Main {
  static class Task { String title; boolean done; Task(String title, boolean done) { this.title = title; this.done = done; } }
  public static void main(String[] args) {
    List<Task> tasks = new ArrayList<>();
    tasks.add(new Task("Plan the project", false));
    tasks.add(new Task("Build the first feature", true));
    tasks.add(new Task("Review the result", false));
    tasks.get(0).done = true;
    for (Task task : tasks) System.out.println((task.done ? "[x] " : "[ ] ") + task.title);
  }
}
''' : '''public class Main {
  static double calculate(double a, double b, char op) {
    switch (op) {
      case '+': return a + b; case '-': return a - b; case '*': return a * b;
      case '/': if (b == 0) throw new ArithmeticException("Cannot divide by zero"); return a / b;
      default: throw new IllegalArgumentException("Unsupported operator");
    }
  }
  public static void main(String[] args) { System.out.println(calculate(12, 8, '+')); System.out.println(calculate(12, 4, '/')); }
}
''';
        files[entry] = 'package ' + _packageController.text.trim() + ';\n\n' + files[entry]!;
        break;
      case 'Kotlin':
        files[entry] = isTasks ? '''data class Task(val title: String, var done: Boolean = false)
fun main() {
  val tasks = mutableListOf(Task("Plan the project"), Task("Build the first feature", true))
  tasks.add(Task("Review the result"))
  tasks[0].done = true
  tasks.forEach { println((if (it.done) "[x] " else "[ ] ") + it.title) }
}
''' : '''fun calculate(a: Double, b: Double, op: Char): Double = when (op) {
  '+' -> a + b
  '-' -> a - b
  '*' -> a * b
  '/' -> if (b == 0.0) throw ArithmeticException("Cannot divide by zero") else a / b
  else -> throw IllegalArgumentException("Unsupported operator")
}
fun main() { println(calculate(12.0, 8.0, '+')); println(calculate(12.0, 4.0, '/')) }
''';
        break;
      case 'Swift':
        files[entry] = isTasks ? '''struct Task { let title: String; var done = false }
var tasks = [Task(title: "Plan the project"), Task(title: "Build the first feature", done: true)]
tasks.append(Task(title: "Review the result"))
tasks[0].done = true
for task in tasks { print("[\\(task.done ? "x" : " ")] \\(task.title)") }
''' : '''func calculate(_ a: Double, _ b: Double, _ op: Character) -> Double? {
  switch op {
    case "+": return a + b
    case "-": return a - b
    case "*": return a * b
    case "/": return b == 0 ? nil : a / b
    default: return nil
  }
}
print(calculate(12, 8, "+") ?? 0)
print(calculate(12, 4, "/") ?? 0)
''';
        break;
      case 'C':
        files[entry] = isTasks ? '''#include <stdio.h>
int main(void) {
  const char *tasks[] = {"Plan the project", "Build the first feature", "Review the result"};
  int done[] = {1, 0, 0};
  done[1] = 1;
  for (int i = 0; i < 3; i++) printf("[%c] %s\\n", done[i] ? 'x' : ' ', tasks[i]);
  return 0;
}
''' : '''#include <stdio.h>
double calculate(double a, double b, char op) {
  switch (op) {
    case '+': return a + b; case '-': return a - b; case '*': return a * b;
    case '/': return b == 0 ? 0 : a / b;
    default: return 0;
  }
}
int main(void) { printf("%.2f\\n", calculate(12, 8, '+')); printf("%.2f\\n", calculate(12, 4, '/')); return 0; }
''';
        break;
      case 'C++':
        files[entry] = isTasks ? '''#include <iostream>
#include <string>
#include <vector>
struct Task { std::string title; bool done; };
int main() {
  std::vector<Task> tasks{{"Plan the project", false}, {"Build the first feature", true}};
  tasks.push_back({"Review the result", false});
  tasks[0].done = true;
  for (const auto& task : tasks) std::cout << (task.done ? "[x] " : "[ ] ") << task.title << '\\n';
}
''' : '''#include <iostream>
double calculate(double a, double b, char op) {
  switch (op) {
    case '+': return a + b; case '-': return a - b; case '*': return a * b;
    case '/': return b == 0 ? 0 : a / b;
    default: return 0;
  }
}
int main() { std::cout << calculate(12, 8, '+') << '\\n'; std::cout << calculate(12, 4, '/') << '\\n'; }
''';
        break;
      case 'Go':
        files[entry] = isTasks ? '''package main
import "fmt"
type Task struct { Title string; Done bool }
func main() {
  tasks := []Task{{"Plan the project", false}, {"Build the first feature", true}}
  tasks = append(tasks, Task{"Review the result", false})
  tasks[0].Done = true
  for _, task := range tasks {
    mark := " "; if task.Done { mark = "x" }
    fmt.Printf("[%s] %s\\n", mark, task.Title)
  }
}
''' : '''package main
import "fmt"
func calculate(a, b float64, op string) (float64, error) {
  switch op {
  case "+": return a+b, nil
  case "-": return a-b, nil
  case "*": return a*b, nil
  case "/": if b == 0 { return 0, fmt.Errorf("cannot divide by zero") }; return a/b, nil
  default: return 0, fmt.Errorf("unsupported operator")
  }
}
func main() { result, _ := calculate(12, 8, "+"); fmt.Println(result) }
''';
        break;
      case 'Rust':
        files[entry] = isTasks ? '''struct Task { title: String, done: bool }
fn main() {
  let mut tasks = vec![
    Task { title: "Plan the project".into(), done: false },
    Task { title: "Build the first feature".into(), done: true },
  ];
  tasks.push(Task { title: "Review the result".into(), done: false });
  tasks[0].done = true;
  for task in tasks { println!("[{}] {}", if task.done { "x" } else { " " }, task.title); }
}
''' : '''fn calculate(a: f64, b: f64, op: char) -> Result<f64, &'static str> {
  match op {
    '+' => Ok(a+b), '-' => Ok(a-b), '*' => Ok(a*b),
    '/' if b != 0.0 => Ok(a/b),
    '/' => Err("Cannot divide by zero"),
    _ => Err("Unsupported operator"),
  }
}
fn main() { println!("{:?}", calculate(12.0, 8.0, '+')); println!("{:?}", calculate(12.0, 4.0, '/')); }
''';
        break;
      case 'PHP':
        files[entry] = isTasks ? '''<?php
\$tasks = [
  ["title" => "Plan the project", "done" => false],
  ["title" => "Build the first feature", "done" => true],
];
\$tasks[] = ["title" => "Review the result", "done" => false];
\$tasks[0]["done"] = true;
foreach (\$tasks as \$task) echo "[" . (\$task["done"] ? "x" : " ") . "] " . \$task["title"] . PHP_EOL;
''' : '''<?php
function calculate(float \$a, float \$b, string \$op): float {
  switch (\$op) {
    case "+": return \$a + \$b;
    case "-": return \$a - \$b;
    case "*": return \$a * \$b;
    case "/": if (\$b == 0) throw new DivisionByZeroError(); return \$a / \$b;
    default: throw new InvalidArgumentException("Unsupported operator");
  }
}
echo calculate(12, 8, "+") . PHP_EOL;
echo calculate(12, 4, "/") . PHP_EOL;
''';
        break;
      case 'C#':
        files[entry] = isTasks ? '''var tasks = new List<(string Title, bool Done)> {
  ("Plan the project", false), ("Build the first feature", true)
};
tasks.Add(("Review the result", false));
tasks[0] = (tasks[0].Title, true);
foreach (var task in tasks) Console.WriteLine(\$"[{(task.Done ? "x" : " ")}] {task.Title}");
''' : '''static double Calculate(double a, double b, char op) => op switch {
  '+' => a+b, '-' => a-b, '*' => a*b,
  '/' when b != 0 => a/b,
  '/' => throw new DivideByZeroException(),
  _ => throw new ArgumentException("Unsupported operator"),
};
Console.WriteLine(Calculate(12, 8, '+'));
Console.WriteLine(Calculate(12, 4, '/'));
''';
        break;
      case 'Ruby':
        files[entry] = isTasks ? '''tasks = [
  { title: "Plan the project", done: false },
  { title: "Build the first feature", done: true }
]
tasks << { title: "Review the result", done: false }
tasks[0][:done] = true
tasks.each { |task| puts "[#{task[:done] ? 'x' : ' '}] #{task[:title]}" }
''' : '''def calculate(a, b, op)
  case op
  when "+" then a + b
  when "-" then a - b
  when "*" then a * b
  when "/" then raise ZeroDivisionError if b == 0; a.to_f / b
  else raise ArgumentError, "Unsupported operator"
  end
end
puts calculate(12, 8, "+")
puts calculate(12, 4, "/")
''';
        break;
      case 'PowerShell':
        files[entry] = isTasks ? '''\$tasks = @(
  [pscustomobject]@{ Title = 'Plan the project'; Done = \$false },
  [pscustomobject]@{ Title = 'Build the first feature'; Done = \$true }
)
\$tasks += [pscustomobject]@{ Title = 'Review the result'; Done = \$false }
\$tasks[0].Done = \$true
\$tasks | ForEach-Object {
  \$mark = if (\$_.Done) { 'x' } else { ' ' }
  Write-Output "[\$mark] \$(\$_.Title)"
}
''' : '''function Calculate([double]\$A, [double]\$B, [string]\$Operator) {
  switch (\$Operator) {
    '+' { return \$A + \$B }
    '-' { return \$A - \$B }
    '*' { return \$A * \$B }
    '/' { if (\$B -eq 0) { throw 'Cannot divide by zero' }; return \$A / \$B }
    default { throw 'Unsupported operator' }
  }
}
Calculate 12 8 '+'
Calculate 12 4 '/'
''';
        break;
      case 'Haskell':
        files[entry] = isTasks ? '''module Main where
data Task = Task String Bool
main :: IO ()
main = mapM_ printTask [Task "Plan the project" True, Task "Build the first feature" False]
printTask :: Task -> IO ()
printTask (Task title done) = putStrLn ((if done then "[x] " else "[ ] ") ++ title)
''' : '''module Main where
calculate :: Double -> Double -> Char -> Either String Double
calculate a b op = case op of
  '+' -> Right (a+b)
  '-' -> Right (a-b)
  '*' -> Right (a*b)
  '/' | b /= 0 -> Right (a/b)
      | otherwise -> Left "Cannot divide by zero"
  _ -> Left "Unsupported operator"
main :: IO ()
main = print (calculate 12 8 '+') >> print (calculate 12 4 '/')
''';
        break;
      case 'Julia':
        files[entry] = isTasks ? '''mutable struct Task
  title::String
  done::Bool
end
tasks = [Task("Plan the project", false), Task("Build the first feature", true)]
push!(tasks, Task("Review the result", false))
tasks[1].done = true
foreach(t -> println("[", t.done ? "x" : " ", "] ", t.title), tasks)
''' : '''function calculate(a, b, op)
  op == "+" && return a + b
  op == "-" && return a - b
  op == "*" && return a * b
  op == "/" && b != 0 && return a / b
  op == "/" && error("Cannot divide by zero")
  error("Unsupported operator")
end
println(calculate(12, 8, "+"))
println(calculate(12, 4, "/"))
''';
        break;
      case 'R':
        files[entry] = isTasks ? '''tasks <- data.frame(title=c("Plan the project","Build the first feature"), done=c(FALSE,TRUE))
tasks <- rbind(tasks, data.frame(title="Review the result", done=FALSE))
tasks\$done[1] <- TRUE
print(tasks)
''' : '''calculate <- function(a, b, operator) {
  if (operator == "+") return(a+b)
  if (operator == "-") return(a-b)
  if (operator == "*") return(a*b)
  if (operator == "/" && b != 0) return(a/b)
  if (operator == "/") stop("Cannot divide by zero")
  stop("Unsupported operator")
}
print(calculate(12, 8, "+"))
print(calculate(12, 4, "/"))
''';
        break;
      case 'Elixir':
        files[entry] = isTasks ? '''tasks = [
  %{title: "Plan the project", done: true},
  %{title: "Build the first feature", done: false},
  %{title: "Review the result", done: false}
]
Enum.each(tasks, fn task -> IO.puts("[#{if task.done, do: "x", else: " "}] #{task.title}") end)
''' : '''calculate = fn
  a, b, "+" -> {:ok, a+b}
  a, b, "-" -> {:ok, a-b}
  a, b, "*" -> {:ok, a*b}
  _a, 0, "/" -> {:error, "Cannot divide by zero"}
  a, b, "/" -> {:ok, a/b}
  _, _, _ -> {:error, "Unsupported operator"}
end
IO.inspect(calculate.(12, 8, "+"))
IO.inspect(calculate.(12, 4, "/"))
''';
        break;
      case 'Perl':
        files[entry] = isTasks ? '''use strict;
use warnings;
my @tasks = (
  { title => 'Plan the project', done => 1 },
  { title => 'Build the first feature', done => 0 },
  { title => 'Review the result', done => 0 },
);
for my \$task (@tasks) {
  print '[', (\$task->{done} ? 'x' : ' '), '] ', \$task->{title}, "\\n";
}
''' : '''use strict;
use warnings;
sub calculate {
  my (\$a, \$b, \$op) = @_;
  return \$a+\$b if \$op eq '+';
  return \$a-\$b if \$op eq '-';
  return \$a*\$b if \$op eq '*';
  die "Cannot divide by zero\\n" if \$op eq '/' && \$b == 0;
  return \$a/\$b if \$op eq '/';
  die "Unsupported operator\\n";
}
print calculate(12, 8, '+'), "\\n";
print calculate(12, 4, '/'), "\\n";
''';
        break;
      case 'Lua':
        files[entry] = isTasks ? '''local tasks = {
  { title = "Plan the project", done = true },
  { title = "Build the first feature", done = false },
  { title = "Review the result", done = false },
}
for _, task in ipairs(tasks) do
  print(string.format("[%s] %s", task.done and "x" or " ", task.title))
end
''' : '''local function calculate(a, b, op)
  if op == "+" then return a+b end
  if op == "-" then return a-b end
  if op == "*" then return a*b end
  if op == "/" then assert(b ~= 0, "Cannot divide by zero"); return a/b end
  error("Unsupported operator")
end
print(calculate(12, 8, "+"))
print(calculate(12, 4, "/"))
''';
        break;
      case 'Bash':
        files[entry] = isTasks ? '''#!/usr/bin/env bash
set -euo pipefail
printf '[x] Plan the project\\n[ ] Build the first feature\\n[ ] Review the result\\n'
''' : '''#!/usr/bin/env bash
set -euo pipefail
calculate() {
  awk -v a="\$1" -v op="\$2" -v b="\$3" 'BEGIN {
    if (op == "/" && b == 0) exit 1
    if (op == "+") print a+b
    else if (op == "-") print a-b
    else if (op == "*") print a*b
    else if (op == "/") print a/b
    else exit 2
  }'
}
calculate 12 + 8
calculate 12 / 4
''';
        break;
      case 'HTML':
      case 'CSS':
        files['index.html'] = isTasks ? '''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Task manager</title><link rel="stylesheet" href="style.css"></head>
<body><main class="app"><h1>Task manager</h1><form id="form"><input id="task" placeholder="Add a task" required><button>Add</button></form><ul id="list"></ul></main><script src="app.js"></script></body></html>
''' : '''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Calculator</title><link rel="stylesheet" href="style.css"></head>
<body><main class="app"><h1>Calculator</h1><input id="a" type="number" value="12"><select id="op"><option>+</option><option>-</option><option>*</option><option>/</option></select><input id="b" type="number" value="8"><button id="run">Calculate</button><output id="result">20</output></main><script src="app.js"></script></body></html>
''';
        files['style.css'] = '''body{margin:0;padding:24px;background:#f3f5fb;color:#172033;font:16px system-ui}.app{max-width:680px;margin:8vh auto;padding:28px;background:white;border-radius:18px;box-shadow:0 12px 40px #17203318}input,select,button{padding:12px;border:1px solid #cbd5e1;border-radius:10px;font:inherit}button{background:#4f46e5;color:white;border:0;cursor:pointer}form{display:flex;gap:8px}form input{flex:1}li{padding:10px;border-bottom:1px solid #e2e8f0}output{display:block;padding:16px;font-size:2rem}
''';
        files['app.js'] = isTasks ? '''const tasks = [];
const form = document.querySelector("#form");
const input = document.querySelector("#task");
const list = document.querySelector("#list");
function render() {
  list.replaceChildren();
  tasks.forEach((task, index) => {
    const item = document.createElement("li");
    const toggle = document.createElement("input");
    toggle.type = "checkbox"; toggle.checked = task.done;
    toggle.addEventListener("change", () => { task.done = toggle.checked; render(); });
    const label = document.createElement("span"); label.textContent = task.title;
    const remove = document.createElement("button"); remove.textContent = "Delete";
    remove.addEventListener("click", () => { tasks.splice(index, 1); render(); });
    item.append(toggle, label, remove); list.append(item);
  });
}
form.addEventListener("submit", event => {
  event.preventDefault(); tasks.push({title: input.value.trim(), done: false}); input.value = ""; render();
});
tasks.push({title:"Plan the project",done:false},{title:"Build the first feature",done:true}); render();
''' : '''document.querySelector("#run").addEventListener("click", () => {
  const a = Number(document.querySelector("#a").value);
  const b = Number(document.querySelector("#b").value);
  const op = document.querySelector("#op").value;
  const result = op === "+" ? a+b : op === "-" ? a-b : op === "*" ? a*b : b === 0 ? "Cannot divide by zero" : a/b;
  document.querySelector("#result").textContent = String(result);
});
''';
        if (_selectedLanguage == 'CSS') files[entry] = files['style.css']!;
        break;
      case 'JSON':
        files[entry] = isTasks
          ? '{"app":"Task manager","tasks":[{"title":"Plan the project","done":false},{"title":"Build the first feature","done":true}],"actions":["add","complete","delete"]}\n'
          : '{"app":"Calculator","operations":["+","-","*","/"],"sample":{"a":12,"b":8,"result":20}}\n';
        files['README_TEMPLATE.md'] = 'JSON data starter. Edit the records and connect them to your application.\n';
        break;
      case 'XML':
        files[entry] = isTasks
          ? '<?xml version="1.0" encoding="UTF-8"?>\n<taskManager><task done="false">Plan the project</task><task done="true">Build the first feature</task></taskManager>\n'
          : '<?xml version="1.0" encoding="UTF-8"?>\n<calculator><operation>+</operation><operation>-</operation><operation>*</operation><operation>/</operation><sample a="12" b="8" result="20"/></calculator>\n';
        files['README_TEMPLATE.md'] = 'XML structured-data starter. Edit its elements and connect it to an XML parser.\n';
        break;
      case 'YAML':
        files[entry] = isTasks
          ? 'app: task-manager\ntasks:\n  - title: Plan the project\n    done: false\n  - title: Build the first feature\n    done: true\nactions: [add, complete, delete]\n'
          : 'app: calculator\noperations: [+, -, "*", /]\nsample:\n  a: 12\n  b: 8\n  result: 20\n';
        files['README_TEMPLATE.md'] = 'YAML configuration starter. Keep indentation consistent and validate before loading.\n';
        break;
      case 'SQL':
        files[entry] = isTasks ? '''-- Task manager database
CREATE TABLE IF NOT EXISTS tasks (
  id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  is_done INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
INSERT INTO tasks(title, is_done) VALUES ('Plan the project', 0), ('Build the first feature', 1);
SELECT id, title FROM tasks WHERE is_done = 0 ORDER BY created_at;
UPDATE tasks SET is_done = 1 WHERE id = 1;
''' : '''-- Calculator examples using SQL expressions
SELECT 12 + 8 AS addition_result;
SELECT 12 - 8 AS subtraction_result;
SELECT 12 * 8 AS multiplication_result;
SELECT 12.0 / NULLIF(4, 0) AS division_result;
''';
        break;
      default:
        break;
    }
    files['TEMPLATE_GUIDE.md'] = isTasks
      ? '# Task manager starter\n\nEditable task list with add/complete examples. Change the sample tasks and extend the operations for your workflow.\n'
      : '# Calculator starter\n\nFour-operation calculator example. Extend it with input validation, history, and additional operations.\n';
  }

  String _yamlString(String value) {
    return jsonEncode(value);
  }

  String _tomlString(String value) {
    return jsonEncode(value);
  }

  String _dartString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _jsString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAll('\$', r'\$');
  }

  String _pythonString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _javaString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _kotlinString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAll('\$', r'\$');
  }

  String _swiftString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _cString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _cppString(String value) {
    return _cString(value);
  }

  String _goString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _rustString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
  }

  String _phpString(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAll('\$', r'\$');
  }

  String _shellString(String value) {
    return value.replaceAll("'", "'\\''");
  }

  String _sqlComment(String value) {
    return value
        .replaceAll('\n', ' ')
        .replaceAll('\r', ' ');
  }

  String _htmlEscape(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  String _jsonSafeCommand(String value) {
    return value.replaceAll('"', r'\"');
  }

  String _generateReadme() {
    final description = _descriptionController.text.trim();

    final packageInfo = _selectedLanguage == 'Java'
        ? '\n- Java package: `${_packageController.text.trim()}`\n'
        : '';

    return '''
# $_projectName

${description.isEmpty ? 'A new $_selectedLanguage project.' : description}

## Project information

- Language: $_selectedLanguage
- Version: ${_versionController.text.trim()}
- Entry file: $_actualEntryFile
$packageInfo
${_isFlutter ? '''
## Flutter note

This project includes its Flutter source and a locally generated Android platform
with Gradle wrapper files. The GitHub Actions workflow at
`.github/workflows/build-android.yml` verifies the Android files, analyzes, tests,
and builds a release APK.
''' : ''}

## Getting started

Open the project files in your preferred development environment.
''';
  }

  String _generateGitignore() {
    switch (_selectedLanguage) {
      case 'Flutter':
        return '''
.dart_tool/
.packages
.pub-cache/
.pub/
build/
.flutter-plugins
.flutter-plugins-dependencies
android/.gradle/
android/local.properties
''';
      case 'Dart':
        return '''
.dart_tool/
.packages
.pub-cache/
.pub/
build/
.flutter-plugins
.flutter-plugins-dependencies
''';

      case 'Python':
        return '''
__pycache__/
*.py[cod]
.venv/
venv/
.env
dist/
build/
''';

      case 'JavaScript':
      case 'TypeScript':
        return '''
node_modules/
dist/
.env
npm-debug.log*
''';

      case 'Java':
        return '''
*.class
build/
target/
.gradle/
.idea/
''';

      case 'Kotlin':
        return '''
*.class
build/
.gradle/
.idea/
''';

      case 'Go':
        return '''
/bin/
/vendor/
*.exe
*.test
''';

      case 'Rust':
        return '''
/target/
''';

      case 'PHP':
        return '''
/vendor/
/.env
''';
      case 'C#':
        return '''
bin/
obj/
.vs/
*.user
''';
      case 'Ruby':
        return '''
.bundle/
vendor/bundle/
*.gem
.env
''';

      default:
        return '''
.DS_Store
Thumbs.db
.env
''';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      height: (MediaQuery.of(context).size.height -
              MediaQuery.of(context).viewInsets.bottom -
              MediaQuery.of(context).viewPadding.top)
          .clamp(360.0, MediaQuery.of(context).size.height * 0.96)
          .toDouble(),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: colors.outlineVariant,
              borderRadius: BorderRadius.circular(20),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Row(
              children: [
                Bisho3DIcon(icon: Icons.create_new_folder_outlined, color: colors.primary, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'إنشاء مشروع جديد',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'اتبع الخطوات لإعداد مشروعك',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _isCreating || _isPickingLocation
                      ? null
                      : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          _buildProgress(colors),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 8,
              ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _errorMessage!,
                  style: TextStyle(
                    color: colors.onErrorContainer,
                  ),
                ),
              ),
            ),
          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildNameStep(),
                _buildLanguageStep(),
                _buildSettingsStep(),
                _buildSummaryStep(),
              ],
            ),
          ),
          _buildBottomBar(),
        ],
      ),
    );
  }

  Widget _buildProgress(ColorScheme colors) {
    const labels = [
      'الاسم',
      'اللغة',
      'الإعدادات',
      'الحفظ',
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: List.generate(labels.length, (index) {
          final active = index <= _currentStep;

          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 4,
                    decoration: BoxDecoration(
                      gradient: active
                          ? LinearGradient(
                              colors: [colors.primary, colors.secondary],
                              begin: Alignment.centerRight,
                              end: Alignment.centerLeft,
                            )
                          : null,
                      color: active ? null : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: active
                          ? [
                              BoxShadow(
                                color: colors.primary.withValues(alpha: .18),
                                blurRadius: 8,
                              ),
                            ]
                          : const [],
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    labels[index],
                    style: TextStyle(
                      fontSize: 11,
                      color: active
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildNameStep() {
    return _stepContent(
      title: 'ما اسم مشروعك؟',
      subtitle: 'أدخل اسمًا واضحًا للمشروع.',
      children: [
        _field(
          controller: _nameController,
          label: 'اسم المشروع',
          hint: 'My Awesome Project',
          icon: Icons.drive_file_rename_outline,
        ),
        const SizedBox(height: 14),
        _field(
          controller: _descriptionController,
          label: 'وصف المشروع (اختياري)',
          hint: 'اكتب وصفًا مختصرًا',
          icon: Icons.description_outlined,
          maxLines: 3,
        ),
      ],
    );
  }

  Widget _buildLanguageStep() {
    return _stepContent(
      title: 'اختر لغة المشروع',
      subtitle: 'ستظهر إعدادات خاصة باللغة التي تختارها.',
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final cardWidth = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _languages.map((language) {
                final selected = language == _selectedLanguage;
                return SizedBox(
                  width: cardWidth,
                  child: InkWell(
                    onTap: _isCreating || _isPickingLocation
                        ? null
                        : () => _selectLanguage(language),
                    borderRadius: BorderRadius.circular(15),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      constraints: const BoxConstraints(minHeight: 82),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                      decoration: BoxDecoration(
                        color: selected
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context).colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant,
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          LanguageBrandBadge(language: language, size: 34),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              language,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ),
                          if (selected)
                            Icon(
                              Icons.check_circle_rounded,
                              color: Theme.of(context).colorScheme.primary,
                              size: 18,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildSettingsStep() {
    return _stepContent(
      title: 'إعدادات $_selectedLanguage',
      subtitle: 'هذه القيم ستُستخدم عند إنشاء ملفات المشروع.',
      children: [
        Row(children: [
          LanguageBrandBadge(language: _selectedLanguage, size: 48),
          const SizedBox(width: 12),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_selectedLanguage,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              Text(LanguageIdentity.of(_selectedLanguage).family,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
            ],
          )),
        ]),
        const SizedBox(height: 14),
        Text('نوع المشروع', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'basic', label: Text('أساسي'), icon: Icon(Icons.bolt_outlined)),
            ButtonSegment(value: 'integrated', label: Text('متكامل'), icon: Icon(Icons.layers_outlined)),
          ],
          selected: {_projectMode},
          onSelectionChanged: (values) => setState(() => _projectMode = values.first),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _selectedTemplate,
          decoration: const InputDecoration(labelText: 'قالب المشروع', border: OutlineInputBorder()),
          items: _availableTemplates.map((value) => DropdownMenuItem(value: value, child: Text(_templateLabel(value)))).toList(),
          onChanged: (value) => setState(() {
            _selectedTemplate = value ?? 'basic';
            if (_selectedLanguage == 'Kotlin') {
              _entryController.text = _selectedTemplate == 'android'
                  ? _actualEntryFile : _defaultEntryFile;
            }
          }),
        ),
        const SizedBox(height: 20),
        Row(children: [
          Icon(Icons.folder_open_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text('ملفات المشروع', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 10),
        if (_selectedLanguage == 'Java')
          _infoCard(
            'سيتم إنشاء ملف البداية تلقائيًا وفق اسم الحزمة:\n'
            '$_actualEntryFile',
          )
        else
          _field(
            controller: _entryController,
            label: 'ملف البداية',
            hint: _defaultEntryFile,
            icon: Icons.insert_drive_file_outlined,
          ),
        const SizedBox(height: 18),
        Row(children: [
          Icon(Icons.tune_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text('إعدادات اللغة والإصدار', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 10),
        _field(
          controller: _versionController,
          label: 'إصدار المشروع',
          hint: '1.0.0',
          icon: Icons.tag,
        ),
        if (_selectedLanguage == 'Flutter' ||
            _selectedLanguage == 'Dart') ...[
          const SizedBox(height: 14),
          _field(
            controller: _sdkConstraintController,
            label: 'قيد إصدار Dart SDK',
            hint: '>=3.0.0 <4.0.0',
            icon: Icons.settings_ethernet,
          ),
        ],
        if (_selectedLanguage == 'Flutter') ...[
          const SizedBox(height: 14),
          _field(
            controller: _packageController,
            label: 'معرّف تطبيق Android (Application ID)',
            hint: 'com.example.my_app',
            icon: Icons.android,
          ),
          _infoCard(
            'سيتم إنشاء مجلد android وملفات Gradle وMainActivity وGradle Wrapper محليًا تلقائيًا عند إنشاء المشروع.',
          ),
        ],
        if (_selectedLanguage == 'Python') ...[
          const SizedBox(height: 14),
          _field(
            controller: _pythonVersionController,
            label: 'أقل إصدار Python مطلوب',
            hint: '3.11',
            icon: Icons.terminal,
          ),
        ],
        if (_selectedLanguage == 'JavaScript' ||
            _selectedLanguage == 'TypeScript') ...[
          const SizedBox(height: 14),
          _field(
            controller: _nodeVersionController,
            label: 'أقل إصدار Node.js مطلوب',
            hint: '20',
            icon: Icons.memory,
          ),
        ],
        if (_selectedLanguage == 'Go') ...[
          const SizedBox(height: 14),
          _field(
            controller: _goModuleController,
            label: 'Go module',
            hint: 'example.com/my_project',
            icon: Icons.account_tree_outlined,
          ),
        ],
        if (_selectedLanguage == 'Rust') ...[
          const SizedBox(height: 14),
          _field(
            controller: _rustEditionController,
            label: 'Rust edition',
            hint: '2021',
            icon: Icons.settings,
          ),
        ],
        if (_selectedLanguage == 'Java') ...[
          const SizedBox(height: 14),
          _field(
            controller: _packageController,
            label: 'اسم حزمة Java',
            hint: 'com.example.myapp',
            icon: Icons.inventory_2_outlined,
          ),
        ],
        if (_selectedLanguage == 'PHP') ...[
          const SizedBox(height: 14),
          _field(
            controller: _authorController,
            label: 'اسم الناشر',
            hint: 'your-vendor',
            icon: Icons.person_outline,
          ),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Icon(Icons.auto_awesome_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text('ملفات إضافية', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 8),
        _optionTile(
          title: 'إنشاء README.md',
          subtitle: 'ملف يشرح المشروع ومعلوماته.',
          value: _includeReadme,
          onChanged: (value) {
            setState(() => _includeReadme = value);
          },
        ),
        _optionTile(
          title: 'إنشاء .gitignore',
          subtitle: 'تجاهل الملفات غير المطلوبة في Git.',
          value: _includeGitignore,
          onChanged: (value) {
            setState(() => _includeGitignore = value);
          },
        ),
      ],
    );
  }

  Widget _buildSummaryStep() {
    final colors = Theme.of(context).colorScheme;
    return _stepContent(
      title: 'راجع مشروعك قبل الإنشاء',
      subtitle: 'تأكد من الإعدادات ومكان الحفظ. يمكنك الرجوع وتعديل أي اختيار.',
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                colors.primaryContainer.withValues(alpha: .72),
                colors.surfaceContainerLow,
              ],
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.primary.withValues(alpha: .35)),
          ),
          child: Row(
            children: [
              LanguageBrandBadge(language: _selectedLanguage, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_projectName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('$_selectedLanguage · ${_projectMode == 'integrated' ? 'متكامل' : 'أساسي'}',
                      style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11)),
                  ],
                ),
              ),
              Icon(Icons.check_circle_rounded, color: colors.primary, size: 24),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _summaryGroup(
          title: 'هوية المشروع',
          icon: Icons.badge_outlined,
          children: [
            _summaryRow('اسم المشروع', _projectName, Icons.drive_file_rename_outline),
            _summaryRow('اسم المجلد', _projectName, Icons.folder_outlined),
            _summaryRow('اللغة', _selectedLanguage, Icons.code_rounded),
            _summaryRow('نوع المشروع', _projectMode == 'integrated' ? 'متكامل' : 'أساسي', Icons.layers_outlined),
            _summaryRow('القالب', _templateLabel(_selectedTemplate), Icons.dashboard_customize_outlined),
            _summaryRow('ملف البداية', _actualEntryFile, Icons.play_circle_outline_rounded),
          ],
        ),
        const SizedBox(height: 10),
        _summaryGroup(
          title: 'ملفات وإعدادات إضافية',
          icon: Icons.tune_rounded,
          children: [
            _summaryRow('إصدار المشروع', _versionController.text.trim().isEmpty ? 'الافتراضي' : _versionController.text.trim(), Icons.tag_rounded),
            _summaryRow('README.md', _includeReadme ? 'سيتم إنشاؤه' : 'غير مفعّل', Icons.description_outlined,
              enabled: _includeReadme),
            _summaryRow('.gitignore', _includeGitignore ? 'سيتم إنشاؤه' : 'غير مفعّل', Icons.visibility_off_outlined,
              enabled: _includeGitignore),
          ],
        ),
        const SizedBox(height: 10),
        _summaryGroup(
          title: 'مكان الحفظ',
          icon: Icons.save_alt_rounded,
          children: [
            _summaryRow('المجلد الأب', _saveLocation?.name ?? 'سيُطلب منك اختيار المجلد التالي', Icons.folder_open_rounded),
          ],
        ),
        if (_isFlutter) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.tertiaryContainer.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: colors.tertiary.withValues(alpha: .35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, color: colors.tertiary),
                const SizedBox(width: 9),
                const Expanded(
                  child: Text(
                    'مشروع Flutter الناتج يحتوي ملفات المصدر والإعدادات الأساسية. ستحتاج إلى بيئة Flutter متوافقة لإكمال التهيئة والبناء.',
                    style: TextStyle(fontSize: 11, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _summaryGroup({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 17, color: colors.primary),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, IconData icon, {bool enabled = true}) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(icon, size: 15, color: enabled ? colors.onSurfaceVariant : colors.outline),
        const SizedBox(width: 8),
        SizedBox(
          width: 104,
          child: Text(label, style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant)),
        ),
        Expanded(
          child: Text(value,
            textAlign: TextAlign.end,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
              color: enabled ? colors.onSurface : colors.outline)),
        ),
      ]),
    );
  }

  Widget _stepContent({
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 7),
          Text(
            subtitle,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 22),
          ...children,
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    int maxLines = 1,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      enabled: !_isCreating && !_isPickingLocation,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  Widget _infoCard(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Theme.of(context).colorScheme.surfaceContainerHighest,
            Theme.of(context).colorScheme.surfaceContainerHigh]),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: .25)),
        boxShadow: [BoxShadow(color: Theme.of(context).colorScheme.primary.withValues(alpha: .12), blurRadius: 14, offset: const Offset(0, 5))],
      ),
      child: Text(
        text,
        style: const TextStyle(height: 1.6),
      ),
    );
  }

  Widget _optionTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: _isCreating || _isPickingLocation
          ? null
          : onChanged,
    );
  }

  Widget _buildBottomBar() {
    final busy = _isCreating || _isPickingLocation;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Row(
          children: [
            if (_currentStep > 0)
              OutlinedButton.icon(
                onPressed: busy ? null : _previousStep,
                icon: const Icon(Icons.arrow_back),
                label: const Text('السابق'),
              ),
            const Spacer(),
            FilledButton.icon(
              onPressed: busy
                  ? null
                  : _currentStep == 3
                      ? _chooseLocation
                      : _nextStep,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                      ),
                    )
                  : Icon(
                      _currentStep == 3
                          ? Icons.create_new_folder
                          : Icons.arrow_forward,
                    ),
              label: Text(
                _isCreating
                    ? 'جارٍ الإنشاء...'
                    : _isPickingLocation
                        ? 'جارٍ اختيار المكان...'
                        : _currentStep == 3
                            ? 'اختيار المكان وإنشاء'
                            : 'التالي',
              ),
            ),
          ],
        ),
      ),
    );
  }
}