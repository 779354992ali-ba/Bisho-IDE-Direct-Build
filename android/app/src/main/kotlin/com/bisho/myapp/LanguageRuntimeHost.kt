package com.bisho.myapp

import android.content.Context
import android.net.ConnectivityManager
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Runtime package operations in a dedicated rootfs; never touches the build-engine rootfs. */
internal class LanguageRuntimeHost(private val context: Context, private val onOutput: (String, Boolean) -> Unit = { _, _ -> }) {
    private val root = File(context.filesDir, "bisho-language-runtimes/rootfs/alpine-aarch64").canonicalFile
    private val temp = File(context.filesDir, "bisho-language-runtimes/tmp").canonicalFile
    private val active = AtomicReference<Process?>(null)
    private data class Spec(val packages: List<String>, val verify: String, val license: String)
    private val specs = mapOf(
        "python" to Spec(listOf("python3", "py3-pip"), "python3 --version && pip --version", "PSF-2.0"),
        "node" to Spec(listOf("nodejs"), "node --version", "MIT"),
        "java" to Spec(listOf("openjdk21-jdk"), "java -version && javac -version", "GPL-2.0-with-classpath-exception"),
        "php" to Spec(listOf("php84"), "php84 --version", "PHP-3.01"),
        "ruby" to Spec(listOf("ruby"), "ruby --version", "Ruby AND BSD-2-Clause AND MIT"),
        "go" to Spec(listOf("go"), "go version", "BSD-3-Clause"),
        "rust" to Spec(listOf("rust", "cargo"), "rustc --version && cargo --version", "Apache-2.0 OR MIT"),
        "clang" to Spec(listOf("clang20", "lld20", "make"), "clang-20 --version && clang++-20 --version", "Apache-2.0 WITH LLVM-exception"),
        "dotnet" to Spec(listOf("dotnet9-sdk"), "dotnet --info", "MIT"),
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
        val script = when (action) {
            "install", "update" -> {
                val upgrade = if (action == "update") " --upgrade" else ""
                val dollar = '$'
                apkBootstrap +
                    "set +e; " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-update.log 2>&1; " +
                    "apk_status=" + dollar + "?; cat /tmp/bisho-apk-update.log; " +
                    "if [ " + dollar + "apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=" + dollar + "?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=" + dollar + "?; cat /tmp/bisho-apk-http.log; " +
                    "if [ " + dollar + "apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=" + dollar + "?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ " + dollar + "apk_status -ne 0 ]; then exit " + dollar + "apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-update.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ ${' -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-update.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ ${' -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-update.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -ne 0 ]; then exit ${'; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-update.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-update.log; " +
                    "if [ ${' -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=\\$?; cat /tmp/bisho-apk-http.log; " +
                    "if [ ${' -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ ${' -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -ne 0 ]; then exit ${'; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; " +
                    "else " +
                    "if grep -qi 'permission denied' /tmp/bisho-apk-update.log; then " +
                    "cp /etc/apk/repositories /tmp/bisho-apk-repositories.bak && " +
                    "sed -i 's#https://#http://#g' /etc/apk/repositories && " +
                    "apk --cache-dir /tmp/apk-cache update > /tmp/bisho-apk-http.log 2>&1; " +
                    "apk_status=${'; cat /tmp/bisho-apk-http.log; " +
                    "if [ ${' -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=\\$?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ ${' -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -ne 0 ]; then exit ${'; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ \\$apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; cat /tmp/bisho-apk-http.log; " +
                    "if [ ${' -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -eq 0 ]; then " +
                    "apk --cache-dir /tmp/apk-cache add --no-cache$upgrade $pkgs; apk_status=${'; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ ${' -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -ne 0 ]; then exit ${'; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ \\$apk_status -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}?; fi; " +
                    "cp /tmp/bisho-apk-repositories.bak /etc/apk/repositories; " +
                    "fi; fi; " +
                    "if [ ${' -ne 0 ]; then exit \\$apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status -ne 0 ]; then exit ${'; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}}apk_status; fi; " + spec.verify
            }
            "remove" -> "apk del " + pkgs
            "check" -> "apk info -e " + pkgs + " >/dev/null 2>&1 && " + spec.verify
            else -> throw IllegalArgumentException("عملية المحرك غير مدعومة.")
        }
        val result = runWithRecovery(script, if (action == "install" || action == "update") 60 else 5)
        if (result.first != 0) throw IllegalStateException("فشلت عملية " + action + " للمحرك " + id + " (رمز " + result.first + ").\n" + result.second.takeLast(5000))
        return mapOf("success" to true, "runtimeId" to id, "action" to action, "license" to spec.license, "output" to result.second.takeLast(12000))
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
                "failed to open apk database", "unable to setup the cache",
                "/lib/apk/db", "database is locked"
            ).any { output.contains(it) }
            val networkFailure = listOf(
                "temporary error", "network unreachable", "connection timed out",
                "could not resolve", "failed to fetch", "connection reset",
                "unable to connect", "tls", "ssl"
            ).any { output.contains(it) }
            if (!databaseFailure && !networkFailure) break
            try {
                if (databaseFailure) {
                    prepareApkFilesystem()
                    val init = run("mkdir -p /lib/apk/db /etc/apk /tmp/apk-cache && " +
                        "test -f /lib/apk/db/installed || : > /lib/apk/db/installed; " +
                        "test -f /etc/apk/world || : > /etc/apk/world; " +
                        "apk --cache-dir /tmp/apk-cache update", 15)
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
        return Pair(last.first, log.toString())
    }

    fun inspect(): Map<String, Any> {
        val installed = linkedMapOf<String, Boolean>()
        for ((id, spec) in specs) {
            val pkgs = spec.packages.joinToString(" ") { quote(it) }
            installed[id] = rootfsInstalled() && run("apk info -e " + pkgs + " >/dev/null 2>&1", 2).first == 0
        }
        return mapOf("rootfsInstalled" to rootfsInstalled(), "installed" to installed)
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
        Os.chmod(temp.absolutePath, 0x1ed)
        Os.chmod(hostApkCache.absolutePath, 0x1ed)
        val command = mutableListOf(launcher.absolutePath, "-0", "-r", root.absolutePath, "-b", temp.absolutePath + ":/tmp")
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

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}