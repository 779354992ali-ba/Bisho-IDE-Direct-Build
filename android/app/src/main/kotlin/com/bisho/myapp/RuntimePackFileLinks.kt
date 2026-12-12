package com.bisho.myapp

import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/**
 * Creates a TAR hard link when the app filesystem supports it, otherwise materializes
 * an independent verified copy. Runtime archives (notably Dart SDK) contain hard links.
 */
internal object RuntimePackFileLinks {
    fun createHardLinkOrCopy(linkPath: Path, linkTarget: Path, preferHardLink: Boolean = true) {
        require(Files.isRegularFile(linkTarget, LinkOption.NOFOLLOW_LINKS)) {
            "Hard-link target is not a regular file: $linkTarget"
        }
        Files.createDirectories(linkPath.parent)
        require(!Files.exists(linkPath, LinkOption.NOFOLLOW_LINKS)) {
            "Hard-link destination already exists: $linkPath"
        }

        if (preferHardLink) {
            try {
                Files.createLink(linkPath, linkTarget)
                return
            } catch (_: Exception) {
                // Android app filesystems/PRoot-backed storage may reject hard links.
                // Fall through to a byte-for-byte copy instead of aborting installation.
                Files.deleteIfExists(linkPath)
            }
        }

        try {
            Files.copy(linkTarget, linkPath, StandardCopyOption.COPY_ATTRIBUTES)
        } catch (_: Exception) {
            Files.deleteIfExists(linkPath)
            Files.copy(linkTarget, linkPath)
        }

        val sourceFile = linkTarget.toFile()
        val destinationFile = linkPath.toFile()
        destinationFile.setReadable(sourceFile.canRead(), false)
        destinationFile.setWritable(sourceFile.canWrite(), false)
        destinationFile.setExecutable(sourceFile.canExecute(), false)

        if (Files.size(linkPath) != Files.size(linkTarget) ||
            !MessageDigest.isEqual(sha256(linkTarget), sha256(linkPath))) {
            Files.deleteIfExists(linkPath)
            throw IllegalStateException("Copied runtime hard-link target failed SHA-256 verification: $linkPath")
        }
        FileOutputStream(destinationFile, true).use { it.fd.sync() }
    }

    private fun sha256(path: Path): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(path.toFile()).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest()
    }
}
