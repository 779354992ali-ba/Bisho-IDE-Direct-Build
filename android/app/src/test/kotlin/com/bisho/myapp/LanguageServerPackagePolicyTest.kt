package com.bisho.myapp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class LanguageServerPackagePolicyTest {
    private val releaseTag = "language-server-packs-" + "b".repeat(40)

    private fun manifest(
        id: String = "pyright",
        version: String = "1.1.400",
        url: String = "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$releaseTag/pyright.tar.gz",
        sha: String = "a".repeat(64),
        archiveSize: Long = 1024L,
        expandedSize: Long = 4096L,
        dependencies: List<String> = listOf("node")
    ): JSONObject {
        val prefix = "/opt/bisho/language-servers/$id/$version"
        val executable = when (id) {
            "pyright" -> "bin/pyright-langserver"
            "typescript-language-server" -> "bin/typescript-language-server"
            "gopls" -> "bin/gopls"
            "clangd" -> "bin/clangd"
            "rust-analyzer" -> "bin/rust-analyzer"
            else -> "bin/unknown"
        }
        return JSONObject()
            .put("schema_version", 1)
            .put("package_id", id)
            .put("display_name", id)
            .put("version", version)
            .put("platform", JSONObject().put("os", "android-linux").put("architecture", "aarch64"))
            .put("libc", "musl")
            .put("abi", "alpine-musl-aarch64")
            .put("archive", JSONObject()
                .put("format", "tar.gz")
                .put("url", url)
                .put("size_bytes", archiveSize)
                .put("expanded_size_bytes", expandedSize)
                .put("sha256", sha))
            .put("install", JSONObject().put("prefix", prefix))
            .put("executables", JSONObject().put("server", "$prefix/$executable"))
            .put("runtime_dependencies", JSONArray(dependencies))
            .put("smoke_test", JSONObject()
                .put("arguments", JSONArray().put("--version"))
                .put("expected_exit_code", 0)
                .put("timeout_seconds", 15))
            .put("license", "MIT")
            .put("source", "https://github.com/microsoft/pyright")
    }

    @Test
    fun acceptsPinnedArm64MuslPackage() {
        val parsed = LanguageServerPackagePolicy.parse(manifest().toString(), "pyright")
        assertEquals("pyright", parsed.packageId)
        assertEquals("1.1.400", parsed.version)
        assertEquals(setOf("node"), parsed.runtimeDependencies)
        assertEquals(releaseTag, parsed.releaseTag)
    }

    @Test
    fun rejectsWrongRequestedIdAndUnknownPackageId() {
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(manifest().toString(), "gopls")
        }
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(manifest(id = "custom").toString())
        }
    }

    @Test
    fun rejectsMutableOrUntrustedArchiveUrls() {
        val urls = listOf(
            "http://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$releaseTag/pyright.tar.gz",
            "https://example.com/pyright.tar.gz",
            "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/latest/download/pyright.tar.gz",
            "https://user@github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$releaseTag/pyright.tar.gz"
        )
        for (url in urls) {
            assertThrows(SecurityException::class.java) {
                LanguageServerPackagePolicy.parse(manifest(url = url).toString())
            }
        }
    }

    @Test
    fun rejectsWrongAbiAndUnexpectedNestedFields() {
        val wrongAbi = manifest()
        wrongAbi.put("abi", "glibc")
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(wrongAbi.toString())
        }
        val unknown = manifest()
        unknown.getJSONObject("archive").put("mirror", "https://example.org")
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(unknown.toString())
        }
    }

    @Test
    fun rejectsPathMismatchBadDigestAndUnsafeSizes() {
        val wrongPath = manifest()
        wrongPath.getJSONObject("executables").put(
            "server", "/tmp/pyright-langserver"
        )
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(wrongPath.toString())
        }
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(manifest(sha = "invalid").toString())
        }
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(manifest(archiveSize = 0).toString())
        }
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(
                manifest(expandedSize = 2L * 1024L * 1024L * 1024L).toString()
            )
        }
    }

    @Test
    fun requiresExactRuntimeDependenciesForEachServer() {
        val dependencies = mapOf(
            "pyright" to listOf("node"),
            "typescript-language-server" to listOf("node"),
            "gopls" to listOf("go"),
            "clangd" to listOf("clang"),
            "rust-analyzer" to listOf("rust")
        )
        for ((id, required) in dependencies) {
            assertEquals(
                required.toSet(),
                LanguageServerPackagePolicy.parse(
                    manifest(id = id, dependencies = required).toString(), id
                ).runtimeDependencies
            )
        }
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(
                manifest(dependencies = listOf("node", "python")).toString()
            )
        }
    }

    @Test
    fun rejectsUnknownTopLevelFields() {
        val invalid = manifest().put("postInstallCommand", "arbitrary shell")
        assertThrows(SecurityException::class.java) {
            LanguageServerPackagePolicy.parse(invalid.toString())
        }
    }
}
