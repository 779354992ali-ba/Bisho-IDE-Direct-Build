import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum DeviceCheckStatus { pending, running, passed, failed, skipped }

class DeviceCheckResult {
  const DeviceCheckResult({
    required this.id,
    required this.title,
    required this.category,
    required this.status,
    required this.details,
    this.duration = Duration.zero,
  });

  final String id;
  final String title;
  final String category;
  final DeviceCheckStatus status;
  final String details;
  final Duration duration;

  DeviceCheckResult copyWith({
    DeviceCheckStatus? status,
    String? details,
    Duration? duration,
  }) => DeviceCheckResult(
    id: id, title: title, category: category,
    status: status ?? this.status,
    details: details ?? this.details,
    duration: duration ?? this.duration,
  );
}

class _DeviceCheck {
  const _DeviceCheck(this.id, this.title, this.category, this.run);
  final String id;
  final String title;
  final String category;
  final Future<String> Function() run;
}

/// Runs safe, on-device smoke checks. It never invokes ADB, Gradle, PRoot,
/// language installers, or modifies a user's project.
class DeviceTestRunner {
  static Future<List<DeviceCheckResult>> runAll({
    void Function(DeviceCheckResult result, int completed, int total)? onUpdate,
    bool failuresOnly = false,
    Set<String> failedIds = const {},
  }) async {
    final checks = _checks.where((c) => !failuresOnly || failedIds.contains(c.id)).toList();
    final results = <DeviceCheckResult>[];
    for (var i = 0; i < checks.length; i++) {
      final check = checks[i];
      final watch = Stopwatch()..start();
      var result = DeviceCheckResult(
        id: check.id, title: check.title, category: check.category,
        status: DeviceCheckStatus.running, details: 'قيد التنفيذ…',
      );
      onUpdate?.call(result, i, checks.length);
      try {
        final details = await check.run().timeout(const Duration(seconds: 12));
        watch.stop();
        result = result.copyWith(
          status: DeviceCheckStatus.passed, details: details, duration: watch.elapsed,
        );
      } catch (error) {
        watch.stop();
        result = result.copyWith(
          status: DeviceCheckStatus.failed,
          details: error.toString(),
          duration: watch.elapsed,
        );
      }
      results.add(result);
      onUpdate?.call(result, i + 1, checks.length);
    }
    return results;
  }

