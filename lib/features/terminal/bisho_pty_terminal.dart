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

class _BishoPtyTerminalState extends State<BishoPtyTerminal> {
  final Terminal _terminal = Terminal(maxLines: 5000);
  Pty? _pty;
  String? _sessionTempDir;
  StreamSubscription<String>? _outputSubscription;
  bool _starting = true;
  String? _failure;
  double _fontSize = 13;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (data) {
      final pty = _pty;
      if (pty != null) pty.write(Uint8List.fromList(utf8.encode(data)));
    };
    _terminal.onResize = (width, height, pixelWidth, pixelHeight) {
      _pty?.resize(height, width);
    };
    unawaited(_start());
  }

  Future<void> _shutdownPty() async {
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
        if (tempDir != null) await _terminalPtyChannel.invokeMethod<bool>('cleanupPty', {'sessionTempDir': tempDir});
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
      _outputSubscription = pty.output
          .transform(utf8.decoder)
          .listen(_terminal.write, onError: (Object error) {
        if (mounted) setState(() => _failure = 'انقطع تدفق الطرفية: $error');
      });
      unawaited(pty.exitCode.then((code) {
        if (mounted) {
          _terminal.write('\r\n\x1b[90m[انتهت جلسة Linux: exit $code]\x1b[0m\r\n');
          setState(() {});
        }
      }));
      if (mounted) setState(() => _starting = false);
    } catch (error) {
      final tempDir = _sessionTempDir;
      if (tempDir != null) {
        await _terminalPtyChannel.invokeMethod<bool>('cleanupPty', {'sessionTempDir': tempDir}).catchError((Object _) => false);
        _sessionTempDir = null;
      }
      if (mounted) setState(() {
        _failure = error.toString();
        _starting = false;
      });
    }
  }

  void _send(String value) {
    final pty = _pty;
    if (pty == null) return;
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
          onPressed: _pty == null ? null : () => _send(value),
          child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _outputSubscription?.cancel();
    unawaited(_shutdownPty());
    _terminal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF090D18),
      child: Column(
        children: [
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: const Color(0xFF111827),
            child: Row(children: [
              const Icon(Icons.terminal, color: Color(0xFF7DD3FC), size: 17),
              const SizedBox(width: 7),
              const Expanded(child: Text('Linux PTY · Alpine ARM64',
                style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
              IconButton(
                tooltip: 'تصغير الخط',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _fontSize = (_fontSize - 1).clamp(9, 24).toDouble()),
                icon: const Icon(Icons.remove, color: Colors.white70, size: 17),
              ),
              Text(_fontSize.toStringAsFixed(0), style: const TextStyle(color: Colors.white70, fontSize: 10)),
              IconButton(
                tooltip: 'تكبير الخط',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _fontSize = (_fontSize + 1).clamp(9, 24).toDouble()),
                icon: const Icon(Icons.add, color: Colors.white70, size: 17),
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
                      child: TerminalView(
                        _terminal,
                        theme: TerminalThemes.defaultTheme,
                        textStyle: TerminalStyle(fontSize: _fontSize, fontFamily: 'monospace'),
                        autofocus: true,
                        deleteDetection: true,
                        keyboardAppearance: Brightness.dark,
                      ),
                    ),
                    if (_starting)
                      const Center(child: CircularProgressIndicator()),
                  ]),
          ),
          Container(
            color: const Color(0xFF111827),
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
