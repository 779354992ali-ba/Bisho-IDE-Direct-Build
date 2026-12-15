class ShareFileEntry {
  const ShareFileEntry({
    required this.path,
    required this.sizeBytes,
    required this.sha256,
  });

  final String path;
  final int sizeBytes;
  final String sha256;
}

class ShareManifest {
  const ShareManifest({
    required this.entries,
    required this.totalBytes,
  });

  final List<ShareFileEntry> entries;
  final int totalBytes;

  bool contains(String path) => entries.any((entry) => entry.path == path);
}

class ShareManifestBuilder {
  const ShareManifestBuilder({
    this.maxFileBytes = 20 * 1024 * 1024,
  });

  final int maxFileBytes;

  ShareManifest build(Iterable<ShareFileEntry> files) {
    final selected = <ShareFileEntry>[];
    for (final file in files) {
      if (!_isSafePath(file.path)) continue;
      if (_isExcluded(file.path)) continue;
      if (file.sizeBytes < 0 || file.sizeBytes > maxFileBytes) continue;
      selected.add(file);
    }
    selected.sort((a, b) => a.path.compareTo(b.path));
    return ShareManifest(
      entries: List.unmodifiable(selected),
      totalBytes: selected.fold(0, (sum, file) => sum + file.sizeBytes),
    );
  }

  static bool _isSafePath(String path) {
    if (path.isEmpty || path.startsWith('/') || path.contains('\\')) return false;
    final segments = path.split('/');
    return segments.every((segment) => segment.isNotEmpty && segment != '.' && segment != '..');
  }

  static bool _isExcluded(String path) {
    final lower = path.toLowerCase();
    return lower.startsWith('.dart_tool/') ||
        lower.startsWith('build/') ||
        lower.startsWith('.git/') ||
        lower.endsWith('.apk') ||
        lower.endsWith('.aab') ||
        lower.endsWith('.keystore');
  }
}
