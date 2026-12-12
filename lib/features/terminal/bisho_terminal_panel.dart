import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/ui/bisho_3d_components.dart';
import 'package:flutter/services.dart';
import 'package:saf/saf.dart';

import '../../core/services/saf_file_service.dart';
import 'terminal_command_parser.dart';
import 'bisho_pty_terminal.dart';

const MethodChannel _linuxShellChannel = MethodChannel('com.bisho.ide/terminal_shell');

/// A project-scoped command interpreter backed by Android Storage Access Framework.
/// It intentionally does not execute arbitrary operating-system processes.
/// Hosts up to four independent terminal sessions while keeping each
/// session's command history, working directory and output alive when switched.
class BishoTerminalPanel extends StatefulWidget {
  final SafFileService files;
  final String? projectUri;
  final String projectName;
  final Future<void> Function(SafDocumentFile file, String parentUri) onOpenFile;

  const BishoTerminalPanel({
    super.key,
    required this.files,
    required this.projectUri,
    required this.projectName,
    required this.onOpenFile,
  });

  @override
  State<BishoTerminalPanel> createState() => _BishoTerminalPanelState();
}

class _BishoTerminalPanelState extends State<BishoTerminalPanel> {
  final List<int> _sessions = [1];
  int _activeSession = 0;
  int _nextSessionId = 2;

  void _addSession() {
    if (_sessions.length >= 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الحد الأقصى أربع جلسات طرفية لتقليل استهلاك الذاكرة')),
      );
      return;
    }
    setState(() {
      _sessions.add(_nextSessionId++);
      _activeSession = _sessions.length - 1;
    });
  }

  void _closeSession(int index) {
    if (_sessions.length == 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يجب الاحتفاظ بجلسة طرفية واحدة على الأقل')),
      );
      return;
    }
    setState(() {
      _sessions.removeAt(index);
      if (_activeSession > index) {
        _activeSession--;
      } else if (_activeSession >= _sessions.length) {
        _activeSession = _sessions.length - 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF070812),
      child: Column(children: [
        Container(
          height: 42,
          decoration: const BoxDecoration(
            color: Color(0xFF0E1022),
            border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
          ),
          child: Row(children: [
            Expanded(
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _sessions.length,
                itemBuilder: (context, index) {
                  final selected = index == _activeSession;
                  final id = _sessions[index];
                  return InkWell(
                    onTap: () => setState(() => _activeSession = index),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 116, maxWidth: 150),
                      padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFF2B1C4F) : Colors.transparent,
                        border: Border(
                          bottom: BorderSide(
                            color: selected ? const Color(0xFF38BDF8) : Colors.transparent,
                            width: 2,
                          ),
                          right: const BorderSide(color: Color(0x14FFFFFF), width: .6),
                        ),
                      ),
                      child: Row(children: [
                        Icon(Icons.terminal_rounded, size: 15,
                          color: selected ? const Color(0xFF38BDF8) : Colors.white54),
                        const SizedBox(width: 6),
                        Expanded(child: Text('طرفية $id',
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11,
                            color: selected ? Colors.white : Colors.white60,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500))),
                        if (_sessions.length > 1)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(width: 26, height: 28),
                            tooltip: 'إغلاق الجلسة',
                            onPressed: () => _closeSession(index),
                            icon: const Icon(Icons.close_rounded, size: 14, color: Colors.white54),
                          ),
                      ]),
                    ),
                  );
                },
              ),
            ),
            IconButton(
              tooltip: _sessions.length >= 4 ? 'تم بلوغ حد الجلسات' : 'جلسة طرفية جديدة',
              visualDensity: VisualDensity.compact,
              onPressed: _sessions.length >= 4 ? null : _addSession,
              icon: const Icon(Icons.add_rounded, color: Color(0xFF38BDF8)),
            ),
            const SizedBox(width: 4),
          ]),
        ),
        Expanded(
          child: IndexedStack(
            index: _activeSession,
            children: _sessions.map((id) => _BishoTerminalSessionPanel(
              key: ValueKey('terminal-session-$id'),
              files: widget.files,
              projectUri: widget.projectUri,
              projectName: widget.projectName,
              onOpenFile: widget.onOpenFile,
            )).toList(),
          ),
        ),
      ]),
    );
  }
}

class _BishoTerminalSessionPanel extends StatefulWidget {
  final SafFileService files;
  final String? projectUri;
  final String projectName;
  final Future<void> Function(SafDocumentFile file, String parentUri) onOpenFile;

  const _BishoTerminalSessionPanel({
    super.key,
    required this.files,
    required this.projectUri,
    required this.projectName,
    required this.onOpenFile,
  });

  @override
  State<_BishoTerminalSessionPanel> createState() => _BishoTerminalSessionPanelState();
}

class _TerminalLine {
  final String text;
  final Color color;
  const _TerminalLine(this.text, this.color);
}

class _ResolvedPath {
  final SafDocumentFile item;
  final String parentUri;
  const _ResolvedPath(this.item, this.parentUri);
}

class _BishoTerminalSessionPanelState extends State<_BishoTerminalSessionPanel> {
  static const Color _green = Color(0xFF86EFAC);
  static const Color _cyan = Color(0xFFA78BFA);
  static const Color _red = Color(0xFFFCA5A5);
  static const Color _muted = Color(0xFF94A3B8);
  static const Color _yellow = Color(0xFFFDE68A);

