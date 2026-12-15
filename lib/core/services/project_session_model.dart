class ProjectSession {
  ProjectSession({required this.projectId, required this.rootPath});

  final String projectId;
  final String rootPath;
  final List<String> _openFiles = <String>[];
  String? _activeFile;
  String? _buildTarget;
  bool _hasUnsavedChanges = false;

  List<String> get openFiles => List.unmodifiable(_openFiles);
  String? get activeFile => _activeFile;
  String? get buildTarget => _buildTarget;
  bool get hasUnsavedChanges => _hasUnsavedChanges;

  bool openFile(String path) {
    if (path.isEmpty || _openFiles.contains(path)) {
      if (_openFiles.contains(path)) _activeFile = path;
      return false;
    }
    _openFiles.add(path);
    _activeFile = path;
    return true;
  }

  bool closeFile(String path, {bool discardChanges = false}) {
    if (!_openFiles.contains(path)) return false;
    if (_hasUnsavedChanges && !discardChanges) return false;
    _openFiles.remove(path);
    if (_activeFile == path) {
      _activeFile = _openFiles.isEmpty ? null : _openFiles.last;
    }
    if (_openFiles.isEmpty) _hasUnsavedChanges = false;
    return true;
  }

  void selectFile(String? path) {
    if (path == null || _openFiles.contains(path)) _activeFile = path;
  }

  void setBuildTarget(String? target) => _buildTarget = target;
  void markDirty() => _hasUnsavedChanges = true;
  void markSaved() => _hasUnsavedChanges = false;
}
