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

## Integration phases

1. **Catalog and resource policy (this change):** identify server profiles, project
   markers, executable probes, launch commands, and conservative concurrency limits.
2. **Verified package manager:** add signed/checksummed package manifests with pinned
   versions and ARM64 compatibility metadata. Do not install arbitrary package names
   or use unpinned `npm install -g` / `pip install` commands.
3. **Native stdio transport:** launch the process inside the existing PRoot rootfs and
   bridge stdin/stdout as framed JSON-RPC. Do not route LSP through the terminal's
   rendered text stream or the line-oriented runCommand API.
4. **Editor LSP client:** implement initialize/shutdown, document sync, completion,
   diagnostics, hover, signature help, definition, references, rename, and formatting.
5. **Lifecycle and storage UI:** shared package accounting, one-server scheduling,
   idle shutdown, cancellation, uninstall, and visible disk/RAM estimates.
6. **Validation:** unit tests, analyzer, Android build, and real ARM64 phone tests.

## Important implementation boundary

This phase intentionally does not claim that IntelliSense servers are installed or
running. No server binaries are downloaded, no rootfs is modified, and no APK build
is started. The existing lexical completion and structural diagnostics remain the
fallback until phases 2–4 are implemented and verified.
