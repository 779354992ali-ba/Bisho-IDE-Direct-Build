package com.bisho.myapp

import android.content.Context
import android.net.ConnectivityManager
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.UUID
import java.util.zip.GZIPInputStream
import java.util.concurrent.atomic.AtomicReference
import org.json.JSONObject

/** Structured failure details from the language-runtime installer. */
internal class RuntimeOperationException(
    message: String,
    val stage: String,
    val category: String,
    val report: String
) : IllegalStateException(message)

/** Runtime package operations in a dedicated rootfs; never touches the build-engine rootfs. */
internal class LanguageRuntimeHost(private val context: Context, private val onOutput: (String, Boolean) -> Unit = { _, _ -> }) {
    private val root = File(context.filesDir, "bisho-language-runtimes/rootfs/alpine-aarch64").canonicalFile
    private val temp = File(context.filesDir, "bisho-language-runtimes/tmp").canonicalFile
    private val runtimeStateFile = File(context.filesDir, "bisho-language-runtimes/runtime-status.json")
    private val apkStateMigrationMarker = File(temp, "apk-rootfs-migration-v1")
    // APKINDEX writes use /var/cache/apk independently of --cache-dir on apk-tools.
    // Bind that guest path to a dedicated app-private directory so Android host
    // permissions and stale rootfs cache entries cannot block repository updates.
    private val apkIndexCache = File(temp, "apk-index-cache").canonicalFile
    // Keep APK database writes on an app-owned bind mount; packaged rootfs files may be read-only.
    private val apkDatabase = File(temp, "apk-db").canonicalFile
    // APK also commits the requested package set to /etc/apk/world. Keep the
    // complete APK configuration tree on app-private writable storage, not
    // only /lib/apk/db, because a successful package unpack can still fail
    // when apk atomically replaces world at the end of the transaction.
    private val apkConfig = File(temp, "apk-etc").canonicalFile
    private val active = AtomicReference<Process?>(null)
    // Track shell commands separately so closing a terminal can stop only its own child process.
    private val activeShell = AtomicReference<Process?>(null)
    private data class Spec(val packages: List<String>, val verify: String, val license: String, val depth: String = "run")
    private data class PackSpec(val version: String, val command: String)
    private val packSpecs = mapOf(
        "python" to PackSpec("3.12", "usr/bin/python3"),
        "dart" to PackSpec("3.14.0", "bin/dart"),
        "node" to PackSpec("3.23", "usr/bin/node"),
        "java" to PackSpec("3.23", "usr/lib/jvm/java-17-openjdk/bin/java"),
        "php" to PackSpec("3.23", "usr/bin/php84"),
        "ruby" to PackSpec("3.23", "usr/bin/ruby"),
        "go" to PackSpec("3.23", "usr/bin/go"),
        "rust" to PackSpec("3.23", "usr/bin/rustc"),
        "clang" to PackSpec("3.23", "usr/bin/clang-21"),
        "lua" to PackSpec("5.4.8", "bin/lua"),
        "perl" to PackSpec("3.23", "usr/bin/perl"),
        "bash" to PackSpec("3.23", "bin/bash"),
        "dotnet" to PackSpec("3.23", "usr/bin/dotnet"),
        "kotlin" to PackSpec("2.5.0", "kotlinc/bin/kotlinc"),
        "sql" to PackSpec("3.53", "usr/bin/sqlite3"),
        "r" to PackSpec("4.5.2", "usr/bin/Rscript"),
        "typescript" to PackSpec("5.9.3", "bin/tsc"),
        "powershell" to PackSpec("7.5.5", "usr/bin/pwsh"),
        "elixir" to PackSpec("1.20.4", "usr/lib/elixir/bin/elixir"),
        "haskell" to PackSpec("9.8.2", "usr/bin/runghc"),
    )
    private val specs = mapOf(
        "python" to Spec(listOf("python3", "py3-pip"), "python3 --version && (pip3 --version >/dev/null 2>&1 || python3 -m pip --version)", "PSF-2.0"),
        // Dart is a prebuilt isolated runtime pack, not an Alpine APK package.
        // Keeping it in this registry makes inspect() report its real installed state.
        "dart" to Spec(emptyList(), "dart --version", "BSD-3-Clause"),
        "node" to Spec(listOf("nodejs"), "node --version", "MIT"),
        "java" to Spec(listOf("openjdk17-jdk"), "java -version && javac -version", "GPL-2.0-with-classpath-exception"),
        "php" to Spec(listOf("php84"), "php84 --version", "PHP-3.01"),
        "ruby" to Spec(listOf("ruby"), "ruby --version", "Ruby AND BSD-2-Clause AND MIT"),
        "go" to Spec(listOf("go"), "go version", "BSD-3-Clause"),
        "rust" to Spec(listOf("rust", "cargo"), "rustc --version && cargo --version", "Apache-2.0 OR MIT"),
        "clang" to Spec(listOf("clang21", "musl-dev", "libstdc++", "libgcc", "binutils"), "clang-21 --version && clang++-21 --version", "Apache-2.0 WITH LLVM-exception"),
        "dotnet" to Spec(listOf("dotnet10-sdk"), "dotnet --info", "MIT"),
        "kotlin" to Spec(listOf("openjdk17-jdk"), "kotlinc -version", "Apache-2.0"),
        "sql" to Spec(listOf("sqlite"), "sqlite3 --version", "blessing"),
        "lua" to Spec(listOf("lua5.4"), "lua -v", "MIT"),
        "perl" to Spec(listOf("perl"), "perl -v", "Artistic-1.0 OR GPL-1.0-or-later"),
        "bash" to Spec(listOf("bash"), "bash --version", "GPL-3.0-or-later"),
        "r" to Spec(emptyList(), "Rscript --version", "GPL-2.0-only OR GPL-3.0-only"),
        "typescript" to Spec(emptyList(), "tsc --version", "Apache-2.0"),
        "powershell" to Spec(emptyList(), "pwsh --version", "MIT"),
        "elixir" to Spec(emptyList(), "elixir --version", "Apache-2.0"),
        "haskell" to Spec(emptyList(), "ghc --version", "BSD-3-Clause")
    )

    fun isRuntimePackInstalled(runtimeId: String): Boolean {
        val pack = packSpecs[runtimeId] ?: return false
        if (!rootfsInstalled()) return false
        val executable = File(root, "opt/bisho/runtimes/$runtimeId/${pack.version}/${pack.command}").canonicalFile
        val base = File(root, "opt/bisho/runtimes/$runtimeId/${pack.version}").canonicalFile
        return executable.path.startsWith(base.path + File.separator) && executable.isFile && executable.canExecute()
    }

