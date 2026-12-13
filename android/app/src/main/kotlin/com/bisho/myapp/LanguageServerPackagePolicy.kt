package com.bisho.myapp

import org.json.JSONObject
import java.net.URI

internal data class LanguageServerPackageMetadata(
    val packageId: String, val version: String, val archiveUrl: String,
    val archiveSizeBytes: Long, val expandedSizeBytes: Long, val sha256: String,
    val installPrefix: String, val executable: String,
    val runtimeDependencies: Set<String>, val smokeArguments: List<String>,
    val smokeTimeoutSeconds: Int, val license: String, val source: String, val releaseTag: String
)

internal object LanguageServerPackagePolicy {
    private const val REPOSITORY = "779354992ali-ba/Bisho-IDE-Direct-Build"
    private val dependencies = mapOf(
        "pyright" to setOf("node"),
        "typescript-language-server" to setOf("node"),
        "gopls" to setOf("go"),
        "clangd" to setOf("clang"),
        "rust-analyzer" to setOf("rust")
    )
    private val executablePaths = mapOf(
        "pyright" to "bin/pyright-langserver",
        "typescript-language-server" to "bin/typescript-language-server",
        "gopls" to "bin/gopls",
        "clangd" to "bin/clangd",
        "rust-analyzer" to "bin/rust-analyzer"
    )

    private fun keysMatch(value: JSONObject, expected: Set<String>): Boolean =
        value.keys().asSequence().toSet() == expected

    fun parse(json: String, expectedPackageId: String? = null): LanguageServerPackageMetadata {
        val root = JSONObject(json)
        if (!keysMatch(root, setOf(
                "schema_version", "package_id", "display_name", "version", "platform",
                "libc", "abi", "archive", "install", "executables",
                "runtime_dependencies", "smoke_test", "license", "source"
            )) || root.optInt("schema_version", -1) != 1) {
            throw SecurityException("مخطط حزمة خادم اللغة غير معروف أو يحتوي حقولاً إضافية.")
        }
        val id = root.optString("package_id")
        if (!dependencies.containsKey(id) || (expectedPackageId != null && id != expectedPackageId)) {
            throw SecurityException("معرّف حزمة خادم اللغة غير معتمد.")
        }
        val platform = root.optJSONObject("platform") ?: throw SecurityException("منصة الحزمة مفقودة.")
        if (!keysMatch(platform, setOf("os", "architecture")) ||
            platform.optString("os") != "android-linux" ||
            platform.optString("architecture") != "aarch64" ||
            root.optString("libc") != "musl" ||
            root.optString("abi") != "alpine-musl-aarch64") {
            throw SecurityException("حزمة خادم اللغة لا تطابق ABI الخاص بـ ARM64/Alpine musl.")
        }
        val version = root.optString("version")
        if (!version.matches(Regex("^[0-9][A-Za-z0-9.+_-]{0,63}$"))) {
            throw SecurityException("إصدار حزمة خادم اللغة غير صالح.")
        }
        val archive = root.optJSONObject("archive") ?: throw SecurityException("بيانات الأرشيف مفقودة.")
        if (!keysMatch(archive, setOf("format", "url", "size_bytes", "expanded_size_bytes", "sha256")) ||
            archive.optString("format") != "tar.gz") {
            throw SecurityException("صيغة أو حقول الأرشيف غير معتمدة.")
        }
        val archiveUrl = archive.optString("url")
        val uri = try { URI(archiveUrl) } catch (_: Exception) {
            throw SecurityException("رابط حزمة خادم اللغة غير صالح.")
        }
        val releaseMatch = Regex(
            "^/" + Regex.escape(REPOSITORY) +
                "/releases/download/(language-server-packs-[a-f0-9]{40})/[A-Za-z0-9._+-]+\\.tar\\.gz$"
        ).matchEntire(uri.rawPath ?: "")
        if (uri.scheme != "https" || uri.host != "github.com" || uri.userInfo != null ||
            uri.query != null || uri.fragment != null || releaseMatch == null) {
            throw SecurityException("رابط حزمة خادم اللغة ليس من إصدار Bisho ثابت وموثوق.")
        }
        val archiveSize = archive.optLong("size_bytes", -1L)
        val expandedSize = archive.optLong("expanded_size_bytes", -1L)
        val sha = archive.optString("sha256")
        if (archiveSize !in 1L..(512L * 1024L * 1024L) ||
            expandedSize !in 1L..(1024L * 1024L * 1024L) ||
            !sha.matches(Regex("^[a-f0-9]{64}$"))) {
            throw SecurityException("حجم الأرشيف أو SHA-256 خارج الحدود الآمنة.")
        }
        val prefix = "/opt/bisho/language-servers/$id/$version"
        val install = root.optJSONObject("install") ?: throw SecurityException("مسار التثبيت مفقود.")
        if (!keysMatch(install, setOf("prefix")) || install.optString("prefix") != prefix) {
            throw SecurityException("مسار تثبيت الحزمة لا يطابق هويتها وإصدارها.")
        }
        val executables = root.optJSONObject("executables") ?: throw SecurityException("مشغل الخادم مفقود.")
        val executable = executables.optString("server")
        val expectedExecutable = "$prefix/" + executablePaths.getValue(id)
        if (!keysMatch(executables, setOf("server")) || executable != expectedExecutable) {
            throw SecurityException("مسار تنفيذ خادم اللغة غير معتمد.")
        }
        val rawDependencies = root.optJSONArray("runtime_dependencies")
            ?: throw SecurityException("تبعيات خادم اللغة مفقودة.")
        val actualDependencies = (0 until rawDependencies.length()).map { rawDependencies.getString(it) }
        if (actualDependencies.toSet() != dependencies.getValue(id) ||
            actualDependencies.size != actualDependencies.toSet().size) {
            throw SecurityException("تبعيات خادم اللغة لا تطابق سياسة الحزمة.")
        }
        val smoke = root.optJSONObject("smoke_test") ?: throw SecurityException("اختبار الخادم مفقود.")
        if (!keysMatch(smoke, setOf("arguments", "expected_exit_code", "timeout_seconds")) ||
            smoke.optInt("expected_exit_code", -1) != 0 ||
            smoke.optInt("timeout_seconds", 0) !in 1..60) {
            throw SecurityException("اختبار تشغيل خادم اللغة غير صالح.")
        }
        val args = smoke.optJSONArray("arguments") ?: throw SecurityException("وسائط اختبار الخادم مفقودة.")
        if (args.length() > 16) throw SecurityException("عدد وسائط اختبار الخادم يتجاوز الحد.")
        val smokeArguments = (0 until args.length()).map {
            args.getString(it).also { value ->
                if (value.length > 256 || value.contains('\u0000')) {
                    throw SecurityException("وسيط اختبار خادم اللغة غير صالح.")
                }
            }
        }
        val license = root.optString("license")
        val source = root.optString("source")
        val sourceUri = try { URI(source) } catch (_: Exception) {
            throw SecurityException("مصدر حزمة خادم اللغة غير صالح.")
        }
        if (license.isBlank() || license.length > 120 || sourceUri.scheme != "https" ||
            sourceUri.host.isNullOrBlank() || sourceUri.userInfo != null ||
            sourceUri.query != null || sourceUri.fragment != null) {
            throw SecurityException("بيانات الترخيص أو المصدر غير صالحة.")
        }
        return LanguageServerPackageMetadata(
            id, version, archiveUrl, archiveSize, expandedSize, sha, prefix,
            executable, actualDependencies.toSet(), smokeArguments, smoke.optInt("timeout_seconds"), license,
            source, releaseMatch.groupValues[1]
        )
    }
}
