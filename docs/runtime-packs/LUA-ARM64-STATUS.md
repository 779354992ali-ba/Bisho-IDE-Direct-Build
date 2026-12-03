# Lua ARM64 Runtime Pack

The first concrete pack target is Lua 5.4.8 for Android/Linux AArch64 using Alpine musl.

## Build

The workflow `.github/workflows/build-lua-runtime-pack.yml` builds on a native ARM64 GitHub runner and inside Alpine 3.23. It uploads a validated artifact; the combined release job publishes Lua with the other runtime packs only after both workflows pass for the same commit. It downloads the official Lua source archive and verifies the published SHA-256 before compiling.

Source: https://www.lua.org/ftp/lua-5.4.8.tar.gz

Expected source SHA-256:

`4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae`

## Pack layout

The archive installs under:

`/opt/bisho/runtimes/lua/5.4.8`

The manifest records the runtime command, Lua file extension, musl ABI, required system library, smoke command, archive byte size, and archive SHA-256.

## Release gate

A pack is not considered device-ready until all of the following pass:

1. Native ARM64 compilation and Lua interpreter smoke tests.
2. Manifest and archive path/link/checksum validation.
3. ELF architecture and dynamic dependency inspection.
4. Execution through the app's existing PRoot/Alpine environment on a real supported Android device.

The coordinated release publishes an immutable prerelease and a `runtime-catalog.json` only after every matrix runtime and Lua pass. The app verifies the catalog, manifest, archive size, and SHA-256 before invoking the native path-safe extractor. Device execution still requires a real Galaxy A32/Android ARM64 PRoot test before any engine is declared production-ready.
