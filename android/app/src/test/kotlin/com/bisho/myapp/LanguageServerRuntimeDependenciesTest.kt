package com.bisho.myapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LanguageServerRuntimeDependenciesTest {
    @Test
    fun activeDependencyPreventsRemovalActionFromRunning() {
        var removalExecuted = false
        try {
            LanguageServerRuntimeDependencies.removeIfUnused(
                "node",
                listOf("pyright")
            ) {
                removalExecuted = true
                "removed"
            }
            throw AssertionError("Expected active dependency to block removal")
        } catch (expected: IllegalStateException) {
            assertTrue(expected.message!!.contains("node"))
        }
        assertTrue(!removalExecuted)
    }

    @Test
    fun unusedPackRunsRemovalAction() {
        var removalExecuted = false
        val result = LanguageServerRuntimeDependencies.removeIfUnused(
            "python",
            listOf("clangd")
        ) {
            removalExecuted = true
            "removed"
        }
        assertEquals("removed", result)
        assertTrue(removalExecuted)
    }

    @Test
    fun nodePackIsProtectedByPyrightAndTypeScriptServers() {
        assertEquals(setOf("pyright"),
            LanguageServerRuntimeDependencies.activeDependents("node", listOf("pyright")))
        assertEquals(setOf("typescript-language-server"),
            LanguageServerRuntimeDependencies.activeDependents(
                "node", listOf("typescript-language-server")))
    }

    @Test
    fun pythonPackIsProtectedWhilePyrightRuns() {
        assertEquals(setOf("pyright"),
            LanguageServerRuntimeDependencies.activeDependents("python", listOf("pyright")))
    }

    @Test
    fun languageSpecificPacksAreProtectedByTheirOwnServers() {
        val dependencies = mapOf(
            "dart" to "dart-analysis-server",
            "go" to "gopls",
            "clang" to "clangd",
            "rust" to "rust-analyzer"
        )
        for ((runtimeId, serverId) in dependencies) {
            assertEquals(setOf(serverId),
                LanguageServerRuntimeDependencies.activeDependents(runtimeId, listOf(serverId)))
        }
    }

    @Test
    fun unrelatedServersDoNotBlockPackRemoval() {
        assertTrue(LanguageServerRuntimeDependencies.activeDependents(
            "python", listOf("clangd")).isEmpty())
        assertTrue(LanguageServerRuntimeDependencies.activeDependents(
            "unknown", listOf("pyright")).isEmpty())
    }
}
