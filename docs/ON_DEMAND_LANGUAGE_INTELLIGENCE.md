# On-demand language intelligence

## Product constraints

- Keep the Android APK free of language-server binaries.
- Reuse the single app-private Alpine ARM64 PRoot rootfs and language runtime packs.
- Share one staged project workspace between terminal sessions and LSP; do not duplicate large projects.
- Keep at most one semantic server active by default.
- Stop an idle server after 90 seconds; never delete shared runtime packs or build caches.
- Probe executables before launch. Missing servers are reported as unavailable; no package is installed automatically.
- Optional server installation must show verified download size and required free space, support cancellation, and use pinned ARM64-compatible packages.

## Implemented in this branch

- Server catalog with project markers, required shared runtime-pack IDs, executable names, launch commands, and memory classes.
- Conservative one-server resource policy.
- Native process launch inside the existing validated PRoot workspace, reusing current rootfs, user overlay, mounts, and runtime PATH.
- Separate binary stdio bridge for LSP; it does not use terminal PTY rendering, ANSI parsing, or line-oriented shell commands.
- Executable preflight, 90-second idle shutdown, and process cleanup when the Flutter engine detaches.
- Dart JSON-RPC client with Content-Length framing, UTF-8 byte lengths, bounded frames, initialize/shutdown, document open/change/save/close, completion, hover, signature help, definition, references, rename, document symbols, formatting, and diagnostics notifications.
- Safe handling for common server-to-client LSP requests; workspace edits are not applied automatically.

- The LSP client now exposes a guarded `workspace/applyEdit` callback contract. It advertises `workspace.applyEdit` only when the editor registers a persistence handler, returns `applied: true` only after that handler confirms success, and converts persistence/rollback failures into a rejected response. The editor has not yet registered the SAF multi-file handler, so server-initiated workspace edits remain safely disabled in the current UI.
- A pure multi-file WorkspaceEdit preflight planner that validates file-URI membership, document versions, UTF-16 ranges, and overlapping edits, then computes every replacement in memory without writing files.
- The fullscreen editor now registers the guarded `workspace/applyEdit` handler. It resolves SAF-backed project paths from the trusted project tree, accepts edits only for files already open in editor tabs, persists the complete validated edit set through the rollback-capable SAF transaction, and updates editor buffers only after all writes succeed. Unopened files, external URIs, resource operations, and incomplete project scans are rejected without partial success.
- Shared workspace coordinator: terminal sessions and LSP reuse one staged project copy, with leases preventing either side from deleting a workspace still in use.
- Exact SAF document-to-relative-path resolution for nested files.
- Fullscreen editor IntelliSense toggle, explicit on-demand startup, document synchronization, LSP completion suggestions, and combined structural/LSP diagnostics.
- LSP hover, signature help, same-file go-to-definition, references listing, formatting, and guarded same-file symbol rename (multi-file workspace edits are rejected rather than partially applied).
- Unit tests cover UTF-8 lengths, partial frames, concatenated frames, frame-size limits, catalog selection, and resource policy. The no-APK static validation workflow runs Flutter analysis and tests only.

## Remaining work before this is user-ready

1. Add the verified optional package manager with pinned versions, ARM64 checksums, accurate download-size/free-space checks, cancellation, shared storage, and safe uninstall.
2. Validate Dart Analysis Server through the existing Dart runtime; validate optional servers individually only after their packages are available.
3. Extend the SAF WorkspaceEdit bridge from currently open tabs to safely loaded workspace documents, then complete cross-file go-to-definition and reference navigation. Add integration tests for SAF URI mapping and editor-buffer synchronization.
4. Run static analysis and unit tests, then the final Android build and real ARM64 device tests only after all development work is complete.

## Important boundary

The editor launches a server only after the user explicitly enables IntelliSense. Dart Analysis Server is the first target because it can use the existing shared Dart runtime. Flutter SDK package resolution still needs a verified SDK bind into the runtime PRoot; until then, Dart syntax and local analysis can work while Flutter SDK imports may remain unresolved. Other catalog entries remain unavailable until their optional packages are installed through the verified package manager. No server binaries have been downloaded, no Alpine packages or rootfs files have been changed, and no APK build has been started. Existing lexical completion and structural diagnostics remain active as the fallback.


### Transaction safety note

Before the first persistent write, the workspace edit transaction now verifies that every changed document has an original-content rollback snapshot. This prevents a late missing-snapshot error from causing avoidable writes followed by rollback. The SAF adapter uses the existing typed `SafFileService.saveFile` API and writes UTF-8 bytes to trusted project-tree targets. This is compensating rollback, not a filesystem-wide atomic commit; provider-level rollback failures are surfaced explicitly.
