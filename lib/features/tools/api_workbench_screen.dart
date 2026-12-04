import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/ui/bisho_3d_components.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/api_request_utils.dart';

class ApiWorkbenchScreen extends StatefulWidget {
  const ApiWorkbenchScreen({super.key});
  @override
  State<ApiWorkbenchScreen> createState() => _ApiWorkbenchScreenState();
}

class _ApiWorkbenchScreenState extends State<ApiWorkbenchScreen> {
  static const _historyKey = 'bisho_api_workbench_history_v1';
  static const _methods = <String>['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD'];
  final _url = TextEditingController(text: 'https://jsonplaceholder.typicode.com/todos/1');
  final _headers = TextEditingController(text: '{\n  "Accept": "application/json"\n}');
  final _body = TextEditingController();
  String _method = 'GET';
  bool _busy = false;
  int? _statusCode;
  Duration? _elapsed;
  String _response = '';
  Map<String, String> _responseHeaders = {};
  String? _error;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() { super.initState(); _loadHistory(); }
  @override
  void dispose() { _url.dispose(); _headers.dispose(); _body.dispose(); super.dispose(); }

  Future<void> _loadHistory() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_historyKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final items = decoded.whereType<Map>().map((e) => <String, dynamic>{
        'method': e['method']?.toString() ?? 'GET',
        'url': e['url']?.toString() ?? '',
        'body': e['body']?.toString() ?? '',
      }).where((e) => e['url'].toString().isNotEmpty).toList();
      if (mounted) setState(() => _history = items);
    } catch (_) {}
  }

  Future<void> _rememberRequest() async {
    final item = <String, dynamic>{'method': _method, 'url': ApiRequestUtils.sanitizeHistoryUrl(_url.text), 'body': ApiRequestUtils.sanitizeHistoryBody(_body.text)};
    final next = <Map<String, dynamic>>[
      item,
      ..._history.where((e) => e['method'] != item['method'] || e['url'] != item['url']),
    ].take(20).toList();
    if (mounted) setState(() => _history = next);
    try {
      // Never persist headers; also redact URL credentials and JSON body secrets.
      await (await SharedPreferences.getInstance()).setString(_historyKey, jsonEncode(next));
    } catch (_) {}
  }

  void _restore(Map<String, dynamic> item) {
    setState(() {
      _method = _methods.contains(item['method']) ? item['method'] as String : 'GET';
      _url.text = item['url']?.toString() ?? '';
      _body.text = item['body']?.toString() ?? '';
      _response = ''; _error = null; _statusCode = null;
    });
  }

  Future<void> _send() async {
    if (_busy) return;
    http.Client? client;
    final watch = Stopwatch();
    try {
      final uri = ApiRequestUtils.parseUri(_url.text);
      final headers = ApiRequestUtils.parseHeaders(_headers.text);
      if (_method != 'GET' && _method != 'HEAD' && _body.text.isNotEmpty &&
          !headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
        headers['Content-Type'] = 'application/json; charset=utf-8';
      }
      setState(() { _busy = true; _error = null; _response = ''; _statusCode = null; _responseHeaders = {}; });
      client = http.Client();
      final request = http.Request(_method, uri)..headers.addAll(headers);
      if (_method != 'GET' && _method != 'HEAD') request.body = _body.text;
      watch.start();
      final stream = await client.send(request).timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(stream).timeout(const Duration(seconds: 30));
      watch.stop();
      final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _statusCode = response.statusCode;
        _elapsed = watch.elapsed;
        _response = ApiRequestUtils.formatBody(raw, contentType: response.headers['content-type']);
        _responseHeaders = response.headers;
      });
      await _rememberRequest();
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on TimeoutException {
      if (mounted) setState(() => _error = 'انتهت مهلة الطلب بعد 30 ثانية.');
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر تنفيذ الطلب: $e');
    } finally {
      watch.stop(); client?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ الاستجابة')));
  }

  Color _statusColor(int? code) {
    if (code == null) return Theme.of(context).colorScheme.onSurfaceVariant;
    if (code >= 200 && code < 300) return const Color(0xFF34D399);
    if (code >= 400) return const Color(0xFFFB7185);
    return const Color(0xFFFBBF24);
  }

  InputDecoration _decoration(String label) => InputDecoration(
    labelText: label, filled: true, fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
  );

  Widget _panel(String title, Widget child) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Theme.of(context).colorScheme.surfaceContainerHighest,
          Theme.of(context).colorScheme.surfaceContainerHigh]),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0x5538BDF8)),
      boxShadow: const [
        BoxShadow(color: Color(0x2238BDF8), blurRadius: 17, offset: Offset(0, 6)),
      ],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 9), child,
    ]),
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface, foregroundColor: Theme.of(context).colorScheme.onSurface,
        title: Row(children: [Bisho3DIcon(icon: Icons.api_rounded, color: const Color(0xFF38BDF8), size: 40),
          const SizedBox(width: 9), const Text('مختبر واجهات API')]),
      ),
      body: LayoutBuilder(builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth > 820
            ? (constraints.maxWidth - 780) / 2
            : constraints.maxWidth > 600 ? 24.0 : 12.0;
        return ListView(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 12),
          children: [
        _panel('إنشاء الطلب', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            SizedBox(width: 105, child: DropdownButtonFormField<String>(
              value: _method, decoration: _decoration('الطريقة'),
              items: _methods.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: _busy ? null : (v) { if (v != null) setState(() => _method = v); },
            )),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _url, enabled: !_busy,
              textDirection: TextDirection.ltr, keyboardType: TextInputType.url,
              decoration: _decoration('عنوان URL'))),
          ]),
          const SizedBox(height: 9),
          TextField(controller: _headers, enabled: !_busy, minLines: 3, maxLines: 5,
            textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: _decoration('الترويسات · JSON')),
          const SizedBox(height: 9),
          TextField(controller: _body, enabled: !_busy && _method != 'GET' && _method != 'HEAD',
            minLines: 4, maxLines: 8, textDirection: TextDirection.ltr,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: _decoration('جسم الطلب · JSON أو نص')),
          const SizedBox(height: 10),
          SizedBox(height: 46, child: FilledButton.icon(
            onPressed: _busy ? null : _send,
            icon: _busy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow_rounded),
            label: Text(_busy ? 'جارٍ إرسال الطلب…' : 'إرسال الطلب'))),
          const SizedBox(height: 6),
          const Text('يُحفظ سجل آمن: تُحذف ترويسات الطلب، وتُحجب رموز URL وحقول الأسرار في JSON، وتُستبعد الأجسام النصية غير JSON.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
        ])),
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 12),
          _panel('الطلبات الأخيرة', Column(children: _history.take(8).map((item) => ListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            leading: Text(item['method'].toString(), style: const TextStyle(color: Color(0xFF7DD3FC), fontWeight: FontWeight.w800)),
            title: Text(item['url'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 11)),
            onTap: () => _restore(item),
          )).toList())),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _panel('تعذر تنفيذ الطلب', Text(_error!, style: const TextStyle(color: Color(0xFFFB7185)))),
        ],
        if (_statusCode != null) ...[
          const SizedBox(height: 12),
          _panel('الاستجابة', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Text('HTTP $_statusCode', style: TextStyle(color: _statusColor(_statusCode), fontWeight: FontWeight.w900)),
              const SizedBox(width: 10),
              if (_elapsed != null) Text(_elapsed!.inMilliseconds.toString() + ' ms',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
              const Spacer(),
              IconButton(onPressed: () => _copy(_response), icon: const Icon(Icons.copy_rounded)),
            ]),
            Container(constraints: const BoxConstraints(minHeight: 110, maxHeight: 360),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(10)),
              child: SingleChildScrollView(child: SelectableText(
                _response.isEmpty ? '(استجابة فارغة)' : _response,
                textDirection: TextDirection.ltr,
                style: TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.5, color: Theme.of(context).colorScheme.onSurface)))),
            ExpansionTile(title: Text('ترويسات الاستجابة (' + _responseHeaders.length.toString() + ')'),
              children: _responseHeaders.entries.map((e) => ListTile(
                dense: true, title: Text(e.key, textDirection: TextDirection.ltr),
                subtitle: SelectableText(e.value, textDirection: TextDirection.ltr))).toList()),
          ])),
        ],
          ],
        );
      }),
    ),
  );
}
