package com.bisho.myapp

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Binary stdio bridge for one on-demand LSP process inside the existing PRoot rootfs.
 * It deliberately bypasses the interactive terminal and never parses rendered terminal text.
 */
internal class LanguageServerProcessManager(
    private val runtimeHost: LanguageRuntimeHost
) {
    private data class Session(
        val id: String,
        val serverId: String,
        val process: Process,
        val sessionTempDir: String,
        val writerLock: Any = Any(),
        val closed: AtomicBoolean = AtomicBoolean(false),
        val cleanupStarted: AtomicBoolean = AtomicBoolean(false),
        val lastActivityMillis: AtomicLong = AtomicLong(System.currentTimeMillis()),
        @Volatile var idleTask: ScheduledFuture<*>? = null
    )

    private val sessions = ConcurrentHashMap<String, Session>()
    private val ioExecutor = Executors.newCachedThreadPool()
    private val idleScheduler = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "bisho-lsp-idle").apply { isDaemon = true }
    }
    @Volatile private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun setEventSink(sink: EventChannel.EventSink?) { eventSink = sink }

    @Synchronized
    fun probe(serverId: String, workspacePath: String, workingDirectory: String): Map<String, Any> {
        val binary = when (serverId) {
            "dart-analysis-server" -> "dart"
            "pyright" -> "pyright-langserver"
            "typescript-language-server" -> "typescript-language-server"
            "gopls" -> "gopls"
            "clangd" -> "clangd"
            "rust-analyzer" -> "rust-analyzer"
            else -> throw IllegalArgumentException("خادم اللغة غير مدعوم أو غير معتمد.")
        }
        val installedExecutable = if (serverId == "dart-analysis-server") null
            else runtimeHost.languageServerExecutable(serverId)
                ?: throw IllegalStateException(
                    "حزمة خادم $serverId غير مثبتة أو لم تجتز التحقق. ثبّتها اختيارياً أولاً."
                )
        val probeCommand = installedExecutable?.let { "test -x '$it' && printf '%s' '$it'" }
            ?: "command -v $binary"
        val config = runtimeHost.terminalPtyConfig(workspacePath, workingDirectory)
        val sessionTempDir = config["sessionTempDir"] as? String
            ?: throw IllegalStateException("مجلد فحص خادم اللغة غير متاح.")
        try {
            val executable = config["executable"] as? String
                ?: throw IllegalStateException("مشغل PRoot غير متاح.")
            val arguments = (config["arguments"] as? List<*>)?.map { it.toString() }?.toMutableList()
                ?: throw IllegalStateException("وسائط PRoot غير متاحة.")
            if (arguments.size < 4 || arguments.takeLast(4) != listOf("-w", workingDirectory, "/bin/sh", "-i")) {
                throw IllegalStateException("تعذر التحقق من أمر فحص خادم اللغة.")
            }
            repeat(4) { arguments.removeAt(arguments.lastIndex) }
            val environment = (config["environment"] as? Map<*, *>)?.entries?.associate {
                it.key.toString() to it.value.toString()
            } ?: throw IllegalStateException("بيئة تشغيل PRoot غير متاحة.")
            val process = ProcessBuilder(
                listOf(executable) + arguments + listOf(
                    "-w", workingDirectory, "/bin/sh", "-c", "$probeCommand"
                )
            ).apply { environment().putAll(environment) }
                .redirectErrorStream(true).start()
            if (!process.waitFor(5, TimeUnit.SECONDS)) {
                process.destroyForcibly()
                return mapOf("available" to false, "message" to "انتهت مهلة فحص خادم اللغة.")
            }
            val output = process.inputStream.bufferedReader().use { it.readText().trim() }
            return mapOf(
                "available" to (process.exitValue() == 0 && output.isNotBlank()),
                "binary" to output,
                "serverId" to serverId
            )
        } finally {
            try { runtimeHost.cleanupTerminalPty(sessionTempDir) } catch (_: Exception) { }
        }
    }

    @Synchronized
    fun start(serverId: String, workspacePath: String, workingDirectory: String): Map<String, Any> {
        if (sessions.isNotEmpty()) {
            throw IllegalStateException("يعمل خادم تحليل آخر حالياً؛ أوقفه أولاً لتوفير الذاكرة.")
        }
        val binary = when (serverId) {
            "dart-analysis-server" -> "dart"
            "pyright" -> "pyright-langserver"
            "typescript-language-server" -> "typescript-language-server"
            "gopls" -> "gopls"
            "clangd" -> "clangd"
            "rust-analyzer" -> "rust-analyzer"
            else -> throw IllegalArgumentException("خادم اللغة غير مدعوم أو غير معتمد.")
        }
        val installedExecutable = if (serverId == "dart-analysis-server") null
            else runtimeHost.languageServerExecutable(serverId)
                ?: throw IllegalStateException(
                    "حزمة خادم $serverId غير مثبتة أو لم تجتز التحقق. ثبّتها اختيارياً أولاً."
                )
        val command = when (serverId) {
            "dart-analysis-server" -> "exec dart language-server --protocol=lsp"
            "pyright" -> "exec '$installedExecutable' --stdio"
            "typescript-language-server" -> "exec '$installedExecutable' --stdio"
            "gopls" -> "exec '$installedExecutable'"
            "clangd" -> "exec '$installedExecutable' --background-index=false"
            "rust-analyzer" -> "exec '$installedExecutable'"
            else -> throw IllegalArgumentException("خادم اللغة غير مدعوم أو غير معتمد.")
        }
        val probeCommand = installedExecutable?.let { "test -x '$it' && printf '%s' '$it'" }
            ?: "command -v $binary"
        // Reuse the validated existing PRoot mounts, user identity and runtime PATH.
        val config = runtimeHost.terminalPtyConfig(workspacePath, workingDirectory)
        val sessionTempDir = config["sessionTempDir"] as? String
            ?: throw IllegalStateException("مجلد جلسة خادم اللغة غير متاح.")
        fun rejectSetup(message: String): Nothing {
            try { runtimeHost.cleanupTerminalPty(sessionTempDir) } catch (_: Exception) { }
            throw IllegalStateException(message)
        }
        val executable = config["executable"] as? String
            ?: rejectSetup("مشغل PRoot غير متاح.")
        val arguments = (config["arguments"] as? List<*>)?.map { it.toString() }?.toMutableList()
            ?: rejectSetup("وسائط PRoot غير متاحة.")
        if (arguments.size < 4 || arguments.takeLast(4) != listOf("-w", workingDirectory, "/bin/sh", "-i")) {
            rejectSetup("تعذر التحقق من أمر تشغيل خادم اللغة.")
        }
        repeat(4) { arguments.removeAt(arguments.lastIndex) }
        val environment = (config["environment"] as? Map<*, *>)?.entries?.associate {
            it.key.toString() to it.value.toString()
        }?.toMutableMap() ?: rejectSetup("بيئة تشغيل PRoot غير متاحة.")
        when (serverId) {
            "pyright", "typescript-language-server" ->
                environment["NODE_OPTIONS"] = "--max-old-space-size=384"
            "gopls" -> {
                environment["GOMAXPROCS"] = "2"
                environment["GOMEMLIMIT"] = "384MiB"
            }
            "rust-analyzer" -> {
                environment["RA_LOG"] = "error"
                environment["RUST_BACKTRACE"] = "0"
            }
        }
        val probe = try {
            ProcessBuilder(
                listOf(executable) + arguments + listOf(
                    "-w", workingDirectory, "/bin/sh", "-c", "$probeCommand"
                )
            ).apply { environment().putAll(environment) }
                .redirectErrorStream(true).start()
        } catch (error: Exception) {
            runtimeHost.cleanupTerminalPty(sessionTempDir)
            throw error
        }
        val probeFinished = try {
            probe.waitFor(5, java.util.concurrent.TimeUnit.SECONDS)
        } catch (error: Exception) {
            probe.destroyForcibly()
            runtimeHost.cleanupTerminalPty(sessionTempDir)
            throw error
        }
        if (!probeFinished) {
            probe.destroyForcibly()
            runtimeHost.cleanupTerminalPty(sessionTempDir)
            throw IllegalStateException("انتهت مهلة التحقق من تثبيت $binary داخل محرك Linux.")
        }
        val probeOutput = probe.inputStream.bufferedReader().use { it.readText().trim() }
        if (probe.exitValue() != 0 || probeOutput.isBlank()) {
            runtimeHost.cleanupTerminalPty(sessionTempDir)
            throw IllegalStateException(
                "خادم $serverId غير مثبت داخل محرك Linux. لم يتم تنزيل أي حزمة تلقائياً؛ " +
                    "يجب تثبيته اختيارياً بعد عرض الحجم والمساحة المطلوبة."
            )
        }
        arguments.addAll(listOf("-w", workingDirectory, "/bin/sh", "-c", command))
        val process = try {
            ProcessBuilder(listOf(executable) + arguments).apply {
                environment().putAll(environment)
                redirectErrorStream(false)
            }.start()
        } catch (error: Exception) {
            runtimeHost.cleanupTerminalPty(sessionTempDir)
            throw error
        }
        val id = UUID.randomUUID().toString()
        val session = Session(id, serverId, process, sessionTempDir)
        sessions[id] = session
        session.idleTask = idleScheduler.scheduleWithFixedDelay({
            val idleMillis = System.currentTimeMillis() - session.lastActivityMillis.get()
            if (idleMillis >= 90_000L && sessions.containsKey(id)) {
                emit(mapOf("sessionId" to id, "type" to "idleTimeout"))
                stop(id)
            }
        }, 30, 30, TimeUnit.SECONDS)
        pump(process.inputStream, id, "stdout")
        pump(process.errorStream, id, "stderr")
        ioExecutor.execute {
            try {
                val exit = process.waitFor()
                emit(mapOf("sessionId" to id, "type" to "exit", "code" to exit))
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            } finally {
                sessions.remove(id, session)
                session.closed.set(true)
                session.idleTask?.cancel(false)
                cleanupSession(session)
            }
        }
        return mapOf("sessionId" to id, "serverId" to serverId, "running" to true)
    }

    fun write(sessionId: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty() || bytes.size > 256 * 1024) {
            throw IllegalArgumentException("حجم رسالة خادم اللغة غير صالح.")
        }
        val session = sessions[sessionId] ?: return false
        if (session.closed.get() || !session.process.isAlive) return false
        synchronized(session.writerLock) {
            session.process.outputStream.write(bytes)
            session.process.outputStream.flush()
            session.lastActivityMillis.set(System.currentTimeMillis())
        }
        return true
    }

    /** Serialize package replacement with server start/stop for the same server ID. */
    @Synchronized
    fun <T> installPackageSafely(serverId: String, installAction: () -> T): T {
        if (sessions.values.any { it.serverId == serverId && it.process.isAlive }) {
            throw IllegalStateException(
                "أوقف خادم $serverId قبل تحديث حزمته حتى لا تتغير ملفاته أثناء التشغيل."
            )
        }
        return installAction()
    }

    /**
     * Serialize runtime-pack removal with probes and server starts. A pack is
     * never removed while a live LSP process depends on it.
     */
    @Synchronized
    fun removeRuntimePackSafely(
        runtimeId: String,
        removeAction: () -> Map<String, Any>
    ): Map<String, Any> {
        val activeServerIds = sessions.values.map { it.serverId }.toSet()
        return LanguageServerRuntimeDependencies.removeIfUnused(
            runtimeId,
            activeServerIds,
            removeAction
        )
    }

    @Synchronized
    fun stop(sessionId: String): Boolean {
        // Keep the session registered until the process has actually exited.
        // Runtime-pack removal consults this map, so removing it before the
        // asynchronous destroy/wait completed could delete binaries still in use.
        val session = sessions[sessionId] ?: return true
        if (!session.closed.compareAndSet(false, true)) return true
        session.idleTask?.cancel(false)
        try { session.process.outputStream.close() } catch (_: Exception) { }
        session.process.destroy()
        ioExecutor.execute {
            try {
                if (!session.process.waitFor(1500, java.util.concurrent.TimeUnit.MILLISECONDS)) {
                    session.process.destroyForcibly()
                    session.process.waitFor(1500, java.util.concurrent.TimeUnit.MILLISECONDS)
                }
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                session.process.destroyForcibly()
                try { session.process.waitFor(1500, java.util.concurrent.TimeUnit.MILLISECONDS) }
                catch (_: InterruptedException) { Thread.currentThread().interrupt() }
            } finally {
                sessions.remove(sessionId, session)
                cleanupSession(session)
            }
        }
        return true
    }

    private fun cleanupSession(session: Session) {
        if (!session.cleanupStarted.compareAndSet(false, true)) return
        try { runtimeHost.cleanupTerminalPty(session.sessionTempDir) } catch (_: Exception) { }
    }

    @Synchronized
    fun stopAll() {
        sessions.keys.toList().forEach { stop(it) }
    }

    fun shutdown() {
        stopAll()
        idleScheduler.shutdownNow()
        ioExecutor.shutdown()
    }

    private fun pump(stream: InputStream, sessionId: String, channel: String) {
        ioExecutor.execute {
            val buffer = ByteArray(8192)
            try {
                while (true) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    if (count == 0) continue
                    // Only editor-to-server traffic counts as activity. Background
                    // diagnostics/log output must not keep an unused server alive.
                    emit(mapOf(
                        "sessionId" to sessionId,
                        "type" to channel,
                        "bytes" to buffer.copyOf(count)
                    ))
                }
            } catch (error: Exception) {
                emit(mapOf("sessionId" to sessionId, "type" to "ioError",
                    "message" to (error.message ?: "LSP stream failed")))
            } finally {
                try { stream.close() } catch (_: Exception) { }
            }
        }
    }

    private fun emit(event: Map<String, Any>) {
        mainHandler.post { eventSink?.success(event) }
    }
}
