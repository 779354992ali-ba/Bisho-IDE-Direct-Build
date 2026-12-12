package com.bisho.myapp

/**
 * Central allowlist for runtime-pack installation commands.
 * Paths are relative to the versioned, app-private runtime prefix.
 */
internal object RuntimePackPolicy {
    private val approvedCommands = mapOf(
        "python" to "usr/bin/python3",
        "dart" to "bin/dart",
        "lua" to "bin/lua",
        "node" to "usr/bin/node",
        "java" to "usr/lib/jvm/java-17-openjdk/bin/java",
        "php" to "usr/bin/php84",
        "ruby" to "usr/bin/ruby",
        "go" to "usr/bin/go",
        "rust" to "usr/bin/rustc",
        "clang" to "usr/bin/clang-21",
        "perl" to "usr/bin/perl",
        "bash" to "bin/bash",
        "dotnet" to "usr/bin/dotnet",
        "kotlin" to "kotlinc/bin/kotlinc",
        "sql" to "usr/bin/sqlite3",
        "r" to "usr/bin/Rscript",
        "typescript" to "bin/tsc",
        "powershell" to "usr/bin/pwsh",
        "elixir" to "usr/lib/elixir/bin/elixir",
        "haskell" to "usr/bin/runghc",
    )

    fun isApproved(runtimeId: String): Boolean = runtimeId in approvedCommands

    fun expectedCommand(runtimeId: String, prefix: String): String? =
        approvedCommands[runtimeId]?.let { relativePath -> "$prefix/$relativePath" }
}
