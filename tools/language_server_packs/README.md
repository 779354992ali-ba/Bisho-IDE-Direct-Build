# Optional ARM64 language-server packages

This directory contains the strict package contract and deterministic archive packager for the five optional LSP servers:

- `pyright` (Node.js runtime pack)
- `typescript-language-server` (Node.js runtime pack)
- `gopls` (Go runtime pack)
- `clangd` (Clang runtime pack)
- `rust-analyzer` (Rust runtime pack)

The application installer accepts only ARM64 Linux packages built for Alpine/musl. Build and smoke-test the staged files on an ARM64 Alpine 3.23 environment that matches the app's PRoot ABI. Do not package binaries copied from a glibc distribution.

## Staging layout

Each package staging directory represents the contents of one immutable version directory. The generated TAR entries are rooted at `opt/bisho/language-servers/<package-id>/<version>/` (the exact prefix expected by the Android installer), even though the staging directory itself contains only the version directory's contents. It must contain only regular files and directories; symbolic links, hard links represented as links, device nodes, sockets, and other special entries are rejected. The fixed server executable paths are:

| Package | Required executable | Shared runtime dependency |
|---|---|---|
| `pyright` | `bin/pyright-langserver` | `node` |
| `typescript-language-server` | `bin/typescript-language-server` | `node` |
| `gopls` | `bin/gopls` | `go` |
| `clangd` | `bin/clangd` | `clang` |
| `rust-analyzer` | `bin/rust-analyzer` | `rust` |

For Node-based servers, include the required package files under `node_modules/` and provide a small executable shell wrapper at the fixed path. The wrapper must invoke the entrypoint from the package tree using the shared `node` runtime; do not copy a generated `node_modules/.bin` symlink into the archive.

## Package an already-built server

The packager deliberately does not download or compile upstream projects. It takes a staged directory that has already been built and smoke-tested in the target Alpine ARM64 environment:

```sh
export RELEASE_TAG="language-server-packs-$GITHUB_SHA"
python3 tools/language_server_packs/package_language_server.py \
  --package-id pyright \
  --version 1.1.400 \
  --staging-dir dist/staging/pyright \
  --release-tag "$RELEASE_TAG" \
  --display-name "Pyright" \
  --server-path bin/pyright-langserver \
  --smoke-arg=--version \
  --license MIT \
  --source https://github.com/microsoft/pyright \
  --output-dir dist/language-server-packs
```

Use the actual upstream version and license for every package. The example version above is illustrative and is not a published Bisho artifact.

## Reproducibility and safety

- Files are archived in sorted path order with normalized ownership and timestamps and a zeroed gzip timestamp.
- Absolute paths, traversal segments, backslashes, symlinks, special files, excessive file counts, archives over 512 MiB, and expanded trees over 1 GiB are rejected.
- The measured expanded size includes every regular file byte and is written to the manifest for native extraction verification.
- SHA-256 is streamed from the finished archive; it is never guessed or copied from upstream metadata.
- The generated manifest pins the repository and immutable 40-character commit release tag, fixed executable path, exact runtime dependency set, smoke-test arguments, source, and license.
- Run the packager and catalog-builder tests and both JSON Schema validators before publishing. After upload, place the five manifests and archives together and run `python3 tools/language_server_packs/build_catalog.py --input-dir dist/language-server-packs --release-tag "$RELEASE_TAG" --output dist/language-server-packs/server-catalog.json`. The catalog builder requires all five IDs, verifies each local archive size and SHA-256, rejects mixed release tags, enforces each package's exact runtime dependency set, versioned install prefix, approved server executable path, and package-specific archive filename, then validates every manifest plus the complete catalog against the checked-in JSON Schemas. Fetch each published asset and verify its size and SHA-256 again before switching the app's catalog pointer.
- Publish the five archives, five manifests, and `server-catalog.json` under one immutable `language-server-packs-<commit-sha>` release. The opt-in workflow then uploads only `server-catalog.json` to the mutable `language-server-packs-latest` release (creating it when absent) and downloads it again for a byte-for-byte verification. The application reads this latest pointer, while every archive URL inside the catalog remains pinned to the immutable release.

The packager is a packaging and metadata-validation step, not proof that an upstream executable is compatible. Release publication remains blocked until all five ARM64/musl builds pass their real smoke tests and license/source review.

## Native ARM64 candidate workflow

The repository includes `.github/workflows/build-language-server-packs-arm64.yml`. It runs on a native `ubuntu-24.04-arm` runner and builds the candidate packages inside Alpine 3.23 ARM64 rather than relying on QEMU. The workflow:

- installs pinned npm packages and builds `gopls` for the runner's ARM64 architecture;
- obtains `clangd` and `rust-analyzer` from the Alpine ARM64 repositories, then checks their executable format and dynamic-library requirements;
- runs version/smoke commands before packaging, validates the complete five-package catalog, and uploads a 14-day candidate artifact;
- does not build the Android APK and does not publish a GitHub release by default. When publication is explicitly enabled, it first creates the immutable package release and then updates and verifies the mutable `language-server-packs-latest` catalog asset.

Run it manually from GitHub Actions after reviewing the pinned tool versions and Alpine package availability. The `publish_release` input defaults to `false`; enable it only after reviewing the candidate artifact, licenses, linked-library requirements, and on-device compatibility. A successful packaging workflow is not a substitute for testing the installed packages inside the app's actual PRoot runtime.
