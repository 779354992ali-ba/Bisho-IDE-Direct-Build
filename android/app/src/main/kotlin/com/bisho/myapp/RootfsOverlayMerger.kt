package com.bisho.myapp

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption

/**
 * Add-only merge for an existing language rootfs. Existing paths are immutable;
 * APK state and volatile mount points are excluded. Failed merges remove only
 * paths created by this invocation, in reverse order.
 */
internal object RootfsOverlayMerger {
    private val excluded = listOf(
        "dev", "proc", "sys", "run", "tmp",
        "etc/apk", "lib/apk/db", "var/cache/apk", "var/lib/apk"
    )

    fun mergeMissing(sourceRoot: File, targetRoot: File): Pair<Int, Long> {
        val source = sourceRoot.canonicalFile
        val target = targetRoot.canonicalFile
        require(source.isDirectory && target.isDirectory) {
            "Both source and target rootfs directories must exist"
        }
        val created = ArrayList<java.nio.file.Path>()
        var mergedFiles = 0
        var mergedBytes = 0L

        fun excludedPath(relative: String): Boolean =
            excluded.any { relative == it || relative.startsWith("$it/") }

        fun mergeDirectory(from: File, into: File, relativeParent: String) {
            val children = from.listFiles()?.sortedBy { it.name }
                ?: throw IllegalStateException("Cannot list source rootfs directory: $from")
            for (child in children) {
                val relative = if (relativeParent.isEmpty()) child.name else "$relativeParent/${child.name}"
                if (excludedPath(relative)) continue
                if (Files.isSymbolicLink(child.toPath())) {
                    val destination = File(into, child.name)
                    val destinationPath = destination.toPath()
                    val parent = destination.parentFile.canonicalFile
                    check(parent == target || parent.path.startsWith(target.path + File.separator)) {
                        "Overlay path escapes target rootfs: $relative"
                    }
                    if (Files.exists(destinationPath, LinkOption.NOFOLLOW_LINKS)) continue
                    Files.createSymbolicLink(destinationPath, Files.readSymbolicLink(child.toPath()))
                    created.add(destinationPath)
                    continue
                }

                val destination = File(into, child.name)
                val destinationPath = destination.toPath()
                val parent = destination.parentFile.canonicalFile
                check(parent == target || parent.path.startsWith(target.path + File.separator)) {
                    "Overlay path escapes target rootfs: $relative"
                }
                val exists = Files.exists(destinationPath, LinkOption.NOFOLLOW_LINKS)
                if (exists) {
                    if (child.isDirectory && Files.isDirectory(destinationPath, LinkOption.NOFOLLOW_LINKS)) {
                        mergeDirectory(child, destination, relative)
                    }
                    continue
                }
                if (child.isDirectory) {
                    Files.createDirectory(destinationPath)
                    created.add(destinationPath)
                    mergeDirectory(child, destination, relative)
                } else if (child.isFile) {
                    Files.copy(child.toPath(), destinationPath, java.nio.file.StandardCopyOption.COPY_ATTRIBUTES)
                    created.add(destinationPath)
                    mergedFiles++
                    mergedBytes += child.length()
                }
            }
        }

        try {
            mergeDirectory(source, target, "")
            return Pair(mergedFiles, mergedBytes)
        } catch (error: Exception) {
            for (path in created.asReversed()) {
                try { Files.deleteIfExists(path) } catch (_: Exception) { }
            }
            throw error
        }
    }
}
