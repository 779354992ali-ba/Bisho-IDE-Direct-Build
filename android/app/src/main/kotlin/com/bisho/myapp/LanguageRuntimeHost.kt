package com.bisho.myapp

import android.content.Context
import android.net.ConnectivityManager
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.concurrent.TimeUnit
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
    private data class Spec(val packages: List<String>, val verify: String, val license: String, val depth: String = "run")
    private val specs = mapOf(
        "python" to Spec(listOf("python3", "py3-pip"), "python3 --version && (pip3 --version >/dev/null 2>&1 || python3 -m pip --version)", "PSF-2.0"),
        "node" to Spec(listOf("nodejs"), "node --version", "MIT"),
        "java" to Spec(listOf("openjdk21-jdk"), "java -version && javac -version", "GPL-2.0-with-classpath-exception"),
        "php" to Spec(listOf("php84"), "php84 --version", "PHP-3.01"),
        "ruby" to Spec(listOf("ruby"), "ruby --version", "Ruby AND BSD-2-Clause AND MIT"),
        "go" to Spec(listOf("go"), "go version", "BSD-3-Clause"),
        "rust" to Spec(listOf("rust", "cargo"), "rustc --version && cargo --version", "Apache-2.0 OR MIT"),
        "clang" to Spec(listOf("clang20", "lld20", "make"), "clang-20 --version && clang++-20 --version", "Apache-2.0 WITH LLVM-exception"),
        "dotnet" to Spec(listOf("dotnet9-sdk"), "dotnet --info", "MIT", "partial"),
        "lua" to Spec(listOf("lua5.4"), "lua5.4 -v", "MIT"),
        "perl" to Spec(listOf("perl"), "perl -v", "Artistic-1.0 OR GPL-1.0-or-later"),
        "bash" to Spec(listOf("bash"), "bash --version", "GPL-3.0-or-later")
    )

    fun rootfsInstalled(): Boolean = File(root, "etc/alpine-release").let { it.isFile && it.readText().trim() == "3.23.8" } && File(root, "sbin/apk").exists() && File(root, "bin/sh").exists()

    fun manage(id: String, action: String): Map<String, Any> {
        val spec = specs[id] ?: throw IllegalArgumentException("هذا المحرك غير متاح حالياً على ARM64.")
        if (!rootfsInstalled()) throw IllegalStateException("يجب تجهيز بيئة محركات اللغات أولاً.")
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
            // A failed APK database commit is deterministic in this namespace. Re-running
            // the same install repeats package unpacking/triggers while the installed
            // database remains unchanged, which can compound a partial transaction.
            // Stop after the first failure and collect the isolated commit probes below.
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
                printf probe > /lib/apk/db/.bisho-apk-probe 2>&1; echo "db_create=$?"
                mv /lib/apk/db/.bisho-apk-probe /lib/apk/db/.bisho-apk-probe-new 2>&1; echo "db_rename=$?"
                rm -f /lib/apk/db/.bisho-apk-probe-new
                echo "--- /etc/apk ---"
                ls -lad /etc/apk
                ls -la /etc/apk
                printf probe > /etc/apk/.bisho-apk-probe 2>&1; echo "etc_create=$?"
                mv /etc/apk/.bisho-apk-probe /etc/apk/.bisho-apk-probe-new 2>&1; echo "etc_rename=$?"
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
                echo "lock_open=$?"
                if command -v flock >/dev/null 2>&1; then
                    flock -n 9
                    echo "lock_flock=$?"
                else
                    echo "lock_flock=unavailable"
                fi
                exec 9>&-
                echo "--- replacement-file commit simulation (isolated names only) ---"
                d=/lib/apk/db
                a="${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}d/.bisho-commit-probe-${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}"
                b="${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}d/.bisho-commit-probe-renamed-${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}"
                c="${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}d/.bisho-commit-probe-existing-${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}"
                printf 'BISHO-COMMIT-PROBE\n' > "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}a"
                echo "create=$?"
                chmod 600 "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}a"; echo "chmod=$?"
                sync
                mv "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}a" "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}b"; echo "rename_new=$?"
                printf 'OLD-CONTENT\n' > "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}c"
                printf 'NEW-CONTENT\n' > "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}a"
                mv -f "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}a" "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}c"; echo "rename_over_existing=$?"
                grep -qx 'NEW-CONTENT' "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}c"; echo "replace_readback=$?"
                if command -v sync >/dev/null 2>&1; then
                    sync -f "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}b" 2>&1; echo "file_sync=$?"
                    sync -f "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}d" 2>&1; echo "directory_sync=$?"
                else
                    echo "file_sync=unavailable"
                    echo "directory_sync=unavailable"
                fi
                grep -qx 'BISHO-COMMIT-PROBE' "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}b"; echo "readback=$?"
                rm -f "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}b" "${'                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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
}}c"; echo "cleanup=$?"
                echo "--- optional syscall tracer ---"
                command -v strace || echo "strace=unavailable"
                echo "--- apk debug options ---"
                apk --help 2>&1 | head -35
                echo "--- config replacement simulation ---"
                a=/etc/apk/.bisho-world-probe-${'$'}${'$'}
                b=/etc/apk/.bisho-world-probe-renamed-${'$'}${'$'}
                printf 'BISHO-WORLD-PROBE\n' > "${'$'}a"
                echo "world_create=$?"
                chmod 600 "${'$'}a"; echo "world_chmod=$?"
                mv "${'$'}a" "${'$'}b"; echo "world_rename=$?"
                rm -f "${'$'}b"; echo "world_cleanup=$?"
                echo "--- apk database read-only query ---"
                apk --no-cache --verbose info -e python3
                echo "apk_query=$?"
            """.trimIndent()
            val commitProbe = run(commitProbeScript, 3)
            synchronized(log) { log.append(commitProbe.second).append('\n') }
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
                append("${file.absolutePath}: exists=${file.exists()} mode=$mode\\n")
                if (file == apkDatabase && file.isDirectory) {
                    for (entry in file.listFiles()?.sortedBy { it.name } ?: emptyList()) {
                        val entryMode = try { Integer.toOctalString(Os.stat(entry.absolutePath).st_mode and 0xfff) }
                            catch (_: Exception) { "missing" }
                        append("  ${entry.name}: file=${entry.isFile} size=${entry.length()} mode=$entryMode\\n")
                    }
                }
            }
        }.trimEnd()
        if (!rootfsInstalled()) {
            return mapOf("success" to false, "report" to ("HOST FILESYSTEM BEFORE DIAGNOSIS\n" + snapshot + "\n\nRootFS is not installed; no PRoot probes were run."))
        }
        val checks = listOf(
            "APK tool and architecture" to "set +e; apk --version; apk --print-arch",
            "APK database mount and atomic-write test" to "set +e; id; echo '--- database path ---'; ls -ld /lib /lib/apk /lib/apk/db /var/cache/apk /tmp/apk-cache 2>&1; echo '--- resolved path ---'; readlink -f /lib/apk/db 2>&1; echo '--- database files ---'; ls -la /lib/apk/db 2>&1; echo '--- mount visibility ---'; grep -E 'apk/db|apk-cache' /proc/self/mountinfo 2>&1 | tail -20; echo '--- create, fsync, atomic rename, read, delete ---'; d=/lib/apk/db; a=\$d/.bisho-atomic-\$\$; b=\$d/.bisho-renamed-\$\$; printf 'BISHO-APK-DB-PROBE\\n' > \"\$a\" 2>&1 || exit $?; sync; mv \"\$a\" \"\$b\" 2>&1 || exit $?; grep -qx 'BISHO-APK-DB-PROBE' \"\$b\" 2>&1 || exit $?; rm -f \"\$b\" || exit $?; echo ATOMIC_DB_WRITE_OK; test -w /lib/apk/db && test -w /var/cache/apk && test -w /tmp/apk-cache",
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

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        val states = linkedMapOf<String, String>()
        val saved = try { if (runtimeStateFile.isFile) JSONObject(runtimeStateFile.readText()) else JSONObject() } catch (_: Exception) { JSONObject() }
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            val present = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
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

    fun cancel() { active.getAndSet(null)?.destroyForcibly() }
    /** Prepare writable APK database/cache paths on Android's app-owned filesystem.
     * PRoot's fake root does not grant Android host permissions; normalize only
     * directories inside this dedicated language rootfs before invoking apk.
     */
    private fun prepareApkFilesystem() {
        val directories = listOf(
            "tmp",
            "tmp/apk-cache",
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

    private fun run(script: String, timeoutMinutes: Long): Pair<Int, String> {
        if (!rootfsInstalled()) throw IllegalStateException("بيئة محركات اللغات غير مثبتة.")
        val launcher = File(context.applicationInfo.nativeLibraryDir, "libproot.so").canonicalFile
        val nativeDir = File(context.applicationInfo.nativeLibraryDir).canonicalFile
        if (!launcher.path.startsWith(nativeDir.path + File.separator) || !launcher.isFile || !Os.access(launcher.absolutePath, OsConstants.X_OK)) {
            throw IllegalStateException("ملف PRoot المضمّن غير متاح لتشغيل بيئة اللغات.")
        }
        if (!temp.exists() && !temp.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد PRoot المؤقت لمحركات اللغات.")
        // /tmp is bind-mounted from the Android app sandbox, so directories
        // created under rootfs/tmp are hidden. Create the APK cache on the
        // actual bind source instead.
        val hostApkCache = File(temp, "apk-cache")
        if (!hostApkCache.exists() && !hostApkCache.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء ذاكرة APK المؤقتة على مساحة التطبيق.")
        }
        val hostIndexCache = ensureApkIndexCache()
        val hostApkDatabase = ensureApkDatabase()
        val hostApkConfig = ensureApkConfig()
        // APKINDEX is written under /var/cache/apk; --cache-dir only controls
        // the package cache. Bind both locations to app-private writable paths.
        // Existing rootfs indexes are left untouched and remain recoverable.
        // Permission normalization is restricted to prepareApkFilesystem().
        // Ordinary PRoot commands and diagnostics must not mutate host permissions.
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", root.absolutePath,
            "-b", temp.absolutePath + ":/tmp",
            "-b", hostIndexCache.absolutePath + ":/var/cache/apk",
            "-b", hostApkDatabase.absolutePath + ":/lib/apk/db",
            "-b", hostApkConfig.absolutePath + ":/etc/apk"
        )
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
                synchronized(output) { if (output.length < 200000) output.append(line).append('\n') }
                onOutput(line.take(1500), line.contains("error", true) || line.contains("failed", true))
            } } } catch (_: Exception) { }
        }.apply { isDaemon = true; start() }
        return try {
            if (!process.waitFor(timeoutMinutes, TimeUnit.MINUTES)) { process.destroyForcibly(); throw IllegalStateException("انتهت مهلة عملية محرك اللغة.") }
            reader.join(5000)
            Pair(process.exitValue(), synchronized(output) { output.toString() })
        } finally { active.compareAndSet(process, null) }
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