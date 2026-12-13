import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'language_server_catalog.dart';

/// Encodes and incrementally decodes Language Server Protocol JSON-RPC frames.
class LspMessageFramer {
  LspMessageFramer({this.maxMessageBytes = 4 * 1024 * 1024}) {
    if (maxMessageBytes <= 0) {
      throw ArgumentError.value(
        maxMessageBytes,
        'maxMessageBytes',
        'Must be greater than zero.',
      );
    }
  }

  final int maxMessageBytes;
  final List<int> _buffer = <int>[];

  static Uint8List encode(Map<String, Object?> message) {
    final body = utf8.encode(jsonEncode(message));
    final header = ascii.encode('Content-Length: ${body.length}\r\n\r\n');
    return Uint8List.fromList(<int>[...header, ...body]);
  }

  List<Map<String, Object?>> add(List<int> chunk) {
    _buffer.addAll(chunk);
    final messages = <Map<String, Object?>>[];
    while (true) {
      final headerEnd = _findHeaderEnd();
      if (headerEnd < 0) {
        if (_buffer.length > 8192) {
          _buffer.clear();
          throw const FormatException('LSP header exceeded 8 KB.');
        }
        break;
      }
      final header = ascii.decode(_buffer.sublist(0, headerEnd), allowInvalid: true);
      final contentLengths = RegExp(
        r'(?:^|\r\n)Content-Length:\s*(\d+)',
        caseSensitive: false,
      ).allMatches(header).toList(growable: false);
      if (contentLengths.length != 1) {
        _buffer.clear();
        throw const FormatException(
          'LSP frame must contain exactly one Content-Length header.',
        );
      }
      final length = int.tryParse(contentLengths.single.group(1)!);
      if (length == null || length < 0 || length > maxMessageBytes) {
        _buffer.clear();
        throw const FormatException('LSP message length is outside the allowed limit.');
      }
      final bodyStart = headerEnd + 4;
      final frameEnd = bodyStart + length;
      if (_buffer.length < frameEnd) break;
      Object? decoded;
      try {
        final body = utf8.decode(_buffer.sublist(bodyStart, frameEnd));
        decoded = jsonDecode(body);
      } catch (_) {
        // A malformed frame cannot be retried against the same stale bytes.
        _buffer.clear();
        rethrow;
      }
      if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
        _buffer.clear();
        throw const FormatException('LSP JSON-RPC message must be an object.');
      }
      messages.add(Map<String, Object?>.from(decoded));
      _buffer.removeRange(0, frameEnd);
    }
    return messages;
  }

  int _findHeaderEnd() {
    for (var i = 0; i + 3 < _buffer.length; i++) {
      if (_buffer[i] == 13 &&
          _buffer[i + 1] == 10 &&
          _buffer[i + 2] == 13 &&
          _buffer[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  void reset() => _buffer.clear();
}

typedef LspWorkspaceEditHandler = Future<bool> Function(
  Map<String, Object?> workspaceEdit,
);

/// One-at-a-time LSP client over the app's native PRoot process bridge.
///
/// The native bridge transports raw bytes; terminal rendering and ANSI parsing
/// are intentionally not involved in the JSON-RPC channel.
class OnDemandLanguageServerClient {
  OnDemandLanguageServerClient({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel = methodChannel ??
            const MethodChannel('com.bisho.ide/language_server'),
        _eventChannel = eventChannel ??
            const EventChannel('com.bisho.ide/language_server/events');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final LspMessageFramer _framer = LspMessageFramer();
  final StreamController<Map<String, Object?>> _notifications =
      StreamController<Map<String, Object?>>.broadcast();

  StreamSubscription<dynamic>? _eventSubscription;
  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};
  final List<Map<Object?, Object?>> _earlyEvents = <Map<Object?, Object?>>[];
  final StringBuffer _stderrBuffer = StringBuffer();
  bool _starting = false;
  int _nextRequestId = 1;
  String? _sessionId;
  String? _serverId;
  Map<String, Object?>? _workspaceFolder;
  bool _disposed = false;
  LspWorkspaceEditHandler? _workspaceEditHandler;

  /// Enables workspace/applyEdit only when the editor supplies a validated,
  /// rollback-capable persistence handler.
  set workspaceEditHandler(LspWorkspaceEditHandler? handler) {
    _workspaceEditHandler = handler;
  }

  bool get canApplyWorkspaceEdits => _workspaceEditHandler != null;

  Future<Map<String, Object?>> applyWorkspaceEdit(
    Map<String, Object?> params,
  ) async {
    final edit = params['edit'];
    final handler = _workspaceEditHandler;
    if (edit is! Map || handler == null) {
      return <String, Object?>{
        'applied': false,
        'failureReason': 'Workspace edit handler is unavailable.',
      };
    }
    try {
      final applied = await handler(edit.cast<String, Object?>());
      return <String, Object?>{
        'applied': applied,
        if (!applied) 'failureReason': 'The editor rejected the workspace edit.',
      };
    } catch (error) {
      return <String, Object?>{
        'applied': false,
        'failureReason': error.toString(),
      };
    }
  }

  static String _workspaceName(String path) {
    final segments = path.split('/').where((part) => part.isNotEmpty).toList();
    return segments.isEmpty ? 'project' : segments.last;
  }

  bool get isRunning => _sessionId != null;
  String? get serverId => _serverId;
  Stream<Map<String, Object?>> get notifications => _notifications.stream;

  Future<String> resolveDocumentPath({
    required String projectUri,
    required String fileUri,
  }) async {
    final result = await _methodChannel.invokeMapMethod<String, Object?>(
      'resolveDocument',
      <String, Object?>{
        'projectUri': projectUri,
        'fileUri': fileUri,
      },
    );
    final path = result?['relativePath']?.toString();
    if (path == null || path.isEmpty) {
      throw StateError('تعذر تحديد مسار الملف داخل مساحة المشروع.');
    }
    return path;
  }

  Future<Map<String, Object?>> probe({
    required String serverId,
    required String workspacePath,
    String workingDirectory = '/workspace/project',
  }) async {
    final result = await _methodChannel.invokeMapMethod<String, Object?>(
      'probe',
      <String, Object?>{
        'serverId': serverId,
        'workspacePath': workspacePath,
        'workingDirectory': workingDirectory,
      },
    );
    return result ?? const <String, Object?>{'available': false};
  }

  Future<void> startForLanguage({
    required String language,
    required String workspacePath,
    String workingDirectory = '/workspace/project',
  }) {
    final profile = LanguageServerCatalog.forLanguage(language);
    if (profile == null) {
      throw UnsupportedError('لا يتوفر خادم تحليل ذكي لهذه اللغة حالياً.');
    }
    return start(
      serverId: profile.id,
      workspacePath: workspacePath,
      workingDirectory: workingDirectory,
    );
  }

  Future<void> start({
    required String serverId,
    required String workspacePath,
    String workingDirectory = '/workspace/project',
    Map<String, Object?> initializationOptions = const <String, Object?>{},
  }) async {
    if (_disposed) throw StateError('LSP client has been disposed.');
    if (isRunning || _starting) throw StateError('An LSP server is already active.');
    _starting = true;
    _eventSubscription ??= _eventChannel.receiveBroadcastStream().listen(
      _handleNativeEvent,
      onError: (Object error, StackTrace stack) => _failPending(error),
    );
    Map<String, Object?>? result;
    try {
      result = await _methodChannel.invokeMapMethod<String, Object?>(
        'start',
        <String, Object?>{
          'serverId': serverId,
          'workspacePath': workspacePath,
          'workingDirectory': workingDirectory,
        },
      );
    } catch (_) {
      _starting = false;
      _earlyEvents.clear();
      rethrow;
    }
    final sessionId = result?['sessionId']?.toString();
    if (sessionId == null || sessionId.isEmpty) {
      _starting = false;
      _earlyEvents.clear();
      throw StateError('Native LSP process did not return a session id.');
    }
    _sessionId = sessionId;
    _serverId = serverId;
    _stderrBuffer.clear();
    _workspaceFolder = <String, Object?>{
      'uri': Uri.directory('/workspace/project').toString(),
      'name': 'project',
    };
    _starting = false;
    _framer.reset();
    final bufferedEvents = _earlyEvents.toList();
    _earlyEvents.clear();
    for (final event in bufferedEvents) {
      _handleNativeEvent(event);
    }
    try {
      await request('initialize', <String, Object?>{
        'processId': null,
        'clientInfo': <String, Object?>{
          'name': 'Bisho IDE',
          'version': '1.0',
        },
        'rootUri': Uri.directory('/workspace/project').toString(),
        'rootPath': '/workspace/project',
        'capabilities': <String, Object?>{
          'textDocument': <String, Object?>{
            'completion': <String, Object?>{
              'completionItem': <String, Object?>{
                'snippetSupport': true,
                'documentationFormat': <String>['markdown', 'plaintext'],
              },
            },
            'hover': <String, Object?>{'contentFormat': <String>['markdown', 'plaintext']},
            'signatureHelp': <String, Object?>{
              'signatureInformation': <String, Object?>{
                'documentationFormat': <String>['markdown', 'plaintext'],
              },
            },
            'documentSymbol': <String, Object?>{'hierarchicalDocumentSymbolSupport': true},
            'synchronization': <String, Object?>{
              'dynamicRegistration': false,
              'willSave': false,
              'willSaveWaitUntil': false,
              'didSave': true,
            },
            'publishDiagnostics': <String, Object?>{'relatedInformation': true},
            'definition': <String, Object?>{'linkSupport': true},
            'references': <String, Object?>{},
            'rename': <String, Object?>{'prepareSupport': true},
            'formatting': <String, Object?>{},
          },
          'workspace': <String, Object?>{
            'applyEdit': canApplyWorkspaceEdits,
            'workspaceFolders': true,
            'configuration': true,
          },
        },
        'workspaceFolders': <Map<String, Object?>>[
          <String, Object?>{
            'uri': Uri.directory(workspacePath).toString(),
            'name': _workspaceName(workspacePath),
          },
        ],
        'initializationOptions': initializationOptions,
      }).timeout(const Duration(seconds: 20));
      await notify('initialized', const <String, Object?>{});
    } catch (_) {
      _starting = false;
      _earlyEvents.clear();
      await stop();
      rethrow;
    }
  }

  Future<Map<String, Object?>> request(
    String method,
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final sessionId = _sessionId;
    if (sessionId == null) throw StateError('No language server is running.');
    final id = _nextRequestId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    try {
      await _write(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      });
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> notify(String method, Map<String, Object?> params) async {
    if (!isRunning) throw StateError('No language server is running.');
    await _write(<String, Object?>{
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
    });
  }

  Future<void> didOpen({
    required String uri,
    required String languageId,
    required int version,
    required String text,
  }) =>
      notify('textDocument/didOpen', <String, Object?>{
        'textDocument': <String, Object?>{
          'uri': uri,
          'languageId': languageId,
          'version': version,
          'text': text,
        },
      });

  Future<void> didChange({
    required String uri,
    required int version,
    required String text,
  }) =>
      notify('textDocument/didChange', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri, 'version': version},
        'contentChanges': <Map<String, Object?>>[
          <String, Object?>{'text': text},
        ],
      });

  Future<void> didClose(String uri) =>
      notify('textDocument/didClose', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
      });

  Future<Map<String, Object?>> completion({
    required String uri,
    required int line,
    required int character,
  }) =>
      request('textDocument/completion', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
      });

  Future<Map<String, Object?>> hover({
    required String uri,
    required int line,
    required int character,
  }) =>
      request('textDocument/hover', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
      });

  Future<Map<String, Object?>> definition({
    required String uri,
    required int line,
    required int character,
  }) =>
      request('textDocument/definition', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
      });

  Future<Map<String, Object?>> signatureHelp({
    required String uri,
    required int line,
    required int character,
  }) =>
      request('textDocument/signatureHelp', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
      });

  Future<Map<String, Object?>> references({
    required String uri,
    required int line,
    required int character,
    bool includeDeclaration = true,
  }) =>
      request('textDocument/references', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
        'context': <String, Object?>{'includeDeclaration': includeDeclaration},
      });

  Future<Map<String, Object?>> rename({
    required String uri,
    required int line,
    required int character,
    required String newName,
  }) =>
      request('textDocument/rename', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'position': <String, Object?>{'line': line, 'character': character},
        'newName': newName,
      });

  Future<Map<String, Object?>> documentSymbols(String uri) =>
      request('textDocument/documentSymbol', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
      });

  Future<void> didSave(String uri, {String? text}) =>
      notify('textDocument/didSave', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        if (text != null) 'text': text,
      });

  Future<Map<String, Object?>> formatting({
    required String uri,
    int tabSize = 2,
    bool insertSpaces = true,
  }) =>
      request('textDocument/formatting', <String, Object?>{
        'textDocument': <String, Object?>{'uri': uri},
        'options': <String, Object?>{
          'tabSize': tabSize,
          'insertSpaces': insertSpaces,
        },
      });

  Future<void> _write(Map<String, Object?> message) async {
    final sessionId = _sessionId;
    if (sessionId == null) throw StateError('No language server is running.');
    final ok = await _methodChannel.invokeMethod<bool>(
      'write',
      <String, Object?>{
        'sessionId': sessionId,
        'bytes': LspMessageFramer.encode(message),
      },
    );
    if (ok != true) throw StateError('Language server input stream is closed.');
  }

  void _handleNativeEvent(dynamic event) {
    if (event is! Map) return;
    final map = event.cast<Object?, Object?>();
    if (_sessionId == null && _starting) {
      if (_earlyEvents.length < 128) _earlyEvents.add(map);
      return;
    }
    if (map['sessionId']?.toString() != _sessionId) return;
    final type = map['type']?.toString();
    if (type == 'stdout' && map['bytes'] is Uint8List) {
      try {
        for (final message in _framer.add(map['bytes'] as Uint8List)) {
          final id = message['id'];
          if (id is int && _pending.containsKey(id)) {
            final completer = _pending[id]!;
            if (message.containsKey('error')) {
              completer.completeError(
                StateError(message['error'].toString()),
              );
            } else {
              final result = message['result'];
              completer.complete(result is Map
                  ? result.cast<String, Object?>()
                  : <String, Object?>{'value': result});
            }
          } else if (message['method'] is String && message.containsKey('id')) {
            unawaited(_answerServerRequest(message));
          } else {
            _notifications.add(message);
          }
        }
      } catch (error) {
        _failPending(error);
      }
    } else if (type == 'exit' || type == 'ioError' || type == 'idleTimeout') {
      final exitMessage = map['message']?.toString() ??
          (type == 'idleTimeout'
              ? 'تم إيقاف خادم التحليل تلقائياً لتوفير ذاكرة الهاتف بعد فترة خمول.'
              : 'Language server exited (code ${map['code'] ?? 'unknown'}).');
      final stderr = _stderrBuffer.toString().trim();
      final detail = stderr.isEmpty ? exitMessage : '$exitMessage\n$stderr';
      _failPending(StateError(detail));
      _sessionId = null;
      _serverId = null;
      _workspaceFolder = null;
      _framer.reset();
      _notifications.add(<String, Object?>{
        'method': '\$/bisho/serverExited',
        'params': <String, Object?>{'message': detail, 'code': map['code']},
      });
    } else if (type == 'stderr') {
      final stderr = _decodeBytes(map['bytes']);
      _stderrBuffer.write(stderr);
      if (_stderrBuffer.length > 4096) {
        final retained = _stderrBuffer.toString();
        _stderrBuffer
          ..clear()
          ..write(retained.substring(retained.length - 4096));
      }
      _notifications.add(<String, Object?>{
        'method': '\$/bisho/stderr',
        'params': <String, Object?>{'message': stderr},
      });
    }
  }

  Future<void> _answerServerRequest(Map<String, Object?> message) async {
    final method = message['method']?.toString() ?? '';
    final id = message['id'];
    final params = message['params'];
    Object? result;
    switch (method) {
      case 'workspace/configuration':
        final items = params is Map ? params['items'] : null;
        result = items is List ? List<Object?>.filled(items.length, null) : <Object?>[];
        break;
      case 'workspace/workspaceFolders':
        result = _workspaceFolder == null
            ? <Object?>[]
            : <Map<String, Object?>>[_workspaceFolder!];
        break;
      case 'workspace/applyEdit':
        result = await applyWorkspaceEdit(
          params is Map ? params.cast<String, Object?>() : const <String, Object?>{},
        );
        break;
      case 'client/registerCapability':
      case 'client/unregisterCapability':
      case 'window/workDoneProgress/create':
      case 'window/showMessageRequest':
      case 'window/showDocument':
        result = null;
        break;
      default:
        result = null;
    }
    try {
      await _write(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      });
    } catch (error) {
      _notifications.add(<String, Object?>{
        'method': '\$/bisho/clientError',
        'params': <String, Object?>{'message': error.toString()},
      });
    }
  }

  String _decodeBytes(Object? value) {
    if (value is Uint8List) return utf8.decode(value, allowMalformed: true);
    if (value is List<int>) return utf8.decode(value, allowMalformed: true);
    return '';
  }

  void _failPending(Object error) {
    for (final completer in _pending.values.toList()) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
  }

  Future<void> stop() async {
    final sessionId = _sessionId;
    if (sessionId != null) {
      try {
        await request('shutdown', const <String, Object?>{})
            .timeout(const Duration(seconds: 3));
        await notify('exit', const <String, Object?>{});
      } catch (_) {
        // Continue with native termination if the server is unresponsive.
      }
      try {
        await _methodChannel.invokeMethod<bool>(
          'stop',
          <String, Object?>{'sessionId': sessionId},
        );
      } catch (_) {
        // Process cleanup is also enforced when the Flutter engine detaches.
      }
    }
    _sessionId = null;
    _serverId = null;
    _workspaceFolder = null;
    _starting = false;
    _earlyEvents.clear();
    _framer.reset();
    _failPending(StateError('Language server stopped.'));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await stop();
    _disposed = true;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    await _notifications.close();
  }
}
