package com.bisho.myapp

/** Runtime packs shared by optional language servers. */
internal object LanguageServerRuntimeDependencies {
    private val serverIdsByRuntime = mapOf(
        "dart" to setOf("dart-analysis-server"),
        "python" to setOf("pyright"),
        "node" to setOf("pyright", "typescript-language-server"),
        "go" to setOf("gopls"),
        "clang" to setOf("clangd"),
        "rust" to setOf("rust-analyzer")
    )

    fun requiredServerIds(runtimeId: String): Set<String> =
        serverIdsByRuntime[runtimeId] ?: emptySet()

    fun activeDependents(
        runtimeId: String,
        activeServerIds: Collection<String>
    ): Set<String> = requiredServerIds(runtimeId).intersect(activeServerIds.toSet())
}
