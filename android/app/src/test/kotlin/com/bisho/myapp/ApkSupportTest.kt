package com.bisho.myapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ApkSupportTest {
    private val permissionLog = """
        WARNING: updating and opening https://dl-cdn.alpinelinux.org/alpine/v3.23/main/aarch64/APKINDEX.tar.gz: Permission denied
        WARNING: updating and opening https://dl-cdn.alpinelinux.org/alpine/v3.23/community/aarch64/APKINDEX.tar.gz: Permission denied
    """.trimIndent()

    @Test fun permissionDeniedIsClassifiedAndRetryable() {
        val failure = ApkFailureClassifier.classify(permissionLog)
        assertEquals(ApkFailureCategory.PERMISSION, failure.category)
        assertTrue(failure.retryable)
        assertTrue(failure.evidence.contains("Permission denied"))
    }

    @Test fun databaseWriteFailureFromTheDeviceIsItsOwnCategory() {
        val log = "Executing busybox-1.37.0-r30.trigger\nERROR: System state may be inconsistent: failed to write database: Permission denied\n1 error; 69.9 MiB in 41 packages"
        val failure = ApkFailureClassifier.classify(log)
        assertEquals(ApkFailureCategory.DATABASE_WRITE, failure.category)
        assertTrue(failure.retryable)
        assertTrue(failure.evidence.contains("failed to write database"))
    }

    @Test fun integrityFailuresAreNeverRetried() {
        val failure = ApkFailureClassifier.classify("ERROR: python3-3.12.apk: BAD signature")
        assertEquals(ApkFailureCategory.INTEGRITY, failure.category)
        assertFalse(failure.retryable)
    }

    @Test fun integrityWinsOverPermissionText() {
        val failure = ApkFailureClassifier.classify("Permission denied\nUNTRUSTED signature")
        assertEquals(ApkFailureCategory.INTEGRITY, failure.category)
        assertFalse(failure.retryable)
    }

    @Test fun diskFullIsNotRetried() {
        val failure = ApkFailureClassifier.classify("ERROR: No space left on device")
        assertEquals(ApkFailureCategory.DISK_FULL, failure.category)
        assertFalse(failure.retryable)
    }

    @Test fun networkCategoriesAreSeparated() {
        assertEquals(ApkFailureCategory.DNS, ApkFailureClassifier.classify("wget: bad address 'dl-cdn.alpinelinux.org'").category)
        assertEquals(ApkFailureCategory.TLS, ApkFailureClassifier.classify("ssl_client: handshake failed").category)
        assertEquals(ApkFailureCategory.TIMEOUT, ApkFailureClassifier.classify("wget: download timed out").category)
        assertEquals(ApkFailureCategory.CONNECTION, ApkFailureClassifier.classify("wget: can't connect: Connection refused").category)
        assertEquals(ApkFailureCategory.READ_ONLY_FS, ApkFailureClassifier.classify("touch: Read-only file system").category)
    }

    @Test fun unknownOutputIsNotRetried() {
        val failure = ApkFailureClassifier.classify("something unexpected")
        assertEquals(ApkFailureCategory.UNKNOWN, failure.category)
        assertFalse(failure.retryable)
    }

    @Test fun lastStageMarkerIsUsed() {
        val out = "[bisho-stage] update\nfetch ...\n[bisho-stage] add\nERROR"
        assertEquals("add", ApkFailureClassifier.lastStage(out, "install"))
        assertEquals("install", ApkFailureClassifier.lastStage("no marker", "install"))
    }

    @Test fun cacheFlagsAreConsistent() {
        assertEquals("--cache-dir /tmp/apk-cache", ApkCacheStrategy.TMP_BIND.flag())
        assertEquals("--cache-dir /var/cache/apk", ApkCacheStrategy.VAR_CACHE.flag())
        assertEquals("--no-cache", ApkCacheStrategy.NO_CACHE.flag())
        assertTrue(ApkCacheStrategy.TMP_BIND.resumable)
        assertFalse(ApkCacheStrategy.NO_CACHE.resumable)
        assertEquals(ApkCacheStrategy.VAR_CACHE, ApkCacheStrategy.fromCode("B\n"))
        assertNull(ApkCacheStrategy.fromCode("Z"))
    }

    @Test fun strategyIsChosenFromMeasuredResultsOnly() {
        val none = mapOf(ApkCacheStrategy.TMP_BIND to false, ApkCacheStrategy.VAR_CACHE to false, ApkCacheStrategy.NO_CACHE to false)
        assertNull(ApkStrategyChooser.choose(none, null))
        val onlyA = mapOf(ApkCacheStrategy.TMP_BIND to true, ApkCacheStrategy.VAR_CACHE to false, ApkCacheStrategy.NO_CACHE to false)
        assertEquals(ApkCacheStrategy.TMP_BIND, ApkStrategyChooser.choose(onlyA, null))
        val onlyC = mapOf(ApkCacheStrategy.TMP_BIND to false, ApkCacheStrategy.VAR_CACHE to false, ApkCacheStrategy.NO_CACHE to true)
        assertEquals(ApkCacheStrategy.NO_CACHE, ApkStrategyChooser.choose(onlyC, null))
        val both = mapOf(ApkCacheStrategy.TMP_BIND to true, ApkCacheStrategy.VAR_CACHE to true, ApkCacheStrategy.NO_CACHE to true)
        assertEquals(ApkCacheStrategy.TMP_BIND, ApkStrategyChooser.choose(both, ApkCacheStrategy.TMP_BIND))
        assertEquals(ApkCacheStrategy.VAR_CACHE, ApkStrategyChooser.choose(both, null))
        assertEquals(ApkCacheStrategy.VAR_CACHE, ApkStrategyChooser.choose(onlyA + (ApkCacheStrategy.VAR_CACHE to true), ApkCacheStrategy.NO_CACHE))
    }

    @Test fun everySupportedRuntimeHasARealRunTest() {
        val ids = listOf("python", "node", "java", "php", "ruby", "go", "rust", "clang", "dotnet", "lua", "perl", "bash",
            "gcc", "fortran", "tcl", "sqlite", "zsh", "erlang", "elixir", "ocaml", "nim", "zig", "lisp", "prolog", "r", "dlang", "quickjs")
        for (id in ids) {
            val script = RuntimeSmokeTests.script(id)
            assertTrue(id, script != null && script.endsWith("echo BISHO_OK"))
        }
        assertEquals("partial", RuntimeSmokeTests.depth("dotnet"))
        assertEquals("run", RuntimeSmokeTests.depth("python"))
        assertEquals("partial", RuntimeSmokeTests.state(RuntimeSmokeTests.depth("dotnet")))
        assertEquals("works", RuntimeSmokeTests.state(RuntimeSmokeTests.depth("python")))
    }

    @Test fun testPassesOnlyWithMarkerAndZeroExit() {
        assertTrue(RuntimeSmokeTests.passed(0, "x\nBISHO_OK\n"))
        assertFalse(RuntimeSmokeTests.passed(1, "BISHO_OK"))
        assertFalse(RuntimeSmokeTests.passed(0, "python 3.12"))
    }
}
