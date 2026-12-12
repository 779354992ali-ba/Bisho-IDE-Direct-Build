# On-demand language intelligence

## Product constraints

- Keep the Android APK free of language-server binaries.
- Reuse the single existing app-private Alpine ARM64 PRoot rootfs and language runtime packs.
- Store optional server packages in one shared location, never inside each project.
- Probe a server before advertising it as ready; catalog metadata is not proof that it is installed.
- Start at most one semantic server by default. Heavy servers (TypeScript, clangd, rust-analyzer) are serialized and stopped when idle or the Flutter engine detaches.
- Never remove runtime packs or shared caches as part of server cleanup.
- Show the download size and required free space before optional installation; support cancel and uninstall.
- Keep the lightweight lexical editor active when an LSP is unavailable.

## Implemented in this branch

- Server catalog with project markers, required shared runtime-pack IDs, executable names, launch commands, and memory classes.
- A conservative policy allowing one semantic server at a time.
- Native process launch inside the existing validated PRoot workspace, reusing the current rootfs, user overlay, mounts, and runtime PATH.
- A separate binary stdio bridge for LSP. It does not use the terminal PTY, terminal rendering, ANSI parsing, or the line-oriented shell command API.
- Executable preflight before launch. Missing server binaries produce a clear unavailable message; no package is installed automatically.
- A 90-second idle shutdown policy and process cleanup when the Flutter engine detaches.
- Dart JSON-RPC client with Content-Length framing, UTF-8 byte lengths, bounded frames, initialize/shutdown, document open/change/save/close, completion, hover, signature help, definition, references, rename, document symbols, formatting, and incoming diagnostics notifications.
- Safe handling for common server-to-client LSP requests; workspace edits are not applied automatically.
- Unit tests authored for UTF-8 lengths, partial frames, concatenated frames, and message-size limits. Tests have not been run.

## Remaining work before this is user-ready

1. Connect the editor to a shared staged project workspace and map SAF document URIs to exact relative file paths. Do not create a second full project copy if the terminal already owns a staged workspace.
2. Add the optional package manager with pinned versions, ARM64 compatibility checks, checksums, accurate download-size/free-space checks, cancellation, shared storage, and safe uninstall.
3. Add editor UI for server readiness, explicit optional installation, diagnostics, completion, hover, navigation, rename, and formatting.
4. Validate Dart Analysis Server against the existing Dart runtime, then validate optional servers individually.
5. Run static analysis and unit tests, then the final Android build and real ARM64 device tests only after all development work is complete.

## Important boundary

The transport and protocol client are implemented, but the editor does not yet launch servers automatically. The exact SAF-to-staged-file mapping and shared-workspace lifecycle must be completed first. No server binaries have been downloaded, no Alpine packages or rootfs files have been changed, and no APK build has been started. The existing lexical completion and structural diagnostics remain the active fallback.