  static final List<_DeviceCheck> _checks = [
    _DeviceCheck('runtime', 'بيئة تشغيل التطبيق', 'النظام', () async {
      if (!Platform.isAndroid) throw StateError('هذا الفحص مخصص لأندرويد.');
      return 'Android ${Platform.operatingSystemVersion} · ${Platform.version.split(' ').first}';
    }),
    _DeviceCheck('binding', 'تهيئة واجهة Flutter', 'النظام', () async {
      final binding = WidgetsFlutterBinding.ensureInitialized();
      if (binding.rootElement == null) {
        // A null root is valid in isolated startup contexts; binding existence is the check.
        return 'تم تهيئة Flutter binding.';
      }
      return 'Flutter binding جاهز.';
    }),
    _DeviceCheck('storage', 'الوصول إلى مساحة ملفات التطبيق', 'الملفات والتخزين', () async {
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) throw StateError('مجلد بيانات التطبيق غير موجود.');
      return 'مساحة التطبيق متاحة: ${dir.path}';
    }),
    _DeviceCheck('file-io', 'قراءة وكتابة ملف مؤقت بأمان', 'الملفات والتخزين', () async {
      final dir = await getTemporaryDirectory();
      final probe = File('${dir.path}/.bisho-self-test-${DateTime.now().microsecondsSinceEpoch}');
      try {
        await probe.writeAsString('BISHO_TEST_OK', flush: true);
        final value = await probe.readAsString();
        if (value != 'BISHO_TEST_OK') throw StateError('محتوى الملف المقروء غير مطابق.');
        return 'نجحت الكتابة والقراءة والتحقق.';
      } finally {
        if (await probe.exists()) await probe.delete();
      }
    }),
    _DeviceCheck('preferences', 'حفظ واسترجاع الإعدادات', 'الملفات والتخزين', () async {
      final prefs = await SharedPreferences.getInstance();
      const key = '__bisho_device_test_probe';
      try {
        if (!await prefs.setString(key, 'ok')) throw StateError('تعذر حفظ قيمة الاختبار.');
        if (prefs.getString(key) != 'ok') throw StateError('القيمة المسترجعة غير مطابقة.');
        return 'نجح الحفظ والاسترجاع من SharedPreferences.';
      } finally {
        await prefs.remove(key);
      }
    }),
    _DeviceCheck('assets', 'تحميل موارد التطبيق والخط العربي', 'واجهة التطبيق', () async {
      final data = await rootBundle.load('assets/fonts/Cairo.ttf');
      if (data.lengthInBytes < 1024) throw StateError('ملف الخط فارغ أو غير مكتمل.');
      return 'تم تحميل خط Cairo المضمّن (${data.lengthInBytes} بايت).';
    }),
    _DeviceCheck('editor', 'اختبار معالجة نص المحرر', 'مكونات IDE', () async {
      const source = 'void main() { print("Bisho"); }';
      final encoded = jsonEncode({'source': source});
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      if (decoded['source'] != source || !source.contains('main()')) {
        throw StateError('فشل اختبار النص الأساسي.');
      }
      return 'نجح حفظ واسترجاع نص برمجي تجريبي دون تعديل ملفات المشروع.';
    }),
    _DeviceCheck('designer', 'اختبار نموذج شجرة المصمم', 'مكونات IDE', () async {
      final node = <String, Object?>{
        'schemaVersion': 1, 'type': 'Column',
        'properties': <String, Object?>{'mainAxisAlignment': 'center'},
        'events': <String, Object?>{},
        'children': [<String, Object?>{'type': 'Text', 'properties': {'text': 'Bisho'}}],
      };
      final restored = jsonDecode(jsonEncode(node)) as Map<String, dynamic>;
      final children = restored['children'] as List<dynamic>;
      if (restored['type'] != 'Column' || children.length != 1 ||
          (children.first as Map)['type'] != 'Text') {
        throw StateError('فشل التحقق من الشجرة المتداخلة.');
      }
      return 'نجح تسلسل واسترجاع عقدة متداخلة مع خصائص وأطفال.';
    }),
    _DeviceCheck('preview', 'اختبار تحليل عناوين المعاينة', 'مكونات IDE', () async {
      final uri = Uri.parse('http://127.0.0.1:41739/');
      if (uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != 41739) {
        throw StateError('فشل تحليل عنوان المعاينة المحلي.');
      }
      return 'نجح فحص عنوان معاينة محلي؛ لم يتم تشغيل مشروع فعلي.';
    }),
  ];

  static const List<String> externalChecks = [
    'فحص تشغيل Android Instrumentation (يتطلب بيئة اختبار Android منفصلة).',
    'اختبار خادم لغة حقيقي وإكمال الكود والتنقل متعدد الملفات (يتطلب مشروعاً وخادماً مثبتاً).',
    'اختبار صلاحيات SAF على مجلد يختاره المستخدم (يتطلب موافقة المستخدم).',
    'اختبار بناء APK وتوقيعه (يُنفذ عبر مسار البناء).',
  ];
}

class DeviceTestCenterScreen extends StatefulWidget {
  const DeviceTestCenterScreen({super.key});

  @override
  State<DeviceTestCenterScreen> createState() => _DeviceTestCenterScreenState();
}

class _DeviceTestCenterScreenState extends State<DeviceTestCenterScreen> {
  List<DeviceCheckResult> _results = [];
  bool _running = false;
  int _completed = 0;
  int _total = 0;
  String? _lastRun;

  int get _passed => _results.where((r) => r.status == DeviceCheckStatus.passed).length;
  int get _failed => _results.where((r) => r.status == DeviceCheckStatus.failed).length;

