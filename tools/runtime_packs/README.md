# Runtime pack tooling

This directory contains the v1 manifest contract and pre-publication validation.

## Validate a manifest

```sh
python3 tools/runtime_packs/validate_manifest.py tools/runtime_packs/runtime-pack.example.json
```

The example deliberately contains placeholder release metadata and is not downloadable.

## Validate a finished archive

```sh
python3 tools/runtime_packs/validate_manifest.py path/to/runtime-manifest.json path/to/runtime.tar.gz
```

The validator checks declared archive byte size, SHA-256, archive member paths, special files, and link escape attempts. New manifests also record `archive.expanded_size_bytes`, measured from regular files in the prepared prefix; the Android installer verifies this value against the bytes actually extracted before activating a pack. The app uses that value for its pre-download storage budget. It is a release gate, not a substitute for executing the pack's smoke test inside the target PRoot environment.

## Build requirements

A future pack recipe must pin every upstream input and produce a clean runtime prefix. Do not use the app's installed rootfs as a mutable build workspace. Do not include APK database files. Keep each runtime in its own prefix and declare libc/ABI dependencies in its manifest.

The CI workflow publishes immutable runtime-pack assets only after the complete ARM64 build matrix and Lua build pass for the same commit.

 
## Python 3.12 ARM64 pack

Python is built from Alpine 3.23 `python3` and `py3-pip` packages into its own `/opt/bisho/runtimes/python/3.12` prefix. The manifest sets `PYTHONHOME` to the isolated prefix so the relocated standard library and site-packages resolve without using the rootfs Python installation. The build smoke test imports `pip`, `ssl`, `sqlite3`, and `venv`; device readiness still requires the app-side PRoot install and verify flow.
