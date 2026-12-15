# On-demand language intelligence

## Product constraints

- Keep the Android APK free of language-server binaries.
- Reuse the single app-private Alpine ARM64 PRoot rootfs and language runtime packs.
- Share one staged project workspace between terminal sessions and LSP; do not duplicate large projects.
- Keep at most one semantic server active by default.
- Stop an idle server after 90 seconds; never delete shared runtime packs or build caches.
- Probe executables before launch. Missing servers are reported as unavailable; no package is installed automatically.
- Optional server/runtime-pack installation must show the verified archive size and required free space before downloading, check free inodes, support cancellation, and use pinned ARM64-compatible packages.

## Implemented in this branch

- Server catalog with project markers, required shared runtime-pack IDs, executable names, launch commands, and memory classes.
- Conservative one-server resource policy.
- Native process launch inside the existing validated PRoot workspace, reusing current rootfs, user overlay, mounts, and runtime PATH.
- Separate binary stdio bridge for LSP; it does not use terminal PTY rendering, ANSI parsing, or line-oriented shell commands.
- Executable preflight, 90-second idle shutdown measured from editor-to-server traffic (server output alone does not reset the timer), cleanup of failed startup staging, and process cleanup when the Flutter engine detaches.
- Runtime-pack removal is serialized with LSP probes and server starts; a pack required by an active server (for example Node while Pyright or TypeScript LS is running) cannot be removed until that server stops.
- Runtime-pack downloads now query Android's app-private free bytes/inodes before network transfer, reject concurrent installs, and calculate a conservative archive + expanded-tree + safety-reserve budget. New pack manifests include measured `expanded_size_bytes`; native extraction checks the declared size against the bytes actually written before activating the pack. Older manifests without that field use a conservative estimate and retain per-file extraction capacity checks.
- Dart JSON-RPC client with strict single `Content-Length` framing, UTF-8 byte lengths, bounded frames, malformed-frame buffer reset, initialize/shutdown, document open/change/save/close, completion, hover, signature help, definition, references, rename, document symbols, formatting, and diagnostics notifications.