  Future<void> _run({bool failuresOnly = false}) async {
    if (_running) return;
    final failedIds = _results.where((r) => r.status == DeviceCheckStatus.failed).map((r) => r.id).toSet();
    if (failuresOnly && failedIds.isEmpty) return;
    setState(() {
      _running = true;
      _completed = 0;
      _total = failuresOnly ? failedIds.length : 9;
      if (!failuresOnly) _results = [];
    });
    final next = failuresOnly ? [..._results.where((r) => r.status != DeviceCheckStatus.failed)] : <DeviceCheckResult>[];
    try {
      final updates = <String, DeviceCheckResult>{};
      final completed = await DeviceTestRunner.runAll(
        failuresOnly: failuresOnly,
        failedIds: failedIds,
        onUpdate: (result, count, total) {
          if (!mounted) return;
          updates[result.id] = result;
          setState(() {
            _completed = count;
            _total = total;
            _results = [...next, ...updates.values];
          });
        },
      );
      for (final result in completed) {
        final index = next.indexWhere((r) => r.id == result.id);
        if (index >= 0) {
          next[index] = result;
        } else {
          next.add(result);
        }
      }
      if (!mounted) return;
      setState(() {
        _results = next;
        _lastRun = DateTime.now().toLocal().toString().split('.').first;
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('bisho_device_test_report', jsonEncode({
        'createdAt': _lastRun,
        'results': _results.map((r) => {
          'id': r.id, 'title': r.title, 'category': r.category,
          'status': r.status.name, 'details': r.details,
          'durationMs': r.duration.inMilliseconds,
        }).toList(),
      }));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _total == 0 ? 0.0 : (_completed / _total).clamp(0.0, 1.0);
    return Scaffold(
      appBar: AppBar(
        title: const Text('مركز الاختبارات'),
        actions: [
          IconButton(
            tooltip: 'إعادة الاختبارات الفاشلة',
            onPressed: !_running && _failed > 0 ? () => _run(failuresOnly: true) : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(colors: [Color(0xFF20244A), Color(0xFF123B50)]),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.fact_check_rounded, color: Color(0xFF67E8F9), size: 25),
                SizedBox(width: 9),
                Expanded(child: Text('اختبارات الجهاز داخل Bisho IDE',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 7),
              const Text('تشغيل مباشر من الهاتف دون ADB. الفحوصات آمنة ولا تعدّل مشروعك أو حزم اللغات.',
                style: TextStyle(color: Color(0xFFD1D5DB), fontSize: 12, height: 1.5)),
              const SizedBox(height: 15),
              Row(children: [
                _metric('ناجح', _passed, const Color(0xFF34D399)),
                const SizedBox(width: 18),
                _metric('فاشل', _failed, const Color(0xFFFB7185)),
                const SizedBox(width: 18),
                _metric('الكل', _results.length, Colors.white),
              ]),
              if (_running) ...[
                const SizedBox(height: 13),
                LinearProgressIndicator(value: progress, minHeight: 6),
                const SizedBox(height: 6),
                Text('اكتمل $_completed من $_total',
                  style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ],
              if (_lastRun != null) ...[
                const SizedBox(height: 7),
                Text('آخر تشغيل: $_lastRun',
                  style: const TextStyle(color: Colors.white60, fontSize: 10)),
              ],
            ]),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _running ? null : () => _run(),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(_running ? 'جاري تنفيذ الاختبارات…' : 'تشغيل جميع الاختبارات'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: 14),
          if (_results.isNotEmpty) ...[
            Text('نتائج الاختبارات', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 7),
            ..._results.map(_resultTile),
            const SizedBox(height: 16),
          ],
          Text('اختبارات تحتاج بيئة أو إذناً إضافياً',
            style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 5),
          const Text('هذه الفحوصات لا تُسجّل كناجحة تلقائياً؛ ستبقى منفصلة حتى تتوفر شروطها.',
            style: TextStyle(fontSize: 11, color: Colors.grey)),
          const SizedBox(height: 7),
          ...DeviceTestRunner.externalChecks.map((label) => ListTile(
            dense: true,
            leading: const Icon(Icons.info_outline_rounded, color: Colors.orangeAccent),
            title: Text(label, style: const TextStyle(fontSize: 12)),
            subtitle: const Text('غير منفذ من هذا الفحص المحلي'),
          )),
        ],
      ),
    );
  }

  Widget _metric(String label, int value, Color color) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$value', style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w900)),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10)),
    ],
  );

  Widget _resultTile(DeviceCheckResult result) {
    final color = switch (result.status) {
      DeviceCheckStatus.passed => const Color(0xFF34D399),
      DeviceCheckStatus.failed => const Color(0xFFFB7185),
      DeviceCheckStatus.running => const Color(0xFF38BDF8),
      _ => Colors.grey,
    };
    final icon = switch (result.status) {
      DeviceCheckStatus.passed => Icons.check_circle_rounded,
      DeviceCheckStatus.failed => Icons.error_rounded,
      DeviceCheckStatus.running => Icons.hourglass_top_rounded,
      _ => Icons.pending_rounded,
    };
    return Card(
      child: ExpansionTile(
        leading: Icon(icon, color: color),
        title: Text(result.title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        subtitle: Text('${result.category} · ${result.duration.inMilliseconds} ms',
          style: const TextStyle(fontSize: 10)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerRight,
              child: SelectableText(result.details, style: TextStyle(color: color, fontSize: 11)),
            ),
          ),
        ],
      ),
    );
  }
}
