import 'dart:async';
import 'on_demand_language_server_client.dart';

/// Binds editor documents (SAF URIs) to the already-staged Linux project copy.
/// It owns no project files and never creates a second workspace snapshot.
class LspWorkspaceSession {
  LspWorkspaceSession({
    required this.client,
    required this.projectSafUri,
    required this.workspacePath,
    this.workingDirectory = '/workspace/project',
    this.debounce = const Duration(milliseconds: 350),
  });

  final OnDemandLanguageServerClient client;
  final String projectSafUri;
  final String workspacePath;
  final String workingDirectory;
  final Duration debounce;

  final Map<String, _OpenLspDocument> _documents = <String, _OpenLspDocument>{};
  final StreamController<Map<String, Object?>> _diagnostics =
      StreamController<Map<String, Object?>>.broadcast();
  StreamSubscription<Map<String, Object?>>? _notificationSubscription;
  bool _disposed = false;

  Stream<Map<String, Object?>> get diagnostics => _diagnostics.stream;
  bool get isRunning => client.isRunning;

  Future<Map<String, Object?>> probe(String language) async {
    final profile = LanguageServerCatalog.forLanguage(language);
    if (profile == null) {
      return <String, Object?>{
        'available': false,
        'message': 'لا يوجد خادم LSP مسجل لهذه اللغة.',
      };
    }
    return client.probe(
      serverId: profile.id,
      workspacePath: workspacePath,
      workingDirectory: workingDirectory,
    );
  }

  Future<void> start(String language) async {
    _checkAlive();
    if (client.isRunning) return;
    await client.startForLanguage(
      language: language,
      workspacePath: workspacePath,
      workingDirectory: workingDirectory,
    );
    _notificationSubscription ??= client.notifications.listen(_handleNotification);
    for (final document in _documents.values) {
      await _sendOpen(document);
    }
  }

  Future<void> openDocument({
    required String safDocumentUri,
    required String languageId,
    required String text,
  }) async {
    _checkAlive();
    final relativePath = await client.resolveDocumentPath(
      projectUri: projectSafUri,
      fileUri: safDocumentUri,
    );
    final normalized = relativePath.replaceAll('\\\\', '/');
    if (normalized.startsWith('/') ||
        normalized.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw StateError('SAF returned an unsafe project-relative document path.');
    }
    final uri = Uri.file('/workspace/project/$normalized').toString();
    final existing = _documents[safDocumentUri];
    if (existing != null) {
      existing.timer?.cancel();
      existing
        ..uri = uri
        ..languageId = languageId
        ..text = text
        ..version++;
      if (client.isRunning) {
        await client.didChange(
          uri: existing.uri,
          version: existing.version,
          text: existing.text,
        );
      }
      return;
    }
    final document = _OpenLspDocument(
      safUri: safDocumentUri,
      uri: uri,
      languageId: languageId,
      text: text,
    );
    _documents[safDocumentUri] = document;
    if (client.isRunning) await _sendOpen(document);
  }

  void changeDocument(String safDocumentUri, String text) {
    _checkAlive();
    final document = _documents[safDocumentUri];
    if (document == null) return;
    document
      ..text = text
      ..version++;
    document.timer?.cancel();
    if (!client.isRunning) return;
    document.timer = Timer(debounce, () {
      if (!client.isRunning || _disposed) return;
      unawaited(client.didChange(
        uri: document.uri,
        version: document.version,
        text: document.text,
      ).catchError((Object error) {
        if (!_disposed) _diagnostics.add(<String, Object?>{
          'method': '\\$/bisho/transportError',
          'params': <String, Object?>{'message': error.toString()},
        });
      }));
    });
  }

  Future<void> saveDocument(String safDocumentUri) async {
    final document = _documents[safDocumentUri];
    if (document == null || !client.isRunning) return;
    document.timer?.cancel();
    await client.didChange(
      uri: document.uri,
      version: document.version,
      text: document.text,
    );
    await client.didSave(document.uri, text: document.text);
  }

  Future<void> closeDocument(String safDocumentUri) async {
    final document = _documents.remove(safDocumentUri);
    if (document == null) return;
    document.timer?.cancel();
    if (client.isRunning) await client.didClose(document.uri);
  }

  Future<Map<String, Object?>> completion({
    required String safDocumentUri,
    required int line,
    required int character,
  }) =>
      client.completion(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
      );

  Future<Map<String, Object?>> hover({
    required String safDocumentUri,
    required int line,
    required int character,
  }) =>
      client.hover(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
      );

  Future<Map<String, Object?>> signatureHelp({
    required String safDocumentUri,
    required int line,
    required int character,
  }) =>
      client.signatureHelp(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
      );

  Future<Map<String, Object?>> definition({
    required String safDocumentUri,
    required int line,
    required int character,
  }) =>
      client.definition(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
      );

  Future<Map<String, Object?>> references({
    required String safDocumentUri,
    required int line,
    required int character,
  }) =>
      client.references(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
      );

  Future<Map<String, Object?>> rename({
    required String safDocumentUri,
    required int line,
    required int character,
    required String newName,
  }) =>
      client.rename(
        uri: _requireDocument(safDocumentUri).uri,
        line: line,
        character: character,
        newName: newName,
      );

  Future<Map<String, Object?>> formatting(String safDocumentUri) =>
      client.formatting(uri: _requireDocument(safDocumentUri).uri);

  Future<void> stop() async {
    for (final document in _documents.values) {
      document.timer?.cancel();
    }
    await client.stop();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final document in _documents.values) {
      document.timer?.cancel();
    }
    _documents.clear();
    await _notificationSubscription?.cancel();
    _notificationSubscription = null;
    await client.dispose();
    await _diagnostics.close();
  }

  _OpenLspDocument _requireDocument(String safUri) {
    _checkAlive();
    if (!client.isRunning) throw StateError('خادم تحليل اللغة غير نشط.');
    final document = _documents[safUri];
    if (document == null) throw StateError('الملف غير مسجل في جلسة تحليل اللغة.');
    return document;
  }

  void _handleNotification(Map<String, Object?> message) {
    if (message['method'] == 'textDocument/publishDiagnostics') {
      final params = message['params'];
      if (params is Map) {
        final uri = params['uri']?.toString();
        _OpenLspDocument? document;
        for (final candidate in _documents.values) {
          if (candidate.uri == uri) {
            document = candidate;
            break;
          }
        }
        if (document != null) {
          _diagnostics.add(<String, Object?>{
            'uri': uri,
            'diagnostics': params['diagnostics'] ?? const <Object?>[],
            'version': params['version'] ?? document.version,
          });
        }
      }
    } else if (message['method'] == '\\$/bisho/stderr' ||
        message['method'] == '\\$/bisho/transportError') {
      _diagnostics.add(message);
    }
  }

  Future<void> _sendOpen(_OpenLspDocument document) => client.didOpen(
        uri: document.uri,
        languageId: document.languageId,
        version: document.version,
        text: document.text,
      );

  void _checkAlive() {
    if (_disposed) throw StateError('LSP workspace session has been disposed.');
  }
}

class _OpenLspDocument {
  _OpenLspDocument({
    required this.safUri,
    required this.uri,
    required this.languageId,
    required this.text,
  });

  final String safUri;
  String uri;
  String languageId;
  String text;
  int version = 1;
  Timer? timer;
}
