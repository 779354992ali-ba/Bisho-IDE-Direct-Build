import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'core/services/language_runtime_service.dart';

/// Runs the current editor buffer with the app's installed Alpine Python runtime.
class PythonRuntimePreviewScreen extends StatefulWidget {
  const PythonRuntimePreviewScreen({
    super.key,
    required this.fileName,
    required this.source,
    this.projectFiles,
    this.entrypoint,
  });

  final String fileName;
  final String source;
  final Map<String, Uint8List>? projectFiles;
  final String? entrypoint;

  @override
  State<PythonRuntimePreviewScreen> createState() =>
      _PythonRuntimePreviewScreenState();
}

class _PythonRuntimePreviewScreenState
    extends State<PythonRuntimePreviewScreen> {
  final LanguageRuntimeService _runtime = LanguageRuntimeService();
  bool _running = false;
  String _output = '';
  int? _exitCode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runCode());
  }

  Future<void> _runCode() async {
    if (_running) return;
    setState(() {
      _running = true;
      _output = '';
      _exitCode = null;
    });
    try {
      final result = await _runtime.executePython(widget.source);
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

  Future<void> _openWebPreview() async {
    if (_running) return;
    try {
      final projectFiles = widget.projectFiles;
      final entrypoint = widget.entrypoint;
      final result = projectFiles != null && entrypoint != null
          ? await _runtime.startPythonWebProject(
              files: projectFiles,
              entrypoint: entrypoint,
            )
          : await _runtime.startPythonWebApp(widget.source);
      if (!mounted) {
        await _runtime.stopPythonWebApp();
        return;
      }
      final url = result['url']?.toString();
      if (url == null || url.isEmpty) {
        throw const LanguageRuntimeException('لم يرجع خادم Python عنوان المعاينة.');
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PythonWebPreviewScreen(url: url, runtime: _runtime),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString()),
          duration: const Duration(seconds: 7),
        ),
      );
    }
  }

  Future<void> _copyOutput() async {
    if (_output.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _output));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ مخرجات Python')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final succeeded = _exitCode == 0;
    return Scaffold(
      backgroundColor: const Color(0xFF101318),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101B2D),
        foregroundColor: Colors.white,
        title: Text(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'معاينة تطبيق Python (مشروع متعدد الملفات)',
            onPressed: _running ? null : _openWebPreview,
            icon: const Icon(Icons.web_rounded, color: Color(0xFF38BDF8)),
          ),
          IconButton(
            tooltip: 'تشغيل Python مرة أخرى',
            onPressed: _running ? null : _runCode,
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: const Color(0xFF172235),
            child: const Row(
              children: [
                Icon(Icons.memory_rounded, color: Color(0xFF38BDF8), size: 18),
                SizedBox(width: 8),
                Text(
                  'تنفيذ محلي · Python 3 · Alpine ARM64',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 5,
            child: Container(
              width: double.infinity,
              color: const Color(0xFF101318),
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: SelectableText(
                  widget.source,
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
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            decoration: const BoxDecoration(
              color: Color(0xFF080D19),
              border: Border(top: BorderSide(color: Color(0xFF26374E))),
            ),
            child: Row(
              children: [
                const Icon(Icons.terminal_rounded, color: Color(0xFF38BDF8), size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'مخرجات التنفيذ',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ),
                if (_exitCode != null)
                  Text(
                    _exitCode == 0 ? 'Exit 0' : 'Exit $_exitCode',
                    style: TextStyle(
                      color: succeeded ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                      fontSize: 12,
                    ),
                  ),
                IconButton(
                  tooltip: 'نسخ المخرجات',
                  onPressed: _output.isEmpty ? null : _copyOutput,
                  icon: const Icon(Icons.copy_rounded, size: 18, color: Colors.white70),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Container(
              width: double.infinity,
              color: const Color(0xFF080D19),
              padding: const EdgeInsets.all(14),
              child: _running
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 10),
                          Text('جارٍ تشغيل ملف Python...', style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    )
                  : _output.isEmpty
                      ? const Text(
                          'لا توجد مخرجات.',
                          style: TextStyle(color: Colors.white54, fontFamily: 'monospace'),
                        )
                      : SingleChildScrollView(
                          child: SelectableText(
                            _output,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              color: succeeded ? const Color(0xFF86EFAC) : const Color(0xFFFCA5A5),
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.5,
                            ),
                          ),
                        ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _running ? null : _runCode,
        icon: Icon(_running ? Icons.hourglass_top_rounded : Icons.play_arrow_rounded),
        label: Text(_running ? 'قيد التشغيل' : 'تشغيل'),
      ),
    );
  }

}

/// Embedded WebView for a local Flask app started by the native Python runtime.
class PythonWebPreviewScreen extends StatefulWidget {
  const PythonWebPreviewScreen({
    super.key,
    required this.url,
    required this.runtime,
  });

  final String url;
  final LanguageRuntimeService runtime;

  @override
  State<PythonWebPreviewScreen> createState() => _PythonWebPreviewScreenState();
}

class _PythonWebPreviewScreenState extends State<PythonWebPreviewScreen> {
  late final WebViewController _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() { _loading = true; _error = null; });
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  void dispose() {
    widget.runtime.stopPythonWebApp();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101318),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101B2D),
        foregroundColor: Colors.white,
        title: const Text('معاينة واجهة Python'),
        actions: [
          IconButton(
            tooltip: 'تحديث الصفحة',
            onPressed: () => _controller.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'تعذر تحميل واجهة التطبيق:\n$_error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
