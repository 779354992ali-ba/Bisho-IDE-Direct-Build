package com.bisho.myapp

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Binary stdio bridge for one on-demand LSP process inside the existing PRoot rootfs.
 * It deliberately bypasses the interactive terminal and never parses rendered terminal text.
 */
internal class LanguageServerProcessManager(
    private val context: Context,
    private val runtimeHost: LanguageRuntimeHost
) {
    private data class Session(
        val id: String,
        val process: Process,
        val sessionTempDir: String,
        val writerLock: Any = Any(),
        val closed: AtomicBoolean = AtomicBoolean(false)
    )

    private val sessions = ConcurrentHashMap<String, Session>()
    private val ioExecutor = Executors.newCachedThreadPool()
    @Volatile private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun setEventSink(sink: EventChannel.EventSink?) { eventSink = sink }

    @Synchronized
    fun start(serverId: String, workspacePath: String, workingDirectory: String): Map<String, Any> {
        if (sessions.isNotEmpty()) {
            throw IllegalStateException("يعمل خادم تحليل آخر حالياً؛ أوقفه أولاً لتوفير الذاكرة.")
        }
        val command = when (serverId) {
            "dart-analysis-server" -> "exec dart language-server --protocol=lsp"
            "pyright" -> "exec pyright-langserver --stdio"
            "typescript-language-server" -> "exec typescript-language-server --stdio"
            "gopls" -> "exec gopls"
            "clangd" -> "exec clangd --background-index=false"
            "rust-analyzer" -> "exec rust-analyzer"
            else -> throw IllegalArgumentException("خادم اللغة غير مدعوم أو غير معتمد.")
        }
        // Reuse the validated existing PRoot mounts, user identity and runtime PATH.
        val config = runtimeHost.terminalPtyConfig(workspacePath, workingDirectory)
        val executable = config["executable"] as? String
            ?: throw IllegalStateException("مشغل PRoot غير متاح.")
        val arguments = (config["arguments"] as? List<*>)?.map { it.toString() }?.toMutableList()
            ?: throw IllegalStateException("وسائط PRoot غير متاحة.")
        if (arguments.size < 4 || arguments.takeLast(4) != listOf("-w", workingDirectory, "/bin/sh", "-i")) {
            throw IllegalStateException("تعذر التحقق من أمر تشغيل خادم اللغة.")
        }
        repeat(4) { arguments.removeAt(arguments.lastIndex) }
        arguments.addAll(listOf("-w", workingDirectory, "/bin/sh", "-lc", command))
        val environment = (config["environment"] as? Map<*, *>)?.entries?.associate {
            it.key.toString() to it.value.toString()
        } ?: throw IllegalStateException("بيئة تشغيل PRoot غير متاحة.")
        val process = ProcessBuilder(listOf(executable) + arguments).apply {
            environment().putAll(environment)
            redirectErrorStream(false)
        }.start()
        val id = UUID.randomUUID().toString()
        val sessionTempDir = config["sessionTempDir"] as? String
            ?: throw IllegalStateException("مجلد جلسة خادم اللغة غير متاح.")
        val session = Session(id, process, sessionTempDir)
        sessions[id] = session
        pump(process.inputStream, id, "stdout")
        pump(process.errorStream, id, "stderr")
        ioExecutor.execute {
            try {
                val exit = process.waitFor()
                emit(mapOf("sessionId" to id, "type" to "exit", "code" to exit))
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            } finally {
                sessions.remove(id)
                session.closed.set(true)
                try { runtimeHost.cleanupTerminalPty(session.sessionTempDir) } catch (_: Exception) { }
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
        }
        return true
    }

    @Synchronized
    fun stop(sessionId: String): Boolean {
        val session = sessions.remove(sessionId) ?: return true
        if (!session.closed.compareAndSet(false, true)) return true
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
            } finally {
                try { runtimeHost.cleanupTerminalPty(session.sessionTempDir) } catch (_: Exception) { }
            }
        }
        return true
    }

    @Synchronized
    fun stopAll() {
        sessions.keys.toList().forEach { stop(it) }
    }

    private fun pump(stream: InputStream, sessionId: String, channel: String) {
        ioExecutor.execute {
            val buffer = ByteArray(8192)
            try {
                while (true) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    if (count == 0) continue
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