    fun verifyRuntimePack(manifestJson: String, runtimeIdHint: String? = null): Map<String, Any> {
        val id = runtimeIdHint ?: JSONObject(manifestJson).optString("runtime_id")
        val packForManifest = packSpecs[id] ?: throw IllegalArgumentException("حزمة المحرك غير معتمدة: $id")
        val localManifest = File(root, "opt/bisho/runtimes/$id/${packForManifest.version}/.bisho-runtime-manifest.json")
        val manifest = if (manifestJson.isNotBlank()) JSONObject(manifestJson) else {
            if (!localManifest.isFile) throw IllegalStateException("ملف تعريف حزمة المحرك غير موجود.")
            JSONObject(localManifest.readText())
        }
        if (manifest.optString("runtime_id") != id) throw SecurityException("هوية Manifest لا تطابق المحرك.")
        
        val version = manifest.optString("version")
        val pack = packSpecs[id] ?: throw IllegalArgumentException("حزمة المحرك غير معتمدة: $id")
        if (version != pack.version || !isRuntimePackInstalled(id)) {
            throw IllegalStateException("ملفات حزمة $id غير مثبتة أو إصدارها غير مطابق.")
        }
        val prefix = "/opt/bisho/runtimes/$id/$version"
        val smoke = manifest.optJSONObject("smoke_test") ?: throw IllegalArgumentException("اختبار الحزمة مفقود.")
        val command = smoke.optString("command")
        if (!command.startsWith("$prefix/")) throw SecurityException("أمر اختبار المحرك خارج مساره.")
        val args = smoke.optJSONArray("arguments") ?: org.json.JSONArray()
        val env = manifest.optJSONObject("execution")?.optJSONObject("environment") ?: JSONObject()
        val script = StringBuilder()
        script.append("export PATH=").append(quote("$prefix/usr/bin:$prefix/bin:$prefix/usr/lib/jvm/java-17-openjdk/bin:$prefix/usr/lib/go/bin")).append(":\$PATH; ")
        script.append("export LD_LIBRARY_PATH=").append(quote("$prefix/usr/lib:$prefix/usr/lib/jvm/java-17-openjdk/lib/server")).append(":\$LD_LIBRARY_PATH; ")
        val keys = env.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            if (!key.matches(Regex("^[A-Z_][A-Z0-9_]*$"))) throw SecurityException("اسم متغير بيئة غير صالح.")
            script.append("export ").append(key).append("=").append(quote(env.optString(key))).append("; ")
        }
        script.append(quote(command))
        for (index in 0 until args.length()) {
            val value = args.opt(index)
            if (value !is String) throw SecurityException("وسيط اختبار غير نصي.")
            script.append(" ").append(quote(value))
        }
        val timeout = smoke.optInt("timeout_seconds", 30).coerceIn(1, 180)
        val result = run(script.toString(), maxOf(1L, (timeout + 59L) / 60L), ensureApkState = false)
        val expected = smoke.optInt("expected_exit_code", 0)
        if (result.first != expected) {
            saveRuntimeState(id, "failed", "run", result.second.takeLast(3000))
            throw IllegalStateException("فشل اختبار تشغيل $id (رمز ${result.first}).\n${result.second.takeLast(5000)}")
        }
        if (id == "haskell") {
            val probe = "printf 'main = print (6*7)\\n' > /tmp/bisho-haskell-verify.hs && runghc /tmp/bisho-haskell-verify.hs | grep -qx 42"
            val compile = run(probe, 2, ensureApkState = false)
            if (compile.first != 0) {
                saveRuntimeState(id, "failed", "run", compile.second.takeLast(3000))
                throw IllegalStateException("فشل اختبار ترجمة وتشغيل Haskell على الجهاز.\\n${compile.second.takeLast(5000)}")
            }
        }
        if (id == "dart") {
            val dartSource = "/tmp/bisho-dart-verify.dart"
            val dartHome = "$prefix/tmp/home"
            val dartCache = "$prefix/tmp/pub-cache"
            val probe = "mkdir -p " + quote(dartHome) + " " + quote(dartCache) +
                " && printf 'void main() { print(6 * 7); }\\n' > " + quote(dartSource) +
                " && export DART_SDK=" + quote(prefix) +
                " && export PATH=" + quote("$prefix/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin") +
                " && export HOME=" + quote(dartHome) +
                " && export PUB_CACHE=" + quote(dartCache) +
                " && export DART_SUPPRESS_ANALYTICS=true" +
                " && " + quote("$prefix/bin/dart") + " " + quote(dartSource) + " | grep -qx 42"
            val compile = run(probe, 2, ensureApkState = false)
            if (compile.first != 0) {
                saveRuntimeState(id, "failed", "run", compile.second.takeLast(3000))
                throw IllegalStateException("فشل اختبار ترجمة وتشغيل Dart على الجهاز.\\n${compile.second.takeLast(5000)}")
            }
        }
        if (id == "elixir" && !result.second.contains("42")) {
            throw IllegalStateException("لم يُرجع اختبار Elixir النتيجة المتوقعة 42.")
        }
        if (id == "powershell" && !result.second.contains("42")) {
            throw IllegalStateException("لم يُرجع اختبار PowerShell النتيجة المتوقعة 42.")
        }
        if (id == "r" && !result.second.contains("42")) {
            throw IllegalStateException("لم يُرجع اختبار R النتيجة الحسابية المتوقعة 42.")
        }
        if (id == "typescript") {
            val outputDir = "/tmp/bisho-typescript-verify"
            val probe = "mkdir -p " + quote(outputDir) +
                " && printf 'const answer: number = 6 * 7; console.log(answer);\\n' > " + quote("$outputDir/main.ts") +
                " && " + quote("$prefix/bin/tsc") + " " + quote("$outputDir/main.ts") +
                " --target ES2020 --module commonjs --outDir " + quote("$outputDir/out") +
                " && " + quote("$prefix/usr/bin/node") + " " + quote("$outputDir/out/main.js") + " | grep -qx 42"
            val compile = run(probe, 2, ensureApkState = false)
            if (compile.first != 0) {
                saveRuntimeState(id, "failed", "run", compile.second.takeLast(3000))
                throw IllegalStateException("فشل اختبار ترجمة وتشغيل TypeScript على الجهاز.\\n${compile.second.takeLast(5000)}")
            }
        }
        saveRuntimeState(id, "works", "run", "اجتاز المحرك اختبار تشغيل ARM64 المعزول.")
        return mapOf("success" to true, "runtimeId" to id, "state" to "works",
            "detail" to "اجتاز اختبار تشغيل حزمة ARM64 المعزولة.", "output" to result.second.takeLast(5000))
    }

    fun removeRuntimePack(id: String): Map<String, Any> {
        val pack = packSpecs[id] ?: throw IllegalArgumentException("حزمة المحرك غير معتمدة: $id")
        val version = pack.version
        val base = File(root, "opt/bisho/runtimes/$id").canonicalFile
        val target = File(base, version).canonicalFile
        if (!target.path.startsWith(base.path + File.separator) ||
            !target.path.startsWith(root.path + File.separator)) throw SecurityException("مسار إزالة غير آمن.")
        if (target.exists() && !target.deleteRecursively()) throw IllegalStateException("تعذر حذف ملفات المحرك.")
        saveRuntimeState(id, null, "run", "")
        return mapOf("success" to true, "runtimeId" to id, "state" to "notInstalled")
    }

    fun rootfsInstalled(): Boolean = File(root, "etc/alpine-release").let { it.isFile && it.readText().trim() == "3.23.8" } && File(root, "sbin/apk").exists() && File(root, "bin/sh").exists()
    /** Host-side rootfs path for the isolated optional LSP package installer. */
    fun rootfsDirectory(): File = root

    /**
     * Resolve only the fixed executable belonging to the active, installed server package.
     * The version marker is app-private metadata written only after verified installation.
     */
    fun languageServerExecutable(serverId: String): String? {
        val relativeExecutable = when (serverId) {
            "pyright" -> "bin/pyright-langserver"
            "typescript-language-server" -> "bin/typescript-language-server"
            "gopls" -> "bin/gopls"
            "clangd" -> "bin/clangd"
            "rust-analyzer" -> "bin/rust-analyzer"
            else -> return null
        }
        val serverBase = File(root, "opt/bisho/language-servers/$serverId").canonicalFile
        val marker = File(serverBase, ".active-version")
        if (!marker.isFile || !marker.path.startsWith(root.path + File.separator)) return null
        val version = try { marker.readText().trim() } catch (_: Exception) { return null }
        if (!version.matches(Regex("^[0-9][A-Za-z0-9.+_-]{0,63}$"))) return null
        val versionRoot = File(serverBase, version).canonicalFile
        val executable = File(versionRoot, relativeExecutable).canonicalFile
        if (!versionRoot.path.startsWith(serverBase.path + File.separator) ||
            !executable.path.startsWith(versionRoot.path + File.separator) ||
            !executable.isFile || !executable.canExecute()) return null
        return "/opt/bisho/language-servers/$serverId/$version/$relativeExecutable"
    }


    /** Run the package's bounded manifest smoke test through the existing PRoot runtime. */
    fun verifyLanguageServerPackage(
        metadata: LanguageServerPackageMetadata
    ): Map<String, Any> {
        val executable = File(root, metadata.executable.removePrefix("/")).canonicalFile
        if (!executable.path.startsWith(root.path + File.separator) ||
            !executable.isFile || !executable.canExecute()) {
            throw SecurityException("ملف خادم اللغة غير موجود أو غير قابل للتنفيذ.")
        }
        val dependencyPacks = metadata.runtimeDependencies.mapNotNull { id ->
            packSpecs[id]?.let { id to it }
        }
        if (dependencyPacks.size != metadata.runtimeDependencies.size) {
            throw SecurityException("تعذر حل إحدى بيئات التشغيل المطلوبة لخادم اللغة.")
        }
        val runtimePath = dependencyPacks.flatMap { (id, pack) ->
            val base = "/opt/bisho/runtimes/$id/${pack.version}"
            listOf("$base/usr/bin", "$base/bin", "$base/usr/lib/go/bin")
        }.joinToString(":")
        val libraryPath = dependencyPacks.joinToString(":") { (id, pack) ->
            "/opt/bisho/runtimes/$id/${pack.version}/usr/lib"
        }
        val command = buildString {
            append("export PATH=").append(quote(runtimePath)).append(":\\$PATH; ")
            append("export LD_LIBRARY_PATH=").append(quote(libraryPath)).append(":\\$LD_LIBRARY_PATH; ")
            append(quote(metadata.executable))
            metadata.smokeArguments.forEach { argument ->
                append(" ").append(quote(argument))
            }
        }
        val timeoutMinutes = maxOf(1L, (metadata.smokeTimeoutSeconds.toLong() + 59L) / 60L)
        val result = run(command, timeoutMinutes, ensureApkState = false)
        if (result.first != 0) {
            throw IllegalStateException(
                "فشل اختبار تشغيل خادم ${metadata.packageId} داخل Alpine " +
                    "(رمز ${result.first}). ${result.second.takeLast(2000)}"
            )
        }
        return mapOf(
            "success" to true,
            "exitCode" to result.first,
            "output" to result.second.takeLast(2000)
        )
    }

    fun manage(id: String, action: String): Map<String, Any> {
        val spec = specs[id] ?: throw IllegalArgumentException("هذا المحرك غير متاح حالياً على ARM64.")
        if (!rootfsInstalled()) throw IllegalStateException("يجب تجهيز بيئة محركات اللغات أولاً.")
        if (id == "python" && action in listOf("install", "check", "verify") && pythonRuntimeAvailable()) {
            val detail = "اجتاز Python وpip اختبار التشغيل داخل بيئة Alpine الحالية."
            saveRuntimeState(id, "works", spec.depth, detail)
            return mapOf("success" to true, "runtimeId" to id, "action" to action,
                "license" to spec.license, "state" to "works", "depth" to spec.depth, "detail" to detail)
        }
        if (id == "python" && action == "remove" && pythonRuntimeAvailable() &&
            run("apk info -e " + spec.packages.joinToString(" ") { quote(it) } + " >/dev/null 2>&1", 2).first != 0) {
            throw IllegalStateException("Python أضيف إلى Alpine الحالية بطريقة محافظة لا تسجل فوق قاعدة APK؛ لن نحذف ملفاته تلقائياً حتى لا تتضرر محركات أخرى.")
        }
        prepareNetwork()
        prepareApkFilesystem()
        val pkgs = spec.packages.joinToString(" ") { quote(it) }
        // Initialize the minimal APK database files explicitly. The apk-tools
        // version shipped in Alpine 3.23 does not support the legacy --initdb flag.
        val apkBootstrap = "mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
            "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
            "test -f /etc/apk/world || : > /etc/apk/world; "
        // APKINDEX cache writes have repeatedly failed with EACCES even though the
        // app-private bind mount is writable. Use apk's no-cache mode for index fetch
        // and package installation so APK does not need to create/open cached indexes.
        // This leaves the existing rootfs, APK database, and both host caches untouched.
        val certificateBootstrap =
            "if [ ! -s /etc/ssl/cert.pem ] && [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then " +
            "cp /etc/apk/repositories /tmp/bisho-apk-repositories.https && " +
            "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
            "apk --no-cache update > /tmp/bisho-apk-bootstrap.log 2>&1; " +
            "bootstrap_status=\$?; cat /tmp/bisho-apk-bootstrap.log; " +
            "if [ \$bootstrap_status -eq 0 ] && " +
            "grep -Eq '0 unavailable.*distinct packages available|OK: [0-9]+ distinct packages available' /tmp/bisho-apk-bootstrap.log; then " +
            "apk --no-cache add ca-certificates-bundle; bootstrap_status=\$?; " +
            "else bootstrap_status=1; fi; " +
            "cp /tmp/bisho-apk-repositories.https /etc/apk/repositories; " +
            "[ \$bootstrap_status -eq 0 ] || exit \$bootstrap_status; fi; "
        val smokeTest = RuntimeSmokeTests.script(id)
            ?: throw IllegalStateException("لا يوجد اختبار تشغيل معتمد لهذا المحرك: " + id)
        val script = when (action) {
            "install" -> apkBootstrap + certificateBootstrap + "apk --no-cache update && apk --no-cache add " + pkgs + " && " + spec.verify + " && " + smokeTest
            "update" -> apkBootstrap + certificateBootstrap + "apk --no-cache update && apk --no-cache add --upgrade " + pkgs + " && " + spec.verify + " && " + smokeTest
            "remove" -> "apk del " + pkgs
            "check", "verify" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify + " && " + smokeTest
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) {
            val failure = ApkFailureClassifier.classify(result.second)
            val stage = ApkFailureClassifier.lastStage(result.second, action)
            saveRuntimeState(id, "failed", spec.depth, failure.evidence)
            throw RuntimeOperationException(
                "فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + "). التصنيف: " + failure.category.name,
                stage, failure.category.name, result.second.takeLast(12000)
            )
        }
        if (action == "remove") saveRuntimeState(id, null, spec.depth, "")
        val state = if (spec.depth == "partial") "partial" else "works"
        val detail = if (state == "partial") "تم التحقق من توفر SDK وRuntime فقط؛ لم يتم بناء أو تشغيل مشروع .NET تجريبي." else "اجتاز المحرك اختبار ترجمة/تشغيل فعلياً."
        if (action != "remove") saveRuntimeState(id, state, spec.depth, detail)
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "state" to if (action == "remove") "notInstalled" else state, "depth" to spec.depth, "detail" to detail, "output" to result.second.takeLast(12000))
    }

    /**
     * Bounded self-healing for known transient APK/rootfs failures.
     * Never deletes the runtime rootfs, package database, or user projects.
     */
    private fun runWithRecovery(script: String, timeoutMinutes: Long): Pair<Int, String> {
        val log = StringBuilder()
        var last = Pair(1, "")
        for (attempt in 0..2) {
            last = run(script, timeoutMinutes)
            synchronized(log) { log.append(last.second).append('\n') }
            if (last.first == 0) return Pair(0, log.toString())
            val output = last.second.lowercase()
            // Never retry or bypass package trust/integrity failures.
            if (listOf("checksum", "bad signature", "signature verification", "untrusted", "integrity").any { output.contains(it) }) {
                return Pair(last.first, log.toString())
            }
            if (attempt == 2) break
            val databaseFailure = listOf(
                "failed to open apk database", "failed to write database",
                "unable to setup the cache", "/lib/apk/db",
                "database is locked", "unable to write /etc/apk/world"
            ).any { output.contains(it) }
            // A failed APK database commit is deterministic in this namespace. Replaying
            // the same transaction unpacks packages and runs triggers again while the
            // database remains unchanged, risking a more inconsistent partial state.
            // Stop here and collect the isolated commit probes below.
            if (databaseFailure) break
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            val corruptIndex = listOf("apkindex", "invalid gzip", "unexpected end of file", "corrupt archive")
                .any { output.contains(it) }
            if (!databaseFailure && !networkFailure && !corruptIndex) break
            try {
                if (corruptIndex) {
                    val removed = cleanCorruptIndexes()
                    synchronized(log) { log.append("[Bisho repair: removed ").append(removed).append(" partial/corrupt APKINDEX file(s); valid indexes preserved]\n") }
                    if (removed == 0 && !databaseFailure && !networkFailure) break
                }
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "chmod 666 /lib/apk/db/installed /etc/apk/world 2>/dev/null || true; " +
                        "apk --no-cache update", 15)
                    synchronized(log) { log.append("[Bisho repair: APK database/cache]\n").append(init.second).append('\n') }
                }
                if (networkFailure) prepareNetwork()
            } catch (repairError: Exception) {
                synchronized(log) { log.append("[Bisho repair failed: ").append(repairError.message).append("]\n") }
            }
            try { Thread.sleep(1200L * (attempt + 1)) } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                break
            }
        }
        // Capture exact APK transaction paths in the same PRoot namespace after failure.
        if (log.toString().lowercase().contains("failed to write database") ||
            log.toString().lowercase().contains("unable to write /etc/apk/world")) {
            val probeScript = """
                set +e
                echo "[Bisho APK transaction path probe]"
                id
                echo "--- /lib/apk/db ---"
                ls -lad /lib/apk/db
                ls -la /lib/apk/db
                printf probe > /lib/apk/db/.bisho-apk-probe 2>&1; echo "db_create=${'$'}?"
                mv /lib/apk/db/.bisho-apk-probe /lib/apk/db/.bisho-apk-probe-new 2>&1; echo "db_rename=${'$'}?"
                rm -f /lib/apk/db/.bisho-apk-probe-new
                echo "--- /etc/apk ---"
                ls -lad /etc/apk
                ls -la /etc/apk
                printf probe > /etc/apk/.bisho-apk-probe 2>&1; echo "etc_create=${'$'}?"
                mv /etc/apk/.bisho-apk-probe /etc/apk/.bisho-apk-probe-new 2>&1; echo "etc_rename=${'$'}?"
                rm -f /etc/apk/.bisho-apk-probe-new
                echo "[mounts]"
                grep -E "apk/db|/etc/apk" /proc/self/mountinfo
            """.trimIndent()
            val probe = run(probeScript, 3)
            synchronized(log) { log.append(probe.second).append('\n') }

            // APK 3 reports a generic "failed to write database" after unpacking.
            // Capture lock/flock, replacement-file fsync, rename, and directory
            // operations in the same PRoot + bind-mount namespace. This probe
            // uses isolated filenames and never touches package records.
            val commitProbeScript = """
                set +e
                echo "[Bisho APK commit primitive probe]"
                echo "--- tool and mount identity ---"
                apk --version
                id
                grep -E 'apk/db|/etc/apk' /proc/self/mountinfo
                echo "--- database metadata ---"
                stat -c '%n type=%F mode=%a uid=%u gid=%g size=%s' /lib/apk/db /lib/apk/db/installed /lib/apk/db/lock 2>&1
                echo "--- lock open and nonblocking flock ---"
                exec 9<>/lib/apk/db/lock
                echo "lock_open=${'$'}?"
                if command -v flock >/dev/null 2>&1; then
                    flock -n 9
                    echo "lock_flock=${'$'}?"
                else
                    echo "lock_flock=unavailable"
                fi
                exec 9>&-
                echo "--- replacement-file commit simulation (isolated names only) ---"
                d=/lib/apk/db
                a="${'$'}d/.bisho-commit-probe-${'$'}${'$'}"
                b="${'$'}d/.bisho-commit-probe-renamed-${'$'}${'$'}"
                c="${'$'}d/.bisho-commit-probe-existing-${'$'}${'$'}"
                printf 'BISHO-COMMIT-PROBE\n' > "${'$'}a"
                echo "create=${'$'}?"
                chmod 600 "${'$'}a"; echo "chmod=${'$'}?"
                sync
                mv "${'$'}a" "${'$'}b"; echo "rename_new=${'$'}?"
                printf 'OLD-CONTENT\n' > "${'$'}c"
                printf 'NEW-CONTENT\n' > "${'$'}a"
                mv -f "${'$'}a" "${'$'}c"; echo "rename_over_existing=${'$'}?"
                grep -qx 'NEW-CONTENT' "${'$'}c"; echo "replace_readback=${'$'}?"
                sync -f "${'$'}b" 2>&1; echo "file_sync=${'$'}?"
                sync -f "${'$'}d" 2>&1; echo "directory_sync=${'$'}?"
                grep -qx 'BISHO-COMMIT-PROBE' "${'$'}b"; echo "readback=${'$'}?"
                rm -f "${'$'}b" "${'$'}c"; echo "cleanup=${'$'}?"
                echo "--- optional syscall tracer ---"
                command -v strace || echo "strace=unavailable"
                echo "--- apk debug options ---"
                apk --help 2>&1 | head -35
                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=${'$'}?"
                chmod 600 "${'$'}a"; echo "world_chmod=${'$'}?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=${'$'}?"
                rm -f "${'$'}b"; echo "world_cleanup=${'$'}?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=${'$'}?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }

            // Reproduce APK's real database commit under PRoot syscall tracing.
            // This adds only an already-installed package to a temporary virtual
            // world entry, then removes that entry if the commit succeeds.
            val tracedApkProbeScript = """
                set +e
                echo "[Bisho traced APK database commit probe]"
                if apk info -e busybox >/dev/null 2>&1; then
                    probe_pkg=busybox
                elif apk info -e alpine-baselayout >/dev/null 2>&1; then
                    probe_pkg=alpine-baselayout
                else
                    echo "probe_prerequisite=missing"
                    exit 2
                fi
                echo "probe_package=${'$'}probe_pkg"
                apk --no-cache add --virtual .bisho-apk-write-probe "${'$'}probe_pkg"
                probe_status=${'$'}?
                echo "probe_add_status=${'$'}probe_status"
                if [ "${'$'}probe_status" -eq 0 ]; then
                    apk --no-cache del .bisho-apk-write-probe
                    echo "probe_remove_status=${'$'}?"
                fi
            """.trimIndent()
            val trace = run(tracedApkProbeScript, 5, verboseLevel = 3)
            val relevantTrace = trace.second.lineSequence().filter { line ->
                listOf(
                    "openat(", "renameat(", "renameat2(", "unlinkat(",
                    "fchmodat(", "fchownat(", "mkdirat(", "fsync(",
                    "fdatasync(", "flock(", "EACCES", "EPERM",
                    "Permission denied", "probe_add_status", "probe_remove_status",
                    "probe_package", "probe_prerequisite", "sysenter", "sysexit"
                ).any { line.contains(it, ignoreCase = true) }
            }.toList().takeLast(180).joinToString("\n")
            synchronized(log) {
                log.append("[Bisho PRoot -v 3 APK syscall trace; filtered to database operations]\n")
                    .append(relevantTrace).append('\n')
                    .append("[Bisho traced APK probe exit=").append(trace.first).append("]\n")
            }
        }
        return Pair(last.first, log.toString())
    }

    /** Read-only diagnostics: capture host permissions first and never repair before measuring. */
    fun diagnose(): Map<String, Any> {
        val hostPaths = listOf(temp, File(temp, "apk-cache"), apkIndexCache, apkDatabase, File(root, "var/cache/apk"), File(root, "lib/apk/db"))
        val snapshot = buildString {
            for (file in hostPaths) {
                val mode = try { Integer.toOctalString(Os.stat(file.absolutePath).st_mode and 0xfff) }
                    catch (_: Exception) { "missing" }
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\n' > \"\$a\" 2>&1 || exit ${'$'}?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit ${'$'}?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit ${'$'}?; rm -f \"\$b\" || exit ${'$'}?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
            "Repository configuration" to "set +e; test -s /etc/apk/repositories && cat /etc/apk/repositories",
            "DNS resolution" to "set +e; getent hosts dl-cdn.alpinelinux.org"
        )
        val report = StringBuilder("HOST FILESYSTEM BEFORE DIAGNOSIS\n")
            .append(snapshot).append("\n\nREAD-ONLY PRoot DIAGNOSTICS\n")
        val results = mutableListOf<Map<String, Any>>()
        for ((title, script) in checks) {
            val result = try { run(script, 2) } catch (error: Exception) { Pair(125, error.message ?: "diagnostic failed") }
            report.append("\n=== ").append(title).append(" ===\nCOMMAND (full):\n")
                .append(script).append("\nEXIT: ").append(result.first).append("\nOUTPUT:\n")
                .append(result.second).append("\n")
            results.add(mapOf("title" to title, "command" to script, "exitCode" to result.first,
                "ok" to (result.first == 0), "output" to result.second))
        }
        return mapOf("success" to true, "report" to report.toString(), "tests" to results)
    }

    private fun pythonPackCommand(command: String): String {
        val prefix = "/opt/bisho/runtimes/python/3.12"
        return "export PATH=" + quote("$prefix/usr/bin:$prefix/bin") + ":\$PATH; " +
            "export LD_LIBRARY_PATH=" + quote("$prefix/usr/lib") + ":\$LD_LIBRARY_PATH; " +
            "export PYTHONHOME=" + quote("$prefix/usr") + "; " +
            "export PYTHONNOUSERSITE=1; export PIP_BREAK_SYSTEM_PACKAGES=1; " + command
    }

    private fun pythonRuntimeAvailable(): Boolean =
        rootfsInstalled() && isRuntimePackInstalled("python") && run(
            pythonPackCommand("python3 --version && python3 -m pip --version && python3 -c 'import ssl, sqlite3, venv'"),
            2,
            ensureApkState = false
        ).first == 0

    /**
     * Execute a bounded text-only project tree with the existing installed
     * Python runtime. The project is staged under the app-private temporary
     * directory and exposed only through the existing /tmp PRoot bind mount.
     */
    fun executePythonProject(
        files: Map<String, String>,
        entryFile: String
    ): Map<String, Any> {
        if (files.isEmpty() || files.size > 64) {
            throw IllegalArgumentException("مشروع Python يجب أن يحتوي من 1 إلى 64 ملفاً نصياً.")
        }
        if (!rootfsInstalled() || !pythonRuntimeAvailable()) {
            throw IllegalStateException("محرك Python غير جاهز. ثبّت Python ثم أعد فحصه.")
        }

        fun safeRelativePath(value: String): String {
            if (value.isBlank() || value.startsWith("/") || value.contains('\\') ||
                value.contains(0.toChar()) || value.length > 240 ||
                Regex("^[A-Za-z]:").containsMatchIn(value)) {
                throw SecurityException("مسار ملف مشروع Python غير صالح.")
            }
            val parts = value.split("/")
            if (parts.any { it.isBlank() || it == "." || it == ".." || it.length > 100 }) {
                throw SecurityException("مسار ملف مشروع Python يحتوي على مجلد غير آمن.")
            }
            return parts.joinToString("/")
        }

        val safeFiles = linkedMapOf<String, String>()
        var totalBytes = 0L
        for ((rawPath, content) in files) {
            val path = safeRelativePath(rawPath)
            if (safeFiles.containsKey(path)) {
                throw IllegalArgumentException("يوجد مساران مكرران في مشروع Python: $path")
            }
            totalBytes += content.toByteArray(Charsets.UTF_8).size
            if (totalBytes > 2L * 1024L * 1024L) {
                throw IllegalArgumentException("ملفات مشروع Python النصية تتجاوز الحد الآمن البالغ 2 MB.")
            }
            safeFiles[path] = content
        }
        val safeEntry = safeRelativePath(entryFile)
        if (!safeFiles.containsKey(safeEntry)) {
            throw IllegalArgumentException("ملف البداية غير موجود ضمن ملفات مشروع Python: $safeEntry")
        }

        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة مؤقتة لمشروع Python.")
        }
        val tempRoot = temp.canonicalFile
        val projectDir = File(
            tempRoot,
            "python-project-" + java.util.UUID.randomUUID().toString().replace("-", "")
        ).canonicalFile
        if (!projectDir.path.startsWith(tempRoot.path + File.separator)) {
            throw SecurityException("مسار مجلد مشروع Python المؤقت غير آمن.")
        }
        if (!projectDir.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد مشروع Python المؤقت.")
        }

        try {
            for ((relativePath, content) in safeFiles) {
                val target = File(projectDir, relativePath).canonicalFile
                if (!target.path.startsWith(projectDir.path + File.separator)) {
                    throw SecurityException("تم رفض مسار ملف خارج مجلد مشروع Python.")
                }
                val parent = target.parentFile
                    ?: throw IllegalStateException("تعذر تحديد مجلد ملف مشروع Python.")
                if (!parent.exists() && !parent.mkdirs()) {
                    throw IllegalStateException("تعذر إنشاء مجلد فرعي داخل مشروع Python.")
                }
                target.writeBytes(content.toByteArray(Charsets.UTF_8))
                Os.chmod(target.absolutePath, 0x180) // 0600
            }

            val guestRoot = "/tmp/" + projectDir.name
            val guestEntry = "$guestRoot/$safeEntry"
            val command = "export PYTHONPATH=" + quote(guestRoot) + ":\$PYTHONPATH; cd " + quote(guestRoot) + " && python3 " + quote(guestEntry)
            val result = run(
                pythonPackCommand(command),
                2,
                ensureApkState = false
            )
            return mapOf(
                "success" to (result.first == 0),
                "exitCode" to result.first,
                "output" to result.second,
                "runtime" to "python",
                "entryFile" to safeEntry,
                "projectFileCount" to safeFiles.size
            )
        } finally {
            projectDir.deleteRecursively()
        }
    }

    /**
     * Canonical language execution path, based on the proven Python runner:
     * app-private temporary source file, mode 0600, /tmp bind mount, and the
     * existing isolated PRoot/Alpine run() host. Only the guest command varies.
     */
    fun executePython(
        source: String,
        runtimeId: String = "python",
        originalFileName: String = "main.py"
    ): Map<String, Any> {
        val spec = specs[runtimeId]
            ?: throw IllegalArgumentException("محرك اللغة غير متاح للتشغيل: " + runtimeId)
        if (!rootfsInstalled()) {
            throw IllegalStateException("جهّز بيئة محركات اللغات أولاً ثم أعد المحاولة.")
        }
        val sourceBytes = source.toByteArray(Charsets.UTF_8)
        if (sourceBytes.isEmpty() && runtimeId != "python") throw IllegalArgumentException("ملف المصدر فارغ.")
        if (sourceBytes.size > 512 * 1024) {
            throw IllegalArgumentException("حجم الملف يتجاوز الحد المسموح للتشغيل (512 KB).")
        }
        val packages = spec.packages.joinToString(" ") { quote(it) }
        val runtimeReady = when {
            runtimeId == "python" -> isRuntimePackInstalled(runtimeId)
            packSpecs.containsKey(runtimeId) -> isRuntimePackInstalled(runtimeId)
            else -> run("apk info -e " + packages + " >/dev/null 2>&1", 2).first == 0
        }
        if (!runtimeReady) {
            throw IllegalStateException("محرك " + runtimeId + " غير مثبت أو غير جاهز. افتح صفحة المحركات والمترجمات وشغّل فحص المحرك.")
        }

        val extension = when (runtimeId) {
            "dart" -> "dart"
            "python" -> "py"
            "node" -> "js"
            "java" -> {
                val publicType = Regex("""public\s+(?:(?:final|abstract)\s+)?(?:class|record|enum)\s+([A-Za-z_][A-Za-z0-9_]*)""")
                    .find(source)?.groupValues?.get(1)
                publicType ?: Regex("""(?:class|record|enum)\s+([A-Za-z_][A-Za-z0-9_]*)""")
                    .find(source)?.groupValues?.get(1) ?: "BishoMain"
                // Java source file must match its public top-level type.
            }
            "php" -> "php"
            "ruby" -> "rb"
            "go" -> "go"
            "rust" -> "rs"
            "clang" -> when (originalFileName.substringAfterLast('.', "").lowercase()) {
                "cc", "cpp", "cxx", "hh", "hpp", "hxx" -> "cpp"
                else -> "c"
            }
            "lua" -> "lua"
            "perl" -> "pl"
            "bash" -> "sh"
            "dotnet" -> "cs"
            "kotlin" -> "kt"
            "sql" -> "sql"
            "r" -> "r"
            "typescript" -> "ts"
            "powershell" -> "ps1"
            "elixir" -> "exs"
            "haskell" -> "hs"
            else -> throw IllegalArgumentException("لا يوجد مشغل ملف معتمد لهذا المحرك.")
        }
        val javaType = if (runtimeId == "java") {
            Regex("""(?:public\s+(?:(?:final|abstract)\s+)?|)(?:class|record|enum)\s+([A-Za-z_][A-Za-z0-9_]*)""")
                .find(source)?.groupValues?.get(1) ?: "BishoMain"
        } else ""
        val javaPackage = if (runtimeId == "java") {
            Regex("""(?m)^\s*package\s+([A-Za-z_][A-Za-z0-9_.]*)\s*;""")
                .find(source)?.groupValues?.get(1)
        } else null
        val fileName = if (runtimeId == "java") "$javaType.java" else
            "editor-" + java.util.UUID.randomUUID().toString().replace("-", "") + "." + extension
        val sourceFile = File(temp, fileName).canonicalFile
        if (!sourceFile.path.startsWith(temp.path + File.separator)) {
            throw SecurityException("مسار ملف المصدر المؤقت غير آمن.")
        }
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة مؤقتة للتشغيل.")
        }
        val executable = File(temp, "editor-bin-" + java.util.UUID.randomUUID().toString().replace("-", "")).canonicalFile
        try {
            sourceFile.writeBytes(sourceBytes)
            Os.chmod(sourceFile.absolutePath, 0x180)
            val guestSource = "/tmp/" + sourceFile.name
            val guestExecutable = "/tmp/" + executable.name
            val runtimePrefix = packSpecs[runtimeId]?.let { "/opt/bisho/runtimes/$runtimeId/${it.version}" }
        val command = when (runtimeId) {
                "dart" -> quote("$runtimePrefix/bin/dart") + " " + quote(guestSource)
                "python" -> "python3 " + quote(guestSource)
                "node" -> "node " + quote(guestSource)
                "java" -> {
                    val target = if (javaPackage.isNullOrBlank()) javaType else "$javaPackage.$javaType"
                    "javac -d /tmp " + quote(guestSource) + " && java -cp /tmp " + quote(target)
                }
                "php" -> "php84 " + quote(guestSource)
                "ruby" -> "ruby " + quote(guestSource)
                "go" -> "go run " + quote(guestSource)
                "rust" -> "rustc --sysroot=/opt/bisho/runtimes/rust/3.23/usr " + quote(guestSource) + " -o " + quote(guestExecutable) + " && " + quote(guestExecutable)
                "clang" -> {
                    val compiler = if (extension == "cpp") "clang++-21 --sysroot=/opt/bisho/runtimes/clang/3.23 -resource-dir=/opt/bisho/runtimes/clang/3.23/usr/lib/clang/21 -std=c++17" else "clang-21 --sysroot=/opt/bisho/runtimes/clang/3.23 -resource-dir=/opt/bisho/runtimes/clang/3.23/usr/lib/clang/21"
                    compiler + " " + quote(guestSource) + " -o " + quote(guestExecutable) + " && " + quote(guestExecutable)
                }
                "lua" -> "lua " + quote(guestSource)
                "perl" -> "perl " + quote(guestSource)
                "bash" -> "bash " + quote(guestSource)
                "kotlin" -> "kotlinc " + quote(guestSource) + " -include-runtime -d " + quote(guestExecutable + ".jar") + " && java -jar " + quote(guestExecutable + ".jar")
                "sql" -> "sqlite3 :memory: < " + quote(guestSource)
                "r" -> "Rscript " + quote(guestSource)
                "typescript" -> {
                    val outputDir = guestExecutable + "-ts"
                    val outputFile = outputDir + "/" + fileName.substringBeforeLast(".") + ".js"
                    "mkdir -p " + quote(outputDir) + " && tsc " + quote(guestSource) + " --target ES2020 --module commonjs --outDir " + quote(outputDir) + " && node " + quote(outputFile)
                }
                "powershell" -> "pwsh -NoLogo -NoProfile -File " + quote(guestSource)
                "elixir" -> quote("$runtimePrefix/usr/lib/elixir/bin/elixir") + " " + quote(guestSource)
                "haskell" -> "runghc " + quote(guestSource)
                "dotnet" -> {
                    val project = "/tmp/bisho-dotnet-" + java.util.UUID.randomUUID().toString().replace("-", "")
                    "mkdir -p " + quote(project) + " && cp " + quote(guestSource) + " " + quote(project + "/Program.cs") +
                        " && printf '%s\\n' '<Project Sdk=\"Microsoft.NET.Sdk\"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>' > " +
                        quote(project + "/Bisho.csproj") + " && dotnet run --project " + quote(project + "/Bisho.csproj")
                }
                else -> throw IllegalArgumentException("محرك التشغيل غير مدعوم.")
            }
            val runtimeCommand = if (runtimePrefix == null) command else {
                val environment = StringBuilder()
                environment.append("export PATH=").append(quote("$runtimePrefix/usr/bin:$runtimePrefix/bin:$runtimePrefix/kotlinc/bin:$runtimePrefix/usr/lib/jvm/java-17-openjdk/bin:$runtimePrefix/usr/lib/go/bin")).append(":\$PATH; ")
                environment.append("export LD_LIBRARY_PATH=").append(quote("$runtimePrefix/usr/lib:$runtimePrefix/usr/lib/jvm/java-17-openjdk/lib/server")).append(":\$LD_LIBRARY_PATH; ")
                when (runtimeId) {
                    "dart" -> {
                        environment.append("export DART_SDK=").append(quote(runtimePrefix ?: throw IllegalStateException("مسار Dart SDK غير متاح."))).append("; ")
                        environment.append("export HOME=").append(quote("$runtimePrefix/tmp/home")).append("; ")
                        environment.append("export PUB_CACHE=").append(quote("$runtimePrefix/tmp/pub-cache")).append("; ")
                        environment.append("export DART_SUPPRESS_ANALYTICS=true; ")
                        environment.append("mkdir -p ").append(quote("$runtimePrefix/tmp/home")).append(" ").append(quote("$runtimePrefix/tmp/pub-cache")).append("; ")
                    }
                    "python" -> {
                        environment.append("export PYTHONHOME=").append(quote("$runtimePrefix/usr")).append("; ")
                        environment.append("export PYTHONNOUSERSITE=1; export PIP_BREAK_SYSTEM_PACKAGES=1; ")
                    }
                    "java" -> environment.append("export JAVA_HOME=").append(quote("$runtimePrefix/usr/lib/jvm/java-17-openjdk")).append("; ")
                    "go" -> environment.append("export GOROOT=").append(quote("$runtimePrefix/usr/lib/go")).append("; export GOTOOLCHAIN=local; export CGO_ENABLED=0; ")
                    "dotnet" -> {
                        environment.append("export DOTNET_ROOT=").append(quote("$runtimePrefix/usr/lib/dotnet")).append("; ")
                        environment.append("export DOTNET_CLI_HOME=").append(quote("$runtimePrefix/tmp/dotnet-home")).append("; ")
                        environment.append("export HOME=").append(quote("$runtimePrefix/tmp/dotnet-home")).append("; ")
                        environment.append("mkdir -p ").append(quote("$runtimePrefix/tmp/dotnet-home")).append("; ")
                    }
                    "kotlin" -> {
                        environment.append("export JAVA_HOME=").append(quote("$runtimePrefix/usr/lib/jvm/java-17-openjdk")).append("; ")
                        environment.append("export KOTLIN_HOME=").append(quote("$runtimePrefix/kotlinc")).append("; ")
                    }
                    "r" -> environment.append("export R_HOME=").append(quote("$runtimePrefix/usr/lib/R")).append("; ")
                    "typescript" -> environment.append("export NODE_PATH=").append(quote("$runtimePrefix/lib/node_modules")).append("; ")
                    "powershell" -> environment.append("export DOTNET_ROOT=").append(quote("$runtimePrefix/usr/lib/dotnet")).append("; ")
                    "haskell" -> {
                        environment.append("export BISHO_GHC_LIBDIR=").append(quote("$runtimePrefix/usr/lib/ghc-9.8.2/lib")).append("; ")
                        environment.append("export GHC_PACKAGE_PATH=").append(quote("$runtimePrefix/usr/lib/ghc-9.8.2/lib/package.conf.d")).append("; ")
                    }
                    "lua" -> environment.append("export LUA_PATH=").append(quote("$runtimePrefix/share/lua/5.4/?.lua;$runtimePrefix/share/lua/5.4/?/init.lua;;")).append("; export LUA_CPATH=").append(quote("$runtimePrefix/lib/lua/5.4/?.so;;")).append("; ")
                }
                environment.append(command).toString()
            }
            val result = run(
                runtimeCommand,
                if (runtimeId == "go" || runtimeId == "rust" || runtimeId == "clang" || runtimeId == "java" || runtimeId == "dotnet" || runtimeId == "kotlin") 6 else 2,
                ensureApkState = !packSpecs.containsKey(runtimeId),
            )
            return mapOf(
                "success" to (result.first == 0),
                "exitCode" to result.first,
                "output" to result.second,
                "runtime" to runtimeId
            )
        } finally {
            sourceFile.delete()
            executable.delete()
        }
    }

    /** Backward-compatible alias; all callers ultimately use the Python execution path. */
    fun executeRuntime(runtimeId: String, source: String, fileName: String): Map<String, Any> =
        executePython(source, runtimeId, fileName)

    private val webServerProcess = AtomicReference<Process?>(null)
    private val webServerScript = AtomicReference<File?>(null)
    private val webServerOutput = StringBuilder()

    /**
     * Start a Flask app from a bounded multi-file Python project. The staged
     * project remains app-private and mounted at /tmp until stopPythonWebApp().
     */
    fun startPythonProjectWebApp(
        files: Map<String, String>,
        entryFile: String
    ): Map<String, Any> {
        if (files.isEmpty() || files.size > 64) {
            throw IllegalArgumentException("مشروع Python يجب أن يحتوي من 1 إلى 64 ملفاً نصياً.")
        }
        if (!rootfsInstalled() || !pythonRuntimeAvailable()) {
            throw IllegalStateException("محرك Python غير جاهز. ثبّت Python ثم أعد فحصه.")
        }

        fun safeRelativePath(value: String): String {
            if (value.isBlank() || value.startsWith("/") || value.contains('\\') ||
                value.contains(0.toChar()) || value.length > 240 ||
                Regex("^[A-Za-z]:").containsMatchIn(value)) {
                throw SecurityException("مسار ملف مشروع Python غير صالح.")
            }
            val parts = value.split("/")
            if (parts.any { it.isBlank() || it == "." || it == ".." || it.length > 100 }) {
                throw SecurityException("مسار ملف مشروع Python يحتوي على مجلد غير آمن.")
            }
            return parts.joinToString("/")
        }

        val safeFiles = linkedMapOf<String, String>()
        var totalBytes = 0L
        for ((rawPath, content) in files) {
            val path = safeRelativePath(rawPath)
            if (safeFiles.containsKey(path)) {
                throw IllegalArgumentException("يوجد مساران مكرران في مشروع Python: $path")
            }
            totalBytes += content.toByteArray(Charsets.UTF_8).size
            if (totalBytes > 2L * 1024L * 1024L) {
                throw IllegalArgumentException("ملفات مشروع Python النصية تتجاوز الحد الآمن البالغ 2 MB.")
            }
            safeFiles[path] = content
        }
        val safeEntry = safeRelativePath(entryFile)
        if (!safeFiles.containsKey(safeEntry)) {
            throw IllegalArgumentException("ملف بداية تطبيق Python غير موجود: $safeEntry")
        }

        if (run(pythonPackCommand("python3 -c 'import flask'"), 2, ensureApkState = false).first != 0) {
            prepareNetwork()
            val installFlask = run(
                pythonPackCommand("python3 -m pip install flask"),
                8,
                ensureApkState = false
            )
            if (installFlask.first != 0) {
                throw IllegalStateException(
                    "تعذر تجهيز Flask لمعاينة المشروع.\n" + installFlask.second.takeLast(5000)
                )
            }
        }

        stopPythonWebApp()
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة تشغيل تطبيق Python.")
        }
        val tempRoot = temp.canonicalFile
        val projectDir = File(
            tempRoot,
            "python-web-project-" + java.util.UUID.randomUUID().toString().replace("-", "")
        ).canonicalFile
        if (!projectDir.path.startsWith(tempRoot.path + File.separator) || !projectDir.mkdirs()) {
            throw SecurityException("تعذر إنشاء مجلد مشروع Python آمن للمعاينة.")
        }

        var serverStarted = false
        try {
            for ((relativePath, content) in safeFiles) {
                val target = File(projectDir, relativePath).canonicalFile
                if (!target.path.startsWith(projectDir.path + File.separator)) {
                    throw SecurityException("تم رفض مسار ملف خارج مجلد مشروع Python.")
                }
                val parent = target.parentFile
                    ?: throw IllegalStateException("تعذر تحديد مجلد ملف مشروع Python.")
                if (!parent.exists() && !parent.mkdirs()) {
                    throw IllegalStateException("تعذر إنشاء مجلد فرعي داخل مشروع Python.")
                }
                target.writeBytes(content.toByteArray(Charsets.UTF_8))
                Os.chmod(target.absolutePath, 0x180) // 0600
            }

            val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
            val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
            if (!launcher.path.startsWith(nativeDir.path + File.separator) ||
                !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف PRoot المضمّن غير متاح لمعاينة مشروع Python.")
            }

            val guestRoot = "/tmp/" + projectDir.name
            val guestEntry = "$guestRoot/$safeEntry"
            val command = mutableListOf(launcher.absolutePath)
            command.addAll(listOf("-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp"))
            for (host in listOf("/dev", "/proc")) {
                if (File(host).exists()) command.addAll(4, listOf("-b", host))
            }
            val shellCommand = "export PYTHONPATH=" + quote(guestRoot) +
                ":\$PYTHONPATH; cd " + quote(guestRoot) +
                " && python3 " + quote(guestEntry)
            command.addAll(listOf("/bin/sh", "-lc", pythonPackCommand(shellCommand)))

            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["HOME"] = "/home/bisho"
                environment()["USER"] = "bisho"
                environment()["LOGNAME"] = "bisho"
                environment()["TMPDIR"] = "/tmp"
                environment()["PROOT_TMP_DIR"] = temp.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = temp.absolutePath
                environment()["PORT"] = "5000"
            }.start()

            if (!webServerProcess.compareAndSet(null, process)) {
                process.destroyForcibly()
                throw IllegalStateException("يوجد تطبيق Python آخر قيد المعاينة.")
            }
            webServerScript.set(projectDir)
            serverStarted = true
            synchronized(webServerOutput) { webServerOutput.setLength(0) }
            Thread {
                try {
                    process.inputStream.bufferedReader().useLines { lines ->
                        lines.forEach { line ->
                            synchronized(webServerOutput) {
                                if (webServerOutput.length > 24000) {
                                    webServerOutput.delete(0, webServerOutput.length - 12000)
                                }
                                webServerOutput.append(line.take(1500)).append('\n')
                            }
                        }
                    }
                } catch (_: Exception) { }
            }.apply { isDaemon = true; start() }

            val deadline = System.currentTimeMillis() + 15000L
            while (System.currentTimeMillis() < deadline) {
                if (!process.isAlive) {
                    val detail = synchronized(webServerOutput) { webServerOutput.toString() }
                    stopPythonWebApp()
                    throw IllegalStateException("توقف تطبيق Python قبل فتح المعاينة.\n" + detail.takeLast(6000))
                }
                try {
                    java.net.Socket().use { socket ->
                        socket.connect(java.net.InetSocketAddress("127.0.0.1", 5000), 300)
                    }
                    return mapOf(
                        "success" to true,
                        "url" to "http://127.0.0.1:5000/",
                        "port" to 5000,
                        "projectFileCount" to safeFiles.size,
                        "output" to synchronized(webServerOutput) { webServerOutput.toString().takeLast(6000) }
                    )
                } catch (_: Exception) {
                    try { Thread.sleep(250L) } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        stopPythonWebApp()
                        throw IllegalStateException("أُلغيت معاينة مشروع Python.")
                    }
                }
            }
            val detail = synchronized(webServerOutput) { webServerOutput.toString() }
            stopPythonWebApp()
            throw IllegalStateException(
                "لم يبدأ خادم الويب على المنفذ 5000 خلال 15 ثانية. استخدم app.run(host='127.0.0.1', port=5000).\n" +
                    detail.takeLast(6000)
            )
        } catch (error: Exception) {
            if (serverStarted) stopPythonWebApp() else projectDir.deleteRecursively()
            throw error
        }
    }

    /** Start a single-file Python web app (Flask default port 5000) for the embedded preview. */
    fun startPythonWebApp(source: String): Map<String, Any> {
        if (source.toByteArray(Charsets.UTF_8).size > 512 * 1024) {
            throw IllegalArgumentException("ملف Python أكبر من الحد المسموح للتشغيل (512 KB).")
        }
        if (!pythonRuntimeAvailable()) {
            throw IllegalStateException("محرك Python غير جاهز. ثبّت Python ثم أعد المحاولة.")
        }
        // Flask is installed once into the app-private Alpine Python environment.
        if (run(pythonPackCommand("python3 -c 'import flask'"), 2, ensureApkState = false).first != 0) {
            prepareNetwork()
            val installFlask = run(pythonPackCommand("python3 -m pip install flask"), 8, ensureApkState = false)
            if (installFlask.first != 0) {
                throw IllegalStateException(
                    "تعذر تجهيز Flask لمعاينة الواجهة.\n" + installFlask.second.takeLast(5000)
                )
            }
        }
        stopPythonWebApp()
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة تشغيل تطبيق الويب.")
        }
        val scriptFile = File(
            temp,
            "webapp-" + java.util.UUID.randomUUID().toString().replace("-", "") + ".py"
        ).canonicalFile
        if (!scriptFile.path.startsWith(temp.path + File.separator)) {
            throw SecurityException("مسار تطبيق Python المؤقت غير آمن.")
        }
        scriptFile.writeBytes(source.toByteArray(Charsets.UTF_8))
        Os.chmod(scriptFile.absolutePath, 0x180) // 0600
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) ||
            !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            scriptFile.delete()
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        val command = mutableListOf(launcher.absolutePath)
        command.addAll(listOf(
            "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp"
        ))
        for (host in listOf("/dev", "/proc")) {
            if (File(host).exists()) command.addAll(4, listOf("-b", host))
        }
        command.addAll(listOf("/bin/sh", "-lc", pythonPackCommand("python3 " + quote("/tmp/" + scriptFile.name))))
        val process = try {
            ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["HOME"] = "/home/bisho"
            environment()["USER"] = "bisho"
            environment()["LOGNAME"] = "bisho"
                environment()["TMPDIR"] = "/tmp"
                environment()["PROOT_TMP_DIR"] = temp.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = temp.absolutePath
                environment()["PORT"] = "5000"
            }.start()
        } catch (error: Exception) {
            scriptFile.delete()
            throw IllegalStateException("تعذر بدء خادم Python: " + (error.message ?: "خطأ غير معروف"))
        }
        if (!webServerProcess.compareAndSet(null, process)) {
            process.destroyForcibly()
            scriptFile.delete()
            throw IllegalStateException("يوجد تطبيق Python آخر قيد المعاينة.")
        }
        webServerScript.set(scriptFile)
        synchronized(webServerOutput) { webServerOutput.setLength(0) }
        Thread {
            try {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        synchronized(webServerOutput) {
                            if (webServerOutput.length > 24000) webServerOutput.delete(0, webServerOutput.length - 12000)
                            webServerOutput.append(line.take(1500)).append('\n')
                        }
                    }
                }
            } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }

        val deadline = System.currentTimeMillis() + 15000L
        while (System.currentTimeMillis() < deadline) {
            if (!process.isAlive) {
                val detail = synchronized(webServerOutput) { webServerOutput.toString() }
                stopPythonWebApp()
                throw IllegalStateException("توقف تطبيق Python قبل فتح المعاينة.\n" + detail.takeLast(6000))
            }
            try {
                java.net.Socket().use { socket ->
                    socket.connect(java.net.InetSocketAddress("127.0.0.1", 5000), 300)
                }
                return mapOf(
                    "success" to true,
                    "url" to "http://127.0.0.1:5000/",
                    "port" to 5000,
                    "output" to synchronized(webServerOutput) { webServerOutput.toString().takeLast(6000) }
                )
            } catch (_: Exception) {
                try { Thread.sleep(250L) } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    stopPythonWebApp()
                    throw IllegalStateException("أُلغيت معاينة تطبيق Python.")
                }
            }
        }
        val detail = synchronized(webServerOutput) { webServerOutput.toString() }
        stopPythonWebApp()
        throw IllegalStateException(
            "لم يبدأ خادم الويب على المنفذ 5000 خلال 15 ثانية. لتطبيق Flask استخدم app.run(host='127.0.0.1', port=5000).\n" +
                detail.takeLast(6000)
        )
    }

    fun stopPythonWebApp(): Boolean {
        val process = webServerProcess.getAndSet(null)
        if (process != null) {
            process.destroy()
            try {
                if (!process.waitFor(2, TimeUnit.SECONDS)) process.destroyForcibly()
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                process.destroyForcibly()
            }
        }
        webServerScript.getAndSet(null)?.let { staged ->
            if (staged.isDirectory) staged.deleteRecursively() else staged.delete()
        }
        return true
    }

    fun pythonWebAppOutput(): String =
        synchronized(webServerOutput) { webServerOutput.toString().takeLast(12000) }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && when {
                id == "python" -> isRuntimePackInstalled(id)
                packSpecs.containsKey(id) -> isRuntimePackInstalled(id)
                else -> run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
            }
            installed[id] = present
            val savedState = saved.optJSONObject(id)?.optString("state")
            states[id] = if (!present) "notInstalled" else savedState?.takeIf { it == "works" || it == "partial" || it == "failed" } ?: if (spec.depth == "partial") "partial" else "installed"
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed, "states" to states)
    }

    private fun saveRuntimeState(id: String, state: String?, depth: String, detail: String) {
        try {
            runtimeStateFile.parentFile?.mkdirs()
            val saved = if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject()
            if (state == null) saved.remove(id) else saved.put(id, JSONObject()
                .put("state", state).put("depth", depth).put("detail", detail).put("testedAt", System.currentTimeMillis()))
            runtimeStateFile.writeText(saved.toString())
        } catch (_: Exception) {
            // Runtime state is advisory; never fail an install because persistence failed.
        }
    }

    fun cancel() { active.getAndSet(null)?.destroyForcibly(); stopPythonWebApp() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "var",
            "var/cache",
            "var/cache/apk",
            "lib",
            "lib/apk",
            "lib/apk/db",
            "etc/apk"
        )
        for (relative in directories) {
            val directory = File(root, relative).canonicalFile
            if (!directory.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مسار تخزين APK خارج بيئة محركات اللغات: /$relative")
            }
            if (!directory.exists() && !directory.mkdirs()) {
                throw IllegalStateException("تعذر إنشاء مجلد APK القابل للكتابة: /$relative")
            }
            if (!directory.isDirectory) {
                throw IllegalStateException("مسار APK ليس مجلداً: /$relative")
            }
            try {
                Os.chmod(directory.absolutePath, 0x1ff) // 0777 inside this private rootfs only
                val probe = File(directory, ".bisho-write-test")
                java.io.FileOutputStream(probe, false).use { output ->
                    output.write(byteArrayOf(0x42, 0x49, 0x53, 0x48, 0x4f))
                    output.fd.sync()
                }
                if (!probe.delete()) throw IllegalStateException("تعذر حذف ملف اختبار الكتابة.")
            } catch (error: Exception) {
                throw IllegalStateException("صلاحيات مجلد APK غير كافية في /$relative: ${error.message}", error)
            }
        }

        // PRoot binds the app-private temp directory over guest /tmp. Any
        // rootfs/tmp children are hidden by that bind, so create apk-cache in
        // the actual host-backed directory that becomes /tmp inside the guest.
        val hostTmp = temp.canonicalFile
        val hostApkCache = File(hostTmp, "apk-cache").canonicalFile
        if (!hostTmp.isDirectory || !hostApkCache.path.startsWith(hostTmp.path + File.separator)) {
            throw SecurityException("مسار APK cache خارج مساحة PRoot المؤقتة.")
        }
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد APK cache في مساحة التطبيق.")
        }
        if (!hostApkCache.isDirectory) {
            throw IllegalStateException("مسار APK cache ليس مجلداً.")
        }
        try {
            Os.chmod(hostApkCache.absolutePath, 0x1ff) // 0777 on the app-owned /tmp backing directory
            val probe = File(hostApkCache, ".bisho-host-cache-write-test")
            java.io.FileOutputStream(probe, false).use { output ->
                output.write(byteArrayOf(0x42, 0x49, 0x53, 0x48, 0x4f))
                output.fd.sync()
            }
            if (!probe.delete()) throw IllegalStateException("تعذر حذف اختبار كتابة APK cache.")
        } catch (error: Exception) {
            throw IllegalStateException("مجلد APK cache المضيف غير قابل للكتابة: ${error.message}", error)
        }
    }

    private fun prepareNetwork() {
        val apkDir = File(root, "etc/apk")
        if (!apkDir.exists() && !apkDir.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز مستودعات Alpine.")
        }
        File(apkDir, "repositories").writeText(
            "https://dl-cdn.alpinelinux.org/alpine/v3.23/main\n" +
            "https://dl-cdn.alpinelinux.org/alpine/v3.23/community\n"
        )

        // Use DNS servers from Android's active network rather than public hard-coded
        // resolvers, which are often blocked by mobile carriers or private DNS.
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لتنزيل حزم المحرك.")
        val properties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = properties.dnsServers.mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }.distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا توفر خوادم DNS قابلة للاستخدام.")
        }
        val resolver = File(root, "etc/resolv.conf")
        try { java.nio.file.Files.deleteIfExists(resolver.toPath()) } catch (_: Exception) { }
        resolver.writeText(dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        })

        // Seed Android-resolved Alpine mirror addresses as a fallback.
        val mirrors = listOf(
            "dl-cdn.alpinelinux.org",
            "dl-4.alpinelinux.org",
            "alpine.global.ssl.fastly.net"
        )
        val resolved = StringBuilder()
        for (host in mirrors) {
            try {
                network.getAllByName(host).forEach { address ->
                    resolved.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (_: Exception) { }
        }
        if (resolved.isNotEmpty()) {
            val hosts = File(root, "etc/hosts")
            val existing = if (hosts.isFile) hosts.readText() else "127.0.0.1 localhost\n::1 localhost\n"
            hosts.writeText(existing.trimEnd() + "\n" + resolved.toString())
        }
    }

    /** Build a validated launch description for a real host PTY running the existing PRoot rootfs. */
    fun terminalPtyConfig(projectDirectory: String, workingDirectory: String): Map<String, Any> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة Linux غير مثبتة.")
        val stagingRoot = File(context.filesDir, "bisho-local-builds").canonicalFile
        val project = File(projectDirectory).canonicalFile
        if (!project.isDirectory || !project.path.startsWith(stagingRoot.path + File.separator)) {
            throw SecurityException("مساحة مشروع الطرفية خارج مجلد العمل الآمن.")
        }
        if (!workingDirectory.startsWith("/") || workingDirectory.contains('\u0000') ||
            workingDirectory.split('/').any { it == ".." }) {
            throw SecurityException("مسار العمل الحالي غير صالح.")
        }
        val guestCwd = if (workingDirectory == "/workspace/project") {
            project
        } else if (workingDirectory.startsWith("/workspace/project/")) {
            File(project, workingDirectory.removePrefix("/workspace/project/")).canonicalFile
        } else {
            File(root, workingDirectory.removePrefix("/")).canonicalFile
        }
        val cwdAllowed = if (workingDirectory == "/workspace/project" ||
            workingDirectory.startsWith("/workspace/project/")) {
            guestCwd.path == project.path || guestCwd.path.startsWith(project.path + File.separator)
        } else {
            guestCwd.path.startsWith(root.path + File.separator)
        }
        if (!cwdAllowed || !guestCwd.isDirectory) {
            throw IllegalArgumentException("مجلد العمل غير موجود داخل مساحة Linux الآمنة: $workingDirectory")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت.")
        // Each PTY receives an isolated PRoot scratch directory; concurrent tabs
        // must never share PRoot's internal temporary files.
        val sessionTemp = File(temp, "pty-${UUID.randomUUID()}").canonicalFile
        if (!sessionTemp.path.startsWith(temp.path + File.separator) || !sessionTemp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة PTY المؤقتة المعزولة.")
        }
        val home = File(context.filesDir, "bisho-linux-home").canonicalFile
        if (!home.exists() && !home.mkdirs()) throw IllegalStateException("تعذر إنشاء HOME الخاص بـ Linux.")
        val guestWorkspace = File(root, "workspace/project").canonicalFile
        if (!guestWorkspace.path.startsWith(root.path + File.separator)) throw SecurityException("مسار المشروع داخل Alpine غير آمن.")
        if (!guestWorkspace.exists() && !guestWorkspace.mkdirs()) throw IllegalStateException("تعذر إنشاء نقطة ربط المشروع.")
        val guestHome = File(root, "home/bisho").canonicalFile
        if (!guestHome.path.startsWith(root.path + File.separator)) throw SecurityException("مسار HOME داخل Alpine غير آمن.")
        if (!guestHome.exists() && !guestHome.mkdirs()) throw IllegalStateException("تعذر إنشاء نقطة ربط HOME.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile ||
            !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("مشغل PRoot الأصلي غير متاح داخل APK.")
        }
        // Provide a per-PTY passwd overlay so Android's app UID resolves to
        // the intended Linux account. Never edit the shared Alpine rootfs.
        val passwdSource = File(root, "etc/passwd").canonicalFile
        if (!passwdSource.path.startsWith(root.path + File.separator) ||
            !passwdSource.isFile || java.nio.file.Files.isSymbolicLink(passwdSource.toPath())) {
            throw IllegalStateException("ملف مستخدمي Alpine غير متاح لإنشاء هوية جلسة الطرفية.")
        }
        val passwdText = passwdSource.readText()
        val uid = android.os.Process.myUid()
        val gid = Os.getgid()
        val passwdRows = passwdText.lineSequence().filter { it.isNotBlank() }
            .map { it.split(':') }.toList()
        val uidRow = passwdRows.firstOrNull { it.size >= 7 && it[2] == uid.toString() }
        val nameRow = passwdRows.firstOrNull { it.isNotEmpty() && it[0] == "bisho" }
        if ((uidRow != null && uidRow[0] != "bisho") ||
            (nameRow != null && nameRow.size >= 4 && nameRow[2] != uid.toString())) {
            throw IllegalStateException("تعارض في هوية مستخدم Bisho داخل Alpine؛ لم يتم تغيير ملفات النظام.")
        }
        val passwdOverlay = File(sessionTemp, "bisho-passwd")
        val passwdContent = if (uidRow != null) passwdText else {
            passwdText.trimEnd() + "\nbisho:x:$uid:$gid:Bisho:/home/bisho:/bin/sh\n"
        }
        passwdOverlay.writeText(passwdContent)
        val args = mutableListOf("-r", root.absolutePath,
            "-b", sessionTemp.absolutePath + ":/tmp",
            "-b", passwdOverlay.absolutePath + ":/etc/passwd",
            "-b", project.absolutePath + ":/workspace/project",
            "-b", home.absolutePath + ":/home/bisho")
        for (hostPath in listOf("/dev", "/proc")) {
            val source = File(hostPath)
            if (source.exists() && source.isDirectory) args.addAll(listOf("-b", hostPath))
        }
        args.addAll(listOf("-w", workingDirectory, "/bin/sh", "-i"))
        val runtimePath = packSpecs.map { (id, pack) ->
            val base = "/opt/bisho/runtimes/$id/${pack.version}"
            listOf("$base/usr/bin", "$base/bin", "$base/usr/lib/jvm/java-17-openjdk/bin",
                "$base/usr/lib/go/bin", "$base/kotlinc/bin").joinToString(":")
        }.joinToString(":")
        val libraryPath = packSpecs.keys.joinToString(":") { id ->
            val pack = packSpecs.getValue(id)
            "/opt/bisho/runtimes/$id/${pack.version}/usr/lib"
        }
        val runtimeEnvironment = mutableMapOf(
            "HOME" to "/home/bisho", "USER" to "bisho", "LOGNAME" to "bisho",
            "TMPDIR" to "/tmp",
            "PATH" to runtimePath + ":/home/bisho/.bisho/language-servers/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            "LD_LIBRARY_PATH" to libraryPath,
            "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT" to "1",
            "PROOT_TMP_DIR" to sessionTemp.absolutePath, "BISHO_PROOT_TMPDIR" to sessionTemp.absolutePath,
            "TERM" to "xterm-256color", "COLORTERM" to "truecolor", "LANG" to "C.UTF-8"
        )
        // Set SDK-specific variables only when the corresponding shared runtime is installed.
        for ((id, pack) in packSpecs) {
            val runtimeRoot = File(root, "opt/bisho/runtimes/$id/${pack.version}")
            if (!runtimeRoot.isDirectory) continue
            when (id) {
                "dart" -> {
                    runtimeEnvironment["DART_SDK"] = "/opt/bisho/runtimes/dart/${pack.version}"
                    runtimeEnvironment["PUB_CACHE"] = "/home/bisho/.pub-cache"
                }
                "python" -> {
                    runtimeEnvironment["PYTHONHOME"] = "/opt/bisho/runtimes/python/${pack.version}/usr"
                    runtimeEnvironment["PYTHONNOUSERSITE"] = "1"
                    runtimeEnvironment["PIP_BREAK_SYSTEM_PACKAGES"] = "1"
                }
                "go" -> {
                    runtimeEnvironment["GOROOT"] = "/opt/bisho/runtimes/go/${pack.version}/usr/lib/go"
                    runtimeEnvironment["GOTOOLCHAIN"] = "local"
                    runtimeEnvironment["CGO_ENABLED"] = "0"
                }
                "java" -> runtimeEnvironment["JAVA_HOME"] =
                    "/opt/bisho/runtimes/java/${pack.version}/usr/lib/jvm/java-17-openjdk"
            }
        }
        return mapOf(
            "executable" to launcher.absolutePath,
            "sessionTempDir" to sessionTemp.absolutePath,
            "arguments" to args,
            "environment" to runtimeEnvironment
        )
    }

    /** Remove only a PTY scratch directory created under the private runtime temp root. */
    fun cleanupTerminalPty(sessionTempDirectory: String): Boolean {
        val tempRoot = temp.canonicalFile
        val sessionTemp = File(sessionTempDirectory).canonicalFile
        if (!sessionTemp.path.startsWith(tempRoot.path + File.separator) ||
            !sessionTemp.name.startsWith("pty-")) {
            throw SecurityException("مسار تنظيف PTY غير آمن.")
        }
        return !sessionTemp.exists() || sessionTemp.deleteRecursively()
    }

    fun executeShellCommand(
        commandText: String,
        projectDirectory: String,
        workingDirectory: String,
        timeoutSeconds: Int = 120
    ): Map<String, Any> {
        if (!rootfsInstalled()) {
            throw IllegalStateException("بيئة Linux غير مثبتة. جهّز Alpine ومحرك PRoot أولاً.")
        }
        if (commandText.isBlank() || commandText.length > 16_384 || commandText.contains('\u0000')) {
            throw IllegalArgumentException("الأمر فارغ أو يتجاوز 16 KB أو يحتوي محرفاً غير صالح.")
        }
        val stagingRoot = File(context.filesDir, "bisho-local-builds").canonicalFile
        val project = File(projectDirectory).canonicalFile
        if (!project.isDirectory || !project.path.startsWith(stagingRoot.path + File.separator)) {
            throw SecurityException("مساحة مشروع الطرفية خارج مجلد العمل الآمن.")
        }
        if (!workingDirectory.startsWith("/") || workingDirectory.contains('\u0000') ||
            workingDirectory.split('/').any { it == ".." }) {
            throw SecurityException("مسار العمل الحالي غير صالح.")
        }
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة Linux المؤقتة.")
        }
        val guestWorkspace = File(root, "workspace/project").canonicalFile
        if (!guestWorkspace.path.startsWith(root.path + File.separator)) {
            throw SecurityException("مسار ربط المشروع خارج Alpine.")
        }
        if (!guestWorkspace.exists() && !guestWorkspace.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء نقطة ربط المشروع داخل Alpine.")
        }
        val home = File(context.filesDir, "bisho-linux-home").canonicalFile
        if (!home.exists() && !home.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد HOME الخاص بـ Linux.")
        val guestHome = File(root, "home/bisho").canonicalFile
        if (!guestHome.path.startsWith(root.path + File.separator)) throw SecurityException("مسار HOME خارج Alpine.")
        if (!guestHome.exists() && !guestHome.mkdirs()) throw IllegalStateException("تعذر إنشاء نقطة ربط HOME داخل Alpine.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) ||
            !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("مشغل PRoot الأصلي غير متاح داخل APK.")
        }
        fun q(value: String) = "'" + value.replace("'", "'\\''") + "'"
        if (commandText.trimStart().matches(Regex("^apk\\s+(add|del|update|upgrade)(\\s|$).*", RegexOption.IGNORE_CASE))) {
            throw IllegalStateException("حزم Alpine تُدار من مدير محركات اللغات في Bisho حتى لا تتضرر بيئة التشغيل المشتركة.")
        }
        if (commandText.trimStart().matches(Regex("^(wget|curl|npm\\s+install|git\\s+(clone|fetch|pull|push)|pip3?\\s+install|cargo\\s+(install|update)|go\\s+(get|install))(\\s|$).*", RegexOption.IGNORE_CASE))) {
            prepareNetwork()
        }
        val runtimePath = packSpecs.map { (id, pack) ->
            val base = "/opt/bisho/runtimes/$id/${pack.version}"
            listOf("$base/usr/bin", "$base/bin", "$base/usr/lib/jvm/java-17-openjdk/bin",
                "$base/usr/lib/go/bin", "$base/kotlinc/bin").joinToString(":")
        }.joinToString(":")
        val script = "cd " + q(workingDirectory) + " || exit 125; " +
            commandText + "; __bisho_rc=\$?; " +
            "printf '\\n__BISHO_SHELL_CWD__=%s\\n' \"\$PWD\"; exit \$__bisho_rc"
        // Keep every PRoot bind option paired with its source path. Inserting
        // options at a fixed index split the existing "-b" pairs and made PRoot
        // interpret "-b" itself as a bind source (then fail on /proc).
        val args = mutableListOf(
            launcher.absolutePath, "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", project.absolutePath + ":/workspace/project",
            "-b", home.absolutePath + ":/home/bisho"
        )
        for (hostPath in listOf("/dev", "/proc")) {
            val source = File(hostPath)
            if (source.exists() && source.isDirectory) {
                args.addAll(listOf("-b", hostPath))
            }
        }
        args.addAll(listOf("-w", workingDirectory, "/bin/sh", "-lc", script))
        val process = ProcessBuilder(args).redirectErrorStream(true).apply {
            environment()["HOME"] = "/home/bisho"
            environment()["USER"] = "bisho"
            environment()["LOGNAME"] = "bisho"
            environment()["TMPDIR"] = "/tmp"
            environment()["PATH"] = runtimePath + ":/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
            environment()["LD_LIBRARY_PATH"] = packSpecs.keys.joinToString(":") { id ->
                val pack = packSpecs.getValue(id)
                "/opt/bisho/runtimes/$id/${pack.version}/usr/lib"
            }
            environment()["DOTNET_SYSTEM_GLOBALIZATION_INVARIANT"] = "1"
            environment()["PROOT_TMP_DIR"] = temp.absolutePath
            environment()["BISHO_PROOT_TMPDIR"] = temp.absolutePath
        }.start()
        if (!active.compareAndSet(null, process)) {
            process.destroyForcibly()
            throw IllegalStateException("هناك عملية محرك لغة أخرى قيد التنفيذ؛ انتظر اكتمالها.")
        }
        activeShell.set(process)
        val output = StringBuilder()
        val reader = Thread {
            try {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        synchronized(output) {
                            val addition = line.length + 1
                            if (output.length + addition > 200_000) {
                                output.delete(0, (output.length + addition - 200_000).coerceAtMost(output.length))
                            }
                            output.append(line).append('\n')
                        }
                        onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
                    }
                }
            } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            val timeout = timeoutSeconds.coerceIn(1, 300)
            if (!process.waitFor(timeout.toLong(), TimeUnit.SECONDS)) {
                process.destroyForcibly()
                throw IllegalStateException("انتهت مهلة أمر Linux بعد $timeout ثانية.")
            }
            reader.join(5000)
            val captured = synchronized(output) { output.toString() }
            val marker = Regex("(?m)^__BISHO_SHELL_CWD__=(.*)$")
            val cwd = marker.find(captured)?.groupValues?.get(1)?.trim().orEmpty()
                .ifBlank { workingDirectory }
            val cleanOutput = captured.replace(marker, "").trimEnd()
            mapOf("success" to true, "exitCode" to process.exitValue(),
                "output" to cleanOutput.takeLast(200_000), "workingDirectory" to cwd)
        } finally {
            activeShell.compareAndSet(process, null)
            active.compareAndSet(process, null)
        }
    }

    /** Stop only the terminal shell child; do not cancel language installs or previews. */
    fun cancelShellCommand(): Boolean {
        val process = activeShell.getAndSet(null) ?: return false
        process.destroy()
        try {
            if (!process.waitFor(2, TimeUnit.SECONDS)) process.destroyForcibly()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            process.destroyForcibly()
        }
        return true
    }

    private fun run(script: String, timeoutMinutes: Long, verboseLevel: Int = 0, ensureApkState: Boolean = true): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // Migrate the previous app-private APK state into the writable rootfs once.
        // APK then performs dirfd-relative database commits on its native rootfs paths,
        // without bind mounts covering /lib/apk/db, /etc/apk, or /var/cache/apk.
        if (ensureApkState) ensureApkRootfsState()
        val command = mutableListOf(launcher.absolutePath)
        if (verboseLevel > 0) command.addAll(listOf("-v", verboseLevel.toString()))
        command.addAll(listOf(
            "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp"
        ))
        for (host in listOf("/dev", "/proc")) if (File(host).exists()) command.addAll(4, listOf("-b", host))
        command.addAll(listOf("/bin/sh", "-lc", script))
        val process = ProcessBuilder(command).redirectErrorStream(true).apply {
            environment()["HOME"] = "/root"
            environment()["TMPDIR"] = "/tmp"
            environment()["PROOT_TMP_DIR"] = temp.absolutePath
            environment()["BISHO_PROOT_TMPDIR"] = temp.absolutePath
        }.start()
        if (!active.compareAndSet(null, process)) { process.destroyForcibly(); throw IllegalStateException("هناك عملية لمحرك لغة أخرى قيد التنفيذ.") }
        val output = StringBuilder()
        val reader = Thread {
            try { process.inputStream.bufferedReader().useLines { lines -> lines.forEach { line ->
                synchronized(output) {
                    val addition = line.length + 1
                    if (output.length + addition > 200000) {
                        val overflow = output.length + addition - 200000
                        output.delete(0, overflow.coerceAtMost(output.length))
                    }
                    output.append(line).append('\n')
                }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
    }

    /**
     * One-time migration from the former app-private bind-mounted APK state.
     * Keep the old copies intact as a rollback source; all future APK commits
     * happen directly inside this app-private rootfs without APK path bind mounts.
     */
    private fun ensureApkRootfsState() {
        if (apkStateMigrationMarker.isFile && apkStateMigrationMarker.readText() == "rootfs-apk-state-v1") return
        val database = ensureApkDatabase()
        val config = ensureApkConfig()
        val rootDatabase = File(root, "lib/apk/db").canonicalFile
        val rootConfig = File(root, "etc/apk").canonicalFile
        copyApkStateTree(database, rootDatabase, skipLock = true)
        copyApkStateTree(config, rootConfig, skipLock = false)
        apkStateMigrationMarker.parentFile?.mkdirs()
        val pending = File(temp, ".apk-rootfs-migration-v1.pending")
        pending.writeText("rootfs-apk-state-v1")
        if (apkStateMigrationMarker.exists() && !apkStateMigrationMarker.delete()) {
            throw IllegalStateException("تعذر تحديث علامة ترحيل قاعدة APK.")
        }
        if (!pending.renameTo(apkStateMigrationMarker)) {
            throw IllegalStateException("تعذر اعتماد ترحيل قاعدة APK إلى جذر Alpine.")
        }
    }

    /** Copy regular files only; reject symlinks and paths escaping either APK tree. */
    private fun copyApkStateTree(sourceRoot: File, targetRoot: File, skipLock: Boolean) {
        val sourceBase = sourceRoot.canonicalFile
        val targetBase = targetRoot.canonicalFile
        if (!sourceBase.isDirectory || !sourceBase.path.startsWith(temp.path + File.separator) ||
            !targetBase.path.startsWith(root.path + File.separator)) {
            throw SecurityException("مسار ترحيل قاعدة APK خارج المساحات المسموحة.")
        }
        if (!targetBase.exists() && !targetBase.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد APK داخل جذر Alpine.")
        }
        fun copyDirectory(source: File, target: File) {
            for (entry in source.listFiles() ?: emptyArray()) {
                if (java.nio.file.Files.isSymbolicLink(entry.toPath())) continue
                if (skipLock && entry.name == "lock") continue
                if (entry.name.startsWith(".bisho-")) continue
                val sourcePath = entry.canonicalFile
                if (!sourcePath.path.startsWith(sourceBase.path + File.separator)) continue
                val destination = File(target, entry.name)
                val destinationPath = destination.canonicalFile
                if (!destinationPath.path.startsWith(targetBase.path + File.separator)) {
                    throw SecurityException("رُفض مسار غير آمن أثناء ترحيل قاعدة APK.")
                }
                if (entry.isDirectory) {
                    if (!destination.exists() && !destination.mkdirs()) {
                        throw IllegalStateException("تعذر إنشاء مجلد إعدادات APK: ${entry.name}")
                    }
                    copyDirectory(entry, destination)
                } else if (entry.isFile) {
                    java.nio.file.Files.copy(
                        entry.toPath(), destination.toPath(),
                        java.nio.file.StandardCopyOption.REPLACE_EXISTING
                    )
                    Os.chmod(destination.absolutePath, 0x180) // 0600, owned by this app
                }
            }
        }
        copyDirectory(sourceBase, targetBase)
    }

    /** Remove only empty/partial or demonstrably corrupt APKINDEX archives. */
    private fun cleanCorruptIndexes(): Int {
        val candidates = listOf(File(temp, "apk-cache"), apkIndexCache, File(root, "var/cache/apk"))
        var removed = 0
        for (directory in candidates) {
            val canonical = try { directory.canonicalFile } catch (_: Exception) { continue }
            if (!canonical.path.startsWith(temp.path + File.separator) &&
                !canonical.path.startsWith(root.path + File.separator)) continue
            for (file in canonical.listFiles() ?: emptyArray()) {
                if (!file.isFile || !file.name.startsWith("APKINDEX")) continue
                val partial = file.length() == 0L || file.name.contains(".tmp") || file.name.endsWith(".part")
                val corrupt = file.name.endsWith(".tar.gz") && !isValidGzip(file)
                if ((partial || corrupt) && file.delete()) removed++
            }
        }
        return removed
    }

    /**
     * Use an app-private writable APK database while preserving the existing rootfs database.
     * Copy existing database files once, then bind the private directory over /lib/apk/db.
     * The original rootfs database is never deleted or modified.
     */
    private fun ensureApkDatabase(): File {
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد قاعدة APK المؤقتة.")
        }
        val directory = apkDatabase.canonicalFile
        if (!directory.path.startsWith(temp.canonicalPath + File.separator)) {
            throw SecurityException("مسار قاعدة APK خارج مساحة محركات اللغات.")
        }
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء قاعدة APK الخاصة بالتطبيق.")
        }
        if (!directory.isDirectory) {
            throw IllegalStateException("مسار قاعدة APK ليس مجلداً.")
        }

        val original = File(root, "lib/apk/db").canonicalFile
        if (!original.path.startsWith(root.canonicalPath + File.separator) || !original.isDirectory) {
            throw IllegalStateException("قاعدة APK الأصلية غير متاحة داخل بيئة اللغات.")
        }
        for (source in original.listFiles() ?: emptyArray()) {
            if (!source.isFile || source.name == "lock") continue
            val canonicalSource = source.canonicalFile
            if (canonicalSource.parentFile != original) continue
            val target = File(directory, source.name)
            if (!target.exists()) {
                source.copyTo(target, overwrite = false)
            }
            if (target.isFile) {
                Os.chmod(target.absolutePath, 0x1b6) // 0666, app-private database copy only
            }
        }
        try {
            Os.chmod(directory.absolutePath, 0x1ff) // 0777, app-private directory only
            val probe = File(directory, ".bisho-db-write-test")
            java.io.FileOutputStream(probe, false).use { output ->
                output.write(byteArrayOf(0x42, 0x49, 0x53, 0x48, 0x4f))
                output.fd.sync()
            }
            if (!probe.delete()) throw IllegalStateException("تعذر حذف ملف اختبار قاعدة APK.")
        } catch (error: Exception) {
            throw IllegalStateException("قاعدة APK الخاصة بالتطبيق غير قابلة للكتابة: ${error.message}", error)
        }
        return directory
    }

    /**
     * APK 3 writes both /lib/apk/db/installed and /etc/apk/world when
     * committing an install. Bind the whole APK config directory to private
     * app storage so the final world-file replacement is writable as well.
     * Preserve existing world state and trusted repository keys; refresh only
     * repositories from prepareNetwork().
     */
    private fun ensureApkConfig(): File {
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة إعدادات APK.")
        }
        val source = File(root, "etc/apk").canonicalFile
        val target = apkConfig.canonicalFile
        if (!source.path.startsWith(root.canonicalPath + File.separator) ||
            !target.path.startsWith(temp.canonicalPath + File.separator)) {
            throw SecurityException("مسار إعدادات APK خارج بيئة محركات اللغات.")
        }
        if (!source.isDirectory) throw IllegalStateException("إعدادات APK الأصلية غير متاحة.")
        if (!target.exists() && !target.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات APK الخاصة بالتطبيق.")
        }
        if (!target.isDirectory) throw IllegalStateException("مسار إعدادات APK ليس مجلداً.")

        copyApkConfigContents(source, source, target)
        val sourceRepositories = File(source, "repositories")
        if (sourceRepositories.isFile) {
            File(target, "repositories").writeBytes(sourceRepositories.readBytes())
        }
        val world = File(target, "world")
        if (!world.exists() && !world.createNewFile()) {
            throw IllegalStateException("تعذر إنشاء ملف APK world.")
        }
        try {
            target.walkTopDown().forEach { entry ->
                val canonical = entry.canonicalFile
                if (!canonical.path.startsWith(target.path + File.separator) && canonical != target) {
                    throw SecurityException("رُفض مسار غير آمن داخل إعدادات APK.")
                }
                Os.chmod(entry.absolutePath, if (entry.isDirectory) 0x1c0 else 0x180) // 0700 / 0600
            }
            val probe = File(target, ".bisho-apk-config-write-test")
            java.io.FileOutputStream(probe, false).use { output ->
                output.write(byteArrayOf(0x42, 0x49, 0x53, 0x48, 0x4f))
                output.fd.sync()
            }
            if (!probe.delete()) throw IllegalStateException("تعذر حذف ملف اختبار إعدادات APK.")
        } catch (error: Exception) {
            throw IllegalStateException("إعدادات APK الخاصة بالتطبيق غير قابلة للكتابة: ${error.message}", error)
        }
        return target
    }

    /** Copy regular APK config files/directories without following symlinks. */
    private fun copyApkConfigContents(sourceRoot: File, sourceDir: File, targetDir: File) {
        for (entry in sourceDir.listFiles() ?: emptyArray()) {
            val canonical = entry.canonicalFile
            if (!canonical.path.startsWith(sourceRoot.path + File.separator)) continue
            val destination = File(targetDir, entry.name)
            if (entry.isDirectory) {
                if (!destination.exists() && !destination.mkdirs()) {
                    throw IllegalStateException("تعذر نسخ مجلد إعدادات APK: ${entry.name}")
                }
                if (destination.isDirectory) copyApkConfigContents(sourceRoot, entry, destination)
            } else if (entry.isFile && !destination.exists()) {
                entry.copyTo(destination, overwrite = false)
            }
        }
    }

    /** Create and verify the isolated host-backed APKINDEX directory. */
    private fun ensureApkIndexCache(): File {
        if (!temp.exists() && !temp.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        }
        val directory = apkIndexCache.canonicalFile
        if (!directory.path.startsWith(temp.canonicalPath + File.separator)) {
            throw SecurityException("مسار APKINDEX خارج مساحة محركات اللغات.")
        }
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد فهارس APK داخل مساحة التطبيق.")
        }
        if (!directory.isDirectory) {
            throw IllegalStateException("مسار فهارس APK ليس مجلداً.")
        }
        try {
            Os.chmod(directory.absolutePath, 0x1ff) // 0777, app-private directory only
            val probe = File(directory, ".bisho-index-write-test")
            java.io.FileOutputStream(probe, false).use { output ->
                output.write(byteArrayOf(0x42, 0x49, 0x53, 0x48, 0x4f))
                output.fd.sync()
            }
            if (!probe.delete()) throw IllegalStateException("تعذر حذف ملف اختبار APKINDEX.")
        } catch (error: Exception) {
            throw IllegalStateException("مساحة فهارس APK غير قابلة للكتابة: ${error.message}", error)
        }
        return directory
    }

    private fun isValidGzip(file: File): Boolean = try {
        GZIPInputStream(file.inputStream().buffered()).use { input ->
            val buffer = ByteArray(8192)
            var total = 0L
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                total += count
                if (total > 128L * 1024L * 1024L) return false
            }
        }
        true
    } catch (_: Exception) { false }

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}