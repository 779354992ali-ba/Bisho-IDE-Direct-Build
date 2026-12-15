class WorkspaceTab {
  const WorkspaceTab({
    required this.path,
    required this.content,
    this.dirty = false,
  });

  final String path;
  final String content;
  final bool dirty;

  WorkspaceTab copyWith({String? content, bool? dirty}) => WorkspaceTab(
        path: path,
        content: content ?? this.content,
        dirty: dirty ?? this.dirty,
      );
}

class WorkspaceReplacement {
  const WorkspaceReplacement({
    required this.path,
    required this.before,
    required this.after,
    required this.count,
  });

  final String path;
  final String before;
  final String after;
  final int count;
}

class WorkspaceFileModel {
  WorkspaceFileModel(Iterable<WorkspaceTab> tabs)
      : _tabs = List<WorkspaceTab>.from(tabs);

  final List<WorkspaceTab> _tabs;
  int _activeIndex = 0;

  List<WorkspaceTab> get tabs => List.unmodifiable(_tabs);
  WorkspaceTab? get active =>
      _tabs.isEmpty ? null : _tabs[_activeIndex.clamp(0, _tabs.length - 1)];

  void open(WorkspaceTab tab) {
    final index = _tabs.indexWhere((item) => item.path == tab.path);
    if (index >= 0) {
      _activeIndex = index;
      return;
    }
    _tabs.add(tab);
    _activeIndex = _tabs.length - 1;
  }

  bool close(String path, {bool discardDirty = false}) {
    final index = _tabs.indexWhere((item) => item.path == path);
    if (index < 0) return false;
    if (_tabs[index].dirty && !discardDirty) return false;
    _tabs.removeAt(index);
    if (_tabs.isEmpty) {
      _activeIndex = 0;
    } else if (_activeIndex >= _tabs.length) {
      _activeIndex = _tabs.length - 1;
    }
    return true;
  }

  void select(String path) {
    final index = _tabs.indexWhere((item) => item.path == path);
    if (index >= 0) _activeIndex = index;
  }

  void updateContent(String path, String content) {
    final index = _tabs.indexWhere((item) => item.path == path);
    if (index >= 0) _tabs[index] = _tabs[index].copyWith(content: content, dirty: true);
  }

  List<WorkspaceReplacement> previewReplace(
    String query,
    String replacement, {
    bool caseSensitive = true,
  }) {
    if (query.isEmpty) return const [];
    final results = <WorkspaceReplacement>[];
    for (final tab in _tabs) {
      final source = caseSensitive ? tab.content : tab.content.toLowerCase();
      final needle = caseSensitive ? query : query.toLowerCase();
      final count = needle.allMatches(source).length;
      if (count == 0) continue;
      results.add(WorkspaceReplacement(
        path: tab.path,
        before: tab.content,
        after: _replace(tab.content, query, replacement, caseSensitive),
        count: count,
      ));
    }
    return List.unmodifiable(results);
  }

  void apply(List<WorkspaceReplacement> replacements) {
    for (final change in replacements) {
      updateContent(change.path, change.after);
    }
  }

  static String _replace(
    String source,
    String query,
    String replacement,
    bool caseSensitive,
  ) {
    if (caseSensitive) return source.replaceAll(query, replacement);
    return source.replaceAll(RegExp(RegExp.escape(query), caseSensitive: false), replacement);
  }
}
