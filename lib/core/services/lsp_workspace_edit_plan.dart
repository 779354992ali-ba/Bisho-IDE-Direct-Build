/// Preflights LSP WorkspaceEdit payloads without writing project files.
///
/// LSP edits use UTF-16 line/character offsets. Dart string offsets are also
/// UTF-16 code-unit offsets, so the conversion below matches the protocol.
/// This class deliberately creates an in-memory plan only; a separate SAF
/// transaction layer must persist every file or roll back before reporting
/// success.
class LspWorkspaceEditPlan {
  const LspWorkspaceEditPlan._(this.updatedContents);

  /// Fully computed contents keyed by their exact document URI.
  final Map<String, String> updatedContents;

  List<String> get changedUris => updatedContents.keys.toList(growable: false);

  static LspWorkspaceEditPlan create({
    required Map<String, String> workspaceContents,
    required Map<String, Object?> workspaceEdit,
    Map<String, int> documentVersions = const <String, int>{},
  }) {
    final hasChanges = workspaceEdit.containsKey('changes');
    final hasDocumentChanges = workspaceEdit.containsKey('documentChanges');
    if (hasChanges && hasDocumentChanges) {
      throw const FormatException(
        'WorkspaceEdit must use either changes or documentChanges, not both.',
      );
    }

    final editsByUri = <String, List<_LspTextEdit>>{};
    if (hasChanges) {
      final rawChanges = workspaceEdit['changes'];
      if (rawChanges is! Map) {
        throw const FormatException('WorkspaceEdit.changes must be an object.');
      }
      for (final entry in rawChanges.entries) {
        final uri = entry.key?.toString() ?? '';
        final rawEdits = entry.value;
        if (rawEdits is! List) {
          throw const FormatException('WorkspaceEdit file edits must be arrays.');
        }
        editsByUri[uri] = _parseEdits(rawEdits);
      }
    } else if (hasDocumentChanges) {
      final rawChanges = workspaceEdit['documentChanges'];
      if (rawChanges is! List) {
        throw const FormatException(
          'WorkspaceEdit.documentChanges must be an array.',
        );
      }
      for (final change in rawChanges) {
        if (change is! Map || change['textDocument'] is! Map ||
            change['edits'] is! List) {
          // CreateFile, RenameFile and DeleteFile are resource operations.
          // They need their own rollback-aware SAF implementation.
          throw const FormatException(
            'Only text document edits are supported; resource operations are rejected.',
          );
        }
        final document = (change['textDocument'] as Map);
        final uri = document['uri']?.toString() ?? '';
        final version = document['version'];
        if (version != null) {
          if (version is! int || !documentVersions.containsKey(uri) ||
              documentVersions[uri] != version) {
            throw FormatException(
              'Document version is missing or stale for $uri.',
            );
          }
        }
        final parsed = _parseEdits(change['edits'] as List);
        editsByUri.putIfAbsent(uri, () => <_LspTextEdit>[]).addAll(parsed);
      }
    } else {
      throw const FormatException('WorkspaceEdit contains no supported edits.');
    }

    if (editsByUri.isEmpty) {
      return LspWorkspaceEditPlan._(const <String, String>{});
    }

    final result = <String, String>{};
    for (final entry in editsByUri.entries) {
      final uri = entry.key;
      if (uri.isEmpty || Uri.tryParse(uri)?.scheme != 'file') {
        throw FormatException('Only local file URIs are allowed: $uri');
      }
      final source = workspaceContents[uri];
      if (source == null) {
        throw FormatException(
          'Edit target is not part of the loaded workspace: $uri',
        );
      }
      final edits = entry.value;
      final indexed = <({int start, int end, String text})>[];
      for (final edit in edits) {
        final start = _offsetAt(source, edit.startLine, edit.startCharacter);
        final end = _offsetAt(source, edit.endLine, edit.endCharacter);
        if (end < start) {
          throw FormatException('Edit range is reversed in $uri.');
        }
        indexed.add((start: start, end: end, text: edit.newText));
      }
      indexed.sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
      for (var i = 1; i < indexed.length; i++) {
        final previous = indexed[i - 1];
        final current = indexed[i];
        if (current.start < previous.end ||
            (current.start == previous.start &&
                current.end == previous.end)) {
          throw FormatException('Overlapping or ambiguous edits in $uri.');
        }
      }
      var updated = source;
      for (final edit in indexed.reversed) {
        updated = updated.replaceRange(edit.start, edit.end, edit.text);
      }
      result[uri] = updated;
    }
    return LspWorkspaceEditPlan._(
      Map<String, String>.unmodifiable(result),
    );
  }

  static List<_LspTextEdit> _parseEdits(List rawEdits) {
    return rawEdits.map((raw) {
      if (raw is! Map || raw['range'] is! Map ||
          raw['newText'] is! String) {
        throw const FormatException('Malformed LSP TextEdit.');
      }
      final range = raw['range'] as Map;
      final start = range['start'];
      final end = range['end'];
      if (start is! Map || end is! Map) {
        throw const FormatException('TextEdit range requires start and end.');
      }
      return _LspTextEdit(
        startLine: _nonNegativeInt(start['line'], 'start.line'),
        startCharacter: _nonNegativeInt(
          start['character'], 'start.character',
        ),
        endLine: _nonNegativeInt(end['line'], 'end.line'),
        endCharacter: _nonNegativeInt(end['character'], 'end.character'),
        newText: raw['newText'] as String,
      );
    }).toList(growable: false);
  }

  static int _nonNegativeInt(Object? value, String field) {
    if (value is! int || value < 0) {
      throw FormatException('Invalid LSP position: $field.');
    }
    return value;
  }

  static int _offsetAt(String source, int line, int character) {
    var lineStart = 0;
    for (var currentLine = 0; currentLine < line; currentLine++) {
      final newline = source.indexOf('\n', lineStart);
      if (newline < 0) {
        throw const FormatException('LSP edit line is outside the document.');
      }
      lineStart = newline + 1;
    }
    final newline = source.indexOf('\n', lineStart);
    final lineEnd = newline < 0 ? source.length : newline;
    final effectiveEnd = lineEnd > lineStart && source[lineEnd - 1] == '\r'
        ? lineEnd - 1
        : lineEnd;
    if (character > effectiveEnd - lineStart) {
      throw const FormatException(
        'LSP edit character is outside the document line.',
      );
    }
    return lineStart + character;
  }
}

class _LspTextEdit {
  const _LspTextEdit({
    required this.startLine,
    required this.startCharacter,
    required this.endLine,
    required this.endCharacter,
    required this.newText,
  });

  final int startLine;
  final int startCharacter;
  final int endLine;
  final int endCharacter;
  final String newText;
}
