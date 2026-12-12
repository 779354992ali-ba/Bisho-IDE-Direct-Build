import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:xterm2/xterm.dart';
import 'package:xterm2/flutter.dart';

const MethodChannel _terminalPtyChannel = MethodChannel('com.bisho.ide/terminal_shell');

/// Interactive terminal backed by a real PTY. PRoot and the installed Alpine
/// rootfs remain the executable environment; this widget only owns the PTY.
class BishoPtyTerminal extends StatefulWidget {
  final String workspacePath;
  final String workingDirectory;
  final VoidCallback onClose;

  const BishoPtyTerminal({
    super.key,
    required this.workspacePath,
    required this.workingDirectory,
    required this.onClose,
  });

  @override
  State<BishoPtyTerminal> createState() => _BishoPtyTerminalState();
}

class _BishoPtyTerminalState extends State<BishoPtyTerminal> with WidgetsBindingObserver {
  final Terminal _terminal = Terminal(maxLines: 5000);
  final TerminalController _terminalController = TerminalController();
  Pty? _pty;
  String? _sessionTempDir;
  StreamSubscription<dynamic>? _outputSubscription;
  bool _starting = true;
  bool _sessionExited = false;
  String? _failure;
  double _fontSize = 13;
  String _themeName = 'Midnight';
  bool _resourcesDisposed = false;
  bool _backgroundKeepAliveHeld = false;
  final String _sessionId = '${DateTime.now().microsecondsSinceEpoch}-${identityHashCode(Object())}';
  final Map<int, Offset> _touchPoints = <int, Offset>{};
  double? _pinchStartDistance;
  double _pinchStartFontSize = 13;

  static const List<String> _snippets = [
    'pwd',
    'ls -la',
    'git status',
    'python3',
    'node',
    'apk info',
    'clear',
  ];

  TerminalTheme get _activeTheme {
    switch (_themeName) {
      case 'Dracula':
        return _makeTheme(
          background: const Color(0xFF282A36),
          foreground: const Color(0xFFF8F8F2),
          accent: const Color(0xFFBD93F9),
          red: const Color(0xFFFF5555),
          green: const Color(0xFF50FA7B),
          yellow: const Color(0xFFF1FA8C),
          blue: const Color(0xFF6272A4),
          cyan: const Color(0xFF8BE9FD),
        );
      case 'Nord':
        return _makeTheme(
          background: const Color(0xFF2E3440),
          foreground: const Color(0xFFECEFF4),
          accent: const Color(0xFF88C0D0),
          red: const Color(0xFFBF616A),
          green: const Color(0xFFA3BE8C),
          yellow: const Color(0xFFEBCB8B),
          blue: const Color(0xFF81A1C1),
          cyan: const Color(0xFF8FBCBB),
        );
      case 'Solarized':
        return _makeTheme(
          background: const Color(0xFF002B36),
          foreground: const Color(0xFFEEE8D5),
          accent: const Color(0xFF2AA198),
          red: const Color(0xFFDC322F),
          green: const Color(0xFF859900),
          yellow: const Color(0xFFB58900),
          blue: const Color(0xFF268BD2),
          cyan: const Color(0xFF2AA198),
        );
      default:
        return _makeTheme(
          background: const Color(0xFF090D18),
          foreground: const Color(0xFFE5E7EB),
          accent: const Color(0xFF7DD3FC),
          red: const Color(0xFFF87171),
          green: const Color(0xFF86EFAC),
          yellow: const Color(0xFFFDE68A),
          blue: const Color(0xFF60A5FA),
          cyan: const Color(0xFF67E8F9),
        );
    }
  }

