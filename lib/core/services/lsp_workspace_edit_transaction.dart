import 'dart:convert';
import 'dart:typed_data';

import 'lsp_workspace_edit_plan.dart';
import 'saf_file_service.dart';

/// Persistence boundary for a multi-document LSP edit transaction.
abstract interface class LspWorkspaceDocumentStore {
  Future<void> writeText(String uri, String content);
}

/// Executes an already validated in-memory edit plan and restores every
/// attempted document if any later write fails.
class LspWorkspaceEditTransaction {
  const LspWorkspaceEditTransaction();

  Future<void> apply({
    required LspWorkspaceEditPlan plan,
    required Map<String, String> originalContents,
    required LspWorkspaceDocumentStore store,
  }) async {
    // Validate every rollback snapshot before the first persistent write.
    for (final entry in plan.updatedContents.entries) {
      if (!originalContents.containsKey(entry.key)) {
        throw StateError('Missing rollback snapshot for ${entry.key}.');
      }
    }
    final attempted = <String>[];
    try {
      for (final entry in plan.updatedContents.entries) {
        final original = originalContents[entry.key]!;
        if (original == entry.value) continue;
        // Add before writing: a provider can modify a document and then throw.
        attempted.add(entry.key);
        await store.writeText(entry.key, entry.value);
      }
    } catch (writeError, writeStack) {
      final rollbackErrors = <Object>[];
      for (final uri in attempted.reversed) {
        try {
          await store.writeText(uri, originalContents[uri]!);
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      if (rollbackErrors.isNotEmpty) {
        throw LspWorkspaceEditRollbackException(
          writeError: writeError,
          rollbackErrors: rollbackErrors,
        );
      }
      Error.throwWithStackTrace(writeError, writeStack);
    }
  }
}

/// SAF-backed implementation. URI-to-parent/name mappings must come from the
/// trusted project tree resolver, never from paths supplied by the LSP server.
class SafLspWorkspaceDocumentStore implements LspWorkspaceDocumentStore {
  SafLspWorkspaceDocumentStore({
    required this.fileService,
    required this.targets,
  });

  final SafFileService fileService;
  final Map<String, ({String parentUri, String fileName})> targets;

  @override
  Future<void> writeText(String uri, String content) async {
    final target = targets[uri];
    if (target == null) {
      throw StateError('LSP edit target is not mapped to a project SAF file.');
    }
    await fileService.saveFile(
      parentUri: target.parentUri,
      fileName: target.fileName,
      bytes: Uint8List.fromList(utf8.encode(content)),
      overwrite: true,
    );
  }
}

class LspWorkspaceEditRollbackException implements Exception {
  const LspWorkspaceEditRollbackException({
    required this.writeError,
    required this.rollbackErrors,
  });

  final Object writeError;
  final List<Object> rollbackErrors;

  @override
  String toString() =>
      'LSP edit failed ($writeError); rollback also failed: '
      '${rollbackErrors.join('; ')}';
}
