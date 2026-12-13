package com.bisho.myapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RuntimePackPolicyTest {
    @Test
    fun pythonPackIsExplicitlyApprovedWithItsPinnedExecutable() {
        val prefix = "/opt/bisho/runtimes/python/3.12"

        assertTrue(RuntimePackPolicy.isApproved("python"))
        assertEquals(
            "$prefix/usr/bin/python3",
            RuntimePackPolicy.expectedCommand("python", prefix)
        )
    }

    @Test
    fun dartPackIsApprovedWithItsPinnedSdkExecutable() {
        val prefix = "/opt/bisho/runtimes/dart/3.14.0"

        assertTrue(RuntimePackPolicy.isApproved("dart"))
        assertEquals(
            "$prefix/bin/dart",
            RuntimePackPolicy.expectedCommand("dart", prefix)
        )
    }

    @Test
    fun allPublishedPackIdsHaveAnApprovedCommand() {
        val ids = listOf(
            "python", "dart", "node", "java", "php", "ruby", "go", "rust",
            "clang", "lua", "perl", "bash", "dotnet", "kotlin", "sql", "r",
            "typescript", "powershell", "elixir", "haskell"
        )

        for (id in ids) {
            assertTrue(id, RuntimePackPolicy.isApproved(id))
            assertTrue(id, RuntimePackPolicy.expectedCommand(id, "/opt/bisho/runtimes/$id/1").orEmpty().startsWith("/opt/bisho/runtimes/$id/1/"))
        }
    }

    @Test
    fun unknownRuntimeRemainsRejected() {
        assertFalse(RuntimePackPolicy.isApproved("unknown"))
        assertNull(RuntimePackPolicy.expectedCommand("unknown", "/opt/bisho/runtimes/unknown/1"))
    }
}
