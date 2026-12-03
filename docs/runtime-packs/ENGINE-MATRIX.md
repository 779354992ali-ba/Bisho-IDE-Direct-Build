# Bisho Runtime Pack build matrix

Lua 5.4.8 has a dedicated source-build workflow. This matrix adds isolated Alpine 3.23 ARM64/musl package-root builds for Node.js, Java JDK, PHP CLI, Ruby, Go, Rust, Clang C/C++, Perl, and Bash. Python remains on its existing canonical runtime path and is deliberately excluded.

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

No APK installation, app-side engine registration, release publication, Python replacement, PRoot modification, Flutter local build engine modification, or APK build is performed by these workflows.
