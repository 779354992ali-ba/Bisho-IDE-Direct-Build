# Package 101/102 — language runtime integration notes

## Integrated behaviour
- Language-runtime operations use the dedicated Alpine ARM64 rootfs and app-private APK database/config/cache mounts. The Linux/PRoot build engine is a separate protected subsystem.
- APKINDEX cleanup removes only empty/partial entries or gzip archives that fail validation; valid indexes, package archives, the APK database, and user projects are preserved.
- Diagnostics capture host permissions before PRoot probes and do not invoke permission/network repair helpers first.
- Python smoke testing accepts either `pip3` or `python3 -m pip`.
- Install, update, and explicit verification run a language-specific smoke test. .NET remains `partial` because its probe checks SDK/runtime availability but does not build a sample project.
- Runtime status is persisted separately from the rootfs. Structured failures expose stage, category, and the bounded operation report.
- The runtime manager follows the active Material color scheme; persisted accent presets and density settings are already present.

## Protected scope
- `applicationId` remains `com.bisho.myapp`.
- `bisho-local-build-engine`, its rootfs, signing configuration, package identity, versionCode, and project storage are not changed.

## Validation
GitHub Actions is used for Flutter/Kotlin tests and Android build validation. Device/PRoot behaviour and signing-certificate compatibility require separate verification.
