# Bisho Runtime Packs — Architecture v1

## Goal

Install language runtimes on ARM64 Android without running Alpine `apk add` on the phone. CI/build hosts produce immutable, versioned archives; the app downloads, verifies, stages, and activates them. This removes APK database writes from the device-side installation path.

## Non-negotiable compatibility boundaries

- Keep the existing Flutter local build engine, verified PRoot executable, and rootfs archive unchanged.
- Python is packaged as an isolated ARM64/musl Runtime Pack at `/opt/bisho/runtimes/python/3.12`. Python execution, pip, and Flask web preview use this prefix; the old rootfs Python is retained only as compatibility data and is not the managed execution target.
- Runtime packs are opt-in and isolated. Do not mutate the shared Alpine rootfs or its APK database.
- All execution continues through the existing PRoot/MethodChannel host. A runtime pack contributes a command and environment only; it does not introduce a second execution host.
- A pack is not "installed" or "ready" until archive integrity, manifest compatibility, executable presence, shared-library checks, and a real smoke test pass.
- Never claim support for a language just because its archive extracted successfully.

## Layout

The app-owned runtime store is:

```text
filesDir/bisho-language-runtimes/
  packs/
    <runtime-id>/
      <version>/
        runtime.tar.gz
        runtime-manifest.json
        SHA256SUMS
  staging/
  active/
    <runtime-id>.json
```

Use app-private storage by default. A future storage abstraction may place large immutable archives on user-selected external storage, but activation metadata and verified state remain app-controlled. External storage is not assumed executable; executables are staged into app-private storage before activation.

## Pack isolation model

Each language pack unpacks into its own prefix:

`/opt/bisho/runtimes/<runtime-id>/<version>`

A pack must not overwrite files in `/usr`, `/lib/apk/db`, `/var/lib/apk`, or another runtime prefix. Shared libraries must be either:
1. provided inside that runtime prefix and referenced with a pack-local loader path, or
2. explicitly declared as compatible dependencies from the pinned base image.

Do not mix musl and glibc artifacts. The manifest records libc and ABI so the host can reject incompatible packs before extraction.

## Build and release pipeline

1. Pin source release, upstream checksum, toolchain, and ARM64 target in a build recipe.
2. Build/download packages on CI, never on the phone.
3. Assemble a clean prefix and run the declared smoke tests inside the target-compatible ARM64 environment (native runner or emulation).
4. Reject absolute paths, parent traversal, device nodes, and links escaping the prefix.
5. Create a deterministic archive and SHA-256 checksum.
6. Publish the archive and JSON manifest as versioned release assets.
7. App downloads to a temporary file, checks byte limit and SHA-256, validates manifest/ABI, safely extracts to staging, runs a smoke test via the existing PRoot host, then atomically switches active metadata.
8. On failure, remove staging only; preserve the previous active runtime.

## Manifest contract

See `runtime-pack.schema.json` and `runtime-pack.example.json`. Required facts include runtime id/version, ARM64 architecture, libc/ABI, archive size and SHA-256, prefix, executable, file extensions, environment, shared-library requirements, and smoke test.

Artifact URLs must be HTTPS and point to a release asset controlled by this project. Do not put mutable "latest" URLs in a released manifest.

## Initial rollout

Phase 1 (this branch): architecture contract, manifest schema/example, packager and validator. No app execution behavior changes and no runtime binaries are asserted as available.

Phase 2: CI recipes and verified Python-compatible test pack, without replacing the existing Python installation or canonical execution path.

Phase 3: add one runtime at a time after ARM64/PRoot smoke tests; wire installer and runtime registry to the existing host.

Phase 4: optional migration of Python only after parity tests, rollback support, and explicit user-facing confirmation. The current Python route remains the fallback.

## Runtime rollout order

Start with compact, low-dependency runtimes (Lua, Bash, Perl, PHP CLI, Node.js), then Ruby and Java. Go, Rust, and C/C++ toolchains are larger and need separate disk-space warnings and linker/sysroot validation. This is a proposed order, not a support claim.

## Acceptance checklist

- [ ] Device installation performs no `apk add`, `apk update`, or APK database mutation.
- [ ] Manifest schema and archive checksum validate before extraction.
- [ ] Extraction rejects path traversal and escaping symlinks.
- [ ] Incompatible architecture/libc/ABI is rejected before activation.
- [ ] Existing active pack survives failed update.
- [ ] Real smoke test runs through the existing PRoot execution channel.
- [ ] Python canonical route and verified Flutter/PRoot build assets are unchanged.
