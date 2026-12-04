import 'package:flutter/material.dart';
import 'core/ui/bisho_3d_components.dart';
import 'package:flutter/services.dart';

import 'core/services/language_runtime_service.dart';
import 'features/runtimes/language_runtimes_screen.dart';

class LanguageRuntimePreviewScreen extends StatefulWidget {
  const LanguageRuntimePreviewScreen({
    super.key,
    required this.runtimeId,
    required this.fileName,
    required this.source,
  });

  final String runtimeId;
  final String fileName;
  final String source;

  @override
  State<LanguageRuntimePreviewScreen> createState() =>
      _LanguageRuntimePreviewScreenState();
}

class _LanguageRuntimePreviewScreenState
    extends State<LanguageRuntimePreviewScreen> {
  final LanguageRuntimeService _runtime = LanguageRuntimeService();
  bool _running = false;
  String _output = '';
  int? _exitCode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _output = '';
      _exitCode = null;
    });
    try {
      final result = await _runtime.executeRuntime(
        runtimeId: widget.runtimeId,
        source: widget.source,
        fileName: widget.fileName,
      );
      if (!mounted) return;
      setState(() {
        _output = result['output']?.toString() ?? '';
        _exitCode = (result['exitCode'] as num?)?.toInt() ?? -1;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _output = error.toString();
        _exitCode = -1;
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _openRuntimes() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const LanguageRuntimesScreen(),
    ));
    if (mounted) await _run();
  }

  @override
  Widget build(BuildContext context) {
    final succeeded = _exitCode == 0;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface,
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.fileName,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              Text('تشغيل محلي · \${widget.runtimeId.toUpperCase()} · ARM64',
                style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'محركات ومترجمات اللغات',
              onPressed: _running ? null : _openRuntimes,
              icon: const Icon(Icons.memory_rounded, color: Color(0xFF38BDF8)),
            ),
            IconButton(
              tooltip: 'إعادة التشغيل',
              onPressed: _running ? null : _run,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF181C32),
              child: Row(children: [
                Bisho3DIcon(icon: Icons.terminal_rounded, color: const Color(0xFF38BDF8), size: 40),
                const SizedBox(width: 8),
                const Expanded(child: Text('مخرجات تشغيل الملف',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12))),
                if (_running)
                  const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                if (_exitCode != null)
                  Text(_exitCode == 0 ? 'نجاح · Exit 0' : 'فشل · Exit $_exitCode',
                    style: TextStyle(
                      color: succeeded ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                      fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
            ),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                color: const Color(0xFF080D19),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _running ? 'جارٍ تشغيل الملف داخل محرك اللغة...' :
                        (_output.isEmpty ? 'لا توجد مخرجات.' : _output),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.55,
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(child: OutlinedButton.icon(
                    onPressed: () => Clipboard.setData(ClipboardData(text: _output)),
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('نسخ المخرجات'),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: FilledButton.icon(
                    onPressed: _running ? null : _run,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('تشغيل مجدداً'),
                  )),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
