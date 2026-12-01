package com.bisho.myapp

import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RootfsOverlayMergerTest {
    @Test
    fun addsOnlyMissingFilesAndPreservesExistingFilesAndApkState() = withRoots { source, target ->
        write(target, "usr/bin/existing-tool", "keep-me")
        write(source, "usr/bin/existing-tool", "replace-me")
        write(source, "usr/bin/python3", "python-runtime")
        write(target, "lib/apk/db/installed", "existing-database")
        write(source, "lib/apk/db/installed", "overlay-database")
        write(target, "etc/apk/world", "existing-world")
        write(source, "etc/apk/world", "overlay-world")
        write(source, "var/cache/apk/index.tar.gz", "overlay-cache")
        write(source, "tmp/transient", "do-not-copy")

        val result = RootfsOverlayMerger.mergeMissing(source.toFile(), target.toFile())

        assertEquals("keep-me", read(target, "usr/bin/existing-tool"))
        assertEquals("python-runtime", read(target, "usr/bin/python3"))
        assertEquals("existing-database", read(target, "lib/apk/db/installed"))
        assertEquals("existing-world", read(target, "etc/apk/world"))
        assertFalse(Files.exists(target.resolve("var/cache/apk/index.tar.gz")))
        assertFalse(Files.exists(target.resolve("tmp/transient")))
        assertEquals(1, result.first)
        assertEquals("python-runtime".toByteArray().size.toLong(), result.second)
    }

    @Test
    fun doesNotFollowAnExistingTargetSymlink() = withRoots { source, target ->
        Files.createDirectories(target.resolve("usr/bin"))
        Files.createDirectories(target.resolve("outside"))
        Files.createDirectories(source.resolve("usr/bin"))
        write(target, "outside/marker", "safe")
        Files.createSymbolicLink(target.resolve("usr/bin/redirect"), Paths.get("../../outside"))
        write(source, "usr/bin/redirect/overwritten", "unsafe")
        write(source, "usr/bin/new-tool", "new")

        RootfsOverlayMerger.mergeMissing(source.toFile(), target.toFile())

        assertEquals("safe", read(target, "outside/marker"))
        assertFalse(Files.exists(target.resolve("outside/overwritten")))
        assertEquals("new", read(target, "usr/bin/new-tool"))
    }

    @Test
    fun preservesNewSymbolicLinksWithoutFollowingThem() = withRoots { source, target ->
        Files.createDirectories(source.resolve("usr/bin"))
        Files.createDirectories(target.resolve("usr/bin"))
        Files.createSymbolicLink(source.resolve("usr/bin/python"), Paths.get("python3"))

        RootfsOverlayMerger.mergeMissing(source.toFile(), target.toFile())

        assertTrue(Files.isSymbolicLink(target.resolve("usr/bin/python")))
        assertEquals(Paths.get("python3"), Files.readSymbolicLink(target.resolve("usr/bin/python")))
    }

    @Test
    fun doesNotReplaceAnExistingDirectoryOrItsContents() = withRoots { source, target ->
        write(target, "usr/lib/libc.so", "installed-libc")
        write(source, "usr/lib/libc.so", "different-libc")
        write(source, "usr/lib/python/site.py", "new-module")

        RootfsOverlayMerger.mergeMissing(source.toFile(), target.toFile())

        assertEquals("installed-libc", read(target, "usr/lib/libc.so"))
        assertEquals("new-module", read(target, "usr/lib/python/site.py"))
    }

    private fun write(root: Path, relative: String, value: String) {
        val file = root.resolve(relative)
        Files.createDirectories(file.parent)
        Files.write(file, value.toByteArray(Charsets.UTF_8))
    }

    private fun read(root: Path, relative: String): String =
        String(Files.readAllBytes(root.resolve(relative)), Charsets.UTF_8)

    private fun withRoots(block: (Path, Path) -> Unit) {
        val source = Files.createTempDirectory("bisho-overlay-source")
        val target = Files.createTempDirectory("bisho-overlay-target")
        try {
            block(source, target)
        } finally {
            listOf(source, target).forEach { root ->
                Files.walk(root).use { paths ->
                    paths.sorted(Comparator.reverseOrder<Path>()).forEach { Files.deleteIfExists(it) }
                }
            }
        }
    }
}
