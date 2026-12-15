import 'dart:async';

import 'package:flutter/services.dart';

/// Shares one staged copy of a project between Linux terminal sessions and LSP.
class LinuxWorkspaceCoordinator {
  LinuxWorkspaceCoordinator._();

  static final LinuxWorkspaceCoordinator instance = LinuxWorkspaceCoordinator._();
  static const MethodChannel _channel = MethodChannel('com.bisho.ide/terminal_shell');

  final Map<String, _WorkspaceEntry> _entries = <String, _WorkspaceEntry>{};
  final Map<String, Future<void>> _releasing = <String, Future<void>>{};
  final Map<String, Future<_WorkspaceEntry>> _creating =
      <String, Future<_WorkspaceEntry>>{};

  Future<String> acquireTerminal({
    required String projectUri,
    required String projectName,
    required String ownerId,
  }) async {
    final entry = await _acquireEntry(projectUri, projectName);
    entry.terminalOwners.add(ownerId);
    return entry.path;
  }

  Future<String> acquireLanguageServer({
    required String projectUri,
    required String projectName,
  }) async {
    final entry = await _acquireEntry(projectUri, projectName);
    entry.languageServerLeases++;
    return entry.path;
  }

  Future<_WorkspaceEntry> _acquireEntry(String projectUri, String projectName) async {
    if (projectUri.isEmpty) throw ArgumentError('Project SAF URI is empty.');
    while (true) {
      final releasing = _releasing[projectUri];
      if (releasing == null) break;
      await releasing;
    }
    final existing = _entries[projectUri];
    if (existing != null) return existing;

    final pending = _creating[projectUri];
    if (pending != null) {
      final entry = await pending;
      _entries.putIfAbsent(projectUri, () => entry);
      return entry;
    }

    final future = _createEntry(projectUri, projectName);
    _creating[projectUri] = future;
    try {
      final entry = await future;
      _entries[projectUri] = entry;
      return entry;
    } finally {
      _creating.remove(projectUri);
    }
  }

  Future<_WorkspaceEntry> _createEntry(String projectUri, String projectName) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'prepareWorkspace',
      <String, Object?>{
        'projectUri': projectUri,
        'projectName': projectName,
      },
    );
    if (result == null || result['success'] != true) {
      throw StateError(result?['message']?.toString() ?? 'تعذر تجهيز مساحة Linux المشتركة.');
    }
    final path = result['workspacePath']?.toString();
    if (path == null || path.isEmpty) {
      throw StateError('لم يُرجع محرك Linux مسار مساحة العمل.');
    }
    return _WorkspaceEntry(path);
  }

  Future<void> releaseTerminal({
    required String projectUri,
    required String ownerId,
  }) async {
    final entry = _entries[projectUri];
    if (entry == null) return;
    entry.terminalOwners.remove(ownerId);
    await _releaseIfUnused(projectUri, entry);
  }

  Future<void> releaseLanguageServer(String projectUri) async {
    final entry = _entries[projectUri];
    if (entry == null) return;
    if (entry.languageServerLeases > 0) entry.languageServerLeases--;
    await _releaseIfUnused(projectUri, entry);
  }

  Future<void> _releaseIfUnused(String projectUri, _WorkspaceEntry entry) async {
    if (entry.terminalOwners.isNotEmpty || entry.languageServerLeases > 0) return;
    if (!identical(_entries[projectUri], entry)) return;
    _entries.remove(projectUri);
    final release = _channel.invokeMethod<bool>(
      'releaseWorkspace',
      <String, Object?>{'workspacePath': entry.path},
    ).then<void>((_) {}).catchError((Object _) {});
    _releasing[projectUri] = release;
    try {
      await release;
    } finally {
      _releasing.remove(projectUri);
    }
  }

  String? currentWorkspacePath(String projectUri) => _entries[projectUri]?.path;
}

class _WorkspaceEntry {
  _WorkspaceEntry(this.path);

  final String path;
  final Set<String> terminalOwners = <String>{};
  int languageServerLeases = 0;
}
