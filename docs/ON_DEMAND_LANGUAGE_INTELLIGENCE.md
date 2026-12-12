# On-demand language intelligence

## Product constraints

- Keep the Android APK free of language-server binaries.
- Reuse the single existing app-private Alpine ARM64 PRoot rootfs and language runtime packs.
- Store optional server packages in one shared location, never inside each project.
- Probe a server before advertising it as ready; catalog metadata is not proof that it is installed.
- Start at most one semantic server by default. Heavy servers (TypeScript, clangd,
  rust-analyzer) are serialized and stopped when their project is closed or idle.
- Never remove runtime packs or shared caches as part of server cleanup.
- Show the download size and required free space before installation; support cancel,
  uninstall, and retaining the lightweight lexical editor when a server is unavailable.

undefined