  static const List<String> _commands = [
    'help', 'pwd', 'ls', 'cd', 'tree', 'cat', 'less', 'head', 'tail', 'grep',
    'find', 'wc', 'stat', 'mkdir', 'touch', 'echo', 'cp', 'mv', 'ln', 'rm',
    'sed', 'awk', 'sort', 'uniq', 'cut', 'tr', 'xargs', 'env', 'export',
    'which', 'id', 'uname', 'df', 'du', 'ps', 'top', 'git', 'bash', 'sh',
    'python3', 'node', 'npm', 'php', 'ruby', 'go', 'rustc', 'sqlite3',
    'apk', 'wget', 'curl', 'edit', 'open', 'sync', 'history', 'project', 'date',
    'whoami', 'clear',
  ];

  final TextEditingController _commandController = TextEditingController();
  final FocusNode _commandFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final List<_TerminalLine> _output = [];
  Timer? _outputFlushTimer;
  static const int _terminalOutputLimit = 1000;
  static const Duration _terminalOutputBatchInterval = Duration(milliseconds: 40);
  final List<String> _history = [];
  final List<String> _directoryNames = [];
  String? _currentUri;
  String? _workspacePath;
  String? _workspaceProjectUri;
  String _shellWorkingDirectory = '/workspace/project';
  bool _busy = false;
  bool _ptyMode = false;
  int _historyIndex = 0;

  @override
  void initState() {
    super.initState();
    _resetDirectory();
    _write('Bisho Linux Shell · PRoot / Alpine ARM64 · اكتب help', _cyan);
    _write('المجلد: ${widget.projectName}', _muted);
  }

