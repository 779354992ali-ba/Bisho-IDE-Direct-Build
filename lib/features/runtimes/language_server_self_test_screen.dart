import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/services/language_server_package_service.dart';
import '../../core/services/on_demand_language_server_client.dart';

/// Runs a read-only-to-user, disposable TypeScript LSP test workspace on this
/// Android device. It never installs, updates, or removes runtime packages.
class LanguageServerSelfTestScreen extends StatefulWidget {
  const LanguageServerSelfTestScreen({super.key});

  @override
  State<LanguageServerSelfTestScreen> createState() =>
      _LanguageServerSelfTestScreenState();
}

class _LanguageServerSelfTestScreenState
    extends State<LanguageServerSelfTestScreen> {
  static const _serverId = 'typescript-language-server';
  static const _runtimeChannel = MethodChannel('com.bisho.ide/language_runtimes');
  final _packageService = LanguageServerPackageService();
  final _client = OnDemandLanguageServerClient();
  final List<({String name, bool? passed, String detail})> _checks = [];
  bool _running = false;
  String _status = 'الفحص محلي على الهاتف ولا يغيّر حزم التشغيل.';
  String? _report;

  void _record(String name, bool passed, String detail) {
    if (!mounted) return;
    setState(() {
      _checks.add((name: name, passed: passed, detail: detail));
      _status = passed ? 'نجح: $name' : 'تعذر: $name';
    });
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _checks.clear();
      _report = null;
      _status = 'التحقق من حزمة خادم TypeScript المثبتة...';
    });

    Directory? workspace;
    StreamSubscription<Map<String, Object?>>? notifications;
    var diagnosticsSeen = false;
    try {
      // Verification only: no download/install/update/remove actions are called.
      final package = await _packageService.manage(_serverId, 'verify');
      _record('سلامة حزمة خادم اللغة', package['success'] == true,
          package['message']?.toString() ?? 'تم التحقق من الحزمة المثبتة.');
      if (package['success'] != true) {
        throw StateError('حزمة TypeScript غير مثبتة أو لم تجتز التحقق.');
      }

      final dependencies = await _runtimeChannel.invokeMapMethod<Object?, Object?>(
        'checkLanguageServerDependencies',
        const <String, Object?>{'packageId': _serverId},
      );
      final dependenciesReady = dependencies?['ready'] == true;
      _record('تبعيات Node.js', dependenciesReady,
          dependencies?['message']?.toString() ??
              (dependencies?['missing']?.toString() ?? 'فحص التبعيات'));
      if (!dependenciesReady) {
        throw StateError('تبعيات Node.js غير جاهزة؛ لم يتم تثبيت أي شيء تلقائياً.');
      }

      final support = await getApplicationSupportDirectory();
      workspace = Directory(
        '${support.path}/bisho-local-builds/bisho-lsp-self-test-${DateTime.now().microsecondsSinceEpoch}',
      );
      await Directory('${workspace.path}/src').create(recursive: true);
      final mathFile = File('${workspace.path}/src/math.ts');
      final mainFile = File('${workspace.path}/src/main.ts');
      await File('${workspace.path}/package.json').writeAsString(
        '{"private":true,"name":"bisho-lsp-self-test"}',
      );
      await File('${workspace.path}/tsconfig.json').writeAsString(
        '{"compilerOptions":{"strict":true,"target":"ES2020","module":"commonjs"},"include":["src/**/*.ts"]}',
      );
      await mathFile.writeAsString(
        'export function add(a:number,b:number){return a+b;}\n',
      );
      const source =
          "import { add } from './math';\n"
          'const result = ad;\n'
          'const invalid: number = "wrong";\n';
      await mainFile.writeAsString(source);

      final probe = await _client.probe(
        serverId: _serverId,
        workspacePath: workspace.path,
      );
      final available = probe['available'] == true;
      _record('تشغيل PRoot والتحقق من executable', available,
          probe['binary']?.toString() ?? probe['message']?.toString() ?? 'probe');
      if (!available) throw StateError('خادم TypeScript غير قابل للتشغيل داخل PRoot.');

      final mainUri = mainFile.uri.toString();
      final mathUri = mathFile.uri.toString();
      final diagnosticCompleter = Completer<Map<String, Object?>>();
      notifications = _client.notifications.listen((event) {
        if (event['method'] == 'textDocument/publishDiagnostics') {
          final params = event['params'];
          if (params is Map &&
              params['uri']?.toString() == mainUri &&
              !diagnosticCompleter.isCompleted) {
            final raw = params['diagnostics'];
            final containsExpectedTypeError = raw is List &&
                raw.any((item) => item is Map &&
                    item['message']?.toString().contains('string') == true);
            if (containsExpectedTypeError) {
              diagnosticCompleter.complete(params.cast<String, Object?>());
            }
          }
        }
      });

      await _client.start(
        serverId: _serverId,
        workspacePath: workspace.path,
      );
      _record('بدء خادم اللغة وتهيئة LSP', _client.isRunning,
          'تم إنشاء جلسة فعلية داخل PRoot.');
      await _client.didOpen(
        uri: mathUri,
        languageId: 'typescript',
        version: 1,
        text: await mathFile.readAsString(),
      );
      await _client.didOpen(
        uri: mainUri,
        languageId: 'typescript',
        version: 1,
        text: source,
      );

      final completion = await _client.completion(
        uri: mainUri,
        line: 1,
        character: 17,
      );
      final completionItems = completion['items'] ?? completion['value'];
      final completionPassed = completionItems is List && completionItems.isNotEmpty;
      _record('الإكمال الذكي', completionPassed,
          completionPassed ? '${(completionItems as List).length} اقتراحاً' : 'لم يرجع الخادم اقتراحات.');

      final definition = await _client.definition(
        uri: mainUri,
        line: 0,
        character: 9,
      );
      final definitionPassed = definition is Map
          ? definition.isNotEmpty
          : definition is List && definition.isNotEmpty;
      _record('الانتقال إلى التعريف', definitionPassed,
          definitionPassed ? 'أعاد الخادم موقع التعريف.' : 'لم يُعثر على تعريف.');

      final references = await _client.references(
        uri: mainUri,
        line: 0,
        character: 9,
      );
      final referenceLocations = references['value'];
      final referencesPassed = referenceLocations is List
          ? referenceLocations.isNotEmpty
          : references.isNotEmpty;
      _record('البحث عن المراجع', referencesPassed,
          referencesPassed ? 'أعاد الخادم مراجع الرمز.' : 'لم تُرجع المراجع.');

      final rename = await _client.rename(
        uri: mainUri,
        line: 0,
        character: 9,
        newName: 'sumValues',
      );
      final changes = rename['changes'];
      final documentChanges = rename['documentChanges'];
      final renamePassed = (changes is Map && changes.isNotEmpty) ||
          (documentChanges is List && documentChanges.isNotEmpty);
      _record('إعادة التسمية متعددة الملفات', renamePassed,
          renamePassed ? 'أعاد الخادم تعديلات WorkspaceEdit؛ لم تُطبّق على الملفات.' : 'لم يُرجع تعديلات.');

      final formatting = await _client.formatting(uri: mathUri);
      final formattingEdits = formatting['value'];
      final formatPassed = formattingEdits is List && formattingEdits.isNotEmpty;
      _record('تنسيق الكود', formatPassed,
          formatPassed ? '${formattingEdits.length} تعديل تنسيق' : 'لم يُرجع الخادم تعديلات تنسيق.');

      try {
        final diagnostics = await diagnosticCompleter.future.timeout(
          const Duration(seconds: 12),
        );
        final raw = diagnostics['diagnostics'];
        diagnosticsSeen = raw is List &&
            raw.any((item) => item is Map &&
                item['message']?.toString().contains('string') == true);
      } on TimeoutException {
        diagnosticsSeen = false;
      }
      _record('التشخيصات الحية', diagnosticsSeen,
          diagnosticsSeen ? 'تم رصد خطأ النوع المتعمد في الملف التجريبي.' : 'لم يصل تشخيص خطأ النوع المتوقع خلال المهلة.');
    } catch (error) {
      _record('إكمال الفحص', false, error.toString());
    } finally {
      await notifications?.cancel();
      await _client.stop();
      if (workspace != null && await workspace.exists()) {
        try {
          await workspace.delete(recursive: true);
        } catch (_) {
          _record('تنظيف مساحة الاختبار', false, 'تعذر حذف مجلد الاختبار المؤقت.');
        }
      }
      if (mounted) {
        final passed = _checks.where((item) => item.passed == true).length;
        final failed = _checks.length - passed;
        final report = <String>[
          'Bisho IDE — تقرير اختبار خادم اللغة على Android',
          'الخادم: $_serverId',
          'النتيجة: $passed ناجح / $failed غير ناجح',
          '',
          ..._checks.map((item) =>
              '${item.passed == true ? 'PASS' : 'FAIL'} | ${item.name} | ${item.detail}'),
        ].join('\n');
        setState(() {
          _report = report;
          _status = 'انتهى الفحص: $passed ناجح، $failed غير ناجح.';
          _running = false;
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(_client.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final passed = _checks.where((item) => item.passed == true).length;
    return Scaffold(
      appBar: AppBar(title: const Text('اختبار خوادم اللغة على الهاتف')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'ينفذ هذا الاختبار على جهاز Android نفسه باستخدام حزمة TypeScript المثبتة حالياً. '
                'لا ينزّل أو يحدّث أو يحذف PRoot أو أي Runtime Pack. تُنشأ ملفات مؤقتة ثم تُحذف.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _running ? null : _run,
            icon: _running
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow_rounded),
            label: Text(_running ? 'الفحص قيد التنفيذ...' : 'بدء الاختبار الفعلي'),
          ),
          const SizedBox(height: 12),
          Text(_status, style: Theme.of(context).textTheme.bodyMedium),
          if (_checks.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('$passed / ${_checks.length} اجتازت الفحص'),
            for (final check in _checks)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  check.passed == true ? Icons.check_circle : Icons.error_outline,
                  color: check.passed == true ? Colors.green : Colors.orange,
                ),
                title: Text(check.name),
                subtitle: Text(check.detail),
              ),
          ],
          if (_report != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: _report!)),
              icon: const Icon(Icons.copy),
              label: const Text('نسخ التقرير'),
            ),
            SelectableText(_report!),
          ],
        ],
      ),
    );
  }
}