  TerminalTheme _makeTheme({
    required Color background,
    required Color foreground,
    required Color accent,
    required Color red,
    required Color green,
    required Color yellow,
    required Color blue,
    required Color cyan,
  }) {
    final black = background;
    final white = foreground;
    return TerminalTheme(
      cursor: accent,
      selection: accent.withValues(alpha: 0.58),
      foreground: foreground,
      background: background,
      black: black,
      white: white,
      red: red,
      green: green,
      yellow: yellow,
      blue: blue,
      magenta: accent,
      cyan: cyan,
      brightBlack: const Color(0xFF64748B),
      brightRed: red,
      brightGreen: green,
      brightYellow: yellow,
      brightBlue: blue,
      brightMagenta: accent,
      brightCyan: cyan,
      brightWhite: Colors.white,
      searchHitBackground: yellow,
      searchHitBackgroundCurrent: accent,
      searchHitForeground: background,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _terminal.onOutput = (data) {
      final pty = _pty;
      if (pty != null) pty.write(Uint8List.fromList(utf8.encode(data)));
    };
    _terminal.onResize = (width, height, pixelWidth, pixelHeight) {
      _pty?.resize(height, width);
    };
    // OSC 52 clipboard writes require explicit approval. Clipboard reads from
    // terminal processes remain disabled to protect private clipboard content.
    _terminal.onClipboardStore = (name, value) {
      unawaited(_confirmClipboardWrite(value));
    };
    unawaited(_start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    final active = _pty != null && !_sessionExited;
    unawaited(_terminalPtyChannel.invokeMethod<bool>(
      'setTerminalKeepScreenOn', {'enabled': resumed && active},
    ).catchError((Object _) => false));
    unawaited(_setTerminalCpuAwake(!resumed && active));
  }

  void _handlePointerDown(PointerDownEvent event) {
    _touchPoints[event.pointer] = event.position;
    if (_touchPoints.length == 2) {
      final points = _touchPoints.values.toList(growable: false);
      _pinchStartDistance = (points[0] - points[1]).distance;
      _pinchStartFontSize = _fontSize;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_touchPoints.containsKey(event.pointer)) return;
    _touchPoints[event.pointer] = event.position;
    if (_touchPoints.length != 2 || _pinchStartDistance == null) return;
    final points = _touchPoints.values.toList(growable: false);
    final distance = (points[0] - points[1]).distance;
    final scale = distance / _pinchStartDistance!;
    final nextSize = (_pinchStartFontSize * scale).clamp(9.0, 24.0).toDouble();
    if ((nextSize - _fontSize).abs() >= 0.4 && mounted) {
      setState(() => _fontSize = nextSize);
    }
  }

  void _handlePointerUp(PointerEvent event) {
    _touchPoints.remove(event.pointer);
    if (_touchPoints.length < 2) _pinchStartDistance = null;
  }

  Future<void> _confirmClipboardWrite(String value) async {
    if (!mounted) return;
    final preview = value.length > 180 ? '${value.substring(0, 180)}…' : value;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('السماح بالنسخ إلى الحافظة؟'),
        content: SelectableText(preview),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('رفض')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('نسخ')),
        ],
      ),
    );
    if (approved == true) await Clipboard.setData(ClipboardData(text: value));
  }

  Future<void> _copySelection() async {
    final selection = _terminalController.selection;
    if (selection == null) {
      _showMessage('حدد النص أولاً بالضغط المطوّل.');
      return;
    }
    final text = _terminal.buffer.getText(selection);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    _terminalController.clearSelection();
    _showMessage('تم نسخ النص.');
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    if (!Terminal.isPasteSafe(text)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تأكيد اللصق'),
          content: const Text('يحتوي النص على أسطر أو محارف تحكم. قد يؤدي لصقه إلى تنفيذ أوامر متعددة. هل تريد المتابعة؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('لصق')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    _terminal.paste(text);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _setBackgroundKeepAlive(bool enabled) async {
    if (_resourcesDisposed && enabled) return;
    if (_backgroundKeepAliveHeld == enabled) return;
    final ok = await _terminalPtyChannel.invokeMethod<bool>(
      'setTerminalBackgroundKeepAlive',
      {'sessionId': _sessionId, 'enabled': enabled},
    ).catchError((Object _) => false);
    if (ok == true) {
      _backgroundKeepAliveHeld = enabled;
      if (enabled && _resourcesDisposed) await _setBackgroundKeepAlive(false);
    }
  }

  Future<void> _setTerminalCpuAwake(bool enabled) async {
    await _terminalPtyChannel.invokeMethod<bool>(
      'setTerminalCpuAwake', {'sessionId': _sessionId, 'enabled': enabled},
    ).catchError((Object _) => false);
  }

  Future<void> _shutdownPty() async {
    if (_resourcesDisposed) return;
    _resourcesDisposed = true;
    await _setTerminalCpuAwake(false);
    await _setBackgroundKeepAlive(false);
    await _terminalPtyChannel.invokeMethod<bool>(
      'setTerminalKeepScreenOn', {'enabled': false},
    ).catchError((Object _) => false);
    await _outputSubscription?.cancel();
    _outputSubscription = null;
    final pty = _pty;
    if (pty != null) {
      pty.kill();
      try {
        await pty.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        // Continue cleanup after the bounded wait; the OS reaps the killed child.
      }
      _pty = null;
    }
    final tempDir = _sessionTempDir;
    _sessionTempDir = null;
    if (tempDir != null) {
      await _terminalPtyChannel.invokeMethod<bool>(
        'cleanupPty',
        {'sessionTempDir': tempDir},
      ).catchError((Object _) => false);
    }
    _terminal.dispose();
    _terminalController.dispose();
  }

  Future<void> _start() async {
    try {
      final config = await _terminalPtyChannel.invokeMapMethod<String, dynamic>(
        'ptyConfig',
        {
          'workspacePath': widget.workspacePath,
          'workingDirectory': widget.workingDirectory,
        },
      );
      if (config == null || config['success'] != true) {
        throw StateError(config?['message']?.toString() ?? 'تعذر تجهيز بيئة PTY.');
      }
      _sessionTempDir = config['sessionTempDir']?.toString();
      if (!mounted) {
        final tempDir = _sessionTempDir;
        if (tempDir != null) {
          await _terminalPtyChannel.invokeMethod<bool>('cleanupPty', {'sessionTempDir': tempDir});
        }
        return;
      }
      final executable = config['executable']?.toString();
      final arguments = (config['arguments'] as List?)?.cast<String>();
      final environment = (config['environment'] as Map?)?.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
      if (executable == null || arguments == null || environment == null) {
        throw StateError('بيانات تشغيل PTY غير مكتملة.');
      }
      final pty = Pty.start(
        executable,
        arguments: arguments,
        environment: environment,
        rows: 28,
        columns: 90,
      );
      _pty = pty;
      await _setBackgroundKeepAlive(true);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_terminalPtyChannel.invokeMethod<bool>(
          'setTerminalKeepScreenOn', {'enabled': true},
        ).catchError((Object _) => false));
      }
      _outputSubscription = pty.output.listen((data) {
        final bytes = data is Uint8List ? data : Uint8List.fromList((data as List).cast<int>());
        _terminal.write(utf8.decode(bytes, allowMalformed: true));
      }, onError: (Object error) {
        if (mounted) setState(() => _failure = 'انقطع تدفق الطرفية: $error');
      });
      unawaited(pty.exitCode.then((code) {
        unawaited(_setTerminalCpuAwake(false));
        unawaited(_setBackgroundKeepAlive(false));
        unawaited(_terminalPtyChannel.invokeMethod<bool>(
          'setTerminalKeepScreenOn', {'enabled': false},
        ).catchError((Object _) => false));
        if (mounted) {
          setState(() => _sessionExited = true);
          _terminal.write('\r\n\x1b[90m[انتهت جلسة Linux: exit $code]\x1b[0m\r\n');
          setState(() {});
        }
      }));
      if (mounted) setState(() => _starting = false);
    } catch (error) {
      await _shutdownPty();
      if (mounted) setState(() {
        _failure = error.toString();
        _starting = false;
      });
    }
  }

  void _send(String value) {
    final pty = _pty;
    if (pty == null || _sessionExited) return;
    pty.write(Uint8List.fromList(utf8.encode(value)));
  }

  Widget _key(String label, String value, {double width = 42}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
      child: SizedBox(
        width: width,
        height: 34,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: const Color(0xFFBAE6FD),
            side: const BorderSide(color: Color(0xFF334155)),
            backgroundColor: const Color(0xFF151B2C),
            visualDensity: VisualDensity.compact,
          ),
          onPressed: _pty == null || _sessionExited ? null : () => _send(value),
          child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_shutdownPty());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _activeTheme.background,
      child: Column(
        children: [
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            color: _activeTheme.background,
            child: Row(children: [
              const Icon(Icons.terminal, color: Color(0xFF7DD3FC), size: 17),
              const SizedBox(width: 5),
              Expanded(child: Text(_sessionExited ? 'انتهت جلسة Linux · Alpine ARM64' : 'Linux PTY · Alpine ARM64',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _sessionExited ? const Color(0xFFFCA5A5) : Colors.white, fontSize: 10, fontWeight: FontWeight.w700))),
              IconButton(
                tooltip: 'نسخ المحدد',
                visualDensity: VisualDensity.compact,
                onPressed: _copySelection,
                icon: const Icon(Icons.copy, color: Colors.white70, size: 16),
              ),
              IconButton(
                tooltip: 'لصق',
                visualDensity: VisualDensity.compact,
                onPressed: _pasteClipboard,
                icon: const Icon(Icons.content_paste, color: Colors.white70, size: 16),
              ),
              PopupMenuButton<String>(
                tooltip: 'أمثلة واختصارات',
                icon: const Icon(Icons.bolt, color: Colors.white70, size: 18),
                onSelected: (value) => _terminal.textInput(value),
                itemBuilder: (context) => _snippets.map((value) => PopupMenuItem(
                  value: value,
                  child: Text(value, style: const TextStyle(fontFamily: 'monospace')),
                )).toList(),
              ),
              PopupMenuButton<String>(
                tooltip: 'مظهر الطرفية',
                icon: const Icon(Icons.palette_outlined, color: Colors.white70, size: 18),
                onSelected: (value) => setState(() => _themeName = value),
                itemBuilder: (context) => ['Midnight', 'Dracula', 'Nord', 'Solarized']
                    .map((value) => PopupMenuItem(value: value, child: Text(value)))
                    .toList(),
              ),
              IconButton(
                tooltip: 'تصغير الخط',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _fontSize = (_fontSize - 1).clamp(9, 24).toDouble()),
                icon: const Icon(Icons.remove, color: Colors.white70, size: 16),
              ),
              Text(_fontSize.toStringAsFixed(0), style: const TextStyle(color: Colors.white70, fontSize: 10)),
              IconButton(
                tooltip: 'تكبير الخط',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _fontSize = (_fontSize + 1).clamp(9, 24).toDouble()),
                icon: const Icon(Icons.add, color: Colors.white70, size: 16),
              ),
              IconButton(
                tooltip: 'إغلاق الطرفية التفاعلية',
                visualDensity: VisualDensity.compact,
                onPressed: widget.onClose,
                icon: const Icon(Icons.close, color: Colors.white70, size: 17),
              ),
            ]),
          ),
          Expanded(
            child: _failure != null
                ? Center(child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(_failure!, style: const TextStyle(color: Color(0xFFFCA5A5))),
                  ))
                : Stack(children: [
                    Positioned.fill(
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: _handlePointerDown,
                        onPointerMove: _handlePointerMove,
                        onPointerUp: _handlePointerUp,
                        onPointerCancel: _handlePointerUp,
                        child: TerminalView(
                        _terminal,
                        controller: _terminalController,
                        theme: _activeTheme,
                        textStyle: TerminalStyle(
                          fontSize: _fontSize,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w500,
                        ),
                        cursorType: TerminalCursorType.block,
                        alwaysShowCursor: true,
                        autofocus: true,
                        deleteDetection: true,
                        keyboardAppearance: Brightness.dark,
                        onSecondaryTapDown: (details, offset) async {
                          if (_terminalController.selection != null) {
                            await _copySelection();
                          } else {
                            await _pasteClipboard();
                          }
                        },
                      ),
                      ),
                    ),
                    if (_starting)
                      const Center(child: CircularProgressIndicator()),
                  ]),
          ),
          Container(
            color: _activeTheme.background,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _key('ESC', '\x1b'),
                _key('TAB', '\t'),
                _key('CTRL+C', '\x03', width: 58),
                _key('CTRL+D', '\x04', width: 58),
                _key('CTRL+Z', '\x1a', width: 58),
                _key('CTRL+L', '\x0c', width: 58),
                _key('↑', '\x1b[A'),
                _key('↓', '\x1b[B'),
                _key('←', '\x1b[D'),
                _key('→', '\x1b[C'),
                _key('/', '/'),
                _key('|', '|'),
                _key('~', '~'),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
