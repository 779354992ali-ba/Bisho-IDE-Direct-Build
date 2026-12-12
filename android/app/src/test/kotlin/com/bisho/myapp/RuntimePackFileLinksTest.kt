package com.bisho.myapp

import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RuntimePackFileLinksTest {
    @Test
    fun fallsBackToVerifiedCopyWhenHardLinksAreUnavailable() {
        val directory = Files.createTempDirectory("bisho-runtime-links")
        try {
            val target = directory.resolve("vm_platform_strong.dill")
            val destination = directory.resolve("vm_platform.dill")
            val bytes = ByteArray(256 * 1024) { index -> (index % 251).toByte() }
            Files.write(target, bytes)

            RuntimePackFileLinks.createHardLinkOrCopy(destination, target, preferHardLink = false)

            assertTrue(Files.isRegularFile(destination))
            assertArrayEquals(bytes, Files.readAllBytes(destination))
            assertFalse(Files.isSameFile(target, destination))
        } finally {
            directory.toFile().deleteRecursively()
        }
    }

    @Test
    fun usesHardLinkWhenSupported() {
        val directory = Files.createTempDirectory("bisho-runtime-links")
        try {
            val target = directory.resolve("source.bin")
            val destination = directory.resolve("alias.bin")
            Files.write(target, byteArrayOf(1, 2, 3, 4))

            RuntimePackFileLinks.createHardLinkOrCopy(destination, target)

            assertTrue(Files.isRegularFile(destination))
            assertArrayEquals(Files.readAllBytes(target), Files.readAllBytes(destination))
        } finally {
            directory.toFile().deleteRecursively()
        }
    }
}
