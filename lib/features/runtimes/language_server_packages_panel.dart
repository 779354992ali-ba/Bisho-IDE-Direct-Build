import 'package:flutter/material.dart';

import '../../core/services/language_server_package_service.dart';

class LanguageServerPackagesPanel extends StatefulWidget {
  const LanguageServerPackagesPanel({super.key});

  @override
  State<LanguageServerPackagesPanel> createState() =>
      _LanguageServerPackagesPanelState();
}

class _LanguageServerPackagesPanelState
    extends State<LanguageServerPackagesPanel> {
  final LanguageServerPackageService _service = LanguageServerPackageService();
  final Map<String, bool> _installed = <String, bool>{};
  final Set<String> _available = <String>{};
  String? _busyId;
  bool _refreshing = false;
  String _status = 'خوادم IntelliSense اختيارية؛ لا يتم تنزيلها أو تشغيلها تلقائياً.';
  String? _progressMessage;
  int _received = 0;
  int _total = 0;

  static const _packages = <({
    String id,
    String name,
    String description,
    String runtime,
    IconData icon,
    Color color,
  })>[
    (
      id: 'pyright',
      name: 'Pyright',
      description: 'تحليل Python، الإكمال الذكي، الأنواع والتنقل بين التعريفات.',
      runtime: 'يتطلب Node.js',
      icon: Icons.psychology_alt_rounded,
      color: Color(0xFF38BDF8),
    ),
    (
      id: 'typescript-language-server',
      name: 'TypeScript Language Server',
      description: 'تحليل JavaScript وTypeScript والإكمال الذكي والتشخيص.',
      runtime: 'يتطلب Node.js',
      icon: Icons.code_rounded,
      color: Color(0xFFFACC15),
    ),
    (
      id: 'gopls',
      name: 'gopls',
      description: 'خادم Go الرسمي للتعريفات والمراجع والتنسيق والتشخيص.',
      runtime: 'يتطلب Go',
      icon: Icons.code_rounded,
      color: Color(0xFF22D3EE),
    ),
    (
      id: 'clangd',
      name: 'clangd',
      description: 'تحليل C وC++ والتنقل والإكمال والتشخيص.',
      runtime: 'يتطلب Clang',
      icon: Icons.memory_rounded,
      color: Color(0xFFA78BFA),
    ),
    (
      id: 'rust-analyzer',
      name: 'rust-analyzer',
      description: 'تحليل Rust والإكمال الذكي والتنقل وإعادة التسمية.',
      runtime: 'يتطلب Rust',
      icon: Icons.bolt_rounded,
      color: Color(0xFFFB923C),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing || _busyId != null) return;
    setState(() => _refreshing = true);
    try {
      try {
        final available = await _service.fetchAvailablePackageIds();
      if (!mounted) return;
      setState(() {
        _available
          ..clear()
          ..addAll(available);
        if (available.isEmpty) {
          _status = 'لا توجد حزم منشورة للتنزيل حالياً؛ لن يظهر زر تثبيت لحزمة غير متاحة.';
        } else {
          _status = 'تم تحديث فهرس الحزم: ${available.length} خادم/خوادم متاحة للتنزيل.';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _available.clear();
        _status = 'تعذر التحقق من فهرس الحزم المنشور: $error';
      });
    }
    for (final package in _packages) {
      try {
        final result = await _service.manage(package.id, 'verify');
        if (!mounted) return;
        setState(() => _installed[package.id] = result['success'] == true);
      } catch (_) {
        if (!mounted) return;
        setState(() => _installed[package.id] = false);
      }
    }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _perform(String packageId, String action) async {
    if (_busyId != null || _refreshing) return;
    if (action != 'verify' && action != 'remove' && !_available.contains(packageId)) {
      setState(() => _status = 'حزمة $packageId غير منشورة للتنزيل بعد.');
      return;
    }
    setState(() {
      _busyId = packageId;
      _status = action == 'verify'
          ? 'جارٍ التحقق من حزمة $packageId...'
          : 'جارٍ تجهيز حزمة $packageId بناءً على طلبك...';
      _progressMessage = null;
      _received = 0;
      _total = 0;
    });
    try {
      final result = await _service.manage(
        packageId,
        action,
        onProgress: (message, received, total) {
          if (!mounted) return;
          setState(() {
            _progressMessage = message;
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _installed[packageId] =
            action == 'remove' ? false : result['success'] == true;
        _status = result['message']?.toString() ??
            'اكتملت عملية $packageId بنجاح.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (action != 'remove') _installed[packageId] = false;
        _status = error.toString();
      });
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _confirmRemove(
    ({
      String id,
      String name,
      String description,
      String runtime,
      IconData icon,
      Color color,
    }) package,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إزالة خادم اللغة؟'),
        content: Text(
          'سيتم حذف ملفات ${package.name} الاختيارية وتحرير مساحتها. لن تُحذف بيئة اللغة المشتركة أو ملفات المشروع.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('إزالة'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _perform(package.id, 'remove');
    }
  }

  Future<void> _cancel() async {
    if (!_service.canCancel) return;
    await _service.cancel();
    if (mounted) {
      setState(() => _status = 'أُرسل طلب إلغاء تنزيل حزمة خادم اللغة.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _busyId != null || _refreshing;
    return Container(
      margin: const EdgeInsets.only(top: 18, bottom: 18),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFF1B2B48),
            Color(0xFF121D32),
            Color(0xFF0D1628),
          ],
        ),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: const Color(0x6638BDF8)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x3338BDF8),
            blurRadius: 22,
            offset: Offset(0, 8),
          ),
          BoxShadow(
            color: Color(0x99030812),
            blurRadius: 10,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 43,
                height: 43,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: <Color>[Color(0xFF67E8F9), Color(0xFF2563EB)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 11),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'خوادم IntelliSense',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'OPTIONAL LANGUAGE SERVERS',
                      style: TextStyle(
                        color: Color(0xFF7DD3FC),
                        fontSize: 8,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'تحديث حالة الخوادم',
                onPressed: active ? null : _refresh,
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: Color(0xFFBAE6FD),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'حزم مستقلة تُثبّت عند الطلب داخل محرك Alpine الحالي. يعمل خادم واحد فقط في الوقت نفسه، ويتوقف تلقائياً بعد الخمول لتقليل استهلاك الذاكرة.',
            style: TextStyle(
              color: Color(0xFFB8C7DD),
              fontSize: 10,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 13),
          for (final package in _packages) _packageCard(package, active),
          if (_progressMessage != null) ...<Widget>[
            const SizedBox(height: 9),
            Text(
              _progressMessage!,
              style: const TextStyle(
                color: Color(0xFFBAE6FD),
                fontSize: 10,
              ),
            ),
            if (_total > 0) ...<Widget>[
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: LinearProgressIndicator(
                  value: (_received / _total).clamp(0.0, 1.0).toDouble(),
                  minHeight: 5,
                  backgroundColor: const Color(0xFF0A1323),
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Color(0xFF38BDF8),
                  ),
                ),
              ),
            ],
          ],
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0B1424),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x3338BDF8)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFF7DD3FC),
                  size: 17,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _status,
                    style: const TextStyle(
                      color: Color(0xFFD1DCEB),
                      fontSize: 10,
                      height: 1.5,
                    ),
                  ),
                ),
                if (active && _service.canCancel)
                  TextButton(
                    onPressed: _cancel,
                    child: const Text(
                      'إلغاء التنزيل',
                      style: TextStyle(
                        color: Color(0xFFFDA4AF),
                        fontSize: 10,
                      ),
                    ),
                  )
                else if (active)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      'تثبيت آمن...',
                      style: TextStyle(
                        color: Color(0xFF6EE7B7),
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _packageCard(
    ({
      String id,
      String name,
      String description,
      String runtime,
      IconData icon,
      Color color,
    }) package,
    bool active,
  ) {
    final installed = _installed[package.id] == true;
    final isBusy = _busyId == package.id;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF101C30),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: installed
              ? const Color(0x7734D399)
              : package.color.withValues(alpha: .35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 39,
            height: 39,
            decoration: BoxDecoration(
              color: package.color.withValues(alpha: .13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(package.icon, color: package.color, size: 21),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  package.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  package.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFAEBED4),
                    fontSize: 9,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  package.runtime,
                  style: TextStyle(
                    color: package.color,
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 5),
          if (installed)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: 'التحقق من التثبيت',
                  onPressed: active ? null : () => _perform(package.id, 'verify'),
                  icon: const Icon(
                    Icons.verified_rounded,
                    color: Color(0xFF6EE7B7),
                    size: 20,
                  ),
                ),
                IconButton(
                  tooltip: 'إزالة وتحرير المساحة',
                  onPressed: active ? null : () => _confirmRemove(package),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: Color(0xFFFDA4AF),
                    size: 20,
                  ),
                ),
              ],
            )
          else
            FilledButton(
              onPressed: active || !_available.contains(package.id)
                  ? null
                  : () => _perform(package.id, 'install'),
              style: FilledButton.styleFrom(
                backgroundColor: package.color.withValues(alpha: .18),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                side: BorderSide(color: package.color.withValues(alpha: .6)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: isBusy
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      _available.contains(package.id) ? 'تثبيت' : 'غير منشور',
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800),
                    ),
            ),
        ],
      ),
    );
  }
}
