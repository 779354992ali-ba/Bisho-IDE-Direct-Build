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

    /**
     * Executes removal only after proving no active server depends on the pack.
     * Kept pure apart from the supplied action so the safety boundary is testable.
     */
    fun <T> removeIfUnused(
        runtimeId: String,
        activeServerIds: Collection<String>,
        removeAction: () -> T
    ): T {
        val dependents = activeDependents(runtimeId, activeServerIds)
        if (dependents.isNotEmpty()) {
            throw IllegalStateException(
                "لا يمكن إزالة حزمة $runtimeId أثناء تشغيل خادم ${dependents.joinToString()}؛ " +
                    "أوقف خادم IntelliSense أولاً ثم أعد المحاولة."
            )
        }
        return removeAction()
    }
}
