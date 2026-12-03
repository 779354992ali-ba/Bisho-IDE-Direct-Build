# Unified language runtime execution

- Python now uses the same `executeRuntime` MethodChannel and native source-file runner as Node.js, Java, PHP, Ruby, Go, Rust, C/C++, Lua, Perl, and Bash.
- All supported local runtimes execute inside the existing dedicated Alpine 3.23.8 ARM64 rootfs through the already verified embedded PRoot launcher.
- Python readiness is checked with its existing interpreter/pip probe; other runtimes are checked against their installed Alpine package set before execution.
- Empty Python files remain valid programs; other runtime empty-source policy remains unchanged.
- Install and verify operations continue to require language-specific smoke tests. A package being present alone is not sufficient to mark a runtime as working.
- .NET remains explicitly partial, and Dart/Kotlin/Swift/PowerShell remain unavailable until real ARM64 package and execution tests are implemented.

Protected: the separate Flutter local-build engine/rootfs, embedded PRoot artifact, release signing configuration, package identity, and user project storage.
