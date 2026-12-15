enum GitFileState { untracked, modified, added, deleted, renamed, conflicted, ignored }

class GitFileChange {
  const GitFileChange({
    required this.path,
    required this.state,
    required this.indexStatus,
    required this.worktreeStatus,
    this.previousPath,
  });

  final String path;
  final GitFileState state;
  final String indexStatus;
  final String worktreeStatus;
  final String? previousPath;

  bool get staged => indexStatus != ' ' && indexStatus != '?';
  bool get unstaged => worktreeStatus != ' ' && worktreeStatus != '?';
}

class GitWorkspaceStatus {
  const GitWorkspaceStatus(this.changes);

  final List<GitFileChange> changes;

  bool get hasChanges => changes.isNotEmpty;
  bool get hasConflicts => changes.any((change) => change.state == GitFileState.conflicted);
  int get stagedCount => changes.where((change) => change.staged).length;
  int get unstagedCount => changes.where((change) => change.unstaged).length;

  static GitWorkspaceStatus parsePorcelain(String output) {
    final changes = <GitFileChange>[];
    for (final rawLine in output.split('\n')) {
      if (rawLine.length < 3 || rawLine[0] == '#') continue;
      final indexStatus = rawLine[0];
      final worktreeStatus = rawLine[1];
      var path = rawLine.substring(3).trim();
      String? previousPath;
      if (path.contains(' -> ')) {
        final parts = path.split(' -> ');
        if (parts.length == 2) {
          previousPath = _unquote(parts.first.trim());
          path = parts.last.trim();
        }
      }
      path = _unquote(path);
      if (path.isEmpty) continue;
      changes.add(GitFileChange(
        path: path,
        state: _state(indexStatus, worktreeStatus),
        indexStatus: indexStatus,
        worktreeStatus: worktreeStatus,
        previousPath: previousPath,
      ));
    }
    return GitWorkspaceStatus(List.unmodifiable(changes));
  }

  static GitFileState _state(String index, String worktree) {
    if (index == 'U' || worktree == 'U' ||
        (index == 'A' && worktree == 'A') ||
        (index == 'D' && worktree == 'D')) {
      return GitFileState.conflicted;
    }
    if (index == '?' && worktree == '?') return GitFileState.untracked;
    if (index == 'R' || worktree == 'R') return GitFileState.renamed;
    if (index == 'A' || worktree == 'A') return GitFileState.added;
    if (index == 'D' || worktree == 'D') return GitFileState.deleted;
    if (index == '!' || worktree == '!') return GitFileState.ignored;
    return GitFileState.modified;
  }

  static String _unquote(String value) {
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      return value.substring(1, value.length - 1)
          .replaceAll(r'\\', r'\')
          .replaceAll(r'\"', '"');
    }
    return value;
  }
}