  @override
  void didUpdateWidget(covariant _BishoTerminalSessionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectUri != widget.projectUri) {
      if (_workspacePath != null) {
        _write('تنبيه: جلسة Linux الحالية ما زالت مرتبطة بالمشروع السابق. نفّذ sync لمزامنته، ثم exit لإغلاق مساحة العمل قبل استخدام المشروع الجديد.', _yellow);
      } else {
        _resetDirectory();
        _shellWorkingDirectory = '/workspace/project';
        _write('تم تغيير المشروع إلى ${widget.projectName}.', _cyan);
      }
    }
  }

  void _resetDirectory() {
    _currentUri = widget.projectUri;
    _directoryNames.clear();
  }

  @override
  void dispose() {
    _outputFlushTimer?.cancel();
    // Stop only this terminal's active shell command. The staged workspace is
    // intentionally preserved so unsynced user edits are not silently deleted.
    if (_busy) {
      unawaited(
        _linuxShellChannel.invokeMethod<bool>('stopCommand').catchError(
          (Object _) => false,
        ),
      );
    }
    _commandController.dispose();
    _commandFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String get _path => _shellWorkingDirectory;

  void _scheduleOutputFlush() {
    if (_outputFlushTimer != null || !mounted) return;
    _outputFlushTimer = Timer(_terminalOutputBatchInterval, () {
      _outputFlushTimer = null;
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    });
  }

  void _write(String text, [Color color = Colors.white70]) {
    if (!mounted) return;
    _output.add(_TerminalLine(text, color));
    if (_output.length > _terminalOutputLimit) {
      _output.removeRange(0, _output.length - _terminalOutputLimit);
    }
    // Batch build output instead of rebuilding the terminal for every line.
    _scheduleOutputFlush();
  }

  Future<SafDocumentFile?> _child(String parentUri, String name) =>
      widget.files.findChild(parentUri: parentUri, name: name);

  Future<_ResolvedPath?> _resolveItem(String input) async {
    final rootUri = _workspaceProjectUri ?? widget.projectUri;
    if (rootUri == null) return null;

    final normalizedInput = input.replaceAll('\\', '/');
    final parts = normalizedInput.startsWith('/')
        ? <String>[]
        : List<String>.from(_directoryNames);
    for (final part in normalizedInput.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(part);
      }
    }

    var parentUri = rootUri;
    SafDocumentFile? current;
    for (var i = 0; i < parts.length; i++) {
      current = await _child(parentUri, parts[i]);
      if (current == null) return null;
      if (i < parts.length - 1) {
        if (!current.isDir) return null;
        parentUri = current.uri;
      }
    }
    if (current == null) {
      current = await widget.files.getItem(rootUri);
      if (current == null) return null;
      return _ResolvedPath(current, rootUri);
    }
    return _ResolvedPath(current, parentUri);
  }

  Future<_ResolvedPath?> _resolveParent(String input) async {
    final normalized = input.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    final parentPath = index < 0 ? '.' : normalized.substring(0, index);
    final name = index < 0 ? normalized : normalized.substring(index + 1);
    if (name.isEmpty || name == '.' || name == '..') {
      throw const FormatException('اسم الوجهة غير صالح.');
    }
    final parent = await _resolveItem(parentPath.isEmpty ? '/' : parentPath);
    if (parent == null || !parent.item.isDir) return null;
    return _ResolvedPath(
      // This placeholder is never used as the destination document.
      parent.item,
      parent.item.uri,
    );
  }

  Future<String?> _resolveDirectory(String input) async {
    final resolved = await _resolveItem(input);
    if (resolved == null || !resolved.item.isDir) return null;
    if (input.startsWith('/')) {
      _directoryNames.clear();
    }
    final normalizedInput = input.replaceAll('\\', '/');
    final parts = normalizedInput.startsWith('/')
        ? <String>[]
        : List<String>.from(_directoryNames);
    for (final part in normalizedInput.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(part);
      }
    }
    _directoryNames
      ..clear()
      ..addAll(parts);
    _currentUri = resolved.item.uri;
    return _currentUri;
  }

  Future<void> _list(String path, {bool all = false, bool long = false}) async {
    final resolved = await _resolveItem(path);
    if (resolved == null || !resolved.item.isDir) {
      _write('المجلد غير موجود: $path', _red);
      return;
    }
    final items = await widget.files.listDirectory(resolved.item.uri);
    items.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    if (items.isEmpty) {
      _write('(المجلد فارغ)', _muted);
      return;
    }
    for (final item in items) {
      if (!all && item.name.startsWith('.')) continue;
      _write(
        long
            ? '${item.isDir ? 'DIR ' : 'FILE'}  ${item.name}  ${item.uri}'
            : '${item.isDir ? '📁 ' : '📄 '}${item.name}${item.isDir ? '/' : ''}',
        item.isDir ? _cyan : Colors.white70,
      );
    }
  }

  Future<void> _tree(
    String uri,
    String prefix, {
    int depth = 0,
    int maxDepth = 6,
    int maxItems = 250,
    required List<int> count,
  }) async {
    if (depth >= maxDepth || count.first >= maxItems) {
      _write('$prefix… تم إيقاف العرض عند الحد الآمن', _muted);
      return;
    }
    final children = await widget.files.listDirectory(uri);
    children.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    for (var i = 0; i < children.length; i++) {
      if (count.first >= maxItems) break;
      if (i > 0 && i % 32 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return;
      }
      final item = children[i];
      count[0]++;
      final last = i == children.length - 1;
      _write(
        '$prefix${last ? '└── ' : '├── '}${item.name}${item.isDir ? '/' : ''}',
        item.isDir ? _cyan : Colors.white70,
      );
      if (item.isDir) {
        await _tree(
          item.uri,
          '$prefix${last ? '    ' : '│   '}',
          depth: depth + 1,
          maxDepth: maxDepth,
          maxItems: maxItems,
          count: count,
        );
      }
    }
  }

  Future<void> _walkFiles(
    String uri,
    String prefix,
    Future<void> Function(SafDocumentFile file, String relative) visit, {
    int depth = 0,
    List<int>? count,
  }) async {
    final tracker = count ?? [0];
    if (depth > 12 || tracker.first >= 1000) return;
    final children = await widget.files.listDirectory(uri);
    for (final item in children) {
      if (tracker.first >= 1000) return;
      if (tracker.first > 0 && tracker.first % 64 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return;
      }
      final relative = prefix.isEmpty ? item.name : '$prefix/${item.name}';
      tracker[0]++;
      if (item.isDir) {
        await _walkFiles(item.uri, relative, visit,
            depth: depth + 1, count: tracker);
      } else {
        await visit(item, relative);
      }
    }
  }

  Future<void> _printFile(String path, {int? first, int? last}) async {
    final resolved = await _resolveItem(path);
    if (resolved == null || resolved.item.isDir) {
      _write('الملف غير موجود: $path', _red);
      return;
    }
    final bytes = await widget.files.readFile(resolved.item.uri);
    if (first == null && last == null && bytes.length > 2 * 1024 * 1024) {
      throw const FormatException(
        'الملف أكبر من 2 MB. استخدم head أو tail لعرض جزء منه.',
      );
    }
    final content = utf8.decode(bytes, allowMalformed: true);
    final lines = const LineSplitter().convert(content);
    if (lines.isEmpty) {
      _write('(ملف فارغ)', _muted);
      return;
    }
    final selected = first != null
        ? lines.take(first)
        : last != null
            ? lines.skip(lines.length > last ? lines.length - last : 0)
            : lines;
    for (final line in selected) {
      _write(line);
    }
  }

  Future<void> _makeDirectory(String path, {bool parents = false}) async {
    final normalized = path.replaceAll('\\', '/');
    if (!parents) {
      final destination = await _resolveParent(normalized);
      if (destination == null) {
        throw const FormatException('المجلد الأب غير موجود.');
      }
      final name = normalized.split('/').last;
      final existing = await _child(destination.parentUri, name);
      if (existing != null) {
        throw FormatException('العنصر موجود بالفعل: $name');
      }
      await widget.files.createFolder(
        parentUri: destination.parentUri,
        folderName: name,
      );
      _write('تم إنشاء المجلد $path', _green);
      return;
    }

    // Resolve from project root so relative paths honor cwd and never escape it.
    final names = normalized.startsWith('/')
        ? <String>[]
        : List<String>.from(_directoryNames);
    for (final segment in normalized.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (names.isNotEmpty) names.removeLast();
      } else {
        names.add(segment);
      }
    }

    var uri = widget.projectUri!;
    for (final segment in names) {
      final existing = await _child(uri, segment);
      if (existing != null) {
        if (!existing.isDir) {
          throw StateError('$segment موجود كملف وليس مجلدًا.');
        }
        uri = existing.uri;
      } else {
        final created = await widget.files.createFolder(
          parentUri: uri,
          folderName: segment,
        );
        uri = created.uri;
      }
    }
    _write('تم إنشاء المسار $path', _green);
  }

  Future<void> _writeFile(String path, String content, {bool append = false}) async {
    final destination = await _resolveParent(path);
    if (destination == null) throw const FormatException('المجلد الأب غير موجود.');
    final name = path.replaceAll('\\', '/').split('/').last;
    final existing = await _child(destination.parentUri, name);
    if (existing != null && existing.isDir) {
      throw const FormatException('لا يمكن الكتابة فوق مجلد.');
    }
    if (existing != null && !append) {
      final ok = await _confirm(
        'تأكيد استبدال الملف',
        'الملف "$name" موجود بالفعل. سيتم استبدال محتواه بالكامل.',
      );
      if (!ok) {
        _write('تم إلغاء الكتابة.', _yellow);
        return;
      }
    }
    var bytes = Uint8List.fromList(utf8.encode(content));
    if (append && existing != null) {
      final previous = await widget.files.readFile(existing.uri);
      bytes = Uint8List.fromList([...previous, ...bytes]);
    }
    final saved = await widget.files.saveFile(
      parentUri: destination.parentUri,
      fileName: name,
      bytes: bytes,
      overwrite: true,
    );
    _write('${append ? 'تمت الإضافة إلى' : 'تم الحفظ:'} ${saved.name}', _green);
  }

  Future<void> _editFile(String path) async {
    final resolved = await _resolveItem(path);
    if (resolved == null || resolved.item.isDir) {
      throw FormatException('الملف غير موجود أو أنه مجلد: ${path}');
    }
    final bytes = await widget.files.readFile(resolved.item.uri);
    if (bytes.length > 1024 * 1024) {
      throw const FormatException('الملف أكبر من 1 MB. افتحه في محرر المشروع للملفات الكبيرة.');
    }
    final controller = TextEditingController(text: utf8.decode(bytes, allowMalformed: true));
    final savedText = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF101426),
        title: Row(children: [
          const Icon(Icons.edit_note_rounded, color: Color(0xFFA78BFA)),
          const SizedBox(width: 8),
          Expanded(child: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14))),
        ]),
        content: SizedBox(
          width: 720, height: 440,
          child: TextField(
            controller: controller, autofocus: true, expands: true,
            minLines: null, maxLines: null, keyboardType: TextInputType.multiline,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12, height: 1.5),
            decoration: InputDecoration(
              hintText: 'اكتب محتوى الملف هنا...',
              hintStyle: const TextStyle(color: _muted),
              filled: true, fillColor: const Color(0xFF080B16),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF303750))),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF303750))),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFA78BFA))),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton.icon(onPressed: () => Navigator.pop(dialogContext, controller.text), icon: const Icon(Icons.save_rounded, size: 17), label: const Text('حفظ التعديلات')),
        ],
      ),
    );
    controller.dispose();
    if (savedText == null) {
      _write('تم إلغاء تحرير ${path}.', _yellow);
      return;
    }
    await _writeFile(path, savedText);
  }
  Future<bool> _confirm(String title, String message) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
    return answer == true;
  }

  Future<void> _remove(List<String> args) async {
    final recursive = args.contains('-r') || args.contains('-rf') || args.contains('-R');
    final force = args.contains('-f') || args.contains('-rf');
    final targetNames = args.where((a) => !a.startsWith('-')).toList();
    final targetName = targetNames.isEmpty ? null : targetNames.first;
    if (targetName == null) throw const FormatException('استخدم: rm [-r] <مسار>');
    final resolved = await _resolveItem(targetName);
    if (resolved == null) {
      if (force) {
        _write('العنصر غير موجود؛ تم تجاهله.', _muted);
        return;
      }
      throw FormatException('العنصر غير موجود: $targetName');
    }
    if (widget.projectUri == resolved.item.uri) {
      throw const FormatException('لا يمكن حذف جذر المشروع من الطرفية.');
    }
    if (resolved.item.isDir) {
      final children = await widget.files.listDirectory(resolved.item.uri);
      if (children.isNotEmpty && !recursive) {
        throw const FormatException('المجلد غير فارغ. استخدم rm -r بعد التأكد.');
      }
      if (recursive) {
        final ok = await _confirm(
          'تأكيد الحذف',
          'سيتم حذف "${resolved.item.name}" وكل محتوياته نهائيًا. هل تريد المتابعة؟',
        );
        if (!ok) {
          _write('تم إلغاء الحذف.', _yellow);
          return;
        }
        await widget.files.deleteTree(resolved.item.uri);
      } else {
        await widget.files.deleteItem(resolved.item.uri);
      }
    } else {
      await widget.files.deleteItem(resolved.item.uri);
    }
    _write('تم حذف ${resolved.item.name}', _green);
  }

  Future<void> _copyFile(String source, String destination) async {
    final from = await _resolveItem(source);
    if (from == null || from.item.isDir) {
      throw const FormatException('المصدر غير موجود أو ليس ملفًا.');
    }
    final target = await _resolveItem(destination);
    String parentUri;
    String newName;
    if (target != null && target.item.isDir) {
      parentUri = target.item.uri;
      newName = from.item.name;
    } else {
      final parent = await _resolveParent(destination);
      if (parent == null) throw const FormatException('مجلد الوجهة غير موجود.');
      parentUri = parent.parentUri;
      newName = destination.replaceAll('\\', '/').split('/').last;
    }

    final existing = await _child(parentUri, newName);
    if (existing?.uri == from.item.uri) {
      throw const FormatException('المصدر والوجهة هما الملف نفسه.');
    }
    if (existing != null && existing.isDir) {
      throw const FormatException('لا يمكن استبدال مجلد بملف.');
    }
    if (existing != null) {
      final ok = await _confirm(
        'تأكيد استبدال الملف',
        'الملف \"$newName\" موجود بالفعل. هل تريد استبداله؟',
      );
      if (!ok) {
        _write('تم إلغاء النسخ.', _yellow);
        return;
      }
    }
    final bytes = await widget.files.readFile(from.item.uri);
    final saved = await widget.files.saveFile(
      parentUri: parentUri,
      fileName: newName,
      bytes: bytes,
      overwrite: existing != null,
    );
    _write('تم نسخ ${from.item.name} إلى ${saved.name}', _green);
  }

  Future<void> _grep(String pattern, String path) async {
    final resolved = await _resolveItem(path);
    if (resolved == null) {
      _write('المسار غير موجود: $path', _red);
      return;
    }
    var matches = 0;
    Future<void> inspect(SafDocumentFile file, String relative) async {
      if (matches >= 150) return;
      try {
        final text = utf8.decode(
          await widget.files.readFile(file.uri),
          allowMalformed: true,
        );
        final lines = const LineSplitter().convert(text);
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].contains(pattern)) {
            _write('$relative:${i + 1}: ${lines[i]}', _yellow);
            matches++;
            if (matches >= 150) break;
          }
        }
      } catch (_) {
        // Binary or unreadable files are skipped.
      }
    }

    if (resolved.item.isDir) {
      await _walkFiles(resolved.item.uri, '', inspect);
    } else {
      await inspect(resolved.item, resolved.item.name);
    }
    if (matches == 0) _write('لم يتم العثور على "$pattern".', _muted);
    if (matches >= 150) _write('تم إيقاف النتائج عند 150 تطابقًا.', _muted);
  }

  Future<void> _find(String name, String path) async {
    final resolved = await _resolveItem(path);
    if (resolved == null || !resolved.item.isDir) {
      _write('المجلد غير موجود: $path', _red);
      return;
    }
    var matches = 0;
    var scanned = 0;
    Future<void> inspect(SafDocumentFile file, String relative) async {
      scanned++;
      if (file.name.toLowerCase().contains(name.toLowerCase())) {
        _write(relative, file.isDir ? _cyan : Colors.white70);
        matches++;
      }
    }
    // Include folders as well as files.
    Future<void> visit(String uri, String prefix, int depth) async {
      if (depth > 12 || matches >= 150 || scanned >= 1000) return;
      final children = await widget.files.listDirectory(uri);
      for (final item in children) {
        if (matches >= 150 || scanned >= 1000) break;
        final relative = prefix.isEmpty ? item.name : '$prefix/${item.name}';
        await inspect(item, relative);
        if (item.isDir) await visit(item.uri, relative, depth + 1);
      }
    }
    await visit(resolved.item.uri, '', 0);
    if (matches == 0) _write('لم يتم العثور على "$name".', _muted);
    if (scanned >= 1000) _write('تم إيقاف البحث بعد فحص 1000 عنصر.', _muted);
  }

  Future<void> _ensureLinuxWorkspace() async {
    if (_workspacePath != null) return;
    final uri = widget.projectUri;
    if (uri == null || uri.isEmpty) {
      throw const FormatException('افتح مشروعًا أولاً لتشغيل Linux Shell داخله.');
    }
    _write('جارٍ تجهيز نسخة عمل Linux من المشروع (بما فيها .git)...', _yellow);
    final response = await _linuxShellChannel.invokeMapMethod<String, dynamic>(
      'prepareWorkspace',
      {'projectUri': uri, 'projectName': widget.projectName},
    );
    if (response == null || response['success'] != true) {
      throw StateError(response?['message']?.toString() ?? 'تعذر تجهيز مساحة Linux.');
    }
    final path = response['workspacePath']?.toString();
    if (path == null || path.isEmpty) throw StateError('لم تُرجع بيئة Linux مسار مساحة العمل.');
    _workspacePath = path;
    _workspaceProjectUri = uri;
    _shellWorkingDirectory = '/workspace/project';
    _write('Linux Alpine ARM64 جاهز داخل PRoot. المسار: /workspace/project', _green);
    _write('التعديلات تبقى في نسخة العمل حتى تنفّذ sync لمزامنتها إلى المشروع الأصلي.', _yellow);
  }

  Future<void> _runLinuxCommand(String command) async {
    await _ensureLinuxWorkspace();
    final response = await _linuxShellChannel.invokeMapMethod<String, dynamic>(
      'runCommand',
      {
        'command': command,
        'workspacePath': _workspacePath,
        'workingDirectory': _shellWorkingDirectory,
        'timeoutSeconds': 180,
      },
    );
    if (response == null || response['success'] != true) {
      throw StateError(response?['message']?.toString() ?? 'فشل تنفيذ أمر Linux.');
    }
    final output = response['output']?.toString() ?? '';
    if (output.isNotEmpty) {
      for (final line in output.split('\n')) {
        _write(line);
      }
    }
    final exitCode = response['exitCode'] as int? ?? -1;
    _shellWorkingDirectory = response['workingDirectory']?.toString() ?? _shellWorkingDirectory;
    if (exitCode != 0) _write('exit code: $exitCode', _red);
  }

  Future<bool> _syncLinuxWorkspace() async {
    if (_workspacePath == null || _workspaceProjectUri == null) {
      _write('لا توجد مساحة Linux لمزامنتها. نفّذ أمرًا أولاً.', _yellow);
      return false;
    }
    final confirmed = await _confirm(
      'مزامنة تغييرات Linux',
      'سيتم نسخ الملفات الجديدة والمعدلة إلى المشروع الأصلي، وحذف الملفات التي حذفتها من نسخة Linux. هل تريد المتابعة؟',
    );
    if (!confirmed) return false;
    final response = await _linuxShellChannel.invokeMapMethod<String, dynamic>(
      'syncWorkspace',
      {'workspacePath': _workspacePath, 'projectUri': _workspaceProjectUri},
    );
    if (response == null || response['success'] != true) {
      throw StateError(response?['message']?.toString() ?? 'فشلت مزامنة المشروع.');
    }
    _write('اكتملت مزامنة التغييرات إلى المشروع الأصلي. الملفات المراجعة: ${response['files'] ?? 0}', _green);
    return true;
  }

  Future<void> _execute(String raw) async {
    final command = raw.trim();
    if (command.isEmpty || _busy) return;
    _commandController.clear();
    _history.add(command);
    if (_history.length > 200) _history.removeAt(0);
    _historyIndex = _history.length;
    _write('linux:${_shellWorkingDirectory}\$ $command', _green);

    final firstToken = RegExp(r'^(\S+)').firstMatch(command)?.group(1)?.toLowerCase() ?? '';
    if (firstToken == 'clear' || firstToken == 'cls') {
      setState(_output.clear);
      return;
    }

    setState(() => _busy = true);
    try {
      if (firstToken == 'help') {
        _write('Bisho Linux Shell — أوامر Linux حقيقية عبر PRoot / Alpine ARM64', _cyan);
        _write('الملفات: ls, cat, head, tail, touch, mkdir, cp, mv, rm');
        _write('البحث والنصوص: grep, find, sed, awk, sort, uniq, cut, tr, xargs, wc');
        _write('النظام: pwd, cd, env, export**, which, id, uname, df, du, ps');
        _write('التطوير: sh وBusyBox أساسًا؛ bash وgit وpython3 وnode وphp وruby وgo وrustc وsqlite3 عند توفر حزمها.');
        _write('ملاحظة: Flutter وAndroid SDK يبقيان في محرك البناء المنفصل؛ استخدم أداة البناء في Bisho لهما.');
        _write('الشبكة: wget, curl, git clone/fetch/pull, npm install عند توفر الأدوات والاتصال.');
        _write('حزم Alpine تُدار من مدير المحركات في Bisho؛ shell يعمل كمستخدم تطبيق غير root لحماية النظام والمحركات.');
        _write('قد تحتاج بعض الأدوات تثبيت حزم Alpine؛ export والـ aliases لا تستمر بين الأوامر. روابط Linux الرمزية لا تُزامن إلى SAF حاليًا.');
        _write('المزامنة: sync — يطبق تغييرات نسخة Linux على المشروع الأصلي بعد تأكيدك.', _yellow);
        _write('الحدود: أمر shell جديد لكل سطر؛ cwd محفوظ، لكن export/alias لا يستمران. المهلة 180 ثانية، والخرج 200 KB.', _muted);
        _write('نسخة المشروع المرحلية محدودة بـ 20,000 ملف و1 GB؛ استخدم sync بعد التعديلات.', _muted);
        return;
      }
      if (firstToken == 'sync') {
        await _syncLinuxWorkspace();
        return;
      }
      if (firstToken == 'history') {
        for (var i = 0; i < _history.length; i++) {
          _write('${i + 1}  ${_history[i]}', _muted);
        }
        return;
      }
      if (firstToken == 'project') {
        _write(widget.projectName, _cyan);
        _write('SAF URI: ${_workspaceProjectUri ?? widget.projectUri}', _muted);
        return;
      }
      if (firstToken == 'edit' || firstToken == 'open') {
        final args = parseBishoTerminalCommand(command);
        if (args.length < 2) throw FormatException('استخدم: $firstToken <مسار-الملف>');
        if (_workspacePath != null) {
          final synced = await _syncLinuxWorkspace();
          if (!synced) return;
        }
        var projectPath = args[1].replaceAll('\\', '/');
        if (projectPath == '/workspace/project') {
          projectPath = '/';
        } else if (projectPath.startsWith('/workspace/project/')) {
          projectPath = projectPath.substring('/workspace/project/'.length);
        } else if (!projectPath.startsWith('/')) {
          final cwd = _shellWorkingDirectory;
          if (cwd == '/workspace/project') {
            // Keep the project-relative path unchanged.
          } else if (cwd.startsWith('/workspace/project/')) {
            projectPath = '${cwd.substring('/workspace/project/'.length)}/$projectPath';
          }
        }
        final file = await _resolveItem(projectPath);
        if (file == null || file.item.isDir) {
          _write('الملف غير موجود في المشروع الأصلي: $projectPath', _red);
        } else if (firstToken == 'edit') {
          await _editFile(projectPath);
        } else {
          await widget.onOpenFile(file.item, file.parentUri);
          _write('تم فتح ${file.item.name} في محرر Bisho.', _green);
        }
        if (_workspacePath != null) {
          await _linuxShellChannel.invokeMethod('releaseWorkspace', {'workspacePath': _workspacePath});
          _workspacePath = null;
          _workspaceProjectUri = null;
          _shellWorkingDirectory = '/workspace/project';
          _resetDirectory();
        }
        return;
      }
      if (firstToken == 'exit') {
        if (_workspacePath != null) {
          final confirmed = await _confirm(
            'إغلاق جلسة Linux',
            'أي تغييرات لم تتم مزامنتها ستُفقد. نفّذ sync أولاً إذا أردت الاحتفاظ بها. هل تريد إغلاق مساحة العمل؟',
          );
          if (!confirmed) return;
          await _linuxShellChannel.invokeMethod('releaseWorkspace', {'workspacePath': _workspacePath});
          _workspacePath = null;
          _workspaceProjectUri = null;
          _resetDirectory();
        }
        _shellWorkingDirectory = '/workspace/project';
        _write('أُغلقت جلسة Linux. سيُجهّز المشروع الحالي عند تنفيذ الأمر التالي.', _cyan);
        return;
      }
      await _runLinuxCommand(command);
    } catch (error) {
      _write('خطأ: $error', _red);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _historyMove(int direction) {
    if (_history.isEmpty) return;
    _historyIndex = (_historyIndex + direction).clamp(0, _history.length).toInt();
    _commandController.text =
        _historyIndex == _history.length ? '' : _history[_historyIndex];
    _commandController.selection = TextSelection.collapsed(
      offset: _commandController.text.length,
    );
  }

  String _commonPrefix(List<String> values) {
    if (values.isEmpty) return '';
    var prefix = values.first;
    for (final value in values.skip(1)) {
      var i = 0;
      while (i < prefix.length && i < value.length && prefix[i] == value[i]) {
        i++;
      }
      prefix = prefix.substring(0, i);
    }
    return prefix;
  }

  /// Tab-completion for touch keyboards: completes command names for the
  /// first token and file/folder names of the current directory afterwards.
  Future<void> _complete() async {
    if (_busy) return;
    final text = _commandController.text;
    final lastSpace = text.lastIndexOf(' ');
    final head = lastSpace < 0 ? '' : text.substring(0, lastSpace + 1);
    final token = lastSpace < 0 ? text : text.substring(lastSpace + 1);

    List<String> candidates;
    if (lastSpace < 0) {
      candidates = _commands.where((c) => c.startsWith(token)).toList();
    } else {
      final uri = _currentUri;
      if (uri == null) return;
      try {
        final children = await widget.files.listDirectory(uri);
        candidates = children
            .where((item) => !item.name.contains(' ') && item.name.startsWith(token))
            .map((item) => item.isDir ? '${item.name}/' : item.name)
            .toList();
      } catch (_) {
        return;
      }
    }
    if (!mounted || candidates.isEmpty) return;

    final completed = candidates.length == 1
        ? candidates.first
        : _commonPrefix(candidates);
    if (completed.length > token.length) {
      _commandController.text = '$head$completed';
      _commandController.selection = TextSelection.collapsed(
        offset: _commandController.text.length,
      );
    }
    if (candidates.length > 1) {
      _write(candidates.take(40).join('   '), _muted);
    }
  }

  Future<void> _copyOutput() async {
    final text = _output.map((line) => line.text).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('تم نسخ ناتج الطرفية')),
    );
  }

  void _insertQuickCommand(String command, {bool run = true}) {
    if (_busy) return;
    if (run) {
      _execute(command);
    } else {
      _commandController.text = command;
      _commandController.selection = TextSelection.collapsed(offset: command.length);
      _commandFocus.requestFocus();
    }
  }

  Widget _quickBar() {
    Widget chip(String label, VoidCallback onTap, {IconData? icon}) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 7),
          child: ActionChip(
            visualDensity: VisualDensity.compact,
            side: const BorderSide(color: Color(0xFF202541)),
            backgroundColor: const Color(0xFF131629),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            avatar: icon == null ? null : Icon(icon, size: 15, color: _cyan),
            label: Text(label, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
            onPressed: _busy ? null : onTap,
          ),
        );
    return Container(
      height: 46,
      decoration: const BoxDecoration(
        color: Color(0xFF0E1022),
        border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        children: [
          chip('Tab', _complete, icon: Icons.keyboard_tab_rounded),
          chip('↑', () => _historyMove(-1)),
          chip('↓', () => _historyMove(1)),
          chip('ls', () => _insertQuickCommand('ls')),
          chip('pwd', () => _insertQuickCommand('pwd')),
          chip('tree', () => _insertQuickCommand('tree')),
          chip('cd ..', () => _insertQuickCommand('cd ..')),
          chip('cat ', () => _insertQuickCommand('cat ', run: false)),
          chip('help', () => _insertQuickCommand('help')),
          chip('sync', () => _insertQuickCommand('sync'), icon: Icons.sync_rounded),
          chip('نسخ الناتج', _copyOutput, icon: Icons.copy_rounded),
          chip('مسح', _clearOutput, icon: Icons.delete_sweep_rounded),
        ],
      ),
    );
  }

  void _clearOutput() {
    _outputFlushTimer?.cancel();
    _outputFlushTimer = null;
    setState(_output.clear);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF070812),
      child: Column(
        children: [
          Container(
            height: 34,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: const Color(0xFF0E1022),
            child: TextButton.icon(
              onPressed: _busy ? null : () async {
                if (_ptyMode) {
                  setState(() => _ptyMode = false);
                  return;
                }
                try {
                  await _ensureLinuxWorkspace();
                  if (mounted) setState(() => _ptyMode = true);
                } catch (error) {
                  _write('تعذر بدء الطرفية التفاعلية: $error', _red);
                }
              },
              icon: Icon(_ptyMode ? Icons.keyboard_return : Icons.terminal,
                size: 15, color: const Color(0xFF7DD3FC)),
              label: Text(_ptyMode ? 'العودة للطرفية العادية' : 'فتح الطرفية التفاعلية PTY',
                style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 10)),
            ),
          ),
          if (_ptyMode && _workspacePath != null)
            Expanded(
              child: BishoPtyTerminal(
                key: ValueKey('pty-$_workspacePath'),
                workspacePath: _workspacePath!,
                workingDirectory: _shellWorkingDirectory,
                onClose: () => setState(() => _ptyMode = false),
              ),
            ),
          if (!_ptyMode)
          Expanded(
            child: _output.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Bisho3DIcon(icon: Icons.terminal_rounded, color: _cyan, size: 58),
                          const SizedBox(height: 13),
                          const Text('Linux Shell جاهزة',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                          const SizedBox(height: 6),
                          const Text('اكتب أوامر Linux الحقيقية داخل بيئة PRoot.\nاكتب help لعرض الأدوات المتاحة.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: _muted, fontSize: 11, height: 1.6)),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    itemCount: _output.length,
                    itemBuilder: (context, index) => SelectableText(
                      _output[index].text,
                      style: TextStyle(
                        color: _output[index].color,
                        fontSize: 12,
                        height: 1.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
          ),
          const Divider(height: 1, color: Color(0x14FFFFFF)),
          if (!_ptyMode) _quickBar(),
          if (!_ptyMode) Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 6, 6),
            child: Row(
              children: [
                const Icon(Icons.chevron_right, color: _green, size: 19),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF131629),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF202541)),
                    ),
                    child: Shortcuts(
                    shortcuts: <ShortcutActivator, Intent>{
                      const SingleActivator(LogicalKeyboardKey.arrowUp):
                          const _TerminalHistoryIntent(-1),
                      const SingleActivator(LogicalKeyboardKey.arrowDown):
                          const _TerminalHistoryIntent(1),
                      const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                          const _TerminalClearIntent(),
                      const SingleActivator(LogicalKeyboardKey.tab):
                          const _TerminalCompleteIntent(),
                    },
                    child: Actions(
                      actions: <Type, Action<Intent>>{
                        _TerminalHistoryIntent:
                            CallbackAction<_TerminalHistoryIntent>(
                          onInvoke: (intent) {
                            _historyMove(intent.direction);
                            return null;
                          },
                        ),
                        _TerminalCompleteIntent:
                            CallbackAction<_TerminalCompleteIntent>(
                          onInvoke: (_) {
                            _complete();
                            return null;
                          },
                        ),
                        _TerminalClearIntent:
                            CallbackAction<_TerminalClearIntent>(
                          onInvoke: (_) {
                            _clearOutput();
                            return null;
                          },
                        ),
                      },
                      child: TextField(
                        controller: _commandController,
                        focusNode: _commandFocus,
                        enabled: !_busy,
                        textDirection: TextDirection.ltr,
                        // Preserve pasted multi-line shell scripts instead of
                        // collapsing consecutive commands into one invalid line.
                        keyboardType: TextInputType.multiline,
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: TextInputAction.go,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                        decoration: InputDecoration(
                          hintText: _busy ? 'جاري تنفيذ Linux...' : 'اكتب أمر Linux... (help)',
                          hintStyle: const TextStyle(color: _muted, fontSize: 11),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onSubmitted: _execute,
                      ),
                    ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'تنفيذ الأمر',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy ? null : () => _execute(_commandController.text),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded, color: _green),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TerminalHistoryIntent extends Intent {
  final int direction;
  const _TerminalHistoryIntent(this.direction);
}

class _TerminalCompleteIntent extends Intent {
  const _TerminalCompleteIntent();
}

class _TerminalClearIntent extends Intent {
  const _TerminalClearIntent();
}
