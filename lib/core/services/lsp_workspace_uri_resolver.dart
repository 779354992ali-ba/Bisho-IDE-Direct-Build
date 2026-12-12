/// Resolves LSP's staged workspace file URIs to safe project-relative paths.
class LspWorkspaceUriResolver {
  const LspWorkspaceUriResolver._();

  static String? relativePathFor(
    String rawUri, {
    String workspaceRoot = '/workspace/project',
  }) {
    final uri = Uri.tryParse(rawUri);
    if (uri == null || uri.scheme != 'file' || uri.authority.isNotEmpty) return null;
    final rootSegments = workspaceRoot
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    final targetSegments = uri.pathSegments;
    if (targetSegments.length <= rootSegments.length) return null;
    for (var i = 0; i < rootSegments.length; i++) {
      if (targetSegments[i] != rootSegments[i]) return null;
    }
    final segments = targetSegments.sublist(rootSegments.length);
    if (segments.any((segment) =>
        segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains('\\'))) {
      return null;
    }
    return segments.join('/');
  }
}