- The LSP client exposes a guarded `workspace/applyEdit` callback contract. It advertises `workspace.applyEdit` only while the editor registers a persistence handler, and returns `applied: true` only after the SAF transaction confirms success.
- A pure multi-file WorkspaceEdit preflight planner that validates file-URI membership, document versions, UTF-16 ranges, and overlapping edits, then computes every replacement in memory without writing files.
- The fullscreen editor registers the guarded `workspace/applyEdit` handler. It resolves requested file URIs against the trusted SAF project tree, uses in-memory text for open tabs (preserving unsaved edits), and lazily reads only requested unopened files. A 32-document limit, 1 MB per unopened file limit, and 4 MB aggregate read limit bound memory use. External URIs, paths outside the project, resource operations, oversized/non-UTF-8 files, and incomplete project scans are rejected. The validated multi-file set is persisted through the rollback-capable SAF transaction; open editor buffers update only after all writes succeed.
- Shared workspace coordinator: terminal sessions and LSP reuse one staged project copy, with leases preventing either side from deleting a workspace still in use.
- Exact SAF document-to-relative-path resolution for nested files.
- A tested LSP URI resolver converts decoded virtual workspace paths into project-relative paths and rejects non-file schemes, external roots, traversal segments, and malformed paths before the SAF tree lookup.
- Fullscreen editor IntelliSense toggle, explicit on-demand startup, document synchronization, LSP completion suggestions, and combined structural/LSP diagnostics.
- Lightweight cross-file completion indexes declarations from sibling source files using only SAF-backed project entries, preferring unsaved text from open tabs. The index is on-demand, refreshes after workspace edits and editor-context changes, expires after 20 seconds, and is bounded to 48 files, 64 KB per file, and 256 KB total source bytes; generated/dependency directories and unsafe relative paths are excluded.
- Bounded cross-file lexical completions for Dart, Python, JavaScript/TypeScript, Java/Kotlin, Swift, C/C++, Go, Rust, PHP, Ruby, Bash, CSS, HTML/XML, and SQL. The index is built lazily only after the user types a completion prefix, reads only supported source files from the trusted SAF project tree, reuses unsaved buffers from open tabs, and excludes the active document. It caps the scan at 600 tree entries, 48 source files, 64 KB per file, 256 KB aggregate source bytes, and 100 declaration candidates; unsupported, oversized, and invalid UTF-8 files are skipped. The index is cached per project/language/document route and never starts or downloads a language server.
- Structural diagnostics now recognize multiline triple-quoted strings in Dart, Python, Kotlin, Swift, Java text blocks, and C# raw strings, avoiding false unmatched-bracket reports inside those literals.
- LSP diagnostics are parsed by a small pure helper: notifications for other documents, stale/non-integer versions, and malformed positions are ignored; valid positions use UTF-16 offsets and out-of-line columns are safely clamped. Unversioned notifications remain accepted for servers that omit the optional version field.
- Local completion keyword catalogs now cover Java, Kotlin, Swift, C/C++, C#, Go, Rust, PHP, Ruby, Bash, PowerShell, Lua, and Haskell in addition to the existing Dart, JavaScript, TypeScript, Python, HTML, CSS, and SQL catalogs.
- LSP completion responses are normalized from both CompletionList and array forms (including the client's wrapped array response), prefer insertText with label fallback, deliberately avoid textEdit without applying its range, strip snippet placeholders safely, de-duplicate candidates, honor sortText, and cap the visible candidate list to eight lightweight strings.
- Full-document `didChange` notifications are serialized through a lightweight future queue. When rapid edits arrive, stale queued snapshots are skipped, document versions remain monotonic, and completion requests run outside the write queue so a slow completion response cannot block newer edits. In-flight completion responses are invalidated immediately on each editor change, before the debounce expires, and old suggestions are cleared with stale diagnostics.
- The single active LSP process follows the selected editor tab: it closes the previous document and opens the new SAF-backed file, rejects unsupported/oversized tabs without starting another server, and guards asynchronous switches against stale tab selections. This prevents edits and completions from being sent to a previous file after switching tabs.
- LSP hover, signature help, go-to-definition across project files, clickable references navigation, formatting, and symbol rename routed through the validated multi-file SAF WorkspaceEdit transaction. The editor's one-tap format control prefers the active language server and falls back to the safe local formatter when no server is active; asynchronous formatting results are discarded if the document text, tab, or server session changed while the request was in flight. Navigation resolves target URIs against the trusted SAF project tree, opens only the selected text file, applies the returned UTF-16 line/column, and rejects files outside the project or files larger than 1 MB. Rename results affecting several project files are preflighted and persisted with rollback; external paths, unsupported resource operations, stale versions, and unsafe edits remain rejected.
- LSP formatting edits are validated before touching the editor: malformed positions, out-of-range UTF-16 offsets, and overlapping or duplicate edits are rejected as a whole rather than clamped or partially applied. The validation is covered by focused unit tests.
- Unit tests cover UTF-8 lengths, partial frames, concatenated frames, frame-size limits, catalog selection, resource policy, and LSP diagnostic version/position validation. The no-APK static validation workflow runs Flutter analysis and tests only.

## Optional language-server installer and UI (implemented; ARM64 packages published)

- Added an independent native installer under `/opt/bisho/language-servers/<id>/<version>`; it does not reuse or modify the 20 runtime-pack IDs or their install policy.
- The installer revalidates package identity, ARM64/musl ABI, pinned release URL, exact archive size, SHA-256, measured expanded size, fixed executable path, and exact runtime dependencies before extraction.
- TAR extraction is bounded by archive metadata, expanded bytes, entry count, and available inodes; it rejects traversal, duplicate paths, links, and special files. It stages into a versioned directory, preserves the previous version for rollback, and activates only after the manifest smoke test succeeds inside the existing PRoot rootfs.
- The native bridge exposes explicit install/update/verify operations. Package replacement is serialized against server startup and refused while that same server process is active. The LSP process manager launches optional servers only from the active version marker and fixed executable paths, never by resolving an arbitrary command from PATH.
- Added a Dart download service that checks required runtime packs before downloading, validates the immutable catalog, performs byte/inode preflight, streams to a temporary file, verifies SHA-256, and only then calls the native installer. Cancellation closes the active HTTP client; native extraction is not advertised as cancellable. The UI therefore offers cancellation only during the network phase and switches to a non-cancellable status while the native installer performs its atomic staging, smoke test, and activation.
- Added a dedicated optional-server panel to the Language Runtimes screen. Each package is installed explicitly by the user; there is no background download or automatic server startup.
- The panel now fetches and validates the published catalog before enabling installation. Packages absent from the current immutable catalog are visibly marked as not published and cannot be installed from a misleading button; a catalog/network failure is surfaced as status text. This keeps UI availability aligned with real release assets.
- All five downloadable server profiles (Pyright, TypeScript Language Server, gopls, clangd, and rust-analyzer) are now consistently classified as optional packages, matching the installer and package panel; a regression test covers the full set.
- The Dart manifest trust-boundary parser rejects actual NUL code units in smoke-test arguments (not merely the two-character text `\\x00`), with a focused regression test.
- These are implementation capabilities. The immutable ARM64 catalog and all five server archives are now published in the immutable GitHub release `language-server-packs-d5b2dc21e01de39827c204407d5c80e59553d258`. The package build workflow verified the archive sizes, SHA-256 values, catalog membership, and real-server JSON-RPC initialize/shutdown smoke tests before publication. The app still requires the user to install each optional server explicitly.

## Optional language-server package contract (implemented; delivery verified)

- Added `tools/language_server_packs/language-server-pack.schema.json` for immutable, versioned ARM64 Alpine/musl server archives. It pins the GitHub repository and release-tag shape, limits archive/expanded sizes, requires SHA-256, executable path, runtime dependencies, smoke-test arguments, license, and upstream source.
- Added `LanguageServerPackageManifest` as a strict Dart trust-boundary parser. It rejects unknown fields, package-ID mismatches, non-ARM64/non-musl artifacts, non-HTTPS or unpinned hosts/paths, invalid hashes/sizes, dependency mismatches, path traversal, mutable install prefixes, malformed smoke tests, and missing license/source metadata.
- Added focused unit tests for valid metadata and each rejection class. The no-APK validation workflow now triggers on the new parser, tests, schema, and tooling paths and validates the JSON Schema itself.
- This is the package contract and validation foundation. Reproducible ARM64/musl packages have now been built and published for all five supported servers. The published catalog pins the immutable release tag and archive checksums. Publication does not by itself prove installation or execution on the target Android device.

### Immutable language-server catalog validation (implemented)

- Added `language-server-catalog.schema.json` and a Dart catalog parser. The catalog is pinned to one immutable `language-server-packs-<40-char-commit>` release tag; every package archive must belong to that exact release.
- Catalog parsing rejects unsupported IDs, duplicate/empty/oversized package sets, wrong ABI/platform, unknown fields, malformed package manifests, and mixed release tags.
- The package manifest parser now also rejects unknown nested fields and unbounded smoke-test arguments, and validates the upstream source URL without credentials, query strings, or fragments.
- CI validates both JSON Schema definitions and runs the focused catalog/manifest tests as part of the existing no-APK workflow.
- This still does not imply that a catalog or binary artifact has been published. There are no real server-package URLs, hashes, or executables to install yet.

## Remaining release gates (not represented as completed)

The editor-side implementation, SAF WorkspaceEdit transaction, bounded workspace index, process lifecycle guards, and no-APK validation are implemented in this branch. The following are separate release gates and must not be claimed as complete until their artifacts or device evidence exist:

1. **Optional language-server package delivery: completed.** The immutable catalog and five pinned ARM64/musl archives are published under `language-server-packs-d5b2dc21e01de39827c204407d5c80e59553d258`; package build, manifest/catalog validation, archive checksums/sizes, and real-process JSON-RPC initialize/shutdown smoke tests passed. Packages remain opt-in and are not bundled in the APK.
2. **Full language-server feature verification: partially complete.** The five real server processes pass protocol initialize/shutdown smoke tests. Full document synchronization, diagnostics, completion, hover, signature help, definition, references, rename, and formatting still need end-to-end execution against installed servers; Dart Analysis Server also needs verification against the installed Dart runtime.
3. **Android SAF/device verification: pending.** Exercise optional package download/install/activation and server launch inside the app's existing PRoot rootfs, then nested project files, unopened-file WorkspaceEdits, rollback behavior, open-buffer synchronization, cross-file navigation, and UTF-16 cursor placement against Android SAF on the target ARM64 device. Unit tests and hosted protocol smoke tests do not replace this device test.
4. **Final release: pending.** After the above gates, run the single final APK build and verify signature continuity plus install/launch upgrade over version 406 without deleting app data. No APK build is part of the current development validation.

## Latest process-lifecycle hardening

- A stopping LSP session remains registered as an active runtime dependency until its process has actually exited. This closes the window in which a runtime pack could be removed while the process was still terminating.
- Session cleanup is idempotent across the process-exit watcher and explicit-stop waiter, so the temporary PRoot session directory is cleaned at most once even when both paths complete concurrently.
- Runtime-pack removal, process start, and executable probing are serialized at the native process-manager boundary.

## Important boundary

The editor launches a server only after the user explicitly enables IntelliSense. Dart Analysis Server is the first target because it can use the existing shared Dart runtime. Flutter SDK package resolution still needs a verified SDK bind into the runtime PRoot; until then, Dart syntax and local analysis can work while Flutter SDK imports may remain unresolved. Other catalog entries remain unavailable until their optional packages are published and installed through the verified package manager. No server binaries have been downloaded and no Alpine runtime files have been changed in this development session; no APK build has been started. Existing lexical completion and structural diagnostics remain active as the fallback.


### Transaction safety note

Before the first persistent write, the workspace edit transaction now verifies that every changed document has an original-content rollback snapshot. This prevents a late missing-snapshot error from causing avoidable writes followed by rollback. The SAF adapter uses the existing typed `SafFileService.saveFile` API and writes UTF-8 bytes to trusted project-tree targets. This is compensating rollback, not a filesystem-wide atomic commit; provider-level rollback failures are surfaced explicitly.
