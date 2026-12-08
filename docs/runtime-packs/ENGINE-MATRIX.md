# Bisho Runtime Pack build matrix

Lua 5.4.8 has a dedicated source-build workflow and is included in the coordinated release catalog. Kotlin bundles its own isolated JDK 17 so it can compile JVM source independently. This matrix adds isolated Alpine 3.23 ARM64/musl package-root builds for Python 3.12 + pip, Node.js, Java 17 JDK, PHP CLI, Ruby, Go, Rust, Clang C/C++, Perl, Bash, .NET 10 SDK, SQLite/SQL, and Kotlin 2.5.0. 

Each matrix job:
- runs on a native ARM64 GitHub runner;
- installs build-time Alpine packages into a private per-runtime root, never the app's existing rootfs;
- removes APK databases and caches before packaging;
- smoke-tests the runtime inside that isolated root;
- creates a manifest with actual archive size and SHA-256;
- validates archive paths, links, declared prefix, and digest;
- uploads a CI artifact only.

## Important compatibility gate

The matrix is a build-and-smoke-test stage, not a claim that every runtime is already compatible with Bisho IDE. Java/JDK, PHP extensions, Ruby gems, Node native modules, Go/Rust toolchains, and Clang sysroot/linker behavior require further app-side execution tests. A successful CI artifact must still pass extraction and execution inside the app's existing Alpine PRoot on a real Android ARM64 device before the runtime can be marked installed/ready.

After all matrix jobs, Kotlin and the Lua job succeed for the same commit, the matrix workflow publishes one immutable prerelease containing every archive, manifest, package inventory, and a runtime catalog. The app downloads the catalog and manifest, verifies the archive size and SHA-256, then uses the safe native extractor to install the pack into its isolated prefix. Python is included in the same immutable catalog and uses the same manifest, checksum, safe extraction, and PRoot smoke-test contract. The workflows do not modify PRoot or the Flutter local build engine and do not build the APK.


SQLite/SQL is added as an ARM64/musl pack candidate. It remains unavailable in the app catalog until the native ARM64 pack smoke test, manifest validation, and device-side PRoot installation/execution checks pass.
