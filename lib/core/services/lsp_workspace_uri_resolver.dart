/// Resolves LSP's staged workspace file URIs to safe project-relative paths.
class LspWorkspaceUriResolver {
  const LspWorkspaceUriResolver._();

  static String? relativePathFor(
    String rawUri, {
    String workspaceRoot = '/workspace/project',
  }) {
    final uri = Uri.tryParse(rawUri);
    if (uri == null || uri.scheme != 'file' || uri.hasAuthority) return null;
    final root = workspaceRoot.endsWith('/')
        ? workspaceRoot.substring(0, workspaceRoot.length - 1)
        : workspaceRoot;
    final prefix = '$root/';
    final path = uri.path;
    if (!path.startsWith(prefix)) return null;
    final relative = path.substring(prefix.length);
    if (relative.isEmpty) return null;
    final segments = relative.split('/');
    if (segments.any((segment) =>
        segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains('\\'))) {
      return null;
    }
    return relative;
  }
}
