package com.bisho.myapp

import android.os.Build
import android.app.ActivityManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.provider.Settings
import android.net.Uri
import android.net.ConnectivityManager
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.os.StatFs
import android.system.Os
import android.system.OsConstants
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.Executors
import org.json.JSONObject
import java.io.File
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.FileInputStream
import java.io.FilterInputStream
import java.io.InputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.zip.ZipInputStream
import java.util.zip.ZipEntry
import org.apache.commons.compress.archivers.tar.TarArchiveEntry
import org.apache.commons.compress.archivers.tar.TarArchiveInputStream
import org.apache.commons.compress.compressors.gzip.GzipCompressorInputStream
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.util.concurrent.TimeUnit
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class MainActivity : FlutterActivity() {
    private val localBuildChannel = "com.bisho.ide/local_build"
    // Dynamic admission: actual archive size + a reserve, not a fixed 20 GB gate.
    private val engineInstallStorageBytes = 2560L * 1024L * 1024L
    private val alpineInstallStorageBytes = 1024L * 1024L * 1024L
    // Keep byte and inode reserves while expanding large RootFS archives.
    // RootFS extraction creates many files and symlinks; free bytes alone do not
    // guarantee that the filesystem can allocate another inode.
    private val extractionSafetyReserveBytes = 1024L * 1024L * 1024L
    private val extractionSafetyReserveInodes = 4096L
    private val minimumBuildStorageBytes = 2560L * 1024L * 1024L

    private fun ensureInstallCapacity(stage: String) {
        ensureExtractionCapacity(stage)
    }

    /**
     * Check the bytes needed to finish the current file as well as the safety reserve.
     * This prevents a large TAR entry from consuming the reserve after a one-time check.
     */
    private fun ensureExtractionCapacity(
        stage: String,
        remainingBytes: Long = 0L,
        processedBytes: Long = 0L,
        remainingInodes: Long = 0L,
        reserveBytes: Long = extractionSafetyReserveBytes
    ) {
        val stat = StatFs(filesDir.absolutePath)
        val availableBytes = stat.availableBytes
        val availableInodes = Os.statvfs(filesDir.absolutePath).f_favail
        val remaining = remainingBytes.coerceAtLeast(0L)
        val effectiveReserveBytes = reserveBytes.coerceAtLeast(0L)
        val requiredBytes = remaining + effectiveReserveBytes
        val requiredInodes = remainingInodes.coerceAtLeast(0L) + extractionSafetyReserveInodes
        val bytesInsufficient = availableBytes < requiredBytes
        val inodesInsufficient = availableInodes < requiredInodes
        if (bytesInsufficient || inodesInsufficient) {
            val mib = 1024.0 * 1024.0
            val availableMiB = availableBytes / mib
            val remainingMiB = remaining / mib
            val reserveMiB = effectiveReserveBytes / mib
            val processedMiB = processedBytes.coerceAtLeast(0L) / mib
            throw IllegalStateException(
                "توقف $stage لحماية موارد التخزين. المساحة المتاحة: ${"%.0f".format(availableMiB)} MB؛ " +
                    "المطلوب لإكمال الملف الحالي: ${"%.0f".format(remainingMiB)} MB؛ " +
                    "احتياطي المساحة: ${"%.0f".format(reserveMiB)} MB؛ " +
                    "العُقد المتاحة: $availableInodes؛ العُقد المطلوبة مع الاحتياطي: $requiredInodes؛ " +
                    "البيانات المعالجة: ${"%.0f".format(processedMiB)} MB. " +
                    "حرّر مساحة داخلية وموارد ملفات إضافية ثم أعد المحاولة. لم يتم تغيير المحرك السابق."
            )
        }
    }
    private val buildExecutor = Executors.newSingleThreadExecutor()
    @Volatile private var activeBuildProcess: Process? = null
    @Volatile private var stagingCancelled: Boolean = false
    @Volatile private var engineActivationAwaitingProbe: Boolean = false
    @Volatile private var buildEventSink: EventChannel.EventSink? = null
    private val backgroundTaskCount = AtomicInteger(0)
    @Volatile private var keepAliveWhileBackgrounded = false
    private var pendingEngineArchivePicker: MethodChannel.Result? = null
    private val engineArchivePickerRequestCode = 48127
    private val languageRuntimeHost by lazy {
        LanguageRuntimeHost(this) { message, isError -> emitBuildEvent(message, isError) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "$localBuildChannel/events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    buildEventSink = events
                }
                override fun onCancel(arguments: Any?) { buildEventSink = null }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.bisho.ide/app_lifecycle")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "minimizeApp" -> {
                        if (!keepAliveWhileBackgrounded) {
                            keepAliveWhileBackgrounded = true
                            beginBackgroundWork()
                        }
                        runOnUiThread {
                            val moved = moveTaskToBack(true)
                            if (!moved && keepAliveWhileBackgrounded) {
                                keepAliveWhileBackgrounded = false
                                endBackgroundWork()
                            }
                            result.success(moved)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.bisho.ide/language_runtimes")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installRootfs" -> {
                        val archivePath = call.argument<String>("archivePath")
                        val sha256 = call.argument<String>("sha256")
                        executeBackgroundTask {
                            try {
                                if (archivePath.isNullOrBlank() || sha256.isNullOrBlank()) throw IllegalArgumentException("بيانات بيئة اللغات غير مكتملة.")
                                val installed = installLanguageRuntimeRootfs(archivePath, sha256)
                                runOnUiThread { result.success(installed) }
                            } catch (error: Exception) {
                                runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشل تجهيز بيئة اللغات."))) }
                            }
                        }
                    }
                    "manageRuntimePack" -> {
                        val runtimeId = call.argument<String>("runtimeId")
                        val action = call.argument<String>("action")
                        val archivePath = call.argument<String>("archivePath")
                        val manifestJson = call.argument<String>("manifestJson")
                        executeBackgroundTask {
                            try {
                                if (runtimeId.isNullOrBlank() || action.isNullOrBlank() ||
                                    (action in listOf("install", "update") && manifestJson.isNullOrBlank())) {
                                    throw IllegalArgumentException("بيانات حزمة محرك اللغة غير مكتملة.")
                                }
                                val operation = when (action) {
                                    "install", "update" -> {
                                        if (archivePath.isNullOrBlank()) throw IllegalArgumentException("ملف حزمة المحرك غير موجود.")
                                        installLanguageRuntimePack(archivePath, manifestJson.orEmpty())
                                    }
                                    "verify" -> languageRuntimeHost.verifyRuntimePack("", runtimeId)
                                    "remove" -> languageRuntimeHost.removeRuntimePack(runtimeId)
                                    else -> throw IllegalArgumentException("عملية حزمة المحرك غير مدعومة.")
                                }
                                runOnUiThread { result.success(operation) }
                            } catch (error: Exception) {
                                runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشلت عملية حزمة المحرك."))) }
                            }
                        }
                    }
                    "executeRuntime" -> {
                        val runtimeId = call.argument<String>("runtimeId")
                        val source = call.argument<String>("source")
                        executeBackgroundTask {
                            try {
                                if (runtimeId.isNullOrBlank() || source == null) {
                                    throw IllegalArgumentException("بيانات تشغيل محرك اللغة غير مكتملة.")
                                }
                                val execution = languageRuntimeHost.executeRuntime(runtimeId, source, call.argument<String>("fileName").orEmpty())
                                runOnUiThread { result.success(execution) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.success(mapOf(
                                        "success" to false,
                                        "exitCode" to -1,
                                        "output" to (error.message ?: "تعذر تشغيل الملف."),
                                        "runtime" to (runtimeId ?: "unknown")
                                    ))
                                }
                            }
                        }
                    }
                    "executePython" -> {
                        val source = call.argument<String>("source")
                        val runtimeId = call.argument<String>("runtimeId") ?: "python"
                        val fileName = call.argument<String>("fileName") ?: "main.py"
                        executeBackgroundTask {
                            try {
                                if (source == null) throw IllegalArgumentException("لم يصل كود المصدر للتنفيذ.")
                                val execution = languageRuntimeHost.executePython(source, runtimeId, fileName)
                                runOnUiThread { result.success(execution) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.success(mapOf(
                                        "success" to false,
                                        "exitCode" to -1,
                                        "output" to (error.message ?: "تعذر تشغيل الملف."),
                                        "runtime" to runtimeId
                                    ))
                                }
                            }
                        }
                    }
                    "startPythonWebApp" -> {
                        val source = call.argument<String>("source")
                        executeBackgroundTask {
                            try {
                                if (source == null) throw IllegalArgumentException("لم يصل كود Python لتشغيل واجهة الويب.")
                                val preview = languageRuntimeHost.startPythonWebApp(source)
                                runOnUiThread { result.success(preview) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.success(mapOf(
                                        "success" to false,
                                        "message" to (error.message ?: "تعذر تشغيل واجهة Python.")
                                    ))
                                }
                            }
                        }
                    }
                    "stopPythonWebApp" -> {
                        result.success(languageRuntimeHost.stopPythonWebApp())
                    }
                    "pythonWebAppOutput" -> {
                        result.success(mapOf("output" to languageRuntimeHost.pythonWebAppOutput()))
                    }
                    "manage" -> {
                        val runtimeId = call.argument<String>("runtimeId")
                        val action = call.argument<String>("action")
                        executeBackgroundTask {
                            try {
                                if (runtimeId.isNullOrBlank() || action.isNullOrBlank()) throw IllegalArgumentException("بيانات عملية محرك اللغة غير مكتملة.")
                                val operation = languageRuntimeHost.manage(runtimeId, action)
                                runOnUiThread { result.success(operation) }
                            } catch (error: Exception) {
                                val details: Map<String, Any> = if (error is RuntimeOperationException) {
                                    mapOf("stage" to error.stage, "category" to error.category, "report" to error.report)
                                } else emptyMap()
                                val payload: Map<String, Any> = mapOf("success" to false, "message" to (error.message ?: "فشلت عملية محرك اللغة.")) + details
                                runOnUiThread { result.success(payload) }
                            }
                        }
                    }
                    "diagnose" -> {
                        executeBackgroundTask {
                            val report = try { languageRuntimeHost.diagnose() } catch (error: Exception) {
                                mapOf("success" to false, "report" to (error.message ?: "تعذر تشخيص بيئة محركات اللغات."))
                            }
                            runOnUiThread { result.success(report) }
                        }
                    }
                    "inspect" -> {
                        executeBackgroundTask {
                            val state = try { languageRuntimeHost.inspect() } catch (error: Exception) {
                                mapOf("rootfsInstalled" to false, "installed" to emptyMap<String, Boolean>(),
                                    "message" to (error.message ?: "تعذر فحص محركات اللغات."))
                            }
                            runOnUiThread { result.success(state) }
                        }
                    }
                    "cancel" -> {
                        languageRuntimeHost.cancel()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, localBuildChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "inspectEnvironment" -> {
                        executeBackgroundTask {
                            // A candidate engine and its rollback copy survive process death.
                            // Never launch a long Gradle probe as a side effect of opening the screen;
                            // expose the installed engine and let the user resume the explicit probe.
                            val pendingEngineBackup = File(filesDir, "bisho-local-build-engine.previous")
                            if (pendingEngineBackup.exists()) {
                                emitBuildEvent("يوجد اختبار محرك غير مكتمل؛ يمكنك استكمال اختبار Debug دون إعادة تثبيت الحزمة.")
                            }
                            val environment = try { inspectLocalBuildEnvironment() } catch (error: Exception) {
                                mapOf("deviceAbi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"),
                                    "androidVersion" to Build.VERSION.SDK_INT, "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
                                    "requiredStorageBytes" to engineInstallStorageBytes, "engineInstallStorageBytes" to engineInstallStorageBytes,
                                    "deviceSupported" to false, "engineInstalled" to false, "alpineRootfsInstalled" to false, "runtimeVerified" to false,
                                    "debugBuildVerified" to false, "releaseBuildVerified" to false, "canBuildLocally" to false,
                                    "missingRequirements" to listOf(error.message ?: "تعذر فحص بيئة البناء."),
                                    "message" to (error.message ?: "تعذر فحص بيئة البناء."))
                            }
                            runOnUiThread { result.success(environment) }
                        }
                    }
                    "probeEngine" -> {
                        executeBackgroundTask {
                            val probe = try {
                                probeLocalBuildEngine()
                            } catch (error: Exception) {
                                mapOf("success" to false, "message" to (error.message ?: "تعذر اختبار المحرك."))
                            } finally {
                                engineActivationAwaitingProbe = false
                            }
                            runOnUiThread { result.success(probe) }
                        }
                    }
                    "installAlpineRootfs" -> {
                        val archivePath = call.argument<String>("archivePath")
                        val sha256 = call.argument<String>("sha256")
                        executeBackgroundTask {
                            try {
                                if (archivePath.isNullOrBlank() || sha256.isNullOrBlank()) {
                                    throw IllegalArgumentException("بيانات Alpine غير مكتملة.")
                                }
                                val installed = installAlpineRootfs(archivePath, sha256)
                                runOnUiThread { result.success(installed) }
                            } catch (error: Exception) {
                                runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشل تثبيت Alpine."))) }
                            }
                        }
                    }
                    "pickEngineArchive" -> {
                        if (pendingEngineArchivePicker != null) {
                            result.error("PICKER_BUSY", "اختيار ملف محرك آخر قيد التنفيذ.", null)
                        } else {
                            pendingEngineArchivePicker = result
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(
                                    "application/zip", "application/x-zip-compressed", "application/octet-stream"
                                ))
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                            }
                            try {
                                startActivityForResult(intent, engineArchivePickerRequestCode)
                            } catch (error: Exception) {
                                pendingEngineArchivePicker = null
                                result.error("PICKER_FAILED", error.message ?: "تعذر فتح منتقي ملفات ZIP.", null)
                            }
                        }
                    }
                    "installEngineFromUri" -> {
                        val archiveUri = call.argument<String>("archiveUri")
                        val sha256 = call.argument<String>("sha256")
                        executeBackgroundTask {
                            try {
                                if (archiveUri.isNullOrBlank() || sha256.isNullOrBlank()) {
                                    throw IllegalArgumentException("بيانات ملف المحرك المحلي غير مكتملة.")
                                }
                                val installed = installLocalBuildEngineFromUri(archiveUri, sha256)
                                runOnUiThread { result.success(installed) }
                            } catch (error: Exception) {
                                runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشل تثبيت ملف المحرك المحلي."))) }
                            }
                        }
                    }
                    "installEngine" -> {
                        val archivePath = call.argument<String>("archivePath")
                        val sha256 = call.argument<String>("sha256")
                        executeBackgroundTask {
                            try {
                                if (archivePath.isNullOrBlank() || sha256.isNullOrBlank()) {
                                    throw IllegalArgumentException("بيانات حزمة المحرك غير مكتملة.")
                                }
                                val installed = installLocalBuildEngine(archivePath, sha256)
                                runOnUiThread { result.success(installed) }
                            } catch (error: Exception) {
                                runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشل تثبيت المحرك."))) }
                            }
                        }
                    }
                    "stageProjectFromSaf" -> {
                        val projectUri = call.argument<String>("projectUri")
                        val projectName = call.argument<String>("projectName") ?: "project"
                        if (projectUri.isNullOrBlank()) {
                            result.error("INVALID_PROJECT_URI", "رابط مجلد المشروع غير صالح.", null)
                        } else {
                            executeBackgroundTask {
                                try {
                                    val staged = stageProjectFromSaf(projectUri, projectName)
                                    runOnUiThread { result.success(mapOf("success" to true, "projectDirectory" to staged.absolutePath)) }
                                } catch (error: Exception) {
                                    runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "تعذر تجهيز المشروع للبناء."))) }
                                }
                            }
                        }
                    }
                    "runBuild" -> {
                        val project = call.argument<String>("projectDirectory")
                        val mode = call.argument<String>("mode") ?: "debug"
                        if (project.isNullOrBlank()) {
                            result.error("INVALID_PROJECT", "مسار المشروع غير صالح.", null)
                        } else if (mode != "debug" && mode != "release") {
                            result.error("INVALID_BUILD_MODE", "وضع البناء غير مدعوم.", null)
                        } else {
                            executeBackgroundTask { executeLocalBuild(project, mode, result) }
                        }
                    }
                    "cleanBuildStorage" -> {
                        executeBackgroundTask {
                            try {
                                val report = cleanLocalBuildStorage()
                                runOnUiThread { result.success(report) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.success(mapOf(
                                        "success" to false,
                                        "message" to (error.message ?: "تعذر تنظيف مخلفات البناء.")
                                    ))
                                }
                            }
                        }
                    }
                    "saveArtifactToSaf" -> {
                        val artifactPath = call.argument<String>("artifactPath")
                        val parentUri = call.argument<String>("parentUri")
                        val fileName = call.argument<String>("fileName")
                        if (artifactPath.isNullOrBlank() || parentUri.isNullOrBlank() || fileName.isNullOrBlank()) {
                            result.success(mapOf("success" to false, "message" to "بيانات حفظ APK غير مكتملة."))
                        } else {
                            executeBackgroundTask {
                                try {
                                    val saved = saveArtifactToSaf(artifactPath, parentUri, fileName)
                                    runOnUiThread { result.success(mapOf("success" to true, "uri" to saved.first, "bytes" to saved.second)) }
                                } catch (error: Exception) {
                                    runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "تعذر حفظ APK."))) }
                                }
                            }
                        }
                    }
                    "cancelBuild" -> {
                        stagingCancelled = true
                        val running = activeBuildProcess
                        if (running != null) {
                            if (Build.VERSION.SDK_INT >= 26) running.destroyForcibly() else running.destroy()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }


    private fun beginBackgroundWork(keepCpuAwake: Boolean = false) {
        val intent = Intent(this, BishoBackgroundService::class.java).apply {
            if (keepCpuAwake) action = BishoBackgroundService.ACTION_KEEP_CPU_AWAKE
        }
        if (backgroundTaskCount.incrementAndGet() == 1) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(intent)
                } else {
                    startService(intent)
                }
            } catch (error: Exception) {
                backgroundTaskCount.decrementAndGet()
                throw error
            }
        } else if (keepCpuAwake) {
            startService(intent)
        }
    }

    private fun endBackgroundWork(keepCpuAwake: Boolean = false) {
        if (keepCpuAwake) {
            try {
                startService(
                    Intent(this, BishoBackgroundService::class.java).apply {
                        action = BishoBackgroundService.ACTION_ALLOW_CPU_SLEEP
                    }
                )
            } catch (_: Exception) {
                // stopService below still releases the lock if this was the final task.
            }
        }
        val remaining = backgroundTaskCount.decrementAndGet()
        if (remaining <= 0) {
            backgroundTaskCount.set(0)
            stopService(Intent(this, BishoBackgroundService::class.java))
        }
    }

    private fun executeBackgroundTask(task: () -> Unit) {
        beginBackgroundWork(keepCpuAwake = true)
        try {
            buildExecutor.execute {
                try {
                    task()
                } finally {
                    endBackgroundWork(keepCpuAwake = true)
                }
            }
        } catch (error: RuntimeException) {
            endBackgroundWork()
            throw error
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!keepAliveWhileBackgrounded) {
            keepAliveWhileBackgrounded = true
            beginBackgroundWork()
        }
    }

    override fun onResume() {
        super.onResume()
        if (keepAliveWhileBackgrounded) {
            keepAliveWhileBackgrounded = false
            endBackgroundWork()
        }
    }

    @Deprecated("Deprecated in Android API; retained for ACTION_OPEN_DOCUMENT compatibility.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != engineArchivePickerRequestCode) return
        val callback = pendingEngineArchivePicker
        pendingEngineArchivePicker = null
        val selected = if (resultCode == RESULT_OK) data?.data else null
        if (selected == null) {
            callback?.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) {
            // Some document providers grant a temporary read permission only.
        }
        callback?.success(selected.toString())
    }

    /** Install the official Alpine minirootfs TAR.GZ after a caller-supplied SHA-256 check. */
    private fun installAlpineRootfs(archivePath: String, expectedSha256: String): Map<String, Any> {
        if (!expectedSha256.matches(Regex("^[a-fA-F0-9]{64}$"))) throw IllegalArgumentException("بصمة Alpine غير صالحة.")
        val downloads = File(filesDir, "bisho-engine-downloads").canonicalFile
        val archive = File(archivePath).canonicalFile
        if (!archive.path.startsWith(downloads.path + File.separator) || !archive.isFile || archive.length() <= 0L) {
            throw SecurityException("أرشيف Alpine خارج مجلد التنزيل الآمن أو غير موجود.")
        }
        if (archive.length() > 256L * 1024L * 1024L) throw IllegalArgumentException("أرشيف Alpine أكبر من الحد المسموح.")
        if (StatFs(filesDir.absolutePath).availableBytes < alpineInstallStorageBytes) throw IllegalStateException("يلزم 1 GB مساحة حرة قبل تثبيت Alpine.")
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(archive).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) { val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
        }
        val actual = digest.digest().joinToString("") { "%02x".format(it) }
        if (!actual.equals(expectedSha256, true)) throw SecurityException("فشلت مطابقة SHA-256 لأرشيف Alpine.")

        val root = File(filesDir, "bisho-local-build-engine/rootfs/alpine-aarch64").canonicalFile
        val staging = File(filesDir, "bisho-local-build-engine/rootfs/alpine-aarch64.installing").canonicalFile
        if (staging.exists()) staging.deleteRecursively()
        if (!staging.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد Alpine المؤقت.")
        val rootPath = staging.toPath().normalize()
        val names = HashSet<String>()
        val links = ArrayList<Pair<TarArchiveEntry, Path>>()
        var expanded = 0L
        var count = 0
        try {
            TarArchiveInputStream(GzipCompressorInputStream(BufferedInputStream(FileInputStream(archive), 256 * 1024))).use { tar ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val entry = tar.nextTarEntry ?: break
                    count++
                    if (count > 100000) throw SecurityException("أرشيف Alpine يحتوي عددًا مفرطًا من العناصر.")
                    val raw = entry.name.replace('\\', '/')
                    // Official minirootfs archives may contain a standalone ./ root entry.
                    var clean = raw.removeSuffix("/")
                    while (clean.startsWith("./")) clean = clean.removePrefix("./")
                    if ((clean.isBlank() || clean == ".") && entry.isDirectory) continue
                    if (clean.isBlank() || clean == "." || clean.startsWith("/") || clean.contains('\u0000') ||
                        clean.split('/').any { it.isBlank() || it == "." || it == ".." } || Regex("^[A-Za-z]:").containsMatchIn(clean)) {
                        throw SecurityException("مسار TAR غير آمن: $raw")
                    }
                    val target = rootPath.resolve(clean).normalize()
                    if (!target.startsWith(rootPath) || !names.add(target.toString())) throw SecurityException("مسار TAR مكرر أو خارج Alpine: $raw")
                    if (entry.isSymbolicLink || entry.isLink) {
                        links.add(entry to target)
                        continue
                    }
                    if (entry.isCharacterDevice || entry.isBlockDevice || entry.isFIFO) {
                        // Android app sandboxes cannot create device nodes; Alpine binds these at runtime.
                        continue
                    }
                    if (entry.isDirectory) {
                        Files.createDirectories(target)
                        continue
                    }
                    if (!entry.isFile || entry.size < 0L) throw SecurityException("نوع عنصر TAR غير مدعوم: $raw")
                    expanded += entry.size
                    if (expanded > 12L * 1024L * 1024L * 1024L) throw SecurityException("حجم Alpine المفكوك تجاوز 12 GB.")
                    ensureExtractionCapacity("فك ملف Alpine: $clean", entry.size, expanded)
                    Files.createDirectories(target.parent)
                    FileOutputStream(target.toFile()).use { out ->
                        var copied = 0L
                        var lastCapacityCheck = 0L
                        while (true) {
                            val n = tar.read(buffer)
                            if (n < 0) break
                            copied += n
                            if (copied > entry.size) throw SecurityException("بيانات TAR تجاوزت الحجم المعلن.")
                            if (copied - lastCapacityCheck >= 4L * 1024L * 1024L) {
                                ensureExtractionCapacity(
                                    "متابعة فك ملف Alpine: $clean",
                                    (entry.size - copied).coerceAtLeast(0L),
                                    expanded
                                )
                                lastCapacityCheck = copied
                            }
                            out.write(buffer, 0, n)
                        }
                        if (copied != entry.size) throw SecurityException("حجم ملف TAR لا يطابق الرأس.")
                        out.fd.sync()
                    }
                    val mode = entry.mode
                    target.toFile().setReadable(mode and 0x124 != 0, false)
                    target.toFile().setWritable(mode and 0x092 != 0, false)
                    target.toFile().setExecutable(mode and 0x049 != 0, false)
                }
            }
            // Links are applied only after regular files have been extracted, preventing link-based path escapes.
            for ((entry, linkPath) in links) {
                val linkName = entry.linkName.replace('\\', '/')
                if (linkName.isBlank() || linkName.contains('\u0000')) throw SecurityException("رابط TAR فارغ أو غير صالح.")
                val linkTarget = if (entry.isSymbolicLink) {
                    RootfsSymlinkTargets.resolveGuestTarget(rootPath, linkPath, linkName)
                } else {
                    rootPath.resolve(linkName.removePrefix("./").trimStart('/')).normalize()
                }
                if (!linkTarget.startsWith(rootPath)) throw SecurityException("رابط TAR يشير خارج Alpine: $linkName")
                Files.createDirectories(linkPath.parent)
                // TAR may first materialize a link path as a directory (for example usr/bin/X11)
                // because entries below that path were encountered before deferred links are applied.
                if (Files.exists(linkPath, LinkOption.NOFOLLOW_LINKS)) {
                    if (entry.isSymbolicLink && Files.isDirectory(linkPath, LinkOption.NOFOLLOW_LINKS)) {
                        val isEmpty = Files.newDirectoryStream(linkPath).use { stream -> !stream.iterator().hasNext() }
                        if (!isEmpty) {
                            throw IllegalStateException(
                                "تعارض رابط TAR: المسار $linkPath موجود كمجلد غير فارغ، والهدف هو $linkName؛ لم تُحذف محتوياته."
                            )
                        }
                        Files.delete(linkPath)
                    } else {
                        throw IllegalStateException(
                            "تعارض رابط TAR: المسار $linkPath موجود مسبقًا بنوع لا يمكن استبداله بأمان؛ الهدف $linkName."
                        )
                    }
                }
                if (entry.isSymbolicLink) {
                    // Preserve relative TAR text (especially "." for usr/bin/X11).
                    // Absolute guest paths are translated to safe relative host paths.
                    Files.createSymbolicLink(
                        linkPath,
                        RootfsSymlinkTargets.targetForCreation(linkPath, linkTarget, linkName)
                    )
                } else {
                    if (!Files.isRegularFile(linkTarget)) throw SecurityException("Hard link في TAR يشير إلى ملف غير موجود.")
                    Os.link(linkTarget.toString(), linkPath.toString())
                }
            }
            val release = File(staging, "etc/alpine-release")
            val shell = File(staging, "bin/sh")
            val apk = File(staging, "sbin/apk")
            if (!release.isFile || !shell.exists() || !apk.exists()) throw IllegalStateException("Alpine rootfs غير مكتمل؛ الملفات الأساسية مفقودة.")
            val expected = "3.24.4"
            if (!release.readText().trim().startsWith(expected)) throw SecurityException("إصدار Alpine داخل الأرشيف لا يطابق $expected.")
            root.parentFile?.let { if (!it.exists()) it.mkdirs() }
            val previous = File(root.parentFile, "alpine-aarch64.previous")
            if (previous.exists()) previous.deleteRecursively()
            if (root.exists() && !root.renameTo(previous)) throw IllegalStateException("تعذر حفظ نسخة Alpine السابقة.")
            if (!staging.renameTo(root)) {
                if (previous.exists()) previous.renameTo(root)
                throw IllegalStateException("تعذر تفعيل Alpine بعد الاستخراج.")
            }
            if (previous.exists()) previous.deleteRecursively()
            return mapOf("success" to true, "rootfsDirectory" to root.absolutePath, "bytes" to expanded,
                "entries" to count, "release" to expected, "message" to "تم التحقق من Alpine واستخراجه. لم يتم تثبيت PRoot أو Flutter أو SDK بعد.")
        } catch (error: Exception) {
            staging.deleteRecursively()
            throw error
        }
    }

    private fun installLanguageRuntimePack(archivePath: String, manifestJson: String): Map<String, Any> {
        if (!languageRuntimeHost.rootfsInstalled()) throw IllegalStateException("يجب تجهيز بيئة Alpine الحالية أولاً.")
        val manifest = JSONObject(manifestJson)
        val runtimeId = manifest.optString("runtime_id")
        val version = manifest.optString("version")
        if (!runtimeId.matches(Regex("^[a-z][a-z0-9-]{1,31}$")) ||
            !version.matches(Regex("^[A-Za-z0-9][A-Za-z0-9._+-]{0,31}$"))) {
            throw SecurityException("هوية أو إصدار حزمة المحرك غير صالح.")
        }
        if (!RuntimePackPolicy.isApproved(runtimeId)) {
            throw SecurityException("حزمة محرك غير معتمدة: $runtimeId")
        }
        val platform = manifest.optJSONObject("platform") ?: throw IllegalArgumentException("بيانات منصة الحزمة مفقودة.")
        if (platform.optString("os") != "android-linux" || platform.optString("architecture") != "aarch64" ||
            manifest.optString("libc") != "musl" || manifest.optString("abi") != "alpine-musl-aarch64") {
            throw SecurityException("حزمة المحرك غير متوافقة مع ARM64/Alpine musl.")
        }
        val prefix = "/opt/bisho/runtimes/$runtimeId/$version"
        val install = manifest.optJSONObject("install") ?: throw IllegalArgumentException("بيانات تثبيت الحزمة مفقودة.")
        if (install.optString("prefix") != prefix || install.optInt("strip_components", -1) != 0) {
            throw SecurityException("مسار تثبيت الحزمة لا يطابق هويتها.")
        }
        val execution = manifest.optJSONObject("execution") ?: throw IllegalArgumentException("بيانات تنفيذ الحزمة مفقودة.")
        val smoke = manifest.optJSONObject("smoke_test") ?: throw IllegalArgumentException("اختبار الحزمة مفقود.")
        val expectedCommand = RuntimePackPolicy.expectedCommand(runtimeId, prefix)
            ?: throw SecurityException("أمر محرك غير معتمد.")
        if (execution.optString("command") != expectedCommand ||
            smoke.optString("command") != expectedCommand ||
            smoke.optInt("expected_exit_code", -1) != 0) {
            throw SecurityException("أمر التنفيذ أو اختبار الحزمة لا يطابق تعريف المحرك المعتمد.")
        }
        val archiveMeta = manifest.optJSONObject("archive") ?: throw IllegalArgumentException("بيانات الأرشيف مفقودة.")
        val expectedSize = archiveMeta.optLong("size_bytes", -1L)
        val expectedSha = archiveMeta.optString("sha256")
        val archiveUrl = archiveMeta.optString("url")
        if (archiveMeta.optString("format") != "tar.gz" || expectedSize <= 0L ||
            expectedSize > 2L * 1024L * 1024L * 1024L ||
            !expectedSha.matches(Regex("^[a-fA-F0-9]{64}$")) ||
            !archiveUrl.startsWith("https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/")) {
            throw SecurityException("بيانات تنزيل الحزمة أو بصمتها غير صالحة.")
        }
        val downloads = File(filesDir, "bisho-language-runtimes-downloads").canonicalFile
        val archive = File(archivePath).canonicalFile
        if (!archive.path.startsWith(downloads.path + File.separator) || !archive.isFile ||
            archive.length() != expectedSize) {
            throw SecurityException("حجم الأرشيف أو موقعه لا يطابق Manifest.")
        }
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(archive).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) { val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
        }
        val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
        if (!actualSha.equals(expectedSha, true)) throw SecurityException("فشلت مطابقة SHA-256 لحزمة $runtimeId.")

        val root = File(filesDir, "bisho-language-runtimes/rootfs/alpine-aarch64").canonicalFile
        val prefixRelative = prefix.removePrefix("/")
        val staging = File(root, "$prefixRelative.installing").canonicalFile
        val target = File(root, prefixRelative).canonicalFile
        val previous = File(root, "$prefixRelative.previous").canonicalFile
        if (!staging.path.startsWith(root.path + File.separator) ||
            !target.path.startsWith(root.path + File.separator) ||
            !previous.path.startsWith(root.path + File.separator)) {
            throw SecurityException("مسار الحزمة يخرج عن بيئة Alpine.")
        }
        if (staging.exists()) staging.deleteRecursively()
        if (!staging.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة فك الحزمة.")
        val stagingPath = staging.toPath().normalize()
        val prefixPath = java.nio.file.Paths.get(prefixRelative)
        val seen = HashSet<String>()
        val links = ArrayList<Pair<TarArchiveEntry, Path>>()
        var expanded = 0L
        var entries = 0
        try {
            TarArchiveInputStream(GzipCompressorInputStream(BufferedInputStream(FileInputStream(archive), 256 * 1024))).use { tar ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val entry = tar.nextTarEntry ?: break
                    entries++
                    if (entries > 100000) throw SecurityException("أرشيف الحزمة يحتوي عدداً مفرطاً من الملفات.")
                    var clean = entry.name.replace('\\', '/').removeSuffix("/")
                    while (clean.startsWith("./")) clean = clean.removePrefix("./")
                    if (clean.isBlank() || clean.startsWith("/") || clean.contains('\u0000') ||
                        clean.split('/').any { it.isBlank() || it == "." || it == ".." }) {
                        throw SecurityException("مسار TAR غير آمن: ${entry.name}")
                    }
                    val archivePath = java.nio.file.Paths.get(clean).normalize()
                    if (archivePath.startsWith("..")) throw SecurityException("مسار TAR يخرج عن جذر الحزمة.")
                    if (archivePath == prefixPath || prefixPath.startsWith(archivePath)) {
                        if (!entry.isDirectory) throw SecurityException("عنصر غير مجلد أعلى مسار الحزمة.")
                        continue
                    }
                    if (!archivePath.startsWith(prefixPath)) throw SecurityException("عنصر خارج مسار المحرك: $clean")
                    val relative = prefixPath.relativize(archivePath)
                    if (relative.toString().isBlank()) continue
                    val destination = stagingPath.resolve(relative).normalize()
                    if (!destination.startsWith(stagingPath) || !seen.add(destination.toString())) {
                        throw SecurityException("مسار مكرر أو خارج الحزمة: $clean")
                    }
                    if (entry.isSymbolicLink || entry.isLink) {
                        links.add(entry to destination)
                        continue
                    }
                    if (entry.isCharacterDevice || entry.isBlockDevice || entry.isFIFO) {
                        throw SecurityException("الحزمة تحتوي ملفاً خاصاً غير مسموح: $clean")
                    }
                    if (entry.isDirectory) {
                        Files.createDirectories(destination)
                        continue
                    }
                    if (!entry.isFile || entry.size < 0L) throw SecurityException("نوع ملف TAR غير مدعوم: $clean")
                    expanded += entry.size
                    if (expanded > 3L * 1024L * 1024L * 1024L) throw SecurityException("الحجم المفكوك للحزمة تجاوز الحد الآمن.")
                    ensureExtractionCapacity("فك حزمة $runtimeId: $clean", entry.size, expanded,
                        reserveBytes = 256L * 1024L * 1024L)
                    Files.createDirectories(destination.parent)
                    FileOutputStream(destination.toFile()).use { output ->
                        var copied = 0L
                        while (true) {
                            val n = tar.read(buffer)
                            if (n < 0) break
                            copied += n
                            if (copied > entry.size) throw SecurityException("ملف TAR تجاوز حجمه المعلن.")
                            output.write(buffer, 0, n)
                        }
                        if (copied != entry.size) throw SecurityException("حجم ملف TAR غير مكتمل.")
                        output.fd.sync()
                    }
                    val mode = entry.mode
                    destination.toFile().setReadable(mode and 0x124 != 0, false)
                    destination.toFile().setWritable(mode and 0x092 != 0, false)
                    destination.toFile().setExecutable(mode and 0x049 != 0, false)
                }
            }
            for ((entry, linkPath) in links) {
                val linkName = entry.linkName.replace('\\', '/')
                if (linkName.isBlank() || linkName.contains('\u0000') || linkName.startsWith("/")) {
                    throw SecurityException("رابط TAR مطلق أو غير صالح: $linkName")
                }
                val linkTarget = if (entry.isSymbolicLink) {
                    linkPath.parent.resolve(linkName).normalize()
                } else {
                    val hardName = linkName.removePrefix("$prefixRelative/")
                    stagingPath.resolve(hardName).normalize()
                }
                if (!linkTarget.startsWith(stagingPath)) {
                    throw SecurityException("رابط TAR يشير إلى خارج الحزمة.")
                }
                if (!entry.isSymbolicLink && !Files.exists(linkTarget, LinkOption.NOFOLLOW_LINKS)) {
                    throw SecurityException("Hard link في TAR يشير إلى هدف غير موجود.")
                }
                Files.createDirectories(linkPath.parent)
                if (Files.exists(linkPath, LinkOption.NOFOLLOW_LINKS)) throw SecurityException("تعارض مسار رابط داخل الحزمة.")
                if (entry.isSymbolicLink) {
                    Files.createSymbolicLink(linkPath, linkPath.parent.relativize(linkTarget))
                } else {
                    Files.createLink(linkPath, linkTarget)
                }
            }
            val commandRelative = execution.optString("command").removePrefix("$prefix/")
            val commandFile = File(staging, commandRelative).canonicalFile
            if (!commandFile.path.startsWith(staging.path + File.separator) ||
                !commandFile.isFile || !commandFile.canExecute()) {
                throw SecurityException("ملف تشغيل المحرك مفقود أو غير قابل للتنفيذ.")
            }
            File(staging, ".bisho-runtime-manifest.json").writeText(manifestJson)
            if (previous.exists()) previous.deleteRecursively()
            if (target.exists() && !target.renameTo(previous)) throw IllegalStateException("تعذر حفظ نسخة المحرك السابقة.")
            if (!staging.renameTo(target)) {
                if (previous.exists()) previous.renameTo(target)
                throw IllegalStateException("تعذر تفعيل حزمة المحرك الجديدة.")
            }
            try {
                val verification = languageRuntimeHost.verifyRuntimePack(manifestJson)
                if (verification["success"] != true) throw IllegalStateException("فشل اختبار تشغيل حزمة $runtimeId.")
                if (previous.exists()) previous.deleteRecursively()
                return verification + mapOf("runtimeId" to runtimeId, "version" to version,
                    "bytes" to expanded, "entries" to entries, "installed" to true)
            } catch (error: Exception) {
                target.deleteRecursively()
                if (previous.exists()) previous.renameTo(target)
                throw error
            }
        } catch (error: Exception) {
            staging.deleteRecursively()
            throw error
        }
    }

    private fun installLanguageRuntimeRootfs(archivePath: String, expectedSha256: String): Map<String, Any> {
        if (!expectedSha256.matches(Regex("^[a-fA-F0-9]{64}$"))) throw IllegalArgumentException("بصمة Alpine غير صالحة.")
        val downloads = File(filesDir, "bisho-language-runtimes-downloads").canonicalFile
        val archive = File(archivePath).canonicalFile
        if (!archive.path.startsWith(downloads.path + File.separator) || !archive.isFile || archive.length() <= 0L) {
            throw SecurityException("أرشيف Alpine خارج مجلد التنزيل الآمن أو غير موجود.")
        }
        if (archive.length() > 256L * 1024L * 1024L) throw IllegalArgumentException("أرشيف Alpine أكبر من الحد المسموح.")
        if (StatFs(filesDir.absolutePath).availableBytes < alpineInstallStorageBytes) throw IllegalStateException("يلزم 1 GB مساحة حرة قبل تثبيت Alpine.")
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(archive).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) { val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
        }
        val actual = digest.digest().joinToString("") { "%02x".format(it) }
        if (!actual.equals(expectedSha256, true)) throw SecurityException("فشلت مطابقة SHA-256 لأرشيف Alpine.")

        val root = File(filesDir, "bisho-language-runtimes/rootfs/alpine-aarch64").canonicalFile
        val staging = File(filesDir, "bisho-language-runtimes/rootfs/alpine-aarch64.installing").canonicalFile
        if (staging.exists()) staging.deleteRecursively()
        if (!staging.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد Alpine المؤقت.")
        val rootPath = staging.toPath().normalize()
        val names = HashSet<String>()
        val links = ArrayList<Pair<TarArchiveEntry, Path>>()
        var expanded = 0L
        var count = 0
        try {
            TarArchiveInputStream(GzipCompressorInputStream(BufferedInputStream(FileInputStream(archive), 256 * 1024))).use { tar ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val entry = tar.nextTarEntry ?: break
                    count++
                    if (count > 100000) throw SecurityException("أرشيف Alpine يحتوي عددًا مفرطًا من العناصر.")
                    val raw = entry.name.replace('\\', '/')
                    // Official minirootfs archives may contain a standalone ./ root entry.
                    var clean = raw.removeSuffix("/")
                    while (clean.startsWith("./")) clean = clean.removePrefix("./")
                    if ((clean.isBlank() || clean == ".") && entry.isDirectory) continue
                    if (clean.isBlank() || clean == "." || clean.startsWith("/") || clean.contains('\u0000') ||
                        clean.split('/').any { it.isBlank() || it == "." || it == ".." } || Regex("^[A-Za-z]:").containsMatchIn(clean)) {
                        throw SecurityException("مسار TAR غير آمن: $raw")
                    }
                    val target = rootPath.resolve(clean).normalize()
                    if (!target.startsWith(rootPath) || !names.add(target.toString())) throw SecurityException("مسار TAR مكرر أو خارج Alpine: $raw")
                    if (entry.isSymbolicLink || entry.isLink) {
                        links.add(entry to target)
                        continue
                    }
                    if (entry.isCharacterDevice || entry.isBlockDevice || entry.isFIFO) {
                        // Android app sandboxes cannot create device nodes; Alpine binds these at runtime.
                        continue
                    }
                    if (entry.isDirectory) {
                        Files.createDirectories(target)
                        continue
                    }
                    if (!entry.isFile || entry.size < 0L) throw SecurityException("نوع عنصر TAR غير مدعوم: $raw")
                    expanded += entry.size
                    if (expanded > 12L * 1024L * 1024L * 1024L) throw SecurityException("حجم Alpine المفكوك تجاوز 12 GB.")
                    ensureExtractionCapacity("فك ملف Alpine: $clean", entry.size, expanded)
                    Files.createDirectories(target.parent)
                    FileOutputStream(target.toFile()).use { out ->
                        var copied = 0L
                        var lastCapacityCheck = 0L
                        while (true) {
                            val n = tar.read(buffer)
                            if (n < 0) break
                            copied += n
                            if (copied > entry.size) throw SecurityException("بيانات TAR تجاوزت الحجم المعلن.")
                            if (copied - lastCapacityCheck >= 4L * 1024L * 1024L) {
                                ensureExtractionCapacity(
                                    "متابعة فك ملف Alpine: $clean",
                                    (entry.size - copied).coerceAtLeast(0L),
                                    expanded
                                )
                                lastCapacityCheck = copied
                            }
                            out.write(buffer, 0, n)
                        }
                        if (copied != entry.size) throw SecurityException("حجم ملف TAR لا يطابق الرأس.")
                        out.fd.sync()
                    }
                    val mode = entry.mode
                    target.toFile().setReadable(mode and 0x124 != 0, false)
                    target.toFile().setWritable(mode and 0x092 != 0, false)
                    target.toFile().setExecutable(mode and 0x049 != 0, false)
                }
            }
            // Links are applied only after regular files have been extracted, preventing link-based path escapes.
            for ((entry, linkPath) in links) {
                val linkName = entry.linkName.replace('\\', '/')
                if (linkName.isBlank() || linkName.contains('\u0000')) throw SecurityException("رابط TAR فارغ أو غير صالح.")
                val linkTarget = if (entry.isSymbolicLink) {
                    RootfsSymlinkTargets.resolveGuestTarget(rootPath, linkPath, linkName)
                } else {
                    rootPath.resolve(linkName.removePrefix("./").trimStart('/')).normalize()
                }
                if (!linkTarget.startsWith(rootPath)) throw SecurityException("رابط TAR يشير خارج Alpine: $linkName")
                Files.createDirectories(linkPath.parent)
                // TAR may first materialize a link path as a directory (for example usr/bin/X11)
                // because entries below that path were encountered before deferred links are applied.
                if (Files.exists(linkPath, LinkOption.NOFOLLOW_LINKS)) {
                    if (entry.isSymbolicLink && Files.isDirectory(linkPath, LinkOption.NOFOLLOW_LINKS)) {
                        val isEmpty = Files.newDirectoryStream(linkPath).use { stream -> !stream.iterator().hasNext() }
                        if (!isEmpty) {
                            throw IllegalStateException(
                                "تعارض رابط TAR: المسار $linkPath موجود كمجلد غير فارغ، والهدف هو $linkName؛ لم تُحذف محتوياته."
                            )
                        }
                        Files.delete(linkPath)
                    } else {
                        throw IllegalStateException(
                            "تعارض رابط TAR: المسار $linkPath موجود مسبقًا بنوع لا يمكن استبداله بأمان؛ الهدف $linkName."
                        )
                    }
                }
                if (entry.isSymbolicLink) {
                    // Preserve relative TAR text (especially "." for usr/bin/X11).
                    // Absolute guest paths are translated to safe relative host paths.
                    Files.createSymbolicLink(
                        linkPath,
                        RootfsSymlinkTargets.targetForCreation(linkPath, linkTarget, linkName)
                    )
                } else {
                    if (!Files.isRegularFile(linkTarget)) throw SecurityException("Hard link في TAR يشير إلى ملف غير موجود.")
                    Os.link(linkTarget.toString(), linkPath.toString())
                }
            }
            val release = File(staging, "etc/alpine-release")
            val shell = File(staging, "bin/sh")
            val apk = File(staging, "sbin/apk")
            if (!release.isFile || !shell.exists() || !apk.exists()) throw IllegalStateException("Alpine rootfs غير مكتمل؛ الملفات الأساسية مفقودة.")
            val expected = "3.23.8"
            if (!release.readText().trim().startsWith(expected)) throw SecurityException("إصدار Alpine داخل الأرشيف لا يطابق $expected.")
            if (root.exists()) {
                val existingRelease = File(root, "etc/alpine-release")
                if (!existingRelease.isFile || !existingRelease.readText().trim().startsWith(expected) ||
                    !File(root, "bin/sh").exists() || !File(root, "sbin/apk").exists()) {
                    throw IllegalStateException("بيئة Alpine الحالية غير مكتملة أو ليست بالإصدار $expected؛ لم يتم استبدالها.")
                }
                // Existing users may have installed other language engines and project
                // tools in this rootfs. Merge only missing files from the Python image:
                // never overwrite an existing file and never touch APK's database/config.
                val merged = RootfsOverlayMerger.mergeMissing(staging, root)
                staging.deleteRecursively()
                return mapOf(
                    "success" to true,
                    "mergedIntoExisting" to true,
                    "rootfsDirectory" to root.absolutePath,
                    "bytes" to expanded,
                    "entries" to count,
                    "mergedFiles" to merged.first,
                    "mergedBytes" to merged.second,
                    "release" to expected,
                    "message" to "تمت إضافة الملفات غير الموجودة فقط إلى Alpine الحالية؛ حُفظت الملفات والمحركات وقاعدة APK الموجودة."
                )
            }
            root.parentFile?.let { if (!it.exists()) it.mkdirs() }
            if (!staging.renameTo(root)) throw IllegalStateException("تعذر تفعيل Alpine بعد الاستخراج.")
            return mapOf("success" to true, "mergedIntoExisting" to false, "rootfsDirectory" to root.absolutePath, "bytes" to expanded,
                "entries" to count, "release" to expected, "message" to "تم التحقق من Alpine واستخراجه. لم يتم تثبيت PRoot أو Flutter أو SDK بعد.")
        } catch (error: Exception) {
            staging.deleteRecursively()
            throw error
        }
    }

    /** Wraps one ZIP entry without closing its parent stream; counts bytes consumed by the nested GZIP/TAR reader. */
    private class NonClosingCountingInputStream(
        input: InputStream,
        private val onBytesRead: (Int) -> Unit,
        private val digest: MessageDigest? = null
    ) : FilterInputStream(input) {
        override fun read(): Int {
            val value = super.read()
            if (value >= 0) {
                onBytesRead(1)
                digest?.update(value.toByte())
            }
            return value
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val count = super.read(buffer, offset, length)
            if (count > 0) {
                onBytesRead(count)
                digest?.update(buffer, offset, count)
            }
            return count
        }

        override fun close() {
            // The outer ZipInputStream must remain open for subsequent entries.
        }
    }

    /** Verify the downloaded archive and extract it without loading it into RAM. */
    private fun installLocalBuildEngine(archivePath: String, expectedSha256: String): Map<String, Any> {
        val downloads = File(filesDir, "bisho-engine-downloads").canonicalFile
        val archive = File(archivePath).canonicalFile
        if (!archive.path.startsWith(downloads.path + File.separator) || !archive.isFile || archive.length() <= 0L) {
            throw IllegalArgumentException("ملف الحزمة خارج مجلد التنزيل الآمن أو غير موجود.")
        }
        return installLocalBuildEngineFromSource(archive.length(), expectedSha256) { FileInputStream(archive) }
    }

    /** Install a user-selected ZIP through SAF without copying the 1.27 GB archive into app storage. */
    private fun installLocalBuildEngineFromUri(archiveUri: String, expectedSha256: String): Map<String, Any> {
        val uri = Uri.parse(archiveUri)
        if (uri.scheme != "content") throw SecurityException("يجب اختيار ملف محرك من منتقي ملفات Android الآمن.")
        var archiveSize = -1L
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
            if (cursor.moveToFirst() && sizeColumn >= 0 && !cursor.isNull(sizeColumn)) {
                archiveSize = cursor.getLong(sizeColumn)
            }
        }
        if (archiveSize <= 0L) throw IllegalArgumentException("تعذر تحديد حجم ملف ZIP المحدد.")
        return installLocalBuildEngineFromSource(archiveSize, expectedSha256) {
            contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("تعذرت قراءة ملف ZIP المحدد من مزود التخزين.")
        }
    }

    /** Verify the selected source, then stream ZIP -> GZIP -> TAR without an intermediate archive file. */
    private fun installLocalBuildEngineFromSource(
        archiveSize: Long,
        expectedSha256: String,
        openArchive: () -> InputStream
    ): Map<String, Any> {
        if (!expectedSha256.matches(Regex("^[a-fA-F0-9]{64}$"))) {
            throw IllegalArgumentException("بصمة SHA-256 غير صالحة.")
        }
        if (archiveSize <= 0L || archiveSize > 8L * 1024L * 1024L * 1024L) {
            throw IllegalArgumentException("حجم الحزمة غير معروف أو يتجاوز الحد المسموح (8 GB).")
        }
        val freedBytes = repairSafeLocalBuildState()
        val freeBytes = StatFs(filesDir.absolutePath).availableBytes
        if (freeBytes < minimumBuildStorageBytes) {
            throw IllegalStateException(
                "المساحة غير كافية لتثبيت المحرك بأمان. نظّف التطبيق الملفات المؤقتة الآمنة وحرّر ${"%.1f".format(minimumBuildStorageBytes / (1024.0 * 1024.0 * 1024.0))} GB على الأقل؛ المتاح الآن ${"%.1f".format(freeBytes / (1024.0 * 1024.0 * 1024.0))} GB. لم نحذف مشاريعك أو المحرك السابق. تم توفير ${"%.2f".format(freedBytes / (1024.0 * 1024.0 * 1024.0))} GB تلقائياً."
            )
        }
        ensureInstallCapacity("بدء التثبيت")
        emitEngineInstallProgress("جارٍ التحقق من SHA-256 لحزمة المحرك...", 31, "verify")
        val digest = MessageDigest.getInstance("SHA-256")
        openArchive().use { input ->
            val buffer = ByteArray(1024 * 1024)
            var hashedBytes = 0L
            var lastProgressAt = 0L
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                hashedBytes += count
                if (hashedBytes > archiveSize) throw SecurityException("تجاوز ملف المحرك الحجم المعلن أثناء التحقق.")
                digest.update(buffer, 0, count)
                val now = System.currentTimeMillis()
                if (now - lastProgressAt >= 300L) {
                    val percent = (31L + hashedBytes * 11L / archiveSize).toInt().coerceIn(31, 42)
                    emitEngineInstallProgress("فحص SHA-256: ${hashedBytes / (1024L * 1024L)} / ${archiveSize / (1024L * 1024L)} MB", percent, "verify")
                    lastProgressAt = now
                }
            }
            if (hashedBytes != archiveSize) throw SecurityException("حجم ملف المحرك لا يطابق الحجم المعلن من مزود التخزين.")
        }
        emitEngineInstallProgress("اكتمل فحص SHA-256 للحزمة.", 43, "verify")
        val actual = digest.digest().joinToString("") { "%02x".format(it) }
        if (!actual.equals(expectedSha256, ignoreCase = true)) {
            throw SecurityException("فشلت مطابقة SHA-256؛ لم يتم تثبيت أي ملف.")
        }

        val engineRoot = File(filesDir, "bisho-local-build-engine")
        val staging = File(filesDir, "bisho-local-build-engine.installing")
        val backup = File(filesDir, "bisho-local-build-engine.previous")
        // A backup plus an active engine means device smoke verification is still pending.
        // Never discard the last known-good engine before the candidate passes on-device.
        if (backup.exists()) {
            if (!engineRoot.exists()) {
                if (!backup.renameTo(engineRoot)) {
                    throw IllegalStateException("تعذر استعادة نسخة المحرك السابقة بعد تثبيت منقطع.")
                }
            } else {
                throw IllegalStateException(
                    "توجد نسخة محرك جديدة لم تجتز اختبار الهاتف بعد؛ اختبرها أولاً أو استعد النسخة السابقة."
                )
            }
        }
        if (staging.exists() && !staging.deleteRecursively()) {
            throw IllegalStateException("تعذر تنظيف مجلد التثبيت المؤقت المتبقي.")
        }
        if (!staging.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد التثبيت المؤقت.")
        var extractedBytes = 0L
        var entries = 0
        val extractedNames = HashSet<String>()
        val canonicalTargets = HashSet<String>()
        var rootfsArchiveSeen = false
        try {
            var archiveReadBytes = 0L
            var lastArchiveProgressAt = 0L
            val countedArchiveInput = object : FilterInputStream(openArchive()) {
                private fun report(count: Int) {
                    if (count <= 0) return
                    archiveReadBytes += count.toLong()
                    val now = System.currentTimeMillis()
                    if (now - lastArchiveProgressAt >= 300L) {
                        val percent = (43L + archiveReadBytes * 39L / archiveSize).toInt().coerceIn(43, 82)
                        emitEngineInstallProgress(
                            "استخراج المحرك وRootFS: ${archiveReadBytes / (1024L * 1024L)} / ${archiveSize / (1024L * 1024L)} MB",
                            percent, "extract"
                        )
                        lastArchiveProgressAt = now
                    }
                }
                override fun read(): Int {
                    val value = super.read()
                    if (value >= 0) report(1)
                    return value
                }
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    val count = super.read(buffer, offset, length)
                    report(count)
                    return count
                }
            }
            ZipInputStream(BufferedInputStream(countedArchiveInput, 1024 * 1024)).use { archiveZip ->
                val firstEntry = archiveZip.nextEntry
                    ?: throw IllegalStateException("ملف ZIP فارغ أو غير صالح.")
                val wrappedArtifact = firstEntry.name == "bisho-flutter-engine-arm64.zip"
                val wrappedEngineDigest = if (wrappedArtifact) MessageDigest.getInstance("SHA-256") else null
                val zip = if (wrappedArtifact) {
                    ZipInputStream(BufferedInputStream(
                        NonClosingCountingInputStream(archiveZip, {}, wrappedEngineDigest), 1024 * 1024
                    ))
                } else {
                    archiveZip
                }
                var pendingEntry: ZipEntry? = if (wrappedArtifact) null else firstEntry
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val entry = pendingEntry ?: zip.nextEntry ?: break
                    pendingEntry = null
                    entries++
                    if (entries > 100000) throw IllegalStateException("تحتوي الحزمة على عدد ملفات يتجاوز الحد الآمن.")
                    val rawName = entry.name.replace('\\', '/')
                    val name = if (entry.isDirectory) rawName.removeSuffix("/") else rawName
                    if (name.isBlank() || name.startsWith("/") || name.contains('\u0000') ||
                        name.split('/').any { it.isBlank() || it == ".." || it == "." } ||
                        Regex("^[A-Za-z]:").containsMatchIn(name)) {
                        throw SecurityException("تحتوي الحزمة على مسار ملف غير آمن أو غير قياسي.")
                    }
                    if (!extractedNames.add(name)) {
                        throw SecurityException("تحتوي الحزمة على مدخل ZIP مكرر: $name")
                    }
                    val output = File(staging, name).canonicalFile
                    if (!output.path.startsWith(staging.canonicalPath + File.separator)) {
                        throw SecurityException("تم رفض مسار استخراج خارج مجلد المحرك.")
                    }
                    // Different ZIP spellings (for example a//b and a/b) can
                    // normalize to the same destination on the filesystem.
                    if (!canonicalTargets.add(output.path)) {
                        throw SecurityException("تحتوي الحزمة على مسارات مختلفة تشير إلى الملف نفسه: $name")
                    }
                    if (name == "rootfs.tar.gz") {
                        if (entry.isDirectory || rootfsArchiveSeen) throw SecurityException("أرشيف rootfs مكرر أو غير صالح.")
                        rootfsArchiveSeen = true
                        val rootfsDirectory = File(staging, "rootfs")
                        if (!rootfsDirectory.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد rootfs المؤقت.")
                        val rootPath = rootfsDirectory.toPath().normalize()
                        val tarNames = HashSet<String>()
                        var rootfsExpandedBytes = 0L
                        val tarLinks = ArrayList<Pair<TarArchiveEntry, Path>>()
                        // Keep every directory writable while files, hard links and symlinks are
                        // materialized. Applying restrictive TAR modes earlier makes Android
                        // reject later link creation with EACCES even inside app-private storage.
                        val tarDirectoryModes = ArrayList<Pair<Path, Int>>()
                        var tarEntries = 0
                        TarArchiveInputStream(
                            GzipCompressorInputStream(
                                BufferedInputStream(
                                    NonClosingCountingInputStream(zip, { count ->
                                        extractedBytes += count.toLong()
                                        if (extractedBytes > 12L * 1024L * 1024L * 1024L) {
                                            throw IllegalStateException("الحجم المفكوك يتجاوز الحد الآمن البالغ 12 GB.")
                                        }
                                        ensureExtractionCapacity("قراءة أرشيف RootFS", processedBytes = extractedBytes)
                                    }), 256 * 1024
                                )
                            )
                        ).use { tar ->
                            val tarBuffer = ByteArray(256 * 1024)
                            while (true) {
                                val tarEntry = tar.nextTarEntry ?: break
                                tarEntries++
                                if (tarEntries > 100000) throw SecurityException("rootfs TAR يحتوي عدداً مفرطاً من العناصر.")
                                if (tarEntries % 64 == 0) ensureInstallCapacity("فك ملفات RootFS")
                                val raw = tarEntry.name.replace('\\', '/')
                                var clean = raw.removeSuffix("/")
                                while (clean.startsWith("./")) clean = clean.removePrefix("./")
                                if ((clean.isBlank() || clean == ".") && tarEntry.isDirectory) continue
                                if (clean.isBlank() || clean == "." || clean.startsWith("/") || clean.contains('\u0000') ||
                                    clean.split('/').any { it.isBlank() || it == "." || it == ".." } || Regex("^[A-Za-z]:").containsMatchIn(clean)) {
                                    throw SecurityException("مسار rootfs TAR غير آمن: " + raw)
                                }
                                val target = rootPath.resolve(clean).normalize()
                                if (!target.startsWith(rootPath) || !tarNames.add(target.toString())) throw SecurityException("مسار rootfs TAR مكرر أو خارج الجذر: " + raw)
                                if (tarEntry.isSymbolicLink || tarEntry.isLink) {
                                    tarLinks.add(tarEntry to target)
                                    continue
                                }
                                if (tarEntry.isCharacterDevice || tarEntry.isBlockDevice || tarEntry.isFIFO) continue
                                if (tarEntry.isDirectory) {
                                    Files.createDirectories(target)
                                    tarDirectoryModes.add(target to tarEntry.mode)
                                    continue
                                }
                                if (!tarEntry.isFile || tarEntry.size < 0L) throw SecurityException("نوع عنصر rootfs TAR غير مدعوم: " + raw)
                                rootfsExpandedBytes += tarEntry.size
                                if (rootfsExpandedBytes > 12L * 1024L * 1024L * 1024L) throw SecurityException("حجم rootfs المفكوك تجاوز 12 GB.")
                                ensureExtractionCapacity("فك ملف RootFS: $clean", tarEntry.size, rootfsExpandedBytes)
                                Files.createDirectories(target.parent)
                                FileOutputStream(target.toFile()).use { out ->
                                    var copied = 0L
                                    var lastCapacityCheck = 0L
                                    while (true) {
                                        val count = tar.read(tarBuffer)
                                        if (count < 0) break
                                        copied += count
                                        if (copied > tarEntry.size) throw SecurityException("بيانات rootfs TAR تجاوزت الحجم المعلن.")
                                        if (copied - lastCapacityCheck >= 4L * 1024L * 1024L) {
                                            ensureExtractionCapacity(
                                                "متابعة فك ملف RootFS: $clean",
                                                (tarEntry.size - copied).coerceAtLeast(0L),
                                                rootfsExpandedBytes
                                            )
                                            lastCapacityCheck = copied
                                        }
                                        out.write(tarBuffer, 0, count)
                                    }
                                    if (copied != tarEntry.size) throw SecurityException("حجم ملف rootfs TAR غير مطابق للرأس.")
                                    out.fd.sync()
                                }
                                val mode = tarEntry.mode
                                target.toFile().setReadable(mode and 0x124 != 0, false)
                                target.toFile().setWritable(mode and 0x092 != 0, false)
                                target.toFile().setExecutable(mode and 0x049 != 0, false)
                            }
                        }
                        // Resolve hard-link chains iteratively; TAR entries may reference later entries.
                        val pendingHardLinks = tarLinks.filter { it.first.isLink }.toMutableList()
                        while (pendingHardLinks.isNotEmpty()) {
                            var resolvedAny = false
                            val iterator = pendingHardLinks.iterator()
                            while (iterator.hasNext()) {
                                val (tarEntry, linkPath) = iterator.next()
                                val linkName = tarEntry.linkName.replace('\\', '/')
                                if (linkName.isBlank() || linkName.contains('\u0000')) {
                                    throw SecurityException("رابط rootfs TAR فارغ أو غير صالح.")
                                }
                                val linkTarget = rootPath.resolve(linkName.removePrefix("./").trimStart('/')).normalize()
                                if (!linkTarget.startsWith(rootPath)) {
                                    throw SecurityException("Hard link في rootfs TAR يشير خارج الجذر.")
                                }
                                if (!Files.isRegularFile(linkTarget)) continue
                                Files.createDirectories(linkPath.parent)
                                if (Files.exists(linkPath, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                    throw IllegalStateException("مسار hard link موجود مسبقاً في rootfs: " + linkPath)
                                }
                                try {
                                    Os.link(linkTarget.toString(), linkPath.toString())
                                } catch (linkError: android.system.ErrnoException) {
                                    // Some Android app-private filesystems or security policies reject
                                    // hard links (EACCES/EPERM/EXDEV/EMLINK). A TAR hard link is still
                                    // reproducible as an independent file with the same bytes and mode.
                                    val fallbackAllowed = linkError.errno == OsConstants.EACCES ||
                                        linkError.errno == OsConstants.EPERM ||
                                        linkError.errno == OsConstants.EXDEV ||
                                        linkError.errno == OsConstants.EMLINK
                                    if (!fallbackAllowed) throw linkError
                                    val duplicateBytes = Files.size(linkTarget)
                                    if (rootfsExpandedBytes + duplicateBytes > 12L * 1024L * 1024L * 1024L) {
                                        throw IllegalStateException("تجاوز نسخ hard link حد حجم RootFS الآمن البالغ 12 GB.", linkError)
                                    }
                                    ensureExtractionCapacity(
                                        "نسخ hard link بديل داخل RootFS: $linkName",
                                        duplicateBytes,
                                        rootfsExpandedBytes + duplicateBytes,
                                        reserveBytes = 16L * 1024L * 1024L
                                    )
                                    Files.copy(linkTarget, linkPath)
                                    rootfsExpandedBytes += duplicateBytes
                                    val sourceMode = Os.stat(linkTarget.toString()).st_mode and 0x1ff
                                    Os.chmod(linkPath.toString(), sourceMode)
                                }
                                iterator.remove()
                                resolvedAny = true
                            }
                            if (!resolvedAny) {
                                throw SecurityException("تعذر حل سلسلة hard links في rootfs TAR؛ الهدف مفقود أو توجد حلقة.")
                            }
                        }

                        fun sameRegularFile(first: Path, second: Path): Boolean {
                            if (!Files.isRegularFile(first, java.nio.file.LinkOption.NOFOLLOW_LINKS) ||
                                !Files.isRegularFile(second, java.nio.file.LinkOption.NOFOLLOW_LINKS) ||
                                Files.size(first) != Files.size(second)) return false
                            Files.newInputStream(first).use { left ->
                                Files.newInputStream(second).use { right ->
                                    val a = ByteArray(32 * 1024)
                                    val b = ByteArray(32 * 1024)
                                    while (true) {
                                        val na = left.read(a)
                                        val nb = right.read(b)
                                        if (na != nb) return false
                                        if (na < 0) return true
                                        for (i in 0 until na) if (a[i] != b[i]) return false
                                    }
                                }
                            }
                        }

                        fun mergeDirectoryContents(source: Path, destination: Path) {
                            if (!source.normalize().startsWith(rootPath) ||
                                !destination.normalize().startsWith(rootPath) ||
                                source.normalize() == destination.normalize()) {
                                throw SecurityException("تعارض رابط رمزي خارج حدود دمج مجلدات rootfs.")
                            }
                            Files.newDirectoryStream(source).use { children ->
                                for (child in children) {
                                    val targetChild = destination.resolve(child.fileName).normalize()
                                    if (!targetChild.startsWith(rootPath) || targetChild == source.normalize()) {
                                        throw SecurityException("مسار متداخل غير آمن أثناء دمج محتويات رابط rootfs.")
                                    }
                                    if (Files.isDirectory(child, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                        if (Files.exists(targetChild, java.nio.file.LinkOption.NOFOLLOW_LINKS) &&
                                            !Files.isDirectory(targetChild, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                            throw IllegalStateException("تعارض ملف/مجلد أثناء دمج رابط rootfs: " + targetChild)
                                        }
                                        if (!Files.exists(targetChild, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                            Files.createDirectory(targetChild)
                                        }
                                        mergeDirectoryContents(child, targetChild)
                                    } else if (Files.isSymbolicLink(child)) {
                                        val oldTarget = RootfsSymlinkTargets.resolveGuestTarget(
                                            rootPath, child, Files.readSymbolicLink(child).toString()
                                        )
                                        if (Files.exists(targetChild, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                            if (!Files.isSymbolicLink(targetChild) ||
                                                targetChild.parent.resolve(Files.readSymbolicLink(targetChild)).normalize() != oldTarget) {
                                                throw IllegalStateException("تعارض رابط رمزي أثناء دمج rootfs: " + targetChild)
                                            }
                                            Files.delete(child)
                                        } else {
                                            Files.createSymbolicLink(
                                                targetChild,
                                                RootfsSymlinkTargets.relativeTarget(targetChild, oldTarget)
                                            )
                                            Files.delete(child)
                                        }
                                    } else if (Files.isRegularFile(child, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                        if (Files.exists(targetChild, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                            if (!sameRegularFile(child, targetChild)) {
                                                throw IllegalStateException("تعارض محتوى أثناء دمج رابط rootfs: " + targetChild)
                                            }
                                            Files.delete(child)
                                        } else {
                                            Files.move(child, targetChild)
                                        }
                                    } else {
                                        throw SecurityException("عنصر غير مدعوم داخل مجلد رابط rootfs: " + child)
                                    }
                                }
                            }
                            Files.delete(source)
                        }

                        // Create deeper symlinks first: child entries must not be written through
                        // a parent symlink. Absolute guest targets stay inside rootfs.
                        val symbolicLinks = tarLinks.filter { it.first.isSymbolicLink }
                            .sortedByDescending { it.second.nameCount }
                        for ((linkIndex, linkPair) in symbolicLinks.withIndex()) {
                            val (tarEntry, linkPath) = linkPair
                            // Reserve enough free inodes for every remaining symlink,
                            // plus a small safety margin, before creating any of them.
                            val remainingLinks = (symbolicLinks.size - linkIndex).toLong()
                            ensureExtractionCapacity(
                                "إنشاء روابط RootFS الرمزية",
                                remainingInodes = remainingLinks,
                                reserveBytes = 32L * 1024L * 1024L
                            )
                            val linkName = tarEntry.linkName.replace('\\', '/')
                            if (linkName.isBlank() || linkName.contains('\u0000')) throw SecurityException("رابط rootfs TAR فارغ أو غير صالح.")
                            val linkTarget = RootfsSymlinkTargets.resolveGuestTarget(rootPath, linkPath, linkName)
                            if (!linkTarget.startsWith(rootPath)) throw SecurityException("رابط rootfs TAR يشير خارج الجذر: " + linkName)
                            Files.createDirectories(linkPath.parent)
                            if (Files.exists(linkPath, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                if (!Files.isDirectory(linkPath, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                    throw IllegalStateException("مسار الرابط الرمزي موجود مسبقاً كملف في rootfs: " + linkPath)
                                }
                                if (linkTarget.startsWith(linkPath)) {
                                    throw SecurityException("هدف الرابط الرمزي يقع داخل المجلد المراد استبداله: " + linkPath)
                                }
                                if (!Files.exists(linkTarget, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                    Files.createDirectories(linkTarget)
                                }
                                if (!Files.isDirectory(linkTarget)) {
                                    throw IllegalStateException("لا يمكن دمج مجلد موجود مع هدف رابط غير مجلد: " + linkTarget)
                                }
                                // Preserve entries extracted below a symlink path. Identical
                                // duplicates are coalesced; conflicting data fails safely.
                                mergeDirectoryContents(linkPath, linkTarget)
                            }
                            // Creating a symlink consumes filesystem metadata/inodes too.
                            // Use the same bounded reserve as the symlink preflight above;
                            // ensureInstallCapacity() would re-apply the global 1 GiB reserve.
                            ensureExtractionCapacity(
                                "إنشاء روابط RootFS الرمزية",
                                remainingInodes = 1L,
                                reserveBytes = 32L * 1024L * 1024L
                            )
                            try {
                                Files.createSymbolicLink(
                                    linkPath,
                                    RootfsSymlinkTargets.targetForCreation(linkPath, linkTarget, linkName)
                                )
                            } catch (error: java.io.IOException) {
                                val latest = StatFs(filesDir.absolutePath)
                                val detail = error.message.orEmpty()
                                val noSpace = detail.contains("No space left on device", ignoreCase = true) ||
                                    detail.contains("ENOSPC", ignoreCase = true) ||
                                    latest.availableBytes < 32L * 1024L * 1024L ||
                                    Os.statvfs(filesDir.absolutePath).f_favail < extractionSafetyReserveInodes
                                if (noSpace) {
                                    throw IllegalStateException(
                                        "توقف تثبيت RootFS بسبب نفاد موارد التخزين عند إنشاء الرابط $linkPath. " +
                                            "المساحة الحرة: ${"%.2f".format(latest.availableBytes / (1024.0 * 1024.0 * 1024.0))} GB؛ " +
                                            "العُقد الحرة: ${Os.statvfs(filesDir.absolutePath).f_favail}. " +
                                            "وفّر مساحة داخلية وموارد ملفات إضافية ثم أعد المحاولة؛ لم يتم تفعيل النسخة غير المكتملة ولم يتم استبدال المحرك السابق.",
                                        error
                                    )
                                }
                                val parent = linkPath.parent
                                val parentExists = parent != null && Files.isDirectory(parent)
                                val parentWritable = try {
                                    parent != null && Os.access(parent.toString(), OsConstants.W_OK or OsConstants.X_OK)
                                } catch (_: Exception) {
                                    false
                                }
                                throw IllegalStateException(
                                    "تعذر إنشاء رابط RootFS بسبب رفض صلاحية Android (EACCES). " +
                                        "مسار الرابط: $linkPath؛ المجلد الأب: $parent؛ " +
                                        "المجلد الأب موجود: $parentExists؛ قابل للكتابة والعبور: $parentWritable؛ " +
                                        "الهدف: $linkTarget؛ مجلد التثبيت المؤقت: $rootPath. " +
                                        "لم يتم تفعيل التثبيت غير المكتمل ولم يتم استبدال المحرك السابق.",
                                    error
                                )
                            }
                        }
                        // Restore the archive's directory permissions only after all entries and
                        // links have been created. Deepest-first avoids blocking child updates.
                        for ((directory, directoryMode) in tarDirectoryModes.sortedByDescending { it.first.nameCount }) {
                            if (Files.isDirectory(directory, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                                directory.toFile().setReadable(directoryMode and 0x124 != 0, false)
                                directory.toFile().setWritable(directoryMode and 0x092 != 0, false)
                                directory.toFile().setExecutable(directoryMode and 0x049 != 0, false)
                            }
                        }
                    } else if (name.startsWith("rootfs/")) {
                        throw SecurityException("صيغة الحزمة تتطلب rootfs.tar.gz ولا تقبل مجلد rootfs مفكوكاً داخل ZIP.")
                    } else if (entry.isDirectory) {
                        if (!output.exists() && !output.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد من الحزمة.")
                    } else {
                        output.parentFile?.let { if (!it.exists() && !it.mkdirs()) throw IllegalStateException("تعذر إنشاء مسار ملف المحرك.") }
                        if (entry.size >= 0L) {
                            ensureExtractionCapacity("فك ملف المحرك: $name", entry.size, extractedBytes)
                        }
                        FileOutputStream(output).use { out ->
                            var copied = 0L
                            var lastCapacityCheck = 0L
                            while (true) {
                                val count = zip.read(buffer)
                                if (count < 0) break
                                extractedBytes += count
                                copied += count
                                if (extractedBytes > 12L * 1024L * 1024L * 1024L) throw IllegalStateException("الحجم المفكوك يتجاوز الحد الآمن البالغ 12 GB.")
                                if (copied - lastCapacityCheck >= 4L * 1024L * 1024L) {
                                    val remaining = if (entry.size >= copied) entry.size - copied else 0L
                                    ensureExtractionCapacity("متابعة فك ملف المحرك: $name", remaining, extractedBytes)
                                    lastCapacityCheck = copied
                                }
                                out.write(buffer, 0, count)
                            }
                            out.fd.sync()
                        }
                    }
                    zip.closeEntry()
                }
                if (wrappedArtifact) {
                    // The GitHub Actions artifact is a ZIP containing the actual engine ZIP and its checksum sidecar.
                    // The nested ZIP is streamed directly; neither it nor rootfs.tar.gz is written as a temporary file.
                    zip.close()
                    archiveZip.closeEntry()
                    val sidecarEntry = archiveZip.nextEntry
                        ?: throw SecurityException("حزمة GitHub الخارجية تفتقد ملف SHA-256 الجانبي.")
                    if (sidecarEntry.name != "bisho-flutter-engine-arm64.zip.sha256" || sidecarEntry.isDirectory) {
                        throw SecurityException("ملف SHA-256 الجانبي في حزمة GitHub غير مطابق.")
                    }
                    val sidecarBytes = ByteArrayOutputStream()
                    val sidecarBuffer = ByteArray(256)
                    while (true) {
                        val count = archiveZip.read(sidecarBuffer)
                        if (count < 0) break
                        if (sidecarBytes.size() + count > 4096) {
                            throw SecurityException("ملف SHA-256 الجانبي أكبر من الحد المتوقع.")
                        }
                        sidecarBytes.write(sidecarBuffer, 0, count)
                    }
                    val sidecarText = sidecarBytes.toString(Charsets.UTF_8.name())
                    val sidecarMatch = Regex(
                        "(?m)^\\s*([a-fA-F0-9]{64})\\s+\\*?(?:.*[/\\\\])?bisho-flutter-engine-arm64\\.zip\\s*$"
                    ).find(sidecarText)
                        ?: throw SecurityException("صيغة SHA-256 الجانبي داخل حزمة GitHub غير صالحة.")
                    val actualNestedSha256 = wrappedEngineDigest?.digest()
                        ?.joinToString("") { "%02x".format(it) }
                        ?: throw SecurityException("تعذر حساب بصمة ZIP الداخلي.")
                    if (!sidecarMatch.groupValues[1].equals(actualNestedSha256, ignoreCase = true)) {
                        throw SecurityException("بصمة SHA-256 الجانبية لا تطابق ZIP الداخلي؛ رُفضت الحزمة.")
                    }
                    archiveZip.closeEntry()
                    if (archiveZip.nextEntry != null) {
                        throw SecurityException("حزمة GitHub الخارجية تحتوي ملفات غير متوقعة.")
                    }
                }
            }
            emitEngineInstallProgress("اكتمل فك الأرشيف. جارٍ التحقق من البيان والملفات التنفيذية...", 84, "validate")
            if (!rootfsArchiveSeen) throw IllegalStateException("الحزمة لا تحتوي rootfs.tar.gz؛ ارفض تثبيت صيغة ZIP القديمة.")
            val manifest = File(staging, "engine-manifest.json")
            if (!manifest.isFile || manifest.length() <= 0L || manifest.length() > 1024L * 1024L) {
                throw IllegalStateException("الحزمة لا تحتوي engine-manifest.json صالحًا أو أن حجمه يتجاوز 1 MB.")
            }
            val json = JSONObject(manifest.readText())
            if (!json.optBoolean("debugBuildSupported", false)) {
                throw IllegalStateException("حزمة المحرك لم تجتز اختبار بناء Flutter Debug حقيقي على Linux ARM64؛ ارفض تثبيتها واستخدم validate_and_pack.sh.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                throw IllegalStateException("حقل releaseAotSupported يجب أن يكون true أو false في بيان المحرك.")
            }
            // ZIP extraction does not preserve Unix executable mode bits.
            // The bundle publisher must provide an explicit, path-safe list.
            val executableList = File(staging, "engine-executables.txt")
            if (!executableList.isFile || executableList.length() <= 0L || executableList.length() > 8L * 1024L * 1024L) {
                throw IllegalStateException("الحزمة تفتقد engine-executables.txt أو أن حجمه يتجاوز الحد الآمن.")
            }
            val executablePaths = executableList.readLines()
                .map { it.trim() }
                .filter { it.isNotEmpty() && !it.startsWith("#") }
            if (executablePaths.isEmpty() || executablePaths.size > 100000 || executablePaths.distinct().size != executablePaths.size) {
                throw IllegalStateException("قائمة الملفات التنفيذية فارغة أو مكررة أو تتجاوز الحد الآمن.")
            }
            for (relative in executablePaths) {
                if (!relative.startsWith("runtime/") && !relative.startsWith("rootfs/")) {
                    throw SecurityException("قائمة الملفات التنفيذية يجب أن تقتصر على runtime/ وrootfs/.")
                }
                val executable = resolveInside(staging, relative)
                    ?: throw SecurityException("مسار تنفيذي غير آمن في engine-executables.txt.")
                if (!executable.isFile) {
                    throw IllegalStateException("الملف التنفيذي غير موجود داخل الحزمة: $relative")
                }
                // File.setExecutable() can report success while Android's restored
                // mode bits remain unsuitable after archive extraction. Apply POSIX
                // 0755 explicitly, and ensure every parent directory is searchable.
                try {
                    Os.chmod(executable.absolutePath, 0b111101101)
                    var parent = executable.parentFile
                    while (parent != null && parent.canonicalFile != staging.canonicalFile) {
                        if (!parent.isDirectory || !parent.canonicalPath.startsWith(staging.canonicalPath + File.separator)) {
                            throw SecurityException("مجلد أب غير آمن أو غير موجود للملف التنفيذي: $relative")
                        }
                        Os.chmod(parent.absolutePath, 0b111101101)
                        parent = parent.parentFile
                    }
                } catch (error: Exception) {
                    throw IllegalStateException("تعذر ضبط صلاحيات POSIX للملف التنفيذي $relative: ${error.message}", error)
                }
                if (!executable.canExecute()) {
                    throw IllegalStateException("الملف التنفيذي لا يملك صلاحية التنفيذ بعد chmod 0755: $relative")
                }
            }
            val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
            if (json.optInt("schemaVersion", -1) != 1 || json.optString("abi") != abi) {
                throw IllegalStateException("حزمة المحرك لا تطابق إصدار البيان أو معمارية هذا الهاتف ($abi).")
            }
            // Require every path to resolve inside staging before installation.
            val required = listOf("runtimeLauncher", "rootfsDirectory", "flutterExecutable", "javaExecutable", "androidSdkDirectory")
            val resolved = mutableMapOf<String, File>()
            for (key in required) {
                val candidate = resolveInside(staging, json.optString(key))
                    ?: throw IllegalStateException("مسار $key مفقود أو غير آمن في البيان.")
                if (!candidate.exists()) throw IllegalStateException("المورد المحدد في $key غير موجود داخل الحزمة.")
                resolved[key] = candidate
            }
            if (!resolved.getValue("runtimeLauncher").isFile ||
                !resolved.getValue("rootfsDirectory").isDirectory ||
                !resolved.getValue("flutterExecutable").isFile ||
                !resolved.getValue("javaExecutable").isFile ||
                !resolved.getValue("androidSdkDirectory").isDirectory) {
                throw IllegalStateException("أنواع الملفات في بيان المحرك غير مطابقة؛ تحقق من المشغل وRootFS وFlutter وJDK وSDK.")
            }
            val rootfs = resolved.getValue("rootfsDirectory").canonicalFile
            ensureRootfsShellExecutable(rootfs)
            val rootfsPrefix = rootfs.path + File.separator
            for (key in listOf("flutterExecutable", "javaExecutable", "androidSdkDirectory")) {
                val candidate = resolved.getValue(key).canonicalFile
                if (!candidate.path.startsWith(rootfsPrefix)) {
                    throw SecurityException("يجب أن يقع مسار $key داخل نظام الملفات الجذري Linux.")
                }
            }
            if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                throw IllegalStateException("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            val sdk = resolved.getValue("androidSdkDirectory")
            if (!listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin").all { File(sdk, it).isDirectory }) {
                throw IllegalStateException("Android SDK غير مكتمل؛ يلزم platforms وbuild-tools وplatform-tools وlicenses وcmdline-tools/latest/bin.")
            }
            val hasAndroidPlatform = File(sdk, "platforms").listFiles()?.any { platform ->
                platform.isDirectory && File(platform, "android.jar").isFile
            } == true
            if (!hasAndroidPlatform) throw IllegalStateException("Android SDK لا يحتوي منصة Android صالحة بملف android.jar.")
            if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile) {
                throw IllegalStateException("Android SDK لا يحتوي sdkmanager داخل cmdline-tools/latest/bin.")
            }
            val hasArmBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                    File(version, tool).isFile
                }
            } == true
            if (!hasArmBuildTools) {
                throw IllegalStateException("لا توجد حزمة Build Tools كاملة قابلة للتنفيذ داخل Android SDK.")
            }
            val sdkManager = File(sdk, "cmdline-tools/latest/bin/sdkmanager")
            if (!sdkManager.setExecutable(true, false) && !sdkManager.canExecute()) {
                throw IllegalStateException("تعذر تفعيل أداة sdkmanager.")
            }
            for (version in File(sdk, "build-tools").listFiles().orEmpty().filter { it.isDirectory }) {
                for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                    val executable = File(version, tool)
                    if (executable.isFile && !executable.setExecutable(true, false) && !executable.canExecute()) {
                        throw IllegalStateException("تعذر تفعيل أداة Android SDK: ${executable.name}.")
                    }
                }
            }
            for (key in listOf("runtimeLauncher", "flutterExecutable", "javaExecutable")) {
                val executable = resolved.getValue(key)
                if (!executable.setExecutable(true, false) && !executable.canExecute()) {
                    throw IllegalStateException("تعذر منح صلاحية التنفيذ للملف $key.")
                }
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                throw SecurityException("بيان المحرك لا يشترط اختبار PRoot الفعلي على الهاتف قبل التفعيل.")
            }
            emitEngineInstallProgress("جارٍ مطابقة بصمات الملفات الحرجة وتهيئة صلاحيات التنفيذ...", 89, "validate")
            verifyCriticalFileHashes(staging, json)?.let { throw SecurityException(it) }
            emitEngineInstallProgress("اكتمل التحقق من ملفات Flutter وJDK وAndroid SDK وPRoot.", 92, "validate")

            if (backup.exists()) backup.deleteRecursively()
            if (engineRoot.exists() && !engineRoot.renameTo(backup)) throw IllegalStateException("تعذر حفظ النسخة السابقة من المحرك.")
            if (!staging.renameTo(engineRoot)) {
                if (backup.exists()) backup.renameTo(engineRoot)
                throw IllegalStateException("تعذر تفعيل مجلد المحرك الجديد.")
            }
            // Keep .previous until probeLocalBuildEngine completes successfully on this device.
            File(engineRoot, "local-build-verification.json").delete()
            File(engineRoot, "local-build-debug-verification.json").delete()
            engineActivationAwaitingProbe = true
            emitEngineInstallProgress("تم تجهيز المحرك. جارٍ اختبار PRoot وبناء APK تجريبي على الهاتف قبل اعتماده...", 94, "device-smoke-test")
            emitBuildEvent("تم تجهيز ملفات المحرك والتحقق من manifest وSHA-256؛ لم يُفعّل للبناء المحلي بعد. يلزم نجاح اختبار الهاتف أولًا.")
            return mapOf("success" to true, "activated" to false, "message" to "تم تجهيز ملفات المحرك والتحقق من سلامتها. لم يُفعّل للبناء المحلي؛ شغّل اختبار الهاتف أولًا.", "bytes" to extractedBytes)
        } catch (error: Exception) {
            emitEngineInstallProgress("فشل تثبيت المحرك: ${error.message ?: "خطأ غير معروف"}", 0, "failed", true)
            var cause: Throwable? = error
            var filesystemFull = false
            while (cause != null) {
                val detail = cause.message.orEmpty()
                if (detail.contains("No space left on device", ignoreCase = true) ||
                    detail.contains("ENOSPC", ignoreCase = true)) {
                    filesystemFull = true
                    break
                }
                cause = cause.cause
            }
            if (staging.exists()) staging.deleteRecursively()
            // Restore the previous engine before returning any storage diagnostic.
            if (!engineRoot.exists() && backup.exists()) {
                if (!backup.renameTo(engineRoot)) {
                    throw IllegalStateException(
                        "فشل التثبيت وتعذرت استعادة نسخة المحرك السابقة: ${error.message}",
                        error
                    )
                }
            }
            if (filesystemFull) {
                val availableMiB = StatFs(filesDir.absolutePath).availableBytes / (1024L * 1024L)
                throw IllegalStateException(
                    "تعذر إكمال تثبيت المحرك لأن مساحة التخزين أو موارد نظام الملفات (عدد الملفات/العُقد) نفدت. " +
                        "المساحة الحرة المتبقية: ${availableMiB} MB؛ احتياطي الأمان: ${extractionSafetyReserveBytes / (1024L * 1024L)} MB. " +
                        "لم يتم اعتماد المحرك الجديد، وتم الحفاظ على النسخة السابقة إن وجدت.",
                    error
                )
            }
            throw error
        }
    }

    /**
     * Streams a SAF project tree directly into app-private storage. This avoids
     * reading every source file into a Dart Uint8List before writing it again.
     */
    private fun stageProjectFromSaf(projectUri: String, projectName: String): File {
        val tree = Uri.parse(projectUri)
        if (!DocumentsContract.isTreeUri(tree)) {
            throw IllegalArgumentException("رابط مجلد المشروع لا يحمل صلاحية SAF الشجرية.")
        }
        val stagingRoot = File(filesDir, "bisho-local-builds").canonicalFile
        if (!stagingRoot.exists() && !stagingRoot.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مساحة البناء المحلية.")
        }
        val safeName = projectName.replace(Regex("[^A-Za-z0-9._-]"), "_").take(80).ifBlank { "project" }
        val destination = File(stagingRoot, "${System.currentTimeMillis()}_${safeName}").canonicalFile
        if (!destination.path.startsWith(stagingRoot.path + File.separator) || !destination.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد مرحلي آمن للمشروع.")
        }
        stagingCancelled = false
        var fileCount = 0
        var totalBytes = 0L
        val maxFiles = 20_000
        val maxBytes = 1024L * 1024L * 1024L
        val buffer = ByteArray(256 * 1024)
        val skipped = setOf(".git", ".dart_tool", "build", ".idea")

        fun copyDirectory(parentDocumentId: String, targetDirectory: File, depth: Int) {
            if (stagingCancelled) throw InterruptedException("تم إلغاء تجهيز ملفات المشروع.")
            if (depth > 64) throw IllegalStateException("تجاوز عمق مجلدات المشروع الحد المسموح.")
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentDocumentId)
            contentResolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE
                ),
                null, null, null
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                if (idColumn < 0 || nameColumn < 0 || mimeColumn < 0) {
                    throw IllegalStateException("مزود التخزين لا يعيد بيانات الملفات المطلوبة.")
                }
                while (cursor.moveToNext()) {
                    if (stagingCancelled) throw InterruptedException("تم إلغاء تجهيز ملفات المشروع.")
                    val name = cursor.getString(nameColumn)?.trim().orEmpty()
                    if (name.isBlank() || name == "." || name == ".." || name.contains('/') || name.contains('\\') || name.contains('\u0000') || name.any { it.code < 32 || it.code == 127 }) {
                        throw SecurityException("اسم عنصر غير آمن داخل مجلد المشروع.")
                    }
                    if (skipped.contains(name)) continue
                    val documentId = cursor.getString(idColumn)
                    val mime = cursor.getString(mimeColumn)
                    val target = File(targetDirectory, name).canonicalFile
                    if (!target.path.startsWith(targetDirectory.canonicalPath + File.separator) || target.exists()) {
                        throw SecurityException("تم اكتشاف مسار خارج المشروع أو اسم ملف مكرر: $name")
                    }
                    val source = DocumentsContract.buildDocumentUriUsingTree(tree, documentId)
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (!target.mkdirs()) throw IllegalStateException("تعذر إنشاء المجلد: $name")
                        copyDirectory(documentId, target, depth + 1)
                    } else {
                        fileCount++
                        if (fileCount > maxFiles) throw IllegalStateException("المشروع يحتوي على أكثر من 20,000 ملف.")
                        contentResolver.openInputStream(source)?.use { input ->
                            FileOutputStream(target).use { output ->
                                while (true) {
                                    if (stagingCancelled) throw InterruptedException("تم إلغاء تجهيز ملفات المشروع.")
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    totalBytes += count
                                    if (totalBytes > maxBytes) throw IllegalStateException("حجم المشروع يتجاوز حد النسخ المحلي البالغ 1 GB.")
                                    output.write(buffer, 0, count)
                                }
                                output.fd.sync()
                            }
                        } ?: throw IllegalStateException("تعذرت قراءة الملف من مساحة التخزين: $name")
                        if (fileCount % 100 == 0) {
                            emitBuildEvent("جارٍ تجهيز المشروع: $fileCount ملفًا، ${totalBytes / (1024 * 1024)} MB...")
                        }
                    }
                }
            } ?: throw IllegalStateException("تعذر قراءة محتويات مجلد المشروع من مزود التخزين.")
        }

        try {
            val treeId = DocumentsContract.getTreeDocumentId(tree)
            emitBuildEvent("جارٍ نسخ ملفات المشروع مباشرة إلى مساحة التطبيق دون تحميلها كاملة إلى الذاكرة...")
            copyDirectory(treeId, destination, 0)
            if (!File(destination, "pubspec.yaml").isFile) {
                throw IllegalArgumentException("المجلد المحدد لا يحتوي pubspec.yaml؛ اختر جذر مشروع Flutter.")
            }
            emitBuildEvent("اكتمل تجهيز $fileCount ملفًا بحجم ${totalBytes / (1024 * 1024)} MB.")
            return destination
        } catch (error: Exception) {
            destination.deleteRecursively()
            throw error
        } finally {
            stagingCancelled = false
        }
    }

    /** Copies a potentially large APK to the selected SAF tree without buffering it in Dart memory. */
    private fun saveArtifactToSaf(artifactPath: String, parentUri: String, fileName: String): Pair<String, Long> {
        if (fileName.isBlank() || fileName.contains("/") || fileName.contains("\\") || fileName == "." || fileName == "..") {
            throw IllegalArgumentException("اسم ملف APK غير صالح.")
        }
        val source = File(artifactPath).canonicalFile
        val stagingRoot = File(filesDir, "bisho-local-builds").canonicalFile
        val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
        val fromStaging = source.path.startsWith(stagingRoot.path + File.separator)
        val fromArtifacts = source.path.startsWith(artifactRoot.path + File.separator)
        if ((!fromStaging && !fromArtifacts) || !source.isFile || source.length() <= 0L ||
            !source.name.endsWith(".apk", true)) {
            throw IllegalArgumentException("ملف APK خارج مساحات البناء الآمنة أو غير صالح.")
        }
        val tree = Uri.parse(parentUri)
        if (!DocumentsContract.isTreeUri(tree)) {
            throw IllegalArgumentException("رابط مجلد المشروع لا يحمل صلاحية SAF الشجرية المطلوبة.")
        }
        val treeId = DocumentsContract.getTreeDocumentId(tree)
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, treeId)
        val temporaryName = "${fileName}.pending-${System.currentTimeMillis()}"
        val target = DocumentsContract.createDocument(contentResolver, parent, "application/vnd.android.package-archive", temporaryName)
            ?: throw IllegalStateException("رفض مزود التخزين إنشاء ملف APK مؤقت.")
        var copied = 0L
        try {
            FileInputStream(source).use { input ->
                contentResolver.openOutputStream(target, "w")?.use { output ->
                    val buffer = ByteArray(1024 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        copied += count
                    }
                    output.flush()
                } ?: throw IllegalStateException("تعذر فتح ملف الوجهة للكتابة.")
            }
            if (copied != source.length()) throw IllegalStateException("حجم APK المنسوخ لا يطابق الملف الأصلي.")

            // Preserve the previous APK until the new copy is complete.
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, treeId)
            var previous: Uri? = null
            contentResolver.query(childrenUri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
                val idIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                while (cursor.moveToNext()) {
                    if (nameIndex >= 0 && cursor.getString(nameIndex) == fileName && idIndex >= 0) {
                        previous = DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(idIndex))
                        break
                    }
                }
            }
            val previousBackup = previous?.let {
                DocumentsContract.renameDocument(contentResolver, it, "${fileName}.previous-${System.currentTimeMillis()}")
                    ?: throw IllegalStateException("تعذر حفظ نسخة APK السابقة قبل الاستبدال.")
            }
            val renamed = try {
                DocumentsContract.renameDocument(contentResolver, target, fileName)
                    ?: throw IllegalStateException("تم نسخ APK لكن تعذر اعتماد اسمه النهائي.")
            } catch (error: Exception) {
                if (previousBackup != null) {
                    try { DocumentsContract.renameDocument(contentResolver, previousBackup, fileName) } catch (_: Exception) {}
                }
                throw error
            }
            if (previousBackup != null) {
                try { DocumentsContract.deleteDocument(contentResolver, previousBackup) } catch (_: Exception) {}
            }
            return Pair(renamed.toString(), copied)
        } catch (error: Exception) {
            try { DocumentsContract.deleteDocument(contentResolver, target) } catch (_: Exception) {}
            throw error
        }
    }

    private fun emitBuildEvent(message: String, isError: Boolean = false) {
        val activity = when {
            message.contains("Downloading from", true) ||
                (message.contains("gradle-") && message.contains(".zip", true)) -> "تنزيل توزيعة Gradle"
            message.contains("Running Gradle task", true) || message.contains("Gradle task", true) -> "تشغيل مهام Gradle"
            message.contains("Resolving dependencies", true) || message.contains("Downloading packages", true) -> "حل وتنزيل اعتمادات Flutter"
            message.contains("Compiling", true) || message.contains("Kotlin", true) -> "ترجمة ملفات Android وKotlin"
            message.contains("assembleDebug", true) || message.contains("assembleRelease", true) -> "تجميع نسخة Android"
            message.contains("BISHO_STAGE:", true) -> message.substringAfter("BISHO_STAGE:").trim()
            else -> ""
        }
        runOnUiThread {
            buildEventSink?.success(mapOf(
                "message" to message, "isError" to isError, "activity" to activity
            ))
        }
    }

    /** Emits real, stage-weighted engine installation progress to the existing build event stream. */
    private fun emitEngineInstallProgress(
        message: String,
        percent: Int,
        stage: String,
        isError: Boolean = false
    ) {
        val event = mapOf(
            "message" to message,
            "isError" to isError,
            "engineInstallProgress" to true,
            "progressPercent" to percent.coerceIn(0, 100),
            "stage" to stage
        )
        runOnUiThread { buildEventSink?.success(event) }
    }

    private fun executeLocalBuild(projectPath: String, buildMode: String, result: MethodChannel.Result) {
        var process: Process? = null
        try {
            val project = File(projectPath).canonicalFile
            val freedBytes = repairSafeLocalBuildState()
            val freeBeforeBuild = StatFs(filesDir.absolutePath).availableBytes
            if (freeBeforeBuild < minimumBuildStorageBytes) {
                throw IllegalStateException(
                    "نظّف Bisho IDE الملفات المؤقتة الآمنة أولاً ووفّر مساحة إضافية. المتاح: ${"%.2f".format(freeBeforeBuild / (1024.0 * 1024.0 * 1024.0))} GB؛ المطلوب مبدئياً: 2.5 GB؛ المساحة التي حررها الإصلاح التلقائي: ${"%.2f".format(freedBytes / (1024.0 * 1024.0 * 1024.0))} GB. لم تُحذف ملفات مشاريعك أو ملفات المحرك."
                )
            }
            val stagingRoot = File(filesDir, "bisho-local-builds").canonicalFile
            // The staging folder is app-private. Reject arbitrary paths supplied
            // over the platform channel before invoking any executable.
            if (!project.path.startsWith(stagingRoot.path + File.separator) ||
                !File(project, "pubspec.yaml").isFile) {
                throw IllegalArgumentException("مجلد المشروع المرحّل غير صالح أو لا يحتوي pubspec.yaml.")
            }
            prepareAndroidGradleWrapper(project)

            val engineDirectory = File(filesDir, "bisho-local-build-engine").canonicalFile
            val manifest = File(engineDirectory, "engine-manifest.json")
            if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
                throw IllegalStateException("بيان محرك البناء غير موجود أو يتجاوز الحجم الآمن.")
            }
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1 ||
                json.optString("abi") != (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")) {
                throw IllegalStateException("بيان محرك البناء غير متوافق مع هذا الجهاز.")
            }
            verifyCriticalFileHashes(engineDirectory, json)?.let { throw SecurityException(it) }
            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            if (launcher == null || !launcher.isFile || !launcher.canExecute() ||
                rootfs == null || !rootfs.isDirectory) {
                throw IllegalStateException("مشغل Linux أو نظام الملفات الجذري غير مكتمل.")
            }
            prepareProotLauncher(launcher)
            ensureRootfsShellExecutable(rootfs)
            ensureGuestTmpDirectory(rootfs)
            val networkOverlay = refreshGuestResolver()
            if (!hasDeviceVerification(engineDirectory, manifest, "debug")) {
                throw IllegalStateException("يجب نجاح اختبار PRoot وبناء APK والتحقق منه على هذا الهاتف قبل السماح بالبناء.")
            }
            val rootfsRelative = json.optString("rootfsDirectory").trimEnd('/')
            fun guestPath(key: String): String {
                val relative = json.optString(key).replace('\\', '/')
                if (relative.isBlank() || relative.startsWith('/') ||
                    relative.split('/').any { it.isBlank() || it == "." || it == ".." } ||
                    (relative != rootfsRelative && !relative.startsWith("$rootfsRelative/"))) {
                    throw IllegalStateException("مسار $key غير آمن أو لا يقع داخل نظام الملفات الجذري.")
                }
                val guest = "/" + relative.removePrefix(rootfsRelative).trimStart('/')
                if (!guest.matches(Regex("/[A-Za-z0-9_./+-]+"))) {
                    throw IllegalStateException("يحتوي مسار $key على محارف غير مدعومة.")
                }
                return guest
            }
            fun shellQuote(value: String): String = "'$value'"
            val flutterGuest = guestPath("flutterExecutable")
            val javaGuest = guestPath("javaExecutable")
            val sdkGuest = guestPath("androidSdkDirectory")
            val javaBin = javaGuest.substringBeforeLast('/')
            val javaHome = javaBin.substringBeforeLast('/')
            val sdkPath = sdkGuest
            val flutterBin = flutterGuest.substringBeforeLast('/')
            val sdkTools = "$sdkPath/cmdline-tools/latest/bin"
            val sdkPlatformTools = "$sdkPath/platform-tools"
            val flutterRoot = flutterGuest.substringBeforeLast("/bin/")
            val releaseAotCertified = json.optBoolean("releaseAotSupported", false)
            val aotPreflight = if (buildMode == "release") {
                if (!releaseAotCertified) {
                    throw IllegalStateException("هذه الحزمة اجتازت اختبار Debug فقط ولم تجتز اختبار Release/AOT كاملًا عند تجهيزها؛ اختر Debug أو ثبّت حزمة محرك معتمدة لـ Release.")
                }
                "test -x ${shellQuote("$flutterRoot/bin/cache/artifacts/engine/android-arm64-release/linux-arm64/gen_snapshot")} || { echo 'بيان الحزمة يعلن Release/AOT لكن gen_snapshot غير موجود؛ أُوقف البناء.' >&2; exit 78; }; "
            } else ""
            val flutterBuildArgs = if (buildMode == "release") "--release" else "--debug"
            val apkRelativePath = if (buildMode == "release") {
                "build/app/outputs/flutter-apk/app-release.apk"
            } else {
                "build/app/outputs/flutter-apk/app-debug.apk"
            }
            val persistentHome = File(filesDir, "bisho-local-build-home").apply {
                if (!exists() && !mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة ذاكرة البناء المحلية.")
            }.canonicalFile
            val prootTmpDirectory = ensureProotTmpDirectory()
            ensureGuestIdHelper(rootfs, persistentHome)
            val command = mutableListOf(
                launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
                "-b", "${prootTmpDirectory.absolutePath}:/tmp",
                "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
                "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
                "-b", "${project.absolutePath}:/workspace/project",
                "-b", "${persistentHome.absolutePath}:/bisho-home",
                "-w", "/workspace/project", "/bin/sh", "-c",
                "set -eu; CURRENT_STAGE='تهيئة بيئة البناء'; trap 'bisho_rc=$?; if [ \"\$bisho_rc\" -ne 0 ]; then printf \"BISHO_STAGE_FAILURE: %s (exit %s)\\n\" \"\$CURRENT_STAGE\" \"\$bisho_rc\"; fi' EXIT; echo 'BISHO_STAGE: تهيئة بيئة البناء'; export HOME=/bisho-home; export TMPDIR=/tmp; export PUB_CACHE=/bisho-home/.pub-cache; export GRADLE_USER_HOME=/bisho-home/.gradle; " +
                    "export JAVA_HOME=${shellQuote(javaHome)}; export ANDROID_HOME=${shellQuote(sdkPath)}; " +
                    "export ANDROID_SDK_ROOT=${shellQuote(sdkPath)}; export PATH=${shellQuote("/bisho-home/bin:$flutterBin:$javaBin:$sdkTools:$sdkPlatformTools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")}; " +
                    "CURRENT_STAGE='فحص ملفات Flutter وJava وAndroid SDK'; echo 'BISHO_STAGE: فحص ملفات Flutter وJava وAndroid SDK'; " +
                    "test -x ${shellQuote(flutterGuest)}; test -x ${shellQuote(javaGuest)}; " +
                    "test -d ${shellQuote("$sdkPath/platforms")}; test -d ${shellQuote("$sdkPath/build-tools")}; " +
                    "TOOLS=; for candidate in $(printf '%s\n' ${shellQuote(sdkPath)}/build-tools/* | sort -Vr); do " +
                    "if [ -x \"\$candidate/aapt2\" ] && [ -x \"\$candidate/aidl\" ] && [ -x \"\$candidate/zipalign\" ] && [ -x \"\$candidate/split-select\" ] && [ -x \"\$candidate/apksigner\" ]; then TOOLS=\"\$candidate\"; break; fi; done; " +
                    "test -n \"\$TOOLS\"; CURRENT_STAGE='فحص AAPT2 وApkSigner'; echo 'BISHO_STAGE: فحص AAPT2 وApkSigner'; \"\$TOOLS/aapt2\" version; \"\$TOOLS/apksigner\" version; " +
                    "echo 'ZIPALIGN executable check passed; APK alignment will be verified after build'; " +
                    "mkdir -p /bisho-home/.gradle; MEM_KB=0; if [ -r /proc/meminfo ]; then MEM_KB=$(awk '/MemTotal/ {print \$2}' /proc/meminfo); fi; " +
                    "GRADLE_XMX=1024m; if [ \"\$MEM_KB\" -ge 6000000 ]; then GRADLE_XMX=1536m; fi; " +
                    "touch /bisho-home/.gradle/gradle.properties; " +
                    "set_gradle_property() { KEY=\$1; VALUE=\$2; if grep -q \"^\$KEY=\" /bisho-home/.gradle/gradle.properties; then sed -i \"s|^\$KEY=.*|\$KEY=\$VALUE|\" /bisho-home/.gradle/gradle.properties; else printf '%s=%s\n' \"\$KEY\" \"\$VALUE\" >> /bisho-home/.gradle/gradle.properties; fi; }; " +
                    "set_gradle_property org.gradle.jvmargs \"-Xmx\$GRADLE_XMX -XX:MaxMetaspaceSize=512m -Dfile.encoding=UTF-8\"; " +
                    "set_gradle_property org.gradle.daemon false; set_gradle_property kotlin.compiler.execution.strategy in-process; " +
                     "set_gradle_property org.gradle.workers.max 2; set_gradle_property org.gradle.parallel false; " +
                    "set_gradle_property org.gradle.caching true; " +
                    "export FLUTTER_SUPPRESS_ANALYTICS=true; export CI=true; export PUB_ENVIRONMENT=bisho_ide; export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'; " +
                    "if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties 2>/dev/null; then " +
                    "sed -i \"s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=\$TOOLS/aapt2|\" /bisho-home/.gradle/gradle.properties; " +
                    "else printf 'android.aapt2FromMavenOverride=%s\n' \"\$TOOLS/aapt2\" >> /bisho-home/.gradle/gradle.properties; fi; " +
                    "CURRENT_STAGE='flutter --version'; echo 'BISHO_STAGE: flutter --version'; ${shellQuote(flutterGuest)} --version; " +
                    "CURRENT_STAGE='java -version'; echo 'BISHO_STAGE: java -version'; ${shellQuote(javaGuest)} -version; " +
                    "CURRENT_STAGE='flutter precache --android'; echo 'BISHO_STAGE: flutter precache --android'; ${shellQuote(flutterGuest)} precache --android; " +
                    aotPreflight +
                    "CURRENT_STAGE='حذف APK قديم من مساحة البناء المؤقتة'; rm -f /workspace/project/${apkRelativePath}; " +
                    "CURRENT_STAGE='flutter pub get'; echo 'BISHO_STAGE: flutter pub get'; ${shellQuote(flutterGuest)} pub get; " +
                    "CURRENT_STAGE='flutter build apk'; echo 'BISHO_STAGE: flutter build apk'; ${shellQuote(flutterGuest)} build apk --no-pub --target-platform android-arm64 $flutterBuildArgs; " +
                    "APK=/workspace/project/${apkRelativePath}; test -s \"\$APK\"; " +
                    "test -x \"\$TOOLS/apksigner\"; \"\$TOOLS/apksigner\" verify --verbose \"\$APK\"; " +
                    "BADGING=\$(\"\$TOOLS/aapt2\" dump badging \"\$APK\"); printf '%s\n' \"\$BADGING\" | grep -q '^package:'"
            )
            // PRoot builds often need proc/dev for Java and Android build tools.
            for (hostPath in listOf("/dev", "/proc")) {
                if (File(hostPath).exists()) {
                    command.addAll(4, listOf("-b", hostPath))
                }
            }
            emitBuildEvent("تم تجهيز المشروع. فحص Flutter وJava وAndroid SDK ثم بدء البناء...")
            val runningBuild = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["HOME"] = persistentHome.absolutePath
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            process = runningBuild
            activeBuildProcess = runningBuild
            val exitCode = waitForBuildProcess(runningBuild, 60, TimeUnit.MINUTES, "البناء المحلي")
            if (exitCode != 0) throw IllegalStateException("فشلت المرحلة التي تسبق علامة BISHO_STAGE_FAILURE في سجل البناء المحلي (رمز خروج $exitCode).")
            val apk = File(project, apkRelativePath)
            if (!apk.isFile || apk.length() < 64L * 1024L) {
                throw IllegalStateException("لم ينتج البناء ملف APK بالحجم المتوقع؛ الملف مفقود أو أصغر من الحد الأدنى.")
            }
            // Verify the actual artifact, not only the Flutter process exit code.
            val verifyScript =
                "set -eu; export TMPDIR=/tmp; export HOME=/bisho-home; export JAVA_HOME=${shellQuote(javaHome)}; export PATH=${shellQuote("/bisho-home/bin:$javaBin:$sdkTools:$sdkPlatformTools:/usr/local/bin:/usr/bin:/bin")}; " +
                "TOOLS=; for candidate in $(printf '%s\n' ${shellQuote(sdkPath)}/build-tools/* | sort -Vr); do " +
                "if [ -x \"\$candidate/aapt2\" ] && [ -x \"\$candidate/aidl\" ] && [ -x \"\$candidate/zipalign\" ] && [ -x \"\$candidate/split-select\" ] && [ -x \"\$candidate/apksigner\" ]; then TOOLS=\"\$candidate\"; break; fi; done; " +
                "test -n \"\$TOOLS\"; \"\$TOOLS/apksigner\" verify --verbose /workspace/project/${apkRelativePath}; \"\$TOOLS/zipalign\" -c -v 4 /workspace/project/${apkRelativePath}; " +
                "BADGING=\$(\"\$TOOLS/aapt2\" dump badging /workspace/project/${apkRelativePath}); printf '%s\n' \"\$BADGING\" | grep -q '^package:'"
            val verifyCommand = mutableListOf(
                launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
                "-b", "${prootTmpDirectory.absolutePath}:/tmp",
                "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
                "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
                "-b", "${persistentHome.absolutePath}:/bisho-home",
                "-b", "${project.absolutePath}:/workspace/project",
                "/bin/sh", "-c", verifyScript
            )
            for (hostPath in listOf("/dev", "/proc")) {
                if (File(hostPath).exists()) verifyCommand.addAll(4, listOf("-b", hostPath))
            }
            emitBuildEvent("تم إنتاج APK. جارٍ التحقق من التوقيع ومحاذاة ZIP...")
            val verifyProcess = ProcessBuilder(verifyCommand).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = verifyProcess
            val verifyExit = waitForBuildProcess(verifyProcess, 3, TimeUnit.MINUTES, "التحقق من APK")
            if (verifyExit != 0) throw IllegalStateException("تم إنتاج APK لكن فشل التحقق من توقيعه أو محاذاته (رمز $verifyExit).")

            // Keep a verified copy outside the temporary staged project. The UI
            // removes the staging tree after SAF export; readiness must not then
            // point at an artifact that has already been deleted.
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            if (!artifactRoot.exists() && !artifactRoot.mkdirs()) {
                throw IllegalStateException("تعذر إنشاء مساحة حفظ APK داخل التطبيق.")
            }
            val artifactName = "bisho-${buildMode}-${System.currentTimeMillis()}.apk"
            val artifactTemp = File(artifactRoot, "$artifactName.pending")
            val retainedArtifact = File(artifactRoot, artifactName)
            FileInputStream(apk).use { input ->
                FileOutputStream(artifactTemp).use { output ->
                    val buffer = ByteArray(1024 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                    }
                    output.fd.sync()
                }
            }
            if (artifactTemp.length() != apk.length() || !artifactTemp.renameTo(retainedArtifact)) {
                artifactTemp.delete()
                throw IllegalStateException("تعذر حفظ نسخة APK الموثقة داخل مساحة التطبيق.")
            }
            val artifactSha256 = sha256File(retainedArtifact)

            // Persist separate Debug and Release proof tied to the exact retained
            // APK bytes, its path, and the installed engine manifest digest.
            val verificationName = if (buildMode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
            val verification = File(engineDirectory, verificationName)
            val verificationTemp = File(engineDirectory, "$verificationName.tmp")
            verificationTemp.writeText(
                JSONObject()
                    .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                    .put("mode", buildMode)
                    .put("verifiedAt", System.currentTimeMillis())
                    .put("apkBytes", retainedArtifact.length())
                    .put("artifactPath", retainedArtifact.absolutePath)
                    .put("artifactSha256", artifactSha256)
                    .put("manifestSha256", sha256File(manifest))
                    .put("flutterExecutable", json.optString("flutterExecutable"))
                    .put("signatureVerified", true)
                    .put("zipAligned", true)
                    .put("badgingVerified", true)
                    .put("installedAndLaunched", true)
                    .toString()
            )
            if (verification.exists() && !verification.delete()) throw IllegalStateException("تعذر تحديث سجل تحقق البناء المحلي.")
            if (!verificationTemp.renameTo(verification)) throw IllegalStateException("تعذر اعتماد سجل تحقق البناء المحلي.")
            // Retain only the newest three artifacts per mode to cap private storage.
            artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-$buildMode-") && it.name.endsWith(".apk") }
                ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
            runOnUiThread { result.success(mapOf("success" to true, "artifactPath" to retainedArtifact.absolutePath, "message" to "اكتمل البناء المحلي.")) }
            emitBuildEvent("اكتمل بناء $buildMode APK وحُفظت نسخة موثقة: ${retainedArtifact.length()} bytes")
        } catch (error: Exception) {
            emitBuildEvent(error.message ?: "حدث خطأ أثناء البناء المحلي.", true)
            runOnUiThread { result.success(mapOf("success" to false, "message" to (error.message ?: "فشل البناء المحلي."))) }
        } finally {
            activeBuildProcess = null
        }
    }

    /**
     * SAF copies file contents, not POSIX mode bits. Flutter invokes the Android
     * Gradle wrapper during `flutter build`; without restoring +x, a perfectly
     * valid project copied from Documents can fail with Permission denied.
     * Also normalize CRLF so the wrapper's /usr/bin/env shebang remains usable
     * in the Linux guest.
     */
    private fun prepareAndroidGradleWrapper(project: File) {
        val androidDirectory = File(project, "android").canonicalFile
        if (!androidDirectory.isDirectory ||
            !androidDirectory.path.startsWith(project.canonicalPath + File.separator)) {
            throw IllegalStateException("مجلد android غير موجود في مشروع Flutter؛ لا يمكن تشغيل Gradle محليًا.")
        }
        val wrapper = File(androidDirectory, "gradlew").canonicalFile
        if (!wrapper.path.startsWith(androidDirectory.path + File.separator) ||
            !wrapper.isFile || wrapper.length() <= 0L || wrapper.length() > 2L * 1024L * 1024L) {
            throw IllegalStateException("ملف android/gradlew مفقود أو غير صالح؛ أعد إنشاء ملفات Android الأساسية للمشروع.")
        }
        val wrapperJar = File(androidDirectory, "gradle/wrapper/gradle-wrapper.jar").canonicalFile
        val wrapperProperties = File(androidDirectory, "gradle/wrapper/gradle-wrapper.properties").canonicalFile
        if (!wrapperJar.path.startsWith(androidDirectory.path + File.separator) ||
            !wrapperJar.isFile || wrapperJar.length() < 1024L) {
            throw IllegalStateException("ملف Gradle Wrapper JAR مفقود أو تالف داخل android/gradle/wrapper.")
        }
        if (!wrapperProperties.path.startsWith(androidDirectory.path + File.separator) ||
            !wrapperProperties.isFile || wrapperProperties.length() <= 0L || wrapperProperties.length() > 64L * 1024L) {
            throw IllegalStateException("ملف gradle-wrapper.properties مفقود أو غير صالح.")
        }
        var properties = wrapperProperties.readText()
        val distribution = Regex("(?m)^\\s*distributionUrl\\s*=\\s*([^\\s]+)\\s*$")
            .find(properties)?.groupValues?.get(1)?.replace("\\:", ":")
            ?: throw IllegalStateException("ملف Gradle Wrapper لا يحتوي distributionUrl صالحًا.")
        // Gradle Wrapper defaults to a 10-second download timeout; staged
        // projects get a safer two-minute timeout for mobile connections.
        val timeoutPattern = Regex("(?m)^\\s*networkTimeout\\s*=\\s*\\d+\\s*$")
        properties = if (timeoutPattern.containsMatchIn(properties)) {
            timeoutPattern.replace(properties, "networkTimeout=120000")
        } else {
            properties.trimEnd() + "\nnetworkTimeout=120000\n"
        }
        wrapperProperties.writeText(properties)
        emitBuildEvent("تم ضبط مهلة تنزيل Gradle إلى 120 ثانية لتناسب الشبكات البطيئة.")
        if (!(distribution.startsWith("https://", ignoreCase = true) ||
                distribution.startsWith("file:/", ignoreCase = true))) {
            throw SecurityException("رابط تنزيل Gradle يجب أن يستخدم HTTPS أو ملفًا محليًا داخل بيئة البناء.")
        }
        val original = wrapper.readText()
        if (original.startsWith("#!") && original.contains("\r")) {
            val normalized = original.replace("\r\n", "\n").replace("\r", "\n")
            wrapper.writeText(normalized)
        }
        if (!wrapper.setExecutable(true, false) && !wrapper.canExecute()) {
            throw IllegalStateException("تعذر استعادة صلاحية التنفيذ لملف android/gradlew بعد نسخ المشروع من التخزين.")
        }
        emitBuildEvent("تم تجهيز Gradle Wrapper: تصحيح صلاحية التنفيذ وفحص ملفات wrapper.")
    }

    private fun waitForBuildProcess(
        process: Process,
        timeout: Long,
        unit: TimeUnit,
        operation: String
    ): Int {
        val outputThread = Thread {
            try {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                    }
                }
            } catch (error: Exception) {
                emitBuildEvent("تعذر قراءة سجل $operation: ${error.message ?: "خطأ إدخال/إخراج"}", true)
            }
        }.apply { name = "bisho-$operation-output"; isDaemon = true; start() }
        val completed = waitForProcessWithTimeout(process, timeout, unit)
        if (!completed) {
            process.destroyForcibly()
            outputThread.join(5000)
            throw IllegalStateException("انتهت مهلة $operation؛ أوقف Bisho IDE عملية PRoot بعد انتهاء الوقت المحدد.")
        }
        outputThread.join(10000)
        return process.exitValue()
    }

    /**
     * Execute a complete throwaway Flutter Android Debug build inside PRoot.
     * Tool version output alone is not proof that Gradle, AAPT2, Java, and the
     * Android platform can cooperate to produce a usable APK on this device.
     */
    /** Probe wrapper owns rollback for every failure path, including validation early-returns. */
    private fun probeLocalBuildEngine(): Map<String, Any> {
        val result = try {
            probeLocalBuildEngineInternal()
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر اختبار المحرك."))
        }
        val previous = File(filesDir, "bisho-local-build-engine.previous")
        if (result["success"] == true) {
            val previousRemoved = !previous.exists() || previous.deleteRecursively()
            if (!previousRemoved) {
                emitBuildEvent("نجح اختبار المحرك، لكن تعذر حذف النسخة السابقة؛ تم الاحتفاظ بها للحماية.", true)
            } else {
                val failed = File(filesDir, "bisho-local-build-engine.failed")
                if (failed.exists() && !failed.deleteRecursively()) {
                    emitBuildEvent("نجح اختبار المحرك؛ تعذر تنظيف بقايا المحرك الفاشل السابقة، فتم الاحتفاظ بها.", true)
                }
            }
            return result
        }
        if (!previous.exists()) return result
        val active = File(filesDir, "bisho-local-build-engine")
        val failed = File(filesDir, "bisho-local-build-engine.failed")
        return try {
            if (failed.exists() && !failed.deleteRecursively()) {
                throw IllegalStateException("تعذر تنظيف مجلد المحرك الفاشل السابق.")
            }
            if (active.exists() && !active.renameTo(failed)) {
                throw IllegalStateException("تعذر عزل المحرك الذي فشل اختباره.")
            }
            if (!previous.renameTo(active)) {
                if (failed.exists()) failed.renameTo(active)
                throw IllegalStateException("تعذر استعادة نسخة المحرك السابقة.")
            }
            result + ("message" to ((result["message"] as? String ?: "فشل اختبار المحرك.") +
                " تمت استعادة نسخة المحرك السابقة تلقائياً؛ احتفظنا بالنسخة الفاشلة للتشخيص."))
        } catch (recoveryError: Exception) {
            result + ("message" to ((result["message"] as? String ?: "فشل اختبار المحرك.") +
                " تعذر الاسترداد التلقائي: ${recoveryError.message}"))
        }
    }

    private fun probeLocalBuildEngineInternal(): Map<String, Any> {
        val engineDirectory = File(filesDir, "bisho-local-build-engine").canonicalFile
        val manifest = File(engineDirectory, "engine-manifest.json")
        if (!manifest.isFile || manifest.length() <= 0L || manifest.length() > 1024L * 1024L) {
            return mapOf("success" to false, "message" to "بيان المحرك غير موجود أو غير صالح.")
        }
        val json = JSONObject(manifest.readText())
        if (json.optInt("schemaVersion", -1) != 1 || json.optString("abi") != (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")) {
            return mapOf("success" to false, "message" to "بيان المحرك لا يطابق معمارية الهاتف.")
        }
        verifyCriticalFileHashes(engineDirectory, json)?.let {
            return mapOf("success" to false, "message" to it)
        }
        if (!json.optBoolean("debugBuildSupported", false)) {
            return mapOf("success" to false, "message" to "بيان المحرك لا يحمل اعتماد اختبار Debug من أداة تجهيز الحزمة؛ أعد تجهيز المحرك بعد نجاح smoke build على Linux ARM64.")
        }
        val launcher = resolveProotLauncher(engineDirectory, json)
        val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
        val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
        val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
        val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))
        if (launcher == null || rootfs == null || flutter == null || java == null || sdk == null ||
            !launcher.isFile || !rootfs.isDirectory || !flutter.isFile || !java.isFile || !sdk.isDirectory ||
            !launcher.canExecute() || !flutter.canExecute() || !java.canExecute() ||
            !File(rootfs, "bin/sh").let { it.isFile && it.canExecute() }) {
            return mapOf("success" to false, "message" to "ملفات تشغيل المحرك غير مكتملة أو غير قابلة للتنفيذ.")
        }
        val rootfsRelative = json.optString("rootfsDirectory").trimEnd('/')
        fun guestPath(fileKey: String): String {
            val relative = json.optString(fileKey).replace('\\', '/')
            if (relative.isBlank() || relative.startsWith('/') ||
                relative.split('/').any { it.isBlank() || it == "." || it == ".." } ||
                (relative != rootfsRelative && !relative.startsWith("$rootfsRelative/"))) {
                throw IllegalStateException("مسار $fileKey غير آمن أو خارج RootFS.")
            }
            val guest = "/" + relative.removePrefix(rootfsRelative).trimStart('/')
            if (!guest.matches(Regex("/[A-Za-z0-9_./+-]+"))) throw IllegalStateException("مسار $fileKey يحتوي محارف غير مدعومة.")
            return guest
        }
        val flutterGuest = guestPath("flutterExecutable")
        val javaGuest = guestPath("javaExecutable")
        val sdkGuest = guestPath("androidSdkDirectory")
        val javaBin = javaGuest.substringBeforeLast('/')
        val javaHome = javaBin.substringBeforeLast('/')
        val flutterBin = flutterGuest.substringBeforeLast('/')
        ensureRootfsShellExecutable(rootfs)
        ensureGuestTmpDirectory(rootfs)
        val networkOverlay = refreshGuestResolver()
        val smokeRoot = File(cacheDir, "bisho-engine-smoke").canonicalFile
        val persistentHome = File(filesDir, "bisho-local-build-home").canonicalFile
        val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
        if (smokeRoot.exists() && !smokeRoot.deleteRecursively()) {
            throw IllegalStateException("تعذر تنظيف مساحة اختبار المحرك السابقة.")
        }
        if (!smokeRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة اختبار المحرك.")
        if (!persistentHome.exists() && !persistentHome.mkdirs()) throw IllegalStateException("تعذر إنشاء ذاكرة البناء المحلية.")
        val projectHost = File(smokeRoot, "project")
        if (!projectHost.mkdirs()) throw IllegalStateException("تعذر إنشاء مشروع Flutter التجريبي.")

        ensureGuestIdHelper(rootfs, persistentHome)

        val gradleProperties = File(persistentHome, ".gradle/gradle.properties")
        gradleProperties.parentFile?.let { if (!it.exists() && !it.mkdirs()) throw IllegalStateException("تعذر إنشاء إعدادات Gradle.") }
        val script = """
            set -eu
            CURRENT_STAGE='بدء PRoot وتشغيل shell'
            trap 'bisho_rc=${'$'}?; if [ "${'$'}bisho_rc" -ne 0 ]; then printf "BISHO_STAGE_FAILURE: %s (exit %s)\n" "${'$'}CURRENT_STAGE" "${'$'}bisho_rc" >&2; fi' EXIT
            echo 'BISHO_STAGE: بدء PRoot وتشغيل shell'
            test -x /bin/sh
            test -x /usr/bin/sh
            CURRENT_STAGE='فحص الكتابة داخل /tmp الضيف عبر PRoot'
            echo 'BISHO_STAGE: فحص الكتابة داخل /tmp الضيف عبر PRoot'
            # Use shell built-ins only; no external rm utility is assumed.
            probe="/tmp/.bisho-proot-write-test-$"
            printf 'bisho-proot-ok\\n' > "${'
            CURRENT_STAGE='تهيئة بيئة Flutter وAndroid'
            export HOME=/bisho-home
            export TMPDIR=/tmp
            export PUB_CACHE=/bisho-home/.pub-cache
            export GRADLE_USER_HOME=/bisho-home/.gradle
            export JAVA_HOME='${javaHome}'
            export ANDROID_HOME='${sdkGuest}'
            export ANDROID_SDK_ROOT='${sdkGuest}'
            export FLUTTER_SUPPRESS_ANALYTICS=true
            export CI=true
            export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'
            export PATH='/bisho-home/bin:${flutterBin}:${javaBin}:${sdkGuest}/cmdline-tools/latest/bin:${sdkGuest}/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
            test -x '${flutterGuest}'
            test -x '${javaGuest}'
            # Fail early if the RootFS id helper is missing or returns an empty UID.
            command -v id >/dev/null 2>&1 || { echo 'Required Linux utility id is unavailable in guest PATH.' >&2; exit 69; }
            GUEST_UID="${'$'}(id -u)"
            case "${'$'}GUEST_UID" in ''|*[!0-9]*) echo "Invalid UID from guest id: ${'$'}GUEST_UID" >&2; exit 69 ;; esac
            test "${'$'}GUEST_UID" = "0" || { echo "PRoot guest UID is not root: ${'$'}GUEST_UID" >&2; exit 69; }
            test -s '${sdkGuest}/licenses/android-sdk-license'
            test -d '${sdkGuest}/platforms'
            test -d '${sdkGuest}/build-tools'
            TOOLS=
            for candidate in ${'$'}(printf '%s\n' '${sdkGuest}'/build-tools/* | sort -Vr); do
              if [ -x "${'$'}candidate/aapt2" ] && [ -x "${'$'}candidate/aidl" ] && [ -x "${'$'}candidate/zipalign" ] && [ -x "${'$'}candidate/split-select" ] && [ -x "${'$'}candidate/apksigner" ]; then TOOLS="${'$'}candidate"; break; fi
            done
            test -n "${'$'}TOOLS"
            mkdir -p /bisho-home/.gradle
            touch /bisho-home/.gradle/gradle.properties
            if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties; then
              sed -i "s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=${'$'}TOOLS/aapt2|" /bisho-home/.gradle/gradle.properties
            else
              printf 'android.aapt2FromMavenOverride=%s\n' "${'$'}TOOLS/aapt2" >> /bisho-home/.gradle/gradle.properties
            fi
            CURRENT_STAGE='اختبار إصدار Flutter'
            echo 'BISHO_STAGE: اختبار إصدار Flutter'
            '${flutterGuest}' --version
            CURRENT_STAGE='اختبار إصدار Java'
            echo 'BISHO_STAGE: اختبار إصدار Java'
            '${javaGuest}' -version
            CURRENT_STAGE='اختبار Android SDK Manager'
            echo 'BISHO_STAGE: اختبار Android SDK Manager'
            '${sdkGuest}/cmdline-tools/latest/bin/sdkmanager' --version
            sed -i '/^org.gradle.daemon=/d; /^kotlin.compiler.execution.strategy=/d; /^org.gradle.workers.max=/d; /^org.gradle.parallel=/d' /bisho-home/.gradle/gradle.properties
            printf 'org.gradle.daemon=false\nkotlin.compiler.execution.strategy=in-process\norg.gradle.workers.max=2\norg.gradle.parallel=false\n' >> /bisho-home/.gradle/gradle.properties
            CURRENT_STAGE='تنزيل وتجهيز ملفات Flutter Android'
            echo 'BISHO_STAGE: تنزيل وتجهيز ملفات Flutter Android'
            '${flutterGuest}' precache --android
            CURRENT_STAGE='إنشاء مشروع Flutter تجريبي'
            echo 'BISHO_STAGE: إنشاء مشروع Flutter تجريبي'
            '${flutterGuest}' create --org com.bisho.engine --platforms=android --project-name bisho_engine_smoke --no-pub /bisho-engine-smoke/project
            cd /bisho-engine-smoke/project
            # The generated template adds cupertino_icons/flutter_lints from pub.dev.
            # Remove unused template dependencies, but resolve Flutter SDK pinned
            # packages online: a fresh engine has no guaranteed PUB_CACHE, and
            # offline mode fails even for the required vector_math package.
            sed -i '/^[[:space:]]*cupertino_icons:/d' pubspec.yaml
            awk '/^dev_dependencies:/ { skip=1; next } skip && /^[^[:space:]#]/ { skip=0 } !skip { print }' pubspec.yaml > pubspec.yaml.smoke
            mv pubspec.yaml.smoke pubspec.yaml
            CURRENT_STAGE='حل اعتمادات مشروع الاختبار'
            echo 'BISHO_STAGE: حل اعتمادات مشروع الاختبار'
            '${flutterGuest}' pub get
            # Gradle distributions are downloaded over mobile networks. Retry only
            # transient transport failures; never hide compilation or configuration errors.
            CURRENT_STAGE='بناء APK Debug عبر Gradle'
            echo 'BISHO_STAGE: بناء APK Debug عبر Gradle'
            BUILD_ATTEMPT=1
            BUILD_OK=0
            while [ "${'$'}BUILD_ATTEMPT" -le 4 ]; do
              if '${flutterGuest}' build apk --debug --target-platform android-arm64 > /bisho-home/gradle-build.log 2>&1; then
                cat /bisho-home/gradle-build.log
                BUILD_OK=1
                break
              else
                BUILD_STATUS=${'$'}?
              fi
              cat /bisho-home/gradle-build.log
              if ! grep -Eqi 'Connection reset|SocketException|Read timed out|Connect timed out|UnknownHostException|Could not (GET|HEAD)|timed out waiting for.*(download|connection)|network is unreachable' /bisho-home/gradle-build.log; then
                exit "${'$'}BUILD_STATUS"
              fi
              if [ "${'$'}BUILD_ATTEMPT" -ge 4 ]; then
                echo 'Gradle download failed after four attempts; check the network and retry the local test.' >&2
                exit "${'$'}BUILD_STATUS"
              fi
              WAIT_SECONDS=${'$'}((BUILD_ATTEMPT * 15))
              echo "Transient Gradle network failure; retrying in ${'$'}WAIT_SECONDS seconds (attempt ${'$'}((BUILD_ATTEMPT + 1))/4)." >&2
              sleep "${'$'}WAIT_SECONDS"
              BUILD_ATTEMPT=${'$'}((BUILD_ATTEMPT + 1))
            done
            test "${'$'}BUILD_OK" = "1"
            CURRENT_STAGE='التحقق من ملف APK'
            echo 'BISHO_STAGE: التحقق من ملف APK'
            APK=build/app/outputs/flutter-apk/app-debug.apk
            test -s "${'$'}APK"
            "${'$'}TOOLS/apksigner" verify --verbose "${'$'}APK"
            "${'$'}TOOLS/zipalign" -c -v 4 "${'$'}APK"
            BADGING="${'$'}("${'$'}TOOLS/aapt2" dump badging "${'$'}APK")"
            printf '%s\n' "${'$'}BADGING" > /bisho-home/aapt-badging.txt
            printf '%s\n' "${'$'}BADGING" | grep -q '^package:'
        """.trimIndent()
        prepareProotLauncher(launcher)
        val prootTmpDirectory = ensureProotTmpDirectory()
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
            "-b", "${prootTmpDirectory.absolutePath}:/tmp",
            "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
            "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
            "-b", "${smokeRoot.absolutePath}:/bisho-engine-smoke",
            "-b", "${persistentHome.absolutePath}:/bisho-home",
            "/bin/sh", "-c", script
        )
        for (hostPath in listOf("/dev", "/proc")) {
            if (File(hostPath).exists()) command.addAll(4, listOf("-b", hostPath))
        }
        val log = File(cacheDir, "bisho-engine-probe-${System.currentTimeMillis()}.log")
        return try {
            emitBuildEvent("بدأ اختبار البناء الحقيقي: إنشاء مشروع Flutter تجريبي داخل المحرك...")
            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = process
            val outputThread = Thread {
                try {
                    FileOutputStream(log).use { sink ->
                        process.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                sink.write((line + "\n").toByteArray(Charsets.UTF_8))
                                sink.flush()
                                emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                            }
                        }
                    }
                } catch (error: Exception) {
                    emitBuildEvent("تعذر قراءة سجل اختبار المحرك: ${error.message ?: "خطأ إدخال/إخراج"}", true)
                }
            }.apply { name = "bisho-engine-smoke-output"; isDaemon = true; start() }
            val completed = waitForProcessWithTimeout(process, 60, TimeUnit.MINUTES)
            if (!completed) process.destroyForcibly()
            outputThread.join(10000)
            if (!completed) {
                mapOf("success" to false, "message" to "انتهت مهلة اختبار بناء Debug التجريبي بعد 60 دقيقة. راجع السجل.", "log" to readProbeLog(log))
            } else if (process.exitValue() != 0) {
                val probeOutput = readProbeLog(log)
                val failedStage = Regex("(?m)^BISHO_STAGE_FAILURE: (.+)$")
                    .find(probeOutput)?.groupValues?.get(1)?.trim()
                val failureSummary = if (!failedStage.isNullOrBlank()) {
                    "فشل اختبار PRoot في المرحلة: $failedStage."
                } else {
                    "فشل بناء Flutter Debug التجريبي داخل PRoot (رمز ${process.exitValue()})."
                }
                val diagnostics = rootfsExecutionDiagnostics(rootfs, prootTmpDirectory)
                mapOf("success" to false, "message" to ("$failureSummary لم يتم اعتماد المحرك." + diagnostics),
                    "log" to (probeOutput + diagnostics))
            } else {
                val apk = File(projectHost, "build/app/outputs/flutter-apk/app-debug.apk")
                if (!apk.isFile || apk.length() < 64L * 1024L) {
                    throw IllegalStateException("اكتمل أمر Flutter دون APK تجريبي صالح بالحجم المتوقع.")
                }
                val badgingFile = File(persistentHome, "aapt-badging.txt")
                if (!badgingFile.isFile) throw IllegalStateException("لم يُحفظ ناتج aapt2 dump badging.")
                val badging = badgingFile.readText()
                val packageName = Regex("(?m)^package: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("تعذر استخراج اسم الحزمة من aapt2 dump badging.")
                val launchableActivity = Regex("(?m)^launchable-activity: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("APK لا يحتوي نشاطًا قابلًا للتشغيل وفق aapt2 dump badging.")
                installAndLaunchSmokeApk(apk, packageName, launchableActivity)
                if (!artifactRoot.exists() && !artifactRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة حفظ APK التجريبي.")
                val retained = File(artifactRoot, "bisho-debug-engine-smoke-${System.currentTimeMillis()}.apk")
                val temp = File(artifactRoot, "${retained.name}.pending")
                FileInputStream(apk).use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
                if (temp.length() != apk.length() || !temp.renameTo(retained)) {
                    temp.delete()
                    throw IllegalStateException("تعذر حفظ APK اختبار المحرك داخل مساحة التطبيق.")
                }
                val proofName = "local-build-debug-verification.json"
                val proof = File(engineDirectory, proofName)
                val proofTemp = File(engineDirectory, "$proofName.tmp")
                proofTemp.writeText(
                    JSONObject()
                        .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                        .put("mode", "debug")
                        .put("verifiedAt", System.currentTimeMillis())
                        .put("apkBytes", retained.length())
                        .put("artifactPath", retained.absolutePath)
                        .put("artifactSha256", sha256File(retained))
                        .put("manifestSha256", sha256File(manifest))
                        .put("flutterExecutable", json.optString("flutterExecutable"))
                        .put("signatureVerified", true)
                        .put("zipAligned", true)
                        .put("badgingVerified", true)
                        .put("installedAndLaunched", true)
                        .put("engineSmokeBuild", true)
                        .toString()
                )
                if (proof.exists() && !proof.delete()) throw IllegalStateException("تعذر تحديث إثبات اختبار المحرك.")
                if (!proofTemp.renameTo(proof)) throw IllegalStateException("تعذر اعتماد إثبات اختبار المحرك.")
                artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-debug-") && it.name.endsWith(".apk") }
                    ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
                mapOf(
                    "success" to true,
                    "activated" to true,
                    "debugBuildSupported" to true,
                    "releaseAotSupported" to json.optBoolean("releaseAotSupported", false),
                    "artifactBytes" to retained.length(),
                    "artifactSha256" to sha256File(retained),
                    "message" to "نجح بناء Flutter Android ARM64 Debug داخل PRoot، واجتاز التوقيع ومحاذاة ZIP وaapt2 badging، ثم ثُبّت تطبيق الاختبار وشُغّل على الهاتف. لم يتم اعتماد Release.",
                    "log" to readProbeLog(log)
                )
            }
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر تنفيذ اختبار البناء التجريبي."), "log" to readProbeLog(log))
        } finally {
            activeBuildProcess = null
            if (smokeRoot.exists()) smokeRoot.deleteRecursively()
            if (log.exists()) log.delete()
        }
    }

    /** Timeout polling compatible with the app's minSdk; Process.waitFor(timeout) is newer. */
    private fun waitForProcessWithTimeout(process: Process, timeout: Long, unit: TimeUnit): Boolean {
        val deadline = System.nanoTime() + unit.toNanos(timeout)
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                Thread.sleep(250)
            }
        }
    }

    private fun readProbeLog(log: File): String = try {
        if (log.isFile) log.readText().takeLast(16000) else ""
    } catch (_: Exception) { "" }

    /**
     * Repairs only app-owned, reproducible state. Never deletes projects, the active
     * engine, its previous known-good copy, or user-selected archives.
     */
    private fun repairSafeLocalBuildState(): Long {
        var freedBytes = 0L
        val cache = cacheDir
        cache.listFiles()?.filter { it.isFile && (
            it.name.startsWith("bisho-engine-probe-") ||
            it.name.startsWith("bisho-build-") ||
            it.name.endsWith(".pending")
        ) }?.forEach { file ->
            val length = file.length()
            if (file.delete()) freedBytes += length
        }

        // A staging directory is never an installed engine. It is safe to discard
        // only when no install is currently running (all native work is serialized).
        val staleStaging = File(filesDir, "bisho-local-build-engine.installing")
        if (staleStaging.exists()) {
            val length = staleStaging.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            if (staleStaging.deleteRecursively()) freedBytes += length
        }

        // Keep APKs referenced by valid proof records; remove only abandoned .pending
        // copies and unreferenced old smoke APKs created by this app.
        val engine = File(filesDir, "bisho-local-build-engine")
        val artifacts = File(filesDir, "bisho-local-build-artifacts")
        val protected = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protected.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val ownedSmokeArtifact = file.name.startsWith("bisho-debug-") && file.name.endsWith(".apk")
            val abandonedTemp = file.name.endsWith(".pending")
            if ((abandonedTemp || ownedSmokeArtifact) && file.canonicalPath !in protected) {
                val length = file.length()
                if (file.delete()) freedBytes += length
            }
        }
        return freedBytes
    }

    /**
     * Removes only regenerable, app-owned build data. The installed toolchain,
     * RootFS, rollback copies, signing material and verified proof APKs are never touched.
     */
    private fun cleanLocalBuildStorage(): Map<String, Any> {
        if (activeBuildProcess?.isAlive == true) {
            throw IllegalStateException("لا يمكن تنظيف ملفات البناء أثناء تشغيل Gradle؛ انتظر انتهاء البناء أولاً.")
        }
        var freedBytes = 0L
        var removedItems = 0
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val home = File(filesRoot, "bisho-local-build-home").canonicalFile
        if (!home.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ذاكرة البناء لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }

        fun removeOwned(target: File, ownerRoot: File): Boolean {
            val root = ownerRoot.canonicalFile
            val candidate = target.canonicalFile
            if (!candidate.path.startsWith(root.path + File.separator)) {
                throw SecurityException("رفض حذف مسار لا يقع داخل مساحة Bisho IDE المؤقتة.")
            }
            if (!candidate.exists()) return true
            val bytes = storageBytes(candidate)
            val deleted = if (candidate.isDirectory) candidate.deleteRecursively() else candidate.delete()
            if (deleted) {
                freedBytes += bytes
                removedItems++
            }
            return deleted
        }

        // All staged project copies are disposable snapshots. Original SAF projects
        // live outside filesDir and are never traversed or deleted here.
        removeOwned(File(filesRoot, "bisho-local-builds"), filesRoot)

        // Gradle and Pub data are reproducible downloads. Keep gradle.properties and
        // the small Bisho helper scripts so the next build can recreate its caches.
        val regenerableHomePaths = listOf(
            ".gradle/caches",
            ".gradle/daemon",
            ".gradle/native",
            ".gradle/kotlin",
            ".gradle/workers",
            ".gradle/notifications",
            ".gradle/wrapper/dists",
            ".pub-cache"
        )
        for (relative in regenerableHomePaths) {
            removeOwned(File(home, relative), home)
        }

        // PRoot scratch and the generated DNS overlay are recreated on demand.
        for (name in listOf("bisho-proot-tmp", "bisho-local-build-network")) {
            removeOwned(File(cacheRoot, name), cacheRoot)
        }
        cacheRoot.listFiles()?.filter {
            it.isFile && (it.name.startsWith("bisho-engine-probe-") ||
                it.name.startsWith("bisho-build-") || it.name.endsWith(".pending"))
        }?.forEach { removeOwned(it, cacheRoot) }

        // Keep every APK referenced by a valid Debug/Release proof record.
        val engine = File(filesRoot, "bisho-local-build-engine")
        val artifacts = File(filesRoot, "bisho-local-build-artifacts").canonicalFile
        if (!artifacts.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ملفات APK لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }
        val protectedArtifacts = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile && proof.length() <= 256L * 1024L) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protectedArtifacts.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val generatedArtifact = file.name.endsWith(".apk", true) ||
                file.name.endsWith(".pending") || file.name.endsWith(".tmp")
            if (generatedArtifact && file.canonicalPath !in protectedArtifacts) {
                removeOwned(file, artifacts)
            }
        }

        return mapOf(
            "success" to true,
            "freedBytes" to freedBytes,
            "removedItems" to removedItems,
            "message" to "تم تنظيف مخلفات البناء القابلة لإعادة الإنشاء. بقي المحرك وملفات إثباته سليمة."
        )
    }

    /** Restore executable mode bits on known toolchain entry points without changing file contents. */
    private fun repairKnownExecutablePermissions(engineDirectory: File, manifest: JSONObject): List<String> {
        val repaired = mutableListOf<String>()
        val relativePaths = mutableListOf(
            manifest.optString("flutterExecutable"),
            manifest.optString("javaExecutable"),
            manifest.optString("rootfsDirectory").trimEnd('/') + "/bin/sh",
            manifest.optString("androidSdkDirectory").trimEnd('/') + "/cmdline-tools/latest/bin/sdkmanager"
        )
        val sdk = manifest.optString("androidSdkDirectory").trimEnd('/')
        val buildTools = File(engineDirectory, sdk.removePrefix(engineDirectory.absolutePath).trimStart('/') + "/build-tools")
        buildTools.listFiles()?.filter { it.isDirectory }?.forEach { version ->
            for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                relativePaths.add(version.resolve(tool).relativeTo(engineDirectory).invariantSeparatorsPath)
            }
        }
        for (relative in relativePaths.filter { it.isNotBlank() }) {
            val file = resolveInside(engineDirectory, relative) ?: continue
            if (file.isFile && !file.canExecute()) {
                if (file.setExecutable(true, false) || file.canExecute()) repaired.add(relative)
            }
        }
        return repaired
    }

    private fun storageBytes(target: File): Long {
        if (!target.exists()) return 0L
        if (target.isFile) return target.length()
        var total = 0L
        target.walkTopDown().forEach { item ->
            if (item.isFile) total += item.length()
        }
        return total
    }

    /**
     * Read-only storage accounting. Keep active, previous and installing engine
     * trees separate so a retained rollback copy is visible.
     */
    private fun inspectStorageBreakdown(): List<Map<String, Any>> {
        val engine = File(filesDir, "bisho-local-build-engine")
        val rootfs = File(engine, "rootfs/alpine-aarch64")
        val engineBytes = storageBytes(engine)
        val rootfsBytes = storageBytes(rootfs)
        val known = setOf(
            "bisho-local-build-engine",
            "bisho-local-build-engine.previous",
            "bisho-local-build-engine.installing",
            "bisho-local-build-engine.failed",
            "bisho-local-build-home",
            "bisho-local-builds",
            "bisho-local-build-artifacts",
            "bisho-engine-downloads"
        )
        val otherBytes = filesDir.listFiles().orEmpty()
            .filter { it.name !in known }
            .sumOf { storageBytes(it) }
        return listOf(
            mapOf("label" to "Alpine RootFS", "bytes" to rootfsBytes),
            mapOf("label" to "أدوات Flutter وJava وAndroid SDK", "bytes" to (engineBytes - rootfsBytes).coerceAtLeast(0L)),
            mapOf("label" to "نسخة المحرك الاحتياطية", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.previous"))),
            mapOf("label" to "ملفات تثبيت المحرك المؤقتة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.installing"))),
            mapOf("label" to "نسخة المحرك الفاشلة المحفوظة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.failed"))),
            mapOf("label" to "ذاكرة Gradle وPub", "bytes" to storageBytes(File(filesDir, "bisho-local-build-home"))),
            mapOf("label" to "مشاريع البناء المرحلية", "bytes" to storageBytes(File(filesDir, "bisho-local-builds"))),
            mapOf("label" to "ملفات APK الناتجة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-artifacts"))),
            mapOf("label" to "تنزيلات المحرك", "bytes" to storageBytes(File(filesDir, "bisho-engine-downloads"))),
            mapOf("label" to "ملفات التطبيق الأخرى", "bytes" to otherBytes),
            mapOf("label" to "الملفات المؤقتة", "bytes" to storageBytes(cacheDir))
        )
    }

    private fun inspectLocalBuildEnvironment(): Map<String, Any> {
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        val freedBySafeRepair = repairSafeLocalBuildState()
        val storage = StatFs(filesDir.absolutePath).availableBytes
        val missing = mutableListOf<String>()

        val engineDirectory = File(filesDir, "bisho-local-build-engine")
        val manifest = File(engineDirectory, "engine-manifest.json")
        val engineJson = try { if (manifest.isFile) JSONObject(manifest.readText()) else null } catch (_: Exception) { null }
        val repairedExecutables = if (engineJson != null) repairKnownExecutablePermissions(engineDirectory, engineJson) else emptyList()
        val engineCheck = inspectToolchainManifest(engineDirectory, manifest, abi)
        val engineInstalled = engineCheck.first
        val requiredForCurrentState = if (engineInstalled) minimumBuildStorageBytes else engineInstallStorageBytes
        // Hardware compatibility is independent from temporary free-space readiness.
        // Low storage must not mislabel a supported ARM64 Android device as unsupported.
        val deviceSupported = abi == "arm64-v8a" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val storageReady = storage >= requiredForCurrentState

        if (abi != "arm64-v8a") {
            missing.add("المعمارية الحالية ($abi) غير مدعومة؛ المطلوب arm64-v8a.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            missing.add("يتطلب محرك البناء Android 10 أو أحدث.")
        }
        if (!storageReady) {
            missing.add(if (engineInstalled)
                "المساحة الحرة أقل من 2.5 GB؛ المشاريع الكبيرة قد تحتاج مساحة إضافية أثناء البناء."
            else "يلزم توفر حجم الحزمة الفعلية إضافة إلى 1 GB احتياطي؛ لا يوجد شرط ثابت قدره 20 GB.")
        }
        missing.addAll(engineCheck.second)

        fun verificationFailure(fileName: String, expectedMode: String): String? = try {
            val record = File(engineDirectory, fileName)
            if (!record.isFile || record.length() <= 0L) {
                "سجل إثبات $expectedMode غير موجود: $fileName"
            } else if (!manifest.isFile) {
                "بيان المحرك غير موجود أثناء فحص إثبات $expectedMode."
            } else {
                val verified = JSONObject(record.readText())
                val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
                val artifactPath = verified.optString("artifactPath")
                val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
                when {
                    artifact == null -> "سجل إثبات $expectedMode لا يحتوي مسار APK."
                    !artifact.path.startsWith(artifactRoot.path + File.separator) ->
                        "مسار APK المثبت في سجل إثبات $expectedMode خارج مساحة ملفات التطبيق."
                    !artifact.isFile || artifact.length() <= 0L ->
                        "ملف APK الذي يشير إليه سجل إثبات $expectedMode غير موجود أو فارغ."
                    verified.optString("abi") != abi ->
                        "معمارية سجل إثبات $expectedMode لا تطابق الجهاز الحالي."
                    verified.optString("mode") != expectedMode ->
                        "وضع البناء في سجل الإثبات لا يطابق $expectedMode."
                    verified.optLong("apkBytes", 0L) != artifact.length() ->
                        "حجم APK لا يطابق سجل إثبات $expectedMode."
                    !verified.optBoolean("signatureVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح التوقيع."
                    !verified.optBoolean("zipAligned", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح محاذاة ZIP."
                    !verified.optBoolean("badgingVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح aapt2 badging."
                    !verified.optBoolean("installedAndLaunched", false) ->
                        "سجل إثبات $expectedMode لا يؤكد تثبيت APK وتشغيله."
                    verified.optString("manifestSha256") != sha256File(manifest) ->
                        "تغير بيان المحرك بعد اختبار $expectedMode؛ أعد الاختبار للتحقق من النسخة الحالية."
                    !verified.optString("artifactSha256").matches(Regex("^[a-fA-F0-9]{64}$")) ->
                        "بصمة APK في سجل إثبات $expectedMode غير صالحة."
                    !verified.optString("artifactSha256").equals(sha256File(artifact), ignoreCase = true) ->
                        "تغيرت بايتات APK المحفوظة بعد اختبار $expectedMode؛ يلزم إعادة الاختبار."
                    else -> null
                }
            }
        } catch (error: Exception) {
            "تعذر قراءة سجل إثبات $expectedMode: ${error.message ?: "خطأ غير معروف"}"
        }
        // Keep Debug proof independent from Release/AOT proof and storage capacity.
        val releaseProofPresent = verificationFailure("local-build-verification.json", "release") == null
        val debugVerificationFailure = verificationFailure("local-build-debug-verification.json", "debug")
        val debugProofPresent = debugVerificationFailure == null
        val releaseBuildVerified = releaseProofPresent
        val runtimeVerified = releaseBuildVerified
        val debugBuildVerified = debugProofPresent
        val canBuildLocally = deviceSupported && storageReady && engineInstalled && debugBuildVerified
        val message = when {
            !deviceSupported ->
                "هذا الجهاز لا يحقق متطلبات بيئة البناء المحلية: ${missing.joinToString(" ")}"
            !engineInstalled ->
                "الجهاز يحقق متطلبات العتاد الأولية، لكن بيئة Flutter/JDK/Android SDK غير مكتملة داخل التطبيق. ${missing.joinToString(" ")}"
            !debugBuildVerified ->
                "لم يعتمد اختبار Debug لهذا المحرك. السبب المحدد: ${debugVerificationFailure ?: "سجل الإثبات غير صالح."}"
            !storageReady ->
                "المحرك مثبت واختبار Flutter Debug معتمد بنجاح، لكن البناء المحلي متوقف مؤقتاً لحماية التخزين. المتاح ${"%.2f".format(storage / (1024.0 * 1024.0 * 1024.0))} GB والمطلوب ${"%.2f".format(requiredForCurrentState / (1024.0 * 1024.0 * 1024.0))} GB."
            !releaseBuildVerified ->
                "المحرك جاهز لبناء Debug المحلي. لم يتم اعتماد Release/AOT، وهو وضع منفصل غير مطلوب لبناء Debug."
            else -> "اجتاز المحرك اختباري Debug وRelease وإثبات APK على هذا الجهاز."
        }

        return mapOf(
            "deviceAbi" to abi,
            "androidVersion" to Build.VERSION.SDK_INT,
            "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
            "requiredStorageBytes" to requiredForCurrentState,
            "storageBreakdown" to inspectStorageBreakdown(),
            "automaticallyFreedBytes" to freedBySafeRepair,
            "automaticallyRepairedPermissions" to repairedExecutables,
            "engineInstallStorageBytes" to minimumBuildStorageBytes,
            "deviceSupported" to deviceSupported,
            "storageReady" to storageReady,
            "engineInstalled" to engineInstalled,
            "engineActivated" to canBuildLocally,
            "debugEngineActivated" to (deviceSupported && engineInstalled && debugBuildVerified),
            "debugVerificationFailure" to (debugVerificationFailure ?: ""),
            "alpineRootfsInstalled" to File(engineDirectory, "rootfs/alpine-aarch64/etc/alpine-release").let { it.isFile && it.readText().trim().startsWith("3.24.4") },
            "runtimeVerified" to runtimeVerified,
            "debugBuildVerified" to debugBuildVerified,
            "releaseBuildVerified" to releaseBuildVerified,
            "canBuildLocally" to canBuildLocally,
            "missingRequirements" to missing,
            "message" to message
        )
    }

    /**
     * Validate the layout of a future toolchain bundle. This does not
     * claim that Linux executables can run on Android; runtime execution and a
     * successful local APK build still require a separate device-side probe.
     */
    private fun inspectToolchainManifest(
        engineDirectory: File,
        manifest: File,
        deviceAbi: String
    ): Pair<Boolean, List<String>> {
        val missing = mutableListOf<String>()
        if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
            missing.add("لم يتم تثبيت بيان محرك بناء صالح أو تجاوز حجمه الحد الآمن.")
            return Pair(false, missing)
        }

        return try {
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1) {
                missing.add("إصدار بيان محرك البناء غير مدعوم.")
            }
            if (json.optString("abi") != deviceAbi) {
                missing.add("حزمة محرك البناء لا تطابق معمارية الهاتف.")
            }
            if (!json.optBoolean("debugBuildSupported", false)) {
                missing.add("الحزمة لم تجتز اختبار بناء Flutter Debug حقيقي عند تجهيزها؛ أعد تجهيزها باستخدام validate_and_pack.sh.")
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                missing.add("بيان المحرك لا يفرض اختبار PRoot وبناء APK على الهاتف قبل التفعيل.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                missing.add("حقل releaseAotSupported في بيان المحرك يجب أن يكون true أو false.")
            }

            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
            val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
            val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))

            if (rootfs != null && rootfs.isDirectory) {
                val prefix = rootfs.canonicalPath + File.separator
                for ((label, candidate) in listOf("Flutter" to flutter, "Java" to java, "Android SDK" to sdk)) {
                    if (candidate != null && !candidate.canonicalPath.startsWith(prefix)) {
                        missing.add("مسار $label يجب أن يكون داخل نظام Linux الجذري.")
                    }
                }
            }

            if (launcher == null || !launcher.isFile || !launcher.canExecute()) {
                missing.add("مشغل بيئة Linux المدمجة غير موجود أو غير قابل للتنفيذ.")
            }
            if (rootfs == null || !rootfs.isDirectory) {
                missing.add("نظام ملفات Linux الجذري غير مثبت.")
            } else if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                missing.add("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            if (flutter == null || !flutter.isFile || !flutter.canExecute()) {
                missing.add("ملف Flutter التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (java == null || !java.isFile || !java.canExecute()) {
                missing.add("ملف Java التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (sdk == null || !sdk.isDirectory) {
                missing.add("مجلد Android SDK غير موجود.")
            } else {
                for (component in listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin")) {
                    if (!File(sdk, component).isDirectory) missing.add("Android SDK يفتقد مجلد $component.")
                }
                val hasAndroidLicense = File(sdk, "licenses/android-sdk-license").let { it.isFile && it.length() > 0L }
                if (!hasAndroidLicense) missing.add("ملف موافقة Android SDK license غير موجود؛ أكمِل قبول التراخيص ضمن حزمة المحرك.")
                val hasPlatformJar = File(sdk, "platforms").listFiles()?.any { platform ->
                    platform.isDirectory && File(platform, "android.jar").isFile
                } == true
                if (!hasPlatformJar) missing.add("Android SDK لا يحتوي منصة Android مكتملة بملف android.jar.")
                if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile ||
                    !File(sdk, "cmdline-tools/latest/bin/sdkmanager").canExecute()) {
                    missing.add("Android SDK يفتقد أداة sdkmanager القابلة للتنفيذ.")
                }
                val hasBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                    version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                        val file = File(version, tool)
                        file.isFile && file.canExecute()
                    }
                } == true
                if (!hasBuildTools) missing.add("لا توجد أدوات Build Tools كاملة قابلة للتنفيذ (aapt2/aidl/zipalign/apksigner).")
            }

            // Full SHA-256 validation runs before install/probe/build. Avoid hashing
            // multi-gigabyte toolchains during every screen-open readiness check.
            val valid = missing.isEmpty()
            Pair(valid, missing)
        } catch (_: Exception) {
            missing.add("تعذر قراءة بيان محرك البناء أو أن تنسيقه غير صالح.")
            Pair(false, missing)
        }
    }

    /** Install the smoke APK through Android's user-confirmed PackageInstaller flow, then launch it. */
    private fun installAndLaunchSmokeApk(apk: File, expectedPackageName: String, expectedActivityName: String) {
        if (!apk.isFile || apk.length() <= 0L) throw IllegalArgumentException("ملف APK التجريبي غير صالح.")
        if (expectedActivityName.isBlank()) throw IllegalArgumentException("اسم نشاط APK التجريبي غير صالح.")
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            emitBuildEvent("يلزم السماح لـBisho IDE بتثبيت تطبيق الاختبار؛ ستُفتح إعدادات Android لهذا المصدر.")
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            runOnUiThread { startActivity(settingsIntent) }
            var attempts = 0
            while (attempts < 180 && !packageManager.canRequestPackageInstalls()) {
                Thread.sleep(1000)
                attempts++
            }
            if (!packageManager.canRequestPackageInstalls()) {
                throw IllegalStateException("لم يُسمح لـBisho IDE بتثبيت تطبيق الاختبار؛ فعّل السماح بالتثبيت من هذا المصدر.")
            }
        }

        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(expectedPackageName)
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val action = "$packageName.BISHO_ENGINE_INSTALL_STATUS.$sessionId"
        val statusLatch = CountDownLatch(1)
        val statusCode = AtomicInteger(PackageInstaller.STATUS_FAILURE)
        val statusMessage = AtomicReference("")
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val confirmation = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                    }
                    if (confirmation == null) {
                        statusCode.set(PackageInstaller.STATUS_FAILURE)
                        statusMessage.set("لم يُرجع Android شاشة تأكيد تثبيت APK.")
                        statusLatch.countDown()
                    } else {
                        emitBuildEvent("بانتظار موافقتك على تثبيت تطبيق الاختبار في شاشة Android.")
                        runOnUiThread { startActivity(confirmation) }
                    }
                } else {
                    statusCode.set(status)
                    statusMessage.set(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "")
                    statusLatch.countDown()
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            this, sessionId, Intent(action).setPackage(packageName), pendingFlags
        )
        try {
            FileInputStream(apk).use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(callback.intentSender)
            if (!statusLatch.await(180, TimeUnit.SECONDS)) {
                throw IllegalStateException("انتهت مهلة تأكيد تثبيت APK التجريبي.")
            }
            if (statusCode.get() != PackageInstaller.STATUS_SUCCESS) {
                throw IllegalStateException("فشل تثبيت APK التجريبي: " + statusMessage.get())
            }
        } finally {
            session.close()
            try { unregisterReceiver(receiver) } catch (_: Exception) { }
        }

        val activityClass = when {
            expectedActivityName.startsWith(".") -> expectedPackageName + expectedActivityName
            !expectedActivityName.contains(".") -> "$expectedPackageName.$expectedActivityName"
            else -> expectedActivityName
        }
        if (!activityClass.startsWith("$expectedPackageName.")) {
            throw SecurityException("نشاط التشغيل في APK لا يتبع اسم الحزمة الذي تم التحقق منه.")
        }
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setComponent(ComponentName(expectedPackageName, activityClass))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launchLatch = CountDownLatch(1)
        val launchError = AtomicReference<String?>(null)
        runOnUiThread {
            try {
                startActivity(launchIntent)
            } catch (error: Exception) {
                launchError.set(error.message ?: "تعذر تشغيل تطبيق الاختبار.")
            } finally {
                launchLatch.countDown()
            }
        }
        if (!launchLatch.await(15, TimeUnit.SECONDS)) throw IllegalStateException("انتهت مهلة تشغيل تطبيق الاختبار.")
        launchError.get()?.let { throw IllegalStateException(it) }
        // Android 5+ restricts visibility of other apps' processes. On Android 11,
        // runningAppProcesses may omit a foreground smoke-test app even while its
        // Activity is visibly running. Verify installation and launchability through
        // PackageManager, then treat a successful explicit startActivity handoff as
        // the launch check instead of requiring cross-app process visibility.
        val installedApplication = try {
            packageManager.getApplicationInfo(expectedPackageName, 0)
        } catch (_: Exception) {
            throw IllegalStateException("أكد Android تثبيت APK، لكن تعذر العثور على حزمة تطبيق الاختبار.")
        }
        if (!installedApplication.enabled) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار لكنه معطّل في Android.")
        }
        val resolvedLaunch = packageManager.resolveActivity(launchIntent, 0)
        if (resolvedLaunch?.activityInfo?.packageName != expectedPackageName) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار، لكن Android لم يعد يتعرف على نشاط التشغيل.")
        }
        emitBuildEvent("أكد Android تثبيت تطبيق الاختبار وقَبِل طلب تشغيله: $expectedPackageName")
    }

    /** Resolve the immutable PRoot executable extracted by Android from the signed APK.
     * Android 10+ SELinux blocks execve() from writable app_data_file paths even
     * when chmod 0755 succeeds. Native libraries are extracted under /data/app
     * and carry the apk_data_file label that permits execution.
     */
    private fun resolveProotLauncher(engineDirectory: File, manifest: JSONObject): File {
        if (manifest.optString("runtimeLauncher") != "runtime/proot") {
            throw SecurityException("مسار PRoot في بيان المحرك غير مطابق.")
        }
        val archived = resolveInside(engineDirectory, "runtime/proot")
            ?: throw SecurityException("ملف PRoot داخل المحرك غير صالح.")
        if (!archived.isFile || archived.length() <= 0L) {
            throw IllegalStateException("ملف PRoot داخل حزمة المحرك غير موجود.")
        }
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        val executable = File(nativeDirectory, "libproot.so").canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            !executable.isFile || executable.length() <= 0L) {
            throw IllegalStateException(
                "ملف PRoot الأصلي غير مثبت داخل مكتبات APK؛ أعد تثبيت نسخة التطبيق التي تتضمن libproot.so."
            )
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("Android لم يمنح ملف PRoot المضمّن صلاحية التنفيذ من مجلد مكتبات APK.")
        }
        return executable
    }

    /** Verify that the APK-packaged PRoot is executable from Android's native library directory. */
    private fun prepareProotLauncher(launcher: File) {
        val executable = launcher.canonicalFile
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            executable.name != "libproot.so" || !executable.isFile) {
            throw SecurityException("يجب تشغيل PRoot من مجلد مكتبات APK الأصلي، وليس من ملفات المحرك القابلة للكتابة.")
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("ملف PRoot المضمّن في APK غير قابل للتنفيذ؛ تحقق من إعداد استخراج مكتبات APK.")
        }
    }

    /**
     * Alpine minirootfs archives may omit /tmp. PRoot needs a real guest /tmp,
     * while its glue-rootfs and f2fs probe files must live in writable Android
     * app cache. Keep the two temporary locations explicit and separate.
     */
    /**
     * Android extraction can preserve a shell symlink while leaving its target
     * without execute bits on some filesystems. PRoot then reports EACCES for
     * /usr/bin/sh even though /bin/sh exists. Repair the resolved shell and
     * every parent directory explicitly before any guest command is launched.
     */
    private fun ensureRootfsShellExecutable(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")

        fun makeSearchable(relative: String) {
            val path = File(root, relative)
            if (!path.exists() || !path.isDirectory) {
                throw IllegalStateException("مجلد تشغيل shell غير موجود: /$relative")
            }
            val canonical = path.canonicalFile
            if (!canonical.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مجلد تشغيل shell يشير خارج RootFS: /$relative")
            }
            // PRoot resolves /usr/bin/sh through every directory in this chain.
            // Repair search bits on the lexical path as well as on the final target.
            Os.chmod(canonical.absolutePath, 0x1ed) // 0755
            if (!Os.access(canonical.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("مجلد /$relative لا يملك صلاحية العبور والتنفيذ.")
            }
        }

        // Both Alpine's /bin/sh and the /usr/bin/sh path reported by PRoot
        // must be traversable. /usr/bin/sh is commonly a symlink to BusyBox.
        makeSearchable("bin")
        makeSearchable("usr")
        makeSearchable("usr/bin")

        val shellCandidates = listOf(File(root, "bin/sh"), File(root, "usr/bin/sh"))
        val validTargets = shellCandidates.mapNotNull { shell ->
            if (!shell.exists()) return@mapNotNull null
            val target = shell.canonicalFile
            if (!target.path.startsWith(root.path + File.separator) || !target.isFile) {
                throw SecurityException("هدف ${shell.relativeTo(root)} غير صالح أو خارج RootFS.")
            }
            Os.chmod(target.absolutePath, 0x1ed) // 0755
            var parent = target.parentFile
            while (parent != null && parent.canonicalFile != root) {
                if (!parent.isDirectory || !parent.canonicalPath.startsWith(root.path + File.separator)) {
                    throw SecurityException("مجلد أب غير صالح لملف shell.")
                }
                Os.chmod(parent.absolutePath, 0x1ed)
                parent = parent.parentFile
            }
            if (!Os.access(target.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف shell لا يملك صلاحية التنفيذ بعد إصلاح POSIX.")
            }
            target
        }
        if (validTargets.isEmpty()) throw IllegalStateException("لم يتم العثور على /bin/sh أو /usr/bin/sh داخل RootFS.")
        return validTargets.first()
    }

    /** Collect host-side evidence for PRoot EACCES without changing engine files. */
    private fun rootfsExecutionDiagnostics(rootfs: File, prootTmp: File): String {
        val root = rootfs.canonicalFile
        val out = StringBuilder("\n--- PRoot execution diagnostics ---\n")
        fun describe(label: String, file: File) {
            try {
                val stat = Os.stat(file.absolutePath)
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" canonical=").append(file.canonicalPath)
                    .append(" exists=").append(file.exists())
                    .append(" file=").append(file.isFile)
                    .append(" dir=").append(file.isDirectory)
                    .append(" readable=").append(Os.access(file.absolutePath, OsConstants.R_OK))
                    .append(" executable=").append(Os.access(file.absolutePath, OsConstants.X_OK))
                    .append(" mode=").append(Integer.toOctalString(stat.st_mode and 0xFFF))
                    .append(" uid=").append(stat.st_uid).append(" gid=").append(stat.st_gid).append('\n')
            } catch (e: Exception) {
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" ERROR=").append(e.message).append('\n')
            }
        }
        out.append("rootfs=").append(root.absolutePath).append('\n')
        listOf("", "bin", "bin/sh", "usr", "usr/bin", "usr/bin/sh").forEach { rel ->
            describe(if (rel.isEmpty()) "root" else "/$rel", if (rel.isEmpty()) root else File(root, rel))
        }
        for (rel in listOf("bin/sh", "usr/bin/sh")) {
            val file = File(root, rel)
            try {
                out.append("symlink /").append(rel).append(" -> ")
                    .append(Os.readlink(file.absolutePath)).append('\n')
            } catch (_: Exception) {
                out.append("symlink /").append(rel).append(": not-a-link-or-unreadable\n")
            }
        }
        describe("PROOT_TMP_DIR", prootTmp)
        try {
            val mounts = File("/proc/self/mountinfo").readLines()
            val candidates = mounts.filter { line ->
                val mountPoint = line.split(' ').getOrNull(4)?.replace("\\\\040", " ")
                mountPoint != null && (root.path.startsWith(mountPoint) || prootTmp.canonicalPath.startsWith(mountPoint))
            }.sortedByDescending { it.split(' ').getOrNull(4)?.length ?: 0 }.take(4)
            out.append("matching mounts:\n")
            candidates.forEach { out.append(it).append('\n') }
        } catch (e: Exception) {
            out.append("mountinfo ERROR=").append(e.message).append('\n')
        }
        return out.toString().take(9000)
    }

    private fun ensureGuestTmpDirectory(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")
        val directory = File(root, "tmp")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء /tmp داخل نظام Linux.")
        }
        val canonical = directory.canonicalFile
        if (!canonical.path.startsWith(root.path + File.separator) || !canonical.isDirectory) {
            throw SecurityException("مسار /tmp داخل RootFS غير آمن.")
        }
        Os.chmod(canonical.absolutePath, 0x3ff) // 01777: sticky, world-writable temp directory
        if (!canonical.canWrite()) {
            throw IllegalStateException("مجلد /tmp داخل Linux غير قابل للكتابة.")
        }
        return canonical
    }

    private fun ensureProotTmpDirectory(): File {
        val directory = File(cacheDir, "bisho-proot-tmp").canonicalFile
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد الملفات المؤقتة الخاص بـPRoot.")
        }
        if (!directory.isDirectory || !directory.canWrite()) {
            throw IllegalStateException("مجلد الملفات المؤقتة الخاص بـPRoot غير قابل للكتابة.")
        }
        // Verify the host bind-mount source independently before launching PRoot.
        val probe = File.createTempFile(".bisho-proot-host-write-", ".probe", directory)
        try {
            val expected = "bisho-proot-host-ok"
            FileOutputStream(probe, false).use { output ->
                output.write(expected.toByteArray(Charsets.UTF_8))
                output.fd.sync()
            }
            if (probe.readText(Charsets.UTF_8) != expected) {
                throw IllegalStateException("فشل التحقق من قراءة بيانات اختبار مجلد PRoot المؤقت على Android.")
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "فشل اختبار الكتابة والقراءة في مجلد PRoot المؤقت على Android: ${error.message ?: error.javaClass.simpleName}",
                error
            )
        } finally {
            if (probe.exists() && !probe.delete()) probe.deleteOnExit()
        }
        return directory
    }

    private data class GuestNetworkOverlay(val resolver: File, val hosts: File)

    /**
     * Resolve guest repository hosts through Android's active Network and keep
     * the result in app-owned cache files. PRoot bind-mounts these files over
     * /etc/resolv.conf and /etc/hosts, so the installed RootFS is never edited.
     */
    private fun refreshGuestResolver(): GuestNetworkOverlay {
        val connectivity = getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لاختبار تنزيل حزم Flutter.")
        val linkProperties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = linkProperties.dnsServers
            .mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }
            .distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا تعلن خوادم DNS قابلة للاستخدام.")
        }

        val overlayDirectory = File(cacheDir, "bisho-local-build-network").canonicalFile
        if (!overlayDirectory.exists() && !overlayDirectory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات الشبكة المؤقتة للبناء المحلي.")
        }
        val resolver = File(overlayDirectory, "resolv.conf")
        val hosts = File(overlayDirectory, "hosts")
        val resolverContent = dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        }
        FileOutputStream(resolver, false).use { output ->
            output.write(resolverContent.toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }

        // Rebuild hosts from scratch on every run: never retain stale IPs from
        // a previous Wi-Fi/mobile network or append duplicate entries forever.
        val repositories = listOf(
            "pub.dev", "storage.googleapis.com", "services.gradle.org",
            "downloads.gradle.org", "repo.maven.apache.org", "repo1.maven.org",
            "dl.google.com", "maven.google.com", "plugins.gradle.org",
            "plugins-artifacts.gradle.org", "github.com", "objects.githubusercontent.com",
            "raw.githubusercontent.com"
        )
        val hostEntries = StringBuilder("127.0.0.1 localhost\n::1 localhost\n")
        for (host in repositories) {
            try {
                network.getAllByName(host).forEach { address ->
                    hostEntries.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (error: Exception) {
                emitBuildEvent(
                    "تعذر حل اسم المستودع $host عبر DNS الخاص بـAndroid: ${error.message ?: "غير معروف"}",
                    true
                )
            }
        }
        FileOutputStream(hosts, false).use { output ->
            output.write(hostEntries.toString().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        return GuestNetworkOverlay(resolver, hosts)
    }

    /** Provide the id utility in guest PATH when a minimal RootFS omits it. */
    private fun ensureGuestIdHelper(rootfs: File, persistentHome: File) {
        val helperBin = File(persistentHome, "bin")
        if (!helperBin.exists() && !helperBin.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء أدوات مساعدة لبيئة Flutter.")
        }
        val guestId = listOf(File(rootfs, "usr/bin/id"), File(rootfs, "bin/id"))
            .any { it.isFile && it.canExecute() }
        if (guestId) return

        val shim = buildString {
            append("#!/bin/sh\n")
            append("case \"")
            append('$')
            append("1\" in\n")
            append("  -u|-ur) echo 0 ;;\n")
            append("  -g|-gr|-G) echo 0 ;;\n")
            append("  -un|-nu|-gn|-ng) echo root ;;\n")
            append("  *) echo 'uid=0(root) gid=0(root) groups=0(root)' ;;\n")
            append("esac\n")
        }
        val idShim = File(helperBin, "id")
        idShim.writeText(shim)
        if (!idShim.setExecutable(true, false) && !idShim.canExecute()) {
            throw IllegalStateException("تعذر تجهيز بديل id داخل مساحة البناء الخاصة بالتطبيق.")
        }

        // PRoot startup scripts may call id before HOME is mounted into PATH.
        // Supply the missing utility inside this app-owned RootFS without
        // changing any packaged binary or the signed PRoot executable.
        val guestBin = File(rootfs, "usr/bin")
        if (!guestBin.exists() && !guestBin.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز أدوات Linux المساعدة داخل RootFS.")
        }
        val guestShim = File(guestBin, "id")
        guestShim.writeText(shim)
        if (!guestShim.setExecutable(true, false) && !guestShim.canExecute()) {
            throw IllegalStateException("تعذر تفعيل أداة id داخل بيئة Linux.")
        }
    }

    private fun hasDeviceVerification(engineDirectory: File, manifest: File, mode: String): Boolean = try {
        val name = if (mode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
        val record = File(engineDirectory, name)
        if (!record.isFile || !manifest.isFile) false else {
            val verified = JSONObject(record.readText())
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            val artifactPath = verified.optString("artifactPath")
            val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
            artifact != null && artifact.path.startsWith(artifactRoot.path + File.separator) &&
                artifact.isFile && artifact.length() > 0L &&
                verified.optString("abi") == (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown") &&
                verified.optString("mode") == mode &&
                verified.optLong("apkBytes", 0L) == artifact.length() &&
                verified.optBoolean("signatureVerified", false) &&
                verified.optBoolean("zipAligned", false) &&
                verified.optBoolean("badgingVerified", false) &&
                verified.optBoolean("installedAndLaunched", false) &&
                verified.optString("manifestSha256") == sha256File(manifest) &&
                verified.optString("artifactSha256") == sha256File(artifact)
        }
    } catch (_: Exception) { false }

    private fun verifyCriticalFileHashes(engineDirectory: File, json: JSONObject): String? {
        if (json.optString("prootSource") != "termux/proot" || json.optString("prootVersion") != "5.1.107.80") {
            return "مصدر أو إصدار PRoot في بيان المحرك غير مطابق للإصدار المعتمد."
        }
        val hashes = json.optJSONObject("criticalFileSha256")
            ?: return "بيان المحرك يفتقد بصمات SHA-256 للملفات التنفيذية الحرجة."
        val rootfs = json.optString("rootfsDirectory").trimEnd('/')
        val sdk = json.optString("androidSdkDirectory").trimEnd('/')
        val prootCommit = json.optString("prootSourceCommit")
        val prootCommitFile = resolveInside(engineDirectory, "runtime/PROOT_UPSTREAM_COMMIT.txt")
        val prootLicense = resolveInside(engineDirectory, "runtime/PROOT_COPYING")
        val shmemLicense = resolveInside(engineDirectory, "runtime/PROOT_SHMEM_LICENSE")
        if (!prootCommit.matches(Regex("^[a-fA-F0-9]{40}$")) || prootCommitFile == null ||
            !prootCommitFile.isFile || prootCommitFile.readText().trim() != prootCommit ||
            prootLicense == null || !prootLicense.isFile || prootLicense.length() == 0L ||
            shmemLicense == null || !shmemLicense.isFile || shmemLicense.length() == 0L) {
            return "بصمة مصدر PRoot أو أحد ملفات الترخيص غير موجود أو لا يطابق بيان المحرك."
        }
        val flutter = json.optString("flutterExecutable")
        val flutterRoot = flutter.substringBeforeLast("/bin/flutter", "")
        val buildTools = json.optString("androidBuildToolsVersion")
        if (rootfs.isBlank() || sdk.isBlank() || flutterRoot.isBlank() ||
            !buildTools.matches(Regex("^[0-9]+(\\.[0-9]+)*$"))) {
            return "مسارات أو إصدار Build Tools في بيان المحرك غير صالح للتحقق من البصمات."
        }
        val required = listOf(
            json.optString("runtimeLauncher"),
            "runtime/PROOT_UPSTREAM_COMMIT.txt",
            "runtime/PROOT_BUILD_PROVENANCE.txt",
            "$rootfs/bin/sh",
            flutter,
            "$flutterRoot/bin/cache/dart-sdk/bin/dart",
            json.optString("javaExecutable"),
            "$sdk/cmdline-tools/latest/bin/sdkmanager",
            "$sdk/build-tools/$buildTools/aapt2",
            "$sdk/build-tools/$buildTools/aidl",
            "$sdk/build-tools/$buildTools/zipalign",
            "$sdk/build-tools/$buildTools/apksigner"
        ).distinct()
        if (required.size != 12 || hashes.length() != required.size) {
            return "قائمة بصمات المحرك لا تطابق الملفات الحرجة المطلوبة."
        }
        for (relative in required) {
            val expected = hashes.optString(relative)
            if (!expected.matches(Regex("^[a-fA-F0-9]{64}$"))) {
                return "بصمة SHA-256 مفقودة أو غير صالحة للملف: $relative"
            }
            val file = resolveInside(engineDirectory, relative)
                ?: return "مسار ملف حرج غير آمن في بيان المحرك: $relative"
            if (!file.isFile) return "الملف الحرج غير موجود: $relative"
            val actual = sha256File(file)
            if (!actual.equals(expected, ignoreCase = true)) {
                return "فشلت مطابقة SHA-256 للملف الحرج: $relative"
            }
        }
        return null
    }

    private fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun resolveInside(root: File, relativePath: String): File? {
        if (relativePath.isBlank() || relativePath.startsWith('/') || relativePath.contains('\\')) return null
        if (relativePath.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
        return try {
            val canonicalRoot = root.canonicalFile
            val candidate = File(canonicalRoot, relativePath).canonicalFile
            val prefix = canonicalRoot.path + File.separator
            if (candidate.path.startsWith(prefix)) candidate else null
        } catch (_: Exception) {
            null
        }
    }
}
}probe"
            test -s "${'
            CURRENT_STAGE='تهيئة بيئة Flutter وAndroid'
            export HOME=/bisho-home
            export TMPDIR=/tmp
            export PUB_CACHE=/bisho-home/.pub-cache
            export GRADLE_USER_HOME=/bisho-home/.gradle
            export JAVA_HOME='${javaHome}'
            export ANDROID_HOME='${sdkGuest}'
            export ANDROID_SDK_ROOT='${sdkGuest}'
            export FLUTTER_SUPPRESS_ANALYTICS=true
            export CI=true
            export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'
            export PATH='/bisho-home/bin:${flutterBin}:${javaBin}:${sdkGuest}/cmdline-tools/latest/bin:${sdkGuest}/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
            test -x '${flutterGuest}'
            test -x '${javaGuest}'
            # Fail early if the RootFS id helper is missing or returns an empty UID.
            command -v id >/dev/null 2>&1 || { echo 'Required Linux utility id is unavailable in guest PATH.' >&2; exit 69; }
            GUEST_UID="${'$'}(id -u)"
            case "${'$'}GUEST_UID" in ''|*[!0-9]*) echo "Invalid UID from guest id: ${'$'}GUEST_UID" >&2; exit 69 ;; esac
            test "${'$'}GUEST_UID" = "0" || { echo "PRoot guest UID is not root: ${'$'}GUEST_UID" >&2; exit 69; }
            test -s '${sdkGuest}/licenses/android-sdk-license'
            test -d '${sdkGuest}/platforms'
            test -d '${sdkGuest}/build-tools'
            TOOLS=
            for candidate in ${'$'}(printf '%s\n' '${sdkGuest}'/build-tools/* | sort -Vr); do
              if [ -x "${'$'}candidate/aapt2" ] && [ -x "${'$'}candidate/aidl" ] && [ -x "${'$'}candidate/zipalign" ] && [ -x "${'$'}candidate/split-select" ] && [ -x "${'$'}candidate/apksigner" ]; then TOOLS="${'$'}candidate"; break; fi
            done
            test -n "${'$'}TOOLS"
            mkdir -p /bisho-home/.gradle
            touch /bisho-home/.gradle/gradle.properties
            if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties; then
              sed -i "s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=${'$'}TOOLS/aapt2|" /bisho-home/.gradle/gradle.properties
            else
              printf 'android.aapt2FromMavenOverride=%s\n' "${'$'}TOOLS/aapt2" >> /bisho-home/.gradle/gradle.properties
            fi
            CURRENT_STAGE='اختبار إصدار Flutter'
            echo 'BISHO_STAGE: اختبار إصدار Flutter'
            '${flutterGuest}' --version
            CURRENT_STAGE='اختبار إصدار Java'
            echo 'BISHO_STAGE: اختبار إصدار Java'
            '${javaGuest}' -version
            CURRENT_STAGE='اختبار Android SDK Manager'
            echo 'BISHO_STAGE: اختبار Android SDK Manager'
            '${sdkGuest}/cmdline-tools/latest/bin/sdkmanager' --version
            sed -i '/^org.gradle.daemon=/d; /^kotlin.compiler.execution.strategy=/d; /^org.gradle.workers.max=/d; /^org.gradle.parallel=/d' /bisho-home/.gradle/gradle.properties
            printf 'org.gradle.daemon=false\nkotlin.compiler.execution.strategy=in-process\norg.gradle.workers.max=2\norg.gradle.parallel=false\n' >> /bisho-home/.gradle/gradle.properties
            CURRENT_STAGE='تنزيل وتجهيز ملفات Flutter Android'
            echo 'BISHO_STAGE: تنزيل وتجهيز ملفات Flutter Android'
            '${flutterGuest}' precache --android
            CURRENT_STAGE='إنشاء مشروع Flutter تجريبي'
            echo 'BISHO_STAGE: إنشاء مشروع Flutter تجريبي'
            '${flutterGuest}' create --org com.bisho.engine --platforms=android --project-name bisho_engine_smoke --no-pub /bisho-engine-smoke/project
            cd /bisho-engine-smoke/project
            # The generated template adds cupertino_icons/flutter_lints from pub.dev.
            # Remove unused template dependencies, but resolve Flutter SDK pinned
            # packages online: a fresh engine has no guaranteed PUB_CACHE, and
            # offline mode fails even for the required vector_math package.
            sed -i '/^[[:space:]]*cupertino_icons:/d' pubspec.yaml
            awk '/^dev_dependencies:/ { skip=1; next } skip && /^[^[:space:]#]/ { skip=0 } !skip { print }' pubspec.yaml > pubspec.yaml.smoke
            mv pubspec.yaml.smoke pubspec.yaml
            CURRENT_STAGE='حل اعتمادات مشروع الاختبار'
            echo 'BISHO_STAGE: حل اعتمادات مشروع الاختبار'
            '${flutterGuest}' pub get
            # Gradle distributions are downloaded over mobile networks. Retry only
            # transient transport failures; never hide compilation or configuration errors.
            CURRENT_STAGE='بناء APK Debug عبر Gradle'
            echo 'BISHO_STAGE: بناء APK Debug عبر Gradle'
            BUILD_ATTEMPT=1
            BUILD_OK=0
            while [ "${'$'}BUILD_ATTEMPT" -le 4 ]; do
              if '${flutterGuest}' build apk --debug --target-platform android-arm64 > /bisho-home/gradle-build.log 2>&1; then
                cat /bisho-home/gradle-build.log
                BUILD_OK=1
                break
              else
                BUILD_STATUS=${'$'}?
              fi
              cat /bisho-home/gradle-build.log
              if ! grep -Eqi 'Connection reset|SocketException|Read timed out|Connect timed out|UnknownHostException|Could not (GET|HEAD)|timed out waiting for.*(download|connection)|network is unreachable' /bisho-home/gradle-build.log; then
                exit "${'$'}BUILD_STATUS"
              fi
              if [ "${'$'}BUILD_ATTEMPT" -ge 4 ]; then
                echo 'Gradle download failed after four attempts; check the network and retry the local test.' >&2
                exit "${'$'}BUILD_STATUS"
              fi
              WAIT_SECONDS=${'$'}((BUILD_ATTEMPT * 15))
              echo "Transient Gradle network failure; retrying in ${'$'}WAIT_SECONDS seconds (attempt ${'$'}((BUILD_ATTEMPT + 1))/4)." >&2
              sleep "${'$'}WAIT_SECONDS"
              BUILD_ATTEMPT=${'$'}((BUILD_ATTEMPT + 1))
            done
            test "${'$'}BUILD_OK" = "1"
            CURRENT_STAGE='التحقق من ملف APK'
            echo 'BISHO_STAGE: التحقق من ملف APK'
            APK=build/app/outputs/flutter-apk/app-debug.apk
            test -s "${'$'}APK"
            "${'$'}TOOLS/apksigner" verify --verbose "${'$'}APK"
            "${'$'}TOOLS/zipalign" -c -v 4 "${'$'}APK"
            BADGING="${'$'}("${'$'}TOOLS/aapt2" dump badging "${'$'}APK")"
            printf '%s\n' "${'$'}BADGING" > /bisho-home/aapt-badging.txt
            printf '%s\n' "${'$'}BADGING" | grep -q '^package:'
        """.trimIndent()
        prepareProotLauncher(launcher)
        val prootTmpDirectory = ensureProotTmpDirectory()
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
            "-b", "${prootTmpDirectory.absolutePath}:/tmp",
            "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
            "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
            "-b", "${smokeRoot.absolutePath}:/bisho-engine-smoke",
            "-b", "${persistentHome.absolutePath}:/bisho-home",
            "/bin/sh", "-c", script
        )
        for (hostPath in listOf("/dev", "/proc")) {
            if (File(hostPath).exists()) command.addAll(4, listOf("-b", hostPath))
        }
        val log = File(cacheDir, "bisho-engine-probe-${System.currentTimeMillis()}.log")
        return try {
            emitBuildEvent("بدأ اختبار البناء الحقيقي: إنشاء مشروع Flutter تجريبي داخل المحرك...")
            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = process
            val outputThread = Thread {
                try {
                    FileOutputStream(log).use { sink ->
                        process.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                sink.write((line + "\n").toByteArray(Charsets.UTF_8))
                                sink.flush()
                                emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                            }
                        }
                    }
                } catch (error: Exception) {
                    emitBuildEvent("تعذر قراءة سجل اختبار المحرك: ${error.message ?: "خطأ إدخال/إخراج"}", true)
                }
            }.apply { name = "bisho-engine-smoke-output"; isDaemon = true; start() }
            val completed = waitForProcessWithTimeout(process, 60, TimeUnit.MINUTES)
            if (!completed) process.destroyForcibly()
            outputThread.join(10000)
            if (!completed) {
                mapOf("success" to false, "message" to "انتهت مهلة اختبار بناء Debug التجريبي بعد 60 دقيقة. راجع السجل.", "log" to readProbeLog(log))
            } else if (process.exitValue() != 0) {
                val probeOutput = readProbeLog(log)
                val failedStage = Regex("(?m)^BISHO_STAGE_FAILURE: (.+)$")
                    .find(probeOutput)?.groupValues?.get(1)?.trim()
                val failureSummary = if (!failedStage.isNullOrBlank()) {
                    "فشل اختبار PRoot في المرحلة: $failedStage."
                } else {
                    "فشل بناء Flutter Debug التجريبي داخل PRoot (رمز ${process.exitValue()})."
                }
                val diagnostics = rootfsExecutionDiagnostics(rootfs, prootTmpDirectory)
                mapOf("success" to false, "message" to ("$failureSummary لم يتم اعتماد المحرك." + diagnostics),
                    "log" to (probeOutput + diagnostics))
            } else {
                val apk = File(projectHost, "build/app/outputs/flutter-apk/app-debug.apk")
                if (!apk.isFile || apk.length() < 64L * 1024L) {
                    throw IllegalStateException("اكتمل أمر Flutter دون APK تجريبي صالح بالحجم المتوقع.")
                }
                val badgingFile = File(persistentHome, "aapt-badging.txt")
                if (!badgingFile.isFile) throw IllegalStateException("لم يُحفظ ناتج aapt2 dump badging.")
                val badging = badgingFile.readText()
                val packageName = Regex("(?m)^package: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("تعذر استخراج اسم الحزمة من aapt2 dump badging.")
                val launchableActivity = Regex("(?m)^launchable-activity: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("APK لا يحتوي نشاطًا قابلًا للتشغيل وفق aapt2 dump badging.")
                installAndLaunchSmokeApk(apk, packageName, launchableActivity)
                if (!artifactRoot.exists() && !artifactRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة حفظ APK التجريبي.")
                val retained = File(artifactRoot, "bisho-debug-engine-smoke-${System.currentTimeMillis()}.apk")
                val temp = File(artifactRoot, "${retained.name}.pending")
                FileInputStream(apk).use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
                if (temp.length() != apk.length() || !temp.renameTo(retained)) {
                    temp.delete()
                    throw IllegalStateException("تعذر حفظ APK اختبار المحرك داخل مساحة التطبيق.")
                }
                val proofName = "local-build-debug-verification.json"
                val proof = File(engineDirectory, proofName)
                val proofTemp = File(engineDirectory, "$proofName.tmp")
                proofTemp.writeText(
                    JSONObject()
                        .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                        .put("mode", "debug")
                        .put("verifiedAt", System.currentTimeMillis())
                        .put("apkBytes", retained.length())
                        .put("artifactPath", retained.absolutePath)
                        .put("artifactSha256", sha256File(retained))
                        .put("manifestSha256", sha256File(manifest))
                        .put("flutterExecutable", json.optString("flutterExecutable"))
                        .put("signatureVerified", true)
                        .put("zipAligned", true)
                        .put("badgingVerified", true)
                        .put("installedAndLaunched", true)
                        .put("engineSmokeBuild", true)
                        .toString()
                )
                if (proof.exists() && !proof.delete()) throw IllegalStateException("تعذر تحديث إثبات اختبار المحرك.")
                if (!proofTemp.renameTo(proof)) throw IllegalStateException("تعذر اعتماد إثبات اختبار المحرك.")
                artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-debug-") && it.name.endsWith(".apk") }
                    ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
                mapOf(
                    "success" to true,
                    "activated" to true,
                    "debugBuildSupported" to true,
                    "releaseAotSupported" to json.optBoolean("releaseAotSupported", false),
                    "artifactBytes" to retained.length(),
                    "artifactSha256" to sha256File(retained),
                    "message" to "نجح بناء Flutter Android ARM64 Debug داخل PRoot، واجتاز التوقيع ومحاذاة ZIP وaapt2 badging، ثم ثُبّت تطبيق الاختبار وشُغّل على الهاتف. لم يتم اعتماد Release.",
                    "log" to readProbeLog(log)
                )
            }
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر تنفيذ اختبار البناء التجريبي."), "log" to readProbeLog(log))
        } finally {
            activeBuildProcess = null
            if (smokeRoot.exists()) smokeRoot.deleteRecursively()
            if (log.exists()) log.delete()
        }
    }

    /** Timeout polling compatible with the app's minSdk; Process.waitFor(timeout) is newer. */
    private fun waitForProcessWithTimeout(process: Process, timeout: Long, unit: TimeUnit): Boolean {
        val deadline = System.nanoTime() + unit.toNanos(timeout)
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                Thread.sleep(250)
            }
        }
    }

    private fun readProbeLog(log: File): String = try {
        if (log.isFile) log.readText().takeLast(16000) else ""
    } catch (_: Exception) { "" }

    /**
     * Repairs only app-owned, reproducible state. Never deletes projects, the active
     * engine, its previous known-good copy, or user-selected archives.
     */
    private fun repairSafeLocalBuildState(): Long {
        var freedBytes = 0L
        val cache = cacheDir
        cache.listFiles()?.filter { it.isFile && (
            it.name.startsWith("bisho-engine-probe-") ||
            it.name.startsWith("bisho-build-") ||
            it.name.endsWith(".pending")
        ) }?.forEach { file ->
            val length = file.length()
            if (file.delete()) freedBytes += length
        }

        // A staging directory is never an installed engine. It is safe to discard
        // only when no install is currently running (all native work is serialized).
        val staleStaging = File(filesDir, "bisho-local-build-engine.installing")
        if (staleStaging.exists()) {
            val length = staleStaging.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            if (staleStaging.deleteRecursively()) freedBytes += length
        }

        // Keep APKs referenced by valid proof records; remove only abandoned .pending
        // copies and unreferenced old smoke APKs created by this app.
        val engine = File(filesDir, "bisho-local-build-engine")
        val artifacts = File(filesDir, "bisho-local-build-artifacts")
        val protected = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protected.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val ownedSmokeArtifact = file.name.startsWith("bisho-debug-") && file.name.endsWith(".apk")
            val abandonedTemp = file.name.endsWith(".pending")
            if ((abandonedTemp || ownedSmokeArtifact) && file.canonicalPath !in protected) {
                val length = file.length()
                if (file.delete()) freedBytes += length
            }
        }
        return freedBytes
    }

    /**
     * Removes only regenerable, app-owned build data. The installed toolchain,
     * RootFS, rollback copies, signing material and verified proof APKs are never touched.
     */
    private fun cleanLocalBuildStorage(): Map<String, Any> {
        if (activeBuildProcess?.isAlive == true) {
            throw IllegalStateException("لا يمكن تنظيف ملفات البناء أثناء تشغيل Gradle؛ انتظر انتهاء البناء أولاً.")
        }
        var freedBytes = 0L
        var removedItems = 0
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val home = File(filesRoot, "bisho-local-build-home").canonicalFile
        if (!home.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ذاكرة البناء لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }

        fun removeOwned(target: File, ownerRoot: File): Boolean {
            val root = ownerRoot.canonicalFile
            val candidate = target.canonicalFile
            if (!candidate.path.startsWith(root.path + File.separator)) {
                throw SecurityException("رفض حذف مسار لا يقع داخل مساحة Bisho IDE المؤقتة.")
            }
            if (!candidate.exists()) return true
            val bytes = storageBytes(candidate)
            val deleted = if (candidate.isDirectory) candidate.deleteRecursively() else candidate.delete()
            if (deleted) {
                freedBytes += bytes
                removedItems++
            }
            return deleted
        }

        // All staged project copies are disposable snapshots. Original SAF projects
        // live outside filesDir and are never traversed or deleted here.
        removeOwned(File(filesRoot, "bisho-local-builds"), filesRoot)

        // Gradle and Pub data are reproducible downloads. Keep gradle.properties and
        // the small Bisho helper scripts so the next build can recreate its caches.
        val regenerableHomePaths = listOf(
            ".gradle/caches",
            ".gradle/daemon",
            ".gradle/native",
            ".gradle/kotlin",
            ".gradle/workers",
            ".gradle/notifications",
            ".gradle/wrapper/dists",
            ".pub-cache"
        )
        for (relative in regenerableHomePaths) {
            removeOwned(File(home, relative), home)
        }

        // PRoot scratch and the generated DNS overlay are recreated on demand.
        for (name in listOf("bisho-proot-tmp", "bisho-local-build-network")) {
            removeOwned(File(cacheRoot, name), cacheRoot)
        }
        cacheRoot.listFiles()?.filter {
            it.isFile && (it.name.startsWith("bisho-engine-probe-") ||
                it.name.startsWith("bisho-build-") || it.name.endsWith(".pending"))
        }?.forEach { removeOwned(it, cacheRoot) }

        // Keep every APK referenced by a valid Debug/Release proof record.
        val engine = File(filesRoot, "bisho-local-build-engine")
        val artifacts = File(filesRoot, "bisho-local-build-artifacts").canonicalFile
        if (!artifacts.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ملفات APK لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }
        val protectedArtifacts = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile && proof.length() <= 256L * 1024L) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protectedArtifacts.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val generatedArtifact = file.name.endsWith(".apk", true) ||
                file.name.endsWith(".pending") || file.name.endsWith(".tmp")
            if (generatedArtifact && file.canonicalPath !in protectedArtifacts) {
                removeOwned(file, artifacts)
            }
        }

        return mapOf(
            "success" to true,
            "freedBytes" to freedBytes,
            "removedItems" to removedItems,
            "message" to "تم تنظيف مخلفات البناء القابلة لإعادة الإنشاء. بقي المحرك وملفات إثباته سليمة."
        )
    }

    /** Restore executable mode bits on known toolchain entry points without changing file contents. */
    private fun repairKnownExecutablePermissions(engineDirectory: File, manifest: JSONObject): List<String> {
        val repaired = mutableListOf<String>()
        val relativePaths = mutableListOf(
            manifest.optString("flutterExecutable"),
            manifest.optString("javaExecutable"),
            manifest.optString("rootfsDirectory").trimEnd('/') + "/bin/sh",
            manifest.optString("androidSdkDirectory").trimEnd('/') + "/cmdline-tools/latest/bin/sdkmanager"
        )
        val sdk = manifest.optString("androidSdkDirectory").trimEnd('/')
        val buildTools = File(engineDirectory, sdk.removePrefix(engineDirectory.absolutePath).trimStart('/') + "/build-tools")
        buildTools.listFiles()?.filter { it.isDirectory }?.forEach { version ->
            for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                relativePaths.add(version.resolve(tool).relativeTo(engineDirectory).invariantSeparatorsPath)
            }
        }
        for (relative in relativePaths.filter { it.isNotBlank() }) {
            val file = resolveInside(engineDirectory, relative) ?: continue
            if (file.isFile && !file.canExecute()) {
                if (file.setExecutable(true, false) || file.canExecute()) repaired.add(relative)
            }
        }
        return repaired
    }

    private fun storageBytes(target: File): Long {
        if (!target.exists()) return 0L
        if (target.isFile) return target.length()
        var total = 0L
        target.walkTopDown().forEach { item ->
            if (item.isFile) total += item.length()
        }
        return total
    }

    /**
     * Read-only storage accounting. Keep active, previous and installing engine
     * trees separate so a retained rollback copy is visible.
     */
    private fun inspectStorageBreakdown(): List<Map<String, Any>> {
        val engine = File(filesDir, "bisho-local-build-engine")
        val rootfs = File(engine, "rootfs/alpine-aarch64")
        val engineBytes = storageBytes(engine)
        val rootfsBytes = storageBytes(rootfs)
        val known = setOf(
            "bisho-local-build-engine",
            "bisho-local-build-engine.previous",
            "bisho-local-build-engine.installing",
            "bisho-local-build-engine.failed",
            "bisho-local-build-home",
            "bisho-local-builds",
            "bisho-local-build-artifacts",
            "bisho-engine-downloads"
        )
        val otherBytes = filesDir.listFiles().orEmpty()
            .filter { it.name !in known }
            .sumOf { storageBytes(it) }
        return listOf(
            mapOf("label" to "Alpine RootFS", "bytes" to rootfsBytes),
            mapOf("label" to "أدوات Flutter وJava وAndroid SDK", "bytes" to (engineBytes - rootfsBytes).coerceAtLeast(0L)),
            mapOf("label" to "نسخة المحرك الاحتياطية", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.previous"))),
            mapOf("label" to "ملفات تثبيت المحرك المؤقتة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.installing"))),
            mapOf("label" to "نسخة المحرك الفاشلة المحفوظة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.failed"))),
            mapOf("label" to "ذاكرة Gradle وPub", "bytes" to storageBytes(File(filesDir, "bisho-local-build-home"))),
            mapOf("label" to "مشاريع البناء المرحلية", "bytes" to storageBytes(File(filesDir, "bisho-local-builds"))),
            mapOf("label" to "ملفات APK الناتجة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-artifacts"))),
            mapOf("label" to "تنزيلات المحرك", "bytes" to storageBytes(File(filesDir, "bisho-engine-downloads"))),
            mapOf("label" to "ملفات التطبيق الأخرى", "bytes" to otherBytes),
            mapOf("label" to "الملفات المؤقتة", "bytes" to storageBytes(cacheDir))
        )
    }

    private fun inspectLocalBuildEnvironment(): Map<String, Any> {
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        val freedBySafeRepair = repairSafeLocalBuildState()
        val storage = StatFs(filesDir.absolutePath).availableBytes
        val missing = mutableListOf<String>()

        val engineDirectory = File(filesDir, "bisho-local-build-engine")
        val manifest = File(engineDirectory, "engine-manifest.json")
        val engineJson = try { if (manifest.isFile) JSONObject(manifest.readText()) else null } catch (_: Exception) { null }
        val repairedExecutables = if (engineJson != null) repairKnownExecutablePermissions(engineDirectory, engineJson) else emptyList()
        val engineCheck = inspectToolchainManifest(engineDirectory, manifest, abi)
        val engineInstalled = engineCheck.first
        val requiredForCurrentState = if (engineInstalled) minimumBuildStorageBytes else engineInstallStorageBytes
        // Hardware compatibility is independent from temporary free-space readiness.
        // Low storage must not mislabel a supported ARM64 Android device as unsupported.
        val deviceSupported = abi == "arm64-v8a" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val storageReady = storage >= requiredForCurrentState

        if (abi != "arm64-v8a") {
            missing.add("المعمارية الحالية ($abi) غير مدعومة؛ المطلوب arm64-v8a.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            missing.add("يتطلب محرك البناء Android 10 أو أحدث.")
        }
        if (!storageReady) {
            missing.add(if (engineInstalled)
                "المساحة الحرة أقل من 2.5 GB؛ المشاريع الكبيرة قد تحتاج مساحة إضافية أثناء البناء."
            else "يلزم توفر حجم الحزمة الفعلية إضافة إلى 1 GB احتياطي؛ لا يوجد شرط ثابت قدره 20 GB.")
        }
        missing.addAll(engineCheck.second)

        fun verificationFailure(fileName: String, expectedMode: String): String? = try {
            val record = File(engineDirectory, fileName)
            if (!record.isFile || record.length() <= 0L) {
                "سجل إثبات $expectedMode غير موجود: $fileName"
            } else if (!manifest.isFile) {
                "بيان المحرك غير موجود أثناء فحص إثبات $expectedMode."
            } else {
                val verified = JSONObject(record.readText())
                val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
                val artifactPath = verified.optString("artifactPath")
                val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
                when {
                    artifact == null -> "سجل إثبات $expectedMode لا يحتوي مسار APK."
                    !artifact.path.startsWith(artifactRoot.path + File.separator) ->
                        "مسار APK المثبت في سجل إثبات $expectedMode خارج مساحة ملفات التطبيق."
                    !artifact.isFile || artifact.length() <= 0L ->
                        "ملف APK الذي يشير إليه سجل إثبات $expectedMode غير موجود أو فارغ."
                    verified.optString("abi") != abi ->
                        "معمارية سجل إثبات $expectedMode لا تطابق الجهاز الحالي."
                    verified.optString("mode") != expectedMode ->
                        "وضع البناء في سجل الإثبات لا يطابق $expectedMode."
                    verified.optLong("apkBytes", 0L) != artifact.length() ->
                        "حجم APK لا يطابق سجل إثبات $expectedMode."
                    !verified.optBoolean("signatureVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح التوقيع."
                    !verified.optBoolean("zipAligned", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح محاذاة ZIP."
                    !verified.optBoolean("badgingVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح aapt2 badging."
                    !verified.optBoolean("installedAndLaunched", false) ->
                        "سجل إثبات $expectedMode لا يؤكد تثبيت APK وتشغيله."
                    verified.optString("manifestSha256") != sha256File(manifest) ->
                        "تغير بيان المحرك بعد اختبار $expectedMode؛ أعد الاختبار للتحقق من النسخة الحالية."
                    !verified.optString("artifactSha256").matches(Regex("^[a-fA-F0-9]{64}$")) ->
                        "بصمة APK في سجل إثبات $expectedMode غير صالحة."
                    !verified.optString("artifactSha256").equals(sha256File(artifact), ignoreCase = true) ->
                        "تغيرت بايتات APK المحفوظة بعد اختبار $expectedMode؛ يلزم إعادة الاختبار."
                    else -> null
                }
            }
        } catch (error: Exception) {
            "تعذر قراءة سجل إثبات $expectedMode: ${error.message ?: "خطأ غير معروف"}"
        }
        // Keep Debug proof independent from Release/AOT proof and storage capacity.
        val releaseProofPresent = verificationFailure("local-build-verification.json", "release") == null
        val debugVerificationFailure = verificationFailure("local-build-debug-verification.json", "debug")
        val debugProofPresent = debugVerificationFailure == null
        val releaseBuildVerified = releaseProofPresent
        val runtimeVerified = releaseBuildVerified
        val debugBuildVerified = debugProofPresent
        val canBuildLocally = deviceSupported && storageReady && engineInstalled && debugBuildVerified
        val message = when {
            !deviceSupported ->
                "هذا الجهاز لا يحقق متطلبات بيئة البناء المحلية: ${missing.joinToString(" ")}"
            !engineInstalled ->
                "الجهاز يحقق متطلبات العتاد الأولية، لكن بيئة Flutter/JDK/Android SDK غير مكتملة داخل التطبيق. ${missing.joinToString(" ")}"
            !debugBuildVerified ->
                "لم يعتمد اختبار Debug لهذا المحرك. السبب المحدد: ${debugVerificationFailure ?: "سجل الإثبات غير صالح."}"
            !storageReady ->
                "المحرك مثبت واختبار Flutter Debug معتمد بنجاح، لكن البناء المحلي متوقف مؤقتاً لحماية التخزين. المتاح ${"%.2f".format(storage / (1024.0 * 1024.0 * 1024.0))} GB والمطلوب ${"%.2f".format(requiredForCurrentState / (1024.0 * 1024.0 * 1024.0))} GB."
            !releaseBuildVerified ->
                "المحرك جاهز لبناء Debug المحلي. لم يتم اعتماد Release/AOT، وهو وضع منفصل غير مطلوب لبناء Debug."
            else -> "اجتاز المحرك اختباري Debug وRelease وإثبات APK على هذا الجهاز."
        }

        return mapOf(
            "deviceAbi" to abi,
            "androidVersion" to Build.VERSION.SDK_INT,
            "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
            "requiredStorageBytes" to requiredForCurrentState,
            "storageBreakdown" to inspectStorageBreakdown(),
            "automaticallyFreedBytes" to freedBySafeRepair,
            "automaticallyRepairedPermissions" to repairedExecutables,
            "engineInstallStorageBytes" to minimumBuildStorageBytes,
            "deviceSupported" to deviceSupported,
            "storageReady" to storageReady,
            "engineInstalled" to engineInstalled,
            "engineActivated" to canBuildLocally,
            "debugEngineActivated" to (deviceSupported && engineInstalled && debugBuildVerified),
            "debugVerificationFailure" to (debugVerificationFailure ?: ""),
            "alpineRootfsInstalled" to File(engineDirectory, "rootfs/alpine-aarch64/etc/alpine-release").let { it.isFile && it.readText().trim().startsWith("3.24.4") },
            "runtimeVerified" to runtimeVerified,
            "debugBuildVerified" to debugBuildVerified,
            "releaseBuildVerified" to releaseBuildVerified,
            "canBuildLocally" to canBuildLocally,
            "missingRequirements" to missing,
            "message" to message
        )
    }

    /**
     * Validate the layout of a future toolchain bundle. This does not
     * claim that Linux executables can run on Android; runtime execution and a
     * successful local APK build still require a separate device-side probe.
     */
    private fun inspectToolchainManifest(
        engineDirectory: File,
        manifest: File,
        deviceAbi: String
    ): Pair<Boolean, List<String>> {
        val missing = mutableListOf<String>()
        if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
            missing.add("لم يتم تثبيت بيان محرك بناء صالح أو تجاوز حجمه الحد الآمن.")
            return Pair(false, missing)
        }

        return try {
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1) {
                missing.add("إصدار بيان محرك البناء غير مدعوم.")
            }
            if (json.optString("abi") != deviceAbi) {
                missing.add("حزمة محرك البناء لا تطابق معمارية الهاتف.")
            }
            if (!json.optBoolean("debugBuildSupported", false)) {
                missing.add("الحزمة لم تجتز اختبار بناء Flutter Debug حقيقي عند تجهيزها؛ أعد تجهيزها باستخدام validate_and_pack.sh.")
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                missing.add("بيان المحرك لا يفرض اختبار PRoot وبناء APK على الهاتف قبل التفعيل.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                missing.add("حقل releaseAotSupported في بيان المحرك يجب أن يكون true أو false.")
            }

            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
            val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
            val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))

            if (rootfs != null && rootfs.isDirectory) {
                val prefix = rootfs.canonicalPath + File.separator
                for ((label, candidate) in listOf("Flutter" to flutter, "Java" to java, "Android SDK" to sdk)) {
                    if (candidate != null && !candidate.canonicalPath.startsWith(prefix)) {
                        missing.add("مسار $label يجب أن يكون داخل نظام Linux الجذري.")
                    }
                }
            }

            if (launcher == null || !launcher.isFile || !launcher.canExecute()) {
                missing.add("مشغل بيئة Linux المدمجة غير موجود أو غير قابل للتنفيذ.")
            }
            if (rootfs == null || !rootfs.isDirectory) {
                missing.add("نظام ملفات Linux الجذري غير مثبت.")
            } else if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                missing.add("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            if (flutter == null || !flutter.isFile || !flutter.canExecute()) {
                missing.add("ملف Flutter التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (java == null || !java.isFile || !java.canExecute()) {
                missing.add("ملف Java التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (sdk == null || !sdk.isDirectory) {
                missing.add("مجلد Android SDK غير موجود.")
            } else {
                for (component in listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin")) {
                    if (!File(sdk, component).isDirectory) missing.add("Android SDK يفتقد مجلد $component.")
                }
                val hasAndroidLicense = File(sdk, "licenses/android-sdk-license").let { it.isFile && it.length() > 0L }
                if (!hasAndroidLicense) missing.add("ملف موافقة Android SDK license غير موجود؛ أكمِل قبول التراخيص ضمن حزمة المحرك.")
                val hasPlatformJar = File(sdk, "platforms").listFiles()?.any { platform ->
                    platform.isDirectory && File(platform, "android.jar").isFile
                } == true
                if (!hasPlatformJar) missing.add("Android SDK لا يحتوي منصة Android مكتملة بملف android.jar.")
                if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile ||
                    !File(sdk, "cmdline-tools/latest/bin/sdkmanager").canExecute()) {
                    missing.add("Android SDK يفتقد أداة sdkmanager القابلة للتنفيذ.")
                }
                val hasBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                    version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                        val file = File(version, tool)
                        file.isFile && file.canExecute()
                    }
                } == true
                if (!hasBuildTools) missing.add("لا توجد أدوات Build Tools كاملة قابلة للتنفيذ (aapt2/aidl/zipalign/apksigner).")
            }

            // Full SHA-256 validation runs before install/probe/build. Avoid hashing
            // multi-gigabyte toolchains during every screen-open readiness check.
            val valid = missing.isEmpty()
            Pair(valid, missing)
        } catch (_: Exception) {
            missing.add("تعذر قراءة بيان محرك البناء أو أن تنسيقه غير صالح.")
            Pair(false, missing)
        }
    }

    /** Install the smoke APK through Android's user-confirmed PackageInstaller flow, then launch it. */
    private fun installAndLaunchSmokeApk(apk: File, expectedPackageName: String, expectedActivityName: String) {
        if (!apk.isFile || apk.length() <= 0L) throw IllegalArgumentException("ملف APK التجريبي غير صالح.")
        if (expectedActivityName.isBlank()) throw IllegalArgumentException("اسم نشاط APK التجريبي غير صالح.")
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            emitBuildEvent("يلزم السماح لـBisho IDE بتثبيت تطبيق الاختبار؛ ستُفتح إعدادات Android لهذا المصدر.")
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            runOnUiThread { startActivity(settingsIntent) }
            var attempts = 0
            while (attempts < 180 && !packageManager.canRequestPackageInstalls()) {
                Thread.sleep(1000)
                attempts++
            }
            if (!packageManager.canRequestPackageInstalls()) {
                throw IllegalStateException("لم يُسمح لـBisho IDE بتثبيت تطبيق الاختبار؛ فعّل السماح بالتثبيت من هذا المصدر.")
            }
        }

        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(expectedPackageName)
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val action = "$packageName.BISHO_ENGINE_INSTALL_STATUS.$sessionId"
        val statusLatch = CountDownLatch(1)
        val statusCode = AtomicInteger(PackageInstaller.STATUS_FAILURE)
        val statusMessage = AtomicReference("")
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val confirmation = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                    }
                    if (confirmation == null) {
                        statusCode.set(PackageInstaller.STATUS_FAILURE)
                        statusMessage.set("لم يُرجع Android شاشة تأكيد تثبيت APK.")
                        statusLatch.countDown()
                    } else {
                        emitBuildEvent("بانتظار موافقتك على تثبيت تطبيق الاختبار في شاشة Android.")
                        runOnUiThread { startActivity(confirmation) }
                    }
                } else {
                    statusCode.set(status)
                    statusMessage.set(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "")
                    statusLatch.countDown()
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            this, sessionId, Intent(action).setPackage(packageName), pendingFlags
        )
        try {
            FileInputStream(apk).use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(callback.intentSender)
            if (!statusLatch.await(180, TimeUnit.SECONDS)) {
                throw IllegalStateException("انتهت مهلة تأكيد تثبيت APK التجريبي.")
            }
            if (statusCode.get() != PackageInstaller.STATUS_SUCCESS) {
                throw IllegalStateException("فشل تثبيت APK التجريبي: " + statusMessage.get())
            }
        } finally {
            session.close()
            try { unregisterReceiver(receiver) } catch (_: Exception) { }
        }

        val activityClass = when {
            expectedActivityName.startsWith(".") -> expectedPackageName + expectedActivityName
            !expectedActivityName.contains(".") -> "$expectedPackageName.$expectedActivityName"
            else -> expectedActivityName
        }
        if (!activityClass.startsWith("$expectedPackageName.")) {
            throw SecurityException("نشاط التشغيل في APK لا يتبع اسم الحزمة الذي تم التحقق منه.")
        }
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setComponent(ComponentName(expectedPackageName, activityClass))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launchLatch = CountDownLatch(1)
        val launchError = AtomicReference<String?>(null)
        runOnUiThread {
            try {
                startActivity(launchIntent)
            } catch (error: Exception) {
                launchError.set(error.message ?: "تعذر تشغيل تطبيق الاختبار.")
            } finally {
                launchLatch.countDown()
            }
        }
        if (!launchLatch.await(15, TimeUnit.SECONDS)) throw IllegalStateException("انتهت مهلة تشغيل تطبيق الاختبار.")
        launchError.get()?.let { throw IllegalStateException(it) }
        // Android 5+ restricts visibility of other apps' processes. On Android 11,
        // runningAppProcesses may omit a foreground smoke-test app even while its
        // Activity is visibly running. Verify installation and launchability through
        // PackageManager, then treat a successful explicit startActivity handoff as
        // the launch check instead of requiring cross-app process visibility.
        val installedApplication = try {
            packageManager.getApplicationInfo(expectedPackageName, 0)
        } catch (_: Exception) {
            throw IllegalStateException("أكد Android تثبيت APK، لكن تعذر العثور على حزمة تطبيق الاختبار.")
        }
        if (!installedApplication.enabled) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار لكنه معطّل في Android.")
        }
        val resolvedLaunch = packageManager.resolveActivity(launchIntent, 0)
        if (resolvedLaunch?.activityInfo?.packageName != expectedPackageName) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار، لكن Android لم يعد يتعرف على نشاط التشغيل.")
        }
        emitBuildEvent("أكد Android تثبيت تطبيق الاختبار وقَبِل طلب تشغيله: $expectedPackageName")
    }

    /** Resolve the immutable PRoot executable extracted by Android from the signed APK.
     * Android 10+ SELinux blocks execve() from writable app_data_file paths even
     * when chmod 0755 succeeds. Native libraries are extracted under /data/app
     * and carry the apk_data_file label that permits execution.
     */
    private fun resolveProotLauncher(engineDirectory: File, manifest: JSONObject): File {
        if (manifest.optString("runtimeLauncher") != "runtime/proot") {
            throw SecurityException("مسار PRoot في بيان المحرك غير مطابق.")
        }
        val archived = resolveInside(engineDirectory, "runtime/proot")
            ?: throw SecurityException("ملف PRoot داخل المحرك غير صالح.")
        if (!archived.isFile || archived.length() <= 0L) {
            throw IllegalStateException("ملف PRoot داخل حزمة المحرك غير موجود.")
        }
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        val executable = File(nativeDirectory, "libproot.so").canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            !executable.isFile || executable.length() <= 0L) {
            throw IllegalStateException(
                "ملف PRoot الأصلي غير مثبت داخل مكتبات APK؛ أعد تثبيت نسخة التطبيق التي تتضمن libproot.so."
            )
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("Android لم يمنح ملف PRoot المضمّن صلاحية التنفيذ من مجلد مكتبات APK.")
        }
        return executable
    }

    /** Verify that the APK-packaged PRoot is executable from Android's native library directory. */
    private fun prepareProotLauncher(launcher: File) {
        val executable = launcher.canonicalFile
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            executable.name != "libproot.so" || !executable.isFile) {
            throw SecurityException("يجب تشغيل PRoot من مجلد مكتبات APK الأصلي، وليس من ملفات المحرك القابلة للكتابة.")
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("ملف PRoot المضمّن في APK غير قابل للتنفيذ؛ تحقق من إعداد استخراج مكتبات APK.")
        }
    }

    /**
     * Alpine minirootfs archives may omit /tmp. PRoot needs a real guest /tmp,
     * while its glue-rootfs and f2fs probe files must live in writable Android
     * app cache. Keep the two temporary locations explicit and separate.
     */
    /**
     * Android extraction can preserve a shell symlink while leaving its target
     * without execute bits on some filesystems. PRoot then reports EACCES for
     * /usr/bin/sh even though /bin/sh exists. Repair the resolved shell and
     * every parent directory explicitly before any guest command is launched.
     */
    private fun ensureRootfsShellExecutable(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")

        fun makeSearchable(relative: String) {
            val path = File(root, relative)
            if (!path.exists() || !path.isDirectory) {
                throw IllegalStateException("مجلد تشغيل shell غير موجود: /$relative")
            }
            val canonical = path.canonicalFile
            if (!canonical.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مجلد تشغيل shell يشير خارج RootFS: /$relative")
            }
            // PRoot resolves /usr/bin/sh through every directory in this chain.
            // Repair search bits on the lexical path as well as on the final target.
            Os.chmod(canonical.absolutePath, 0x1ed) // 0755
            if (!Os.access(canonical.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("مجلد /$relative لا يملك صلاحية العبور والتنفيذ.")
            }
        }

        // Both Alpine's /bin/sh and the /usr/bin/sh path reported by PRoot
        // must be traversable. /usr/bin/sh is commonly a symlink to BusyBox.
        makeSearchable("bin")
        makeSearchable("usr")
        makeSearchable("usr/bin")

        val shellCandidates = listOf(File(root, "bin/sh"), File(root, "usr/bin/sh"))
        val validTargets = shellCandidates.mapNotNull { shell ->
            if (!shell.exists()) return@mapNotNull null
            val target = shell.canonicalFile
            if (!target.path.startsWith(root.path + File.separator) || !target.isFile) {
                throw SecurityException("هدف ${shell.relativeTo(root)} غير صالح أو خارج RootFS.")
            }
            Os.chmod(target.absolutePath, 0x1ed) // 0755
            var parent = target.parentFile
            while (parent != null && parent.canonicalFile != root) {
                if (!parent.isDirectory || !parent.canonicalPath.startsWith(root.path + File.separator)) {
                    throw SecurityException("مجلد أب غير صالح لملف shell.")
                }
                Os.chmod(parent.absolutePath, 0x1ed)
                parent = parent.parentFile
            }
            if (!Os.access(target.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف shell لا يملك صلاحية التنفيذ بعد إصلاح POSIX.")
            }
            target
        }
        if (validTargets.isEmpty()) throw IllegalStateException("لم يتم العثور على /bin/sh أو /usr/bin/sh داخل RootFS.")
        return validTargets.first()
    }

    /** Collect host-side evidence for PRoot EACCES without changing engine files. */
    private fun rootfsExecutionDiagnostics(rootfs: File, prootTmp: File): String {
        val root = rootfs.canonicalFile
        val out = StringBuilder("\n--- PRoot execution diagnostics ---\n")
        fun describe(label: String, file: File) {
            try {
                val stat = Os.stat(file.absolutePath)
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" canonical=").append(file.canonicalPath)
                    .append(" exists=").append(file.exists())
                    .append(" file=").append(file.isFile)
                    .append(" dir=").append(file.isDirectory)
                    .append(" readable=").append(Os.access(file.absolutePath, OsConstants.R_OK))
                    .append(" executable=").append(Os.access(file.absolutePath, OsConstants.X_OK))
                    .append(" mode=").append(Integer.toOctalString(stat.st_mode and 0xFFF))
                    .append(" uid=").append(stat.st_uid).append(" gid=").append(stat.st_gid).append('\n')
            } catch (e: Exception) {
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" ERROR=").append(e.message).append('\n')
            }
        }
        out.append("rootfs=").append(root.absolutePath).append('\n')
        listOf("", "bin", "bin/sh", "usr", "usr/bin", "usr/bin/sh").forEach { rel ->
            describe(if (rel.isEmpty()) "root" else "/$rel", if (rel.isEmpty()) root else File(root, rel))
        }
        for (rel in listOf("bin/sh", "usr/bin/sh")) {
            val file = File(root, rel)
            try {
                out.append("symlink /").append(rel).append(" -> ")
                    .append(Os.readlink(file.absolutePath)).append('\n')
            } catch (_: Exception) {
                out.append("symlink /").append(rel).append(": not-a-link-or-unreadable\n")
            }
        }
        describe("PROOT_TMP_DIR", prootTmp)
        try {
            val mounts = File("/proc/self/mountinfo").readLines()
            val candidates = mounts.filter { line ->
                val mountPoint = line.split(' ').getOrNull(4)?.replace("\\\\040", " ")
                mountPoint != null && (root.path.startsWith(mountPoint) || prootTmp.canonicalPath.startsWith(mountPoint))
            }.sortedByDescending { it.split(' ').getOrNull(4)?.length ?: 0 }.take(4)
            out.append("matching mounts:\n")
            candidates.forEach { out.append(it).append('\n') }
        } catch (e: Exception) {
            out.append("mountinfo ERROR=").append(e.message).append('\n')
        }
        return out.toString().take(9000)
    }

    private fun ensureGuestTmpDirectory(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")
        val directory = File(root, "tmp")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء /tmp داخل نظام Linux.")
        }
        val canonical = directory.canonicalFile
        if (!canonical.path.startsWith(root.path + File.separator) || !canonical.isDirectory) {
            throw SecurityException("مسار /tmp داخل RootFS غير آمن.")
        }
        Os.chmod(canonical.absolutePath, 0x3ff) // 01777: sticky, world-writable temp directory
        if (!canonical.canWrite()) {
            throw IllegalStateException("مجلد /tmp داخل Linux غير قابل للكتابة.")
        }
        return canonical
    }

    private fun ensureProotTmpDirectory(): File {
        val directory = File(cacheDir, "bisho-proot-tmp").canonicalFile
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد الملفات المؤقتة الخاص بـPRoot.")
        }
        if (!directory.isDirectory || !directory.canWrite()) {
            throw IllegalStateException("مجلد الملفات المؤقتة الخاص بـPRoot غير قابل للكتابة.")
        }
        // Verify the host bind-mount source independently before launching PRoot.
        val probe = File.createTempFile(".bisho-proot-host-write-", ".probe", directory)
        try {
            val expected = "bisho-proot-host-ok"
            FileOutputStream(probe, false).use { output ->
                output.write(expected.toByteArray(Charsets.UTF_8))
                output.fd.sync()
            }
            if (probe.readText(Charsets.UTF_8) != expected) {
                throw IllegalStateException("فشل التحقق من قراءة بيانات اختبار مجلد PRoot المؤقت على Android.")
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "فشل اختبار الكتابة والقراءة في مجلد PRoot المؤقت على Android: ${error.message ?: error.javaClass.simpleName}",
                error
            )
        } finally {
            if (probe.exists() && !probe.delete()) probe.deleteOnExit()
        }
        return directory
    }

    private data class GuestNetworkOverlay(val resolver: File, val hosts: File)

    /**
     * Resolve guest repository hosts through Android's active Network and keep
     * the result in app-owned cache files. PRoot bind-mounts these files over
     * /etc/resolv.conf and /etc/hosts, so the installed RootFS is never edited.
     */
    private fun refreshGuestResolver(): GuestNetworkOverlay {
        val connectivity = getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لاختبار تنزيل حزم Flutter.")
        val linkProperties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = linkProperties.dnsServers
            .mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }
            .distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا تعلن خوادم DNS قابلة للاستخدام.")
        }

        val overlayDirectory = File(cacheDir, "bisho-local-build-network").canonicalFile
        if (!overlayDirectory.exists() && !overlayDirectory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات الشبكة المؤقتة للبناء المحلي.")
        }
        val resolver = File(overlayDirectory, "resolv.conf")
        val hosts = File(overlayDirectory, "hosts")
        val resolverContent = dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        }
        FileOutputStream(resolver, false).use { output ->
            output.write(resolverContent.toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }

        // Rebuild hosts from scratch on every run: never retain stale IPs from
        // a previous Wi-Fi/mobile network or append duplicate entries forever.
        val repositories = listOf(
            "pub.dev", "storage.googleapis.com", "services.gradle.org",
            "downloads.gradle.org", "repo.maven.apache.org", "repo1.maven.org",
            "dl.google.com", "maven.google.com", "plugins.gradle.org",
            "plugins-artifacts.gradle.org", "github.com", "objects.githubusercontent.com",
            "raw.githubusercontent.com"
        )
        val hostEntries = StringBuilder("127.0.0.1 localhost\n::1 localhost\n")
        for (host in repositories) {
            try {
                network.getAllByName(host).forEach { address ->
                    hostEntries.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (error: Exception) {
                emitBuildEvent(
                    "تعذر حل اسم المستودع $host عبر DNS الخاص بـAndroid: ${error.message ?: "غير معروف"}",
                    true
                )
            }
        }
        FileOutputStream(hosts, false).use { output ->
            output.write(hostEntries.toString().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        return GuestNetworkOverlay(resolver, hosts)
    }

    /** Provide the id utility in guest PATH when a minimal RootFS omits it. */
    private fun ensureGuestIdHelper(rootfs: File, persistentHome: File) {
        val helperBin = File(persistentHome, "bin")
        if (!helperBin.exists() && !helperBin.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء أدوات مساعدة لبيئة Flutter.")
        }
        val guestId = listOf(File(rootfs, "usr/bin/id"), File(rootfs, "bin/id"))
            .any { it.isFile && it.canExecute() }
        if (guestId) return

        val shim = buildString {
            append("#!/bin/sh\n")
            append("case \"")
            append('$')
            append("1\" in\n")
            append("  -u|-ur) echo 0 ;;\n")
            append("  -g|-gr|-G) echo 0 ;;\n")
            append("  -un|-nu|-gn|-ng) echo root ;;\n")
            append("  *) echo 'uid=0(root) gid=0(root) groups=0(root)' ;;\n")
            append("esac\n")
        }
        val idShim = File(helperBin, "id")
        idShim.writeText(shim)
        if (!idShim.setExecutable(true, false) && !idShim.canExecute()) {
            throw IllegalStateException("تعذر تجهيز بديل id داخل مساحة البناء الخاصة بالتطبيق.")
        }

        // PRoot startup scripts may call id before HOME is mounted into PATH.
        // Supply the missing utility inside this app-owned RootFS without
        // changing any packaged binary or the signed PRoot executable.
        val guestBin = File(rootfs, "usr/bin")
        if (!guestBin.exists() && !guestBin.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز أدوات Linux المساعدة داخل RootFS.")
        }
        val guestShim = File(guestBin, "id")
        guestShim.writeText(shim)
        if (!guestShim.setExecutable(true, false) && !guestShim.canExecute()) {
            throw IllegalStateException("تعذر تفعيل أداة id داخل بيئة Linux.")
        }
    }

    private fun hasDeviceVerification(engineDirectory: File, manifest: File, mode: String): Boolean = try {
        val name = if (mode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
        val record = File(engineDirectory, name)
        if (!record.isFile || !manifest.isFile) false else {
            val verified = JSONObject(record.readText())
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            val artifactPath = verified.optString("artifactPath")
            val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
            artifact != null && artifact.path.startsWith(artifactRoot.path + File.separator) &&
                artifact.isFile && artifact.length() > 0L &&
                verified.optString("abi") == (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown") &&
                verified.optString("mode") == mode &&
                verified.optLong("apkBytes", 0L) == artifact.length() &&
                verified.optBoolean("signatureVerified", false) &&
                verified.optBoolean("zipAligned", false) &&
                verified.optBoolean("badgingVerified", false) &&
                verified.optBoolean("installedAndLaunched", false) &&
                verified.optString("manifestSha256") == sha256File(manifest) &&
                verified.optString("artifactSha256") == sha256File(artifact)
        }
    } catch (_: Exception) { false }

    private fun verifyCriticalFileHashes(engineDirectory: File, json: JSONObject): String? {
        if (json.optString("prootSource") != "termux/proot" || json.optString("prootVersion") != "5.1.107.80") {
            return "مصدر أو إصدار PRoot في بيان المحرك غير مطابق للإصدار المعتمد."
        }
        val hashes = json.optJSONObject("criticalFileSha256")
            ?: return "بيان المحرك يفتقد بصمات SHA-256 للملفات التنفيذية الحرجة."
        val rootfs = json.optString("rootfsDirectory").trimEnd('/')
        val sdk = json.optString("androidSdkDirectory").trimEnd('/')
        val prootCommit = json.optString("prootSourceCommit")
        val prootCommitFile = resolveInside(engineDirectory, "runtime/PROOT_UPSTREAM_COMMIT.txt")
        val prootLicense = resolveInside(engineDirectory, "runtime/PROOT_COPYING")
        val shmemLicense = resolveInside(engineDirectory, "runtime/PROOT_SHMEM_LICENSE")
        if (!prootCommit.matches(Regex("^[a-fA-F0-9]{40}$")) || prootCommitFile == null ||
            !prootCommitFile.isFile || prootCommitFile.readText().trim() != prootCommit ||
            prootLicense == null || !prootLicense.isFile || prootLicense.length() == 0L ||
            shmemLicense == null || !shmemLicense.isFile || shmemLicense.length() == 0L) {
            return "بصمة مصدر PRoot أو أحد ملفات الترخيص غير موجود أو لا يطابق بيان المحرك."
        }
        val flutter = json.optString("flutterExecutable")
        val flutterRoot = flutter.substringBeforeLast("/bin/flutter", "")
        val buildTools = json.optString("androidBuildToolsVersion")
        if (rootfs.isBlank() || sdk.isBlank() || flutterRoot.isBlank() ||
            !buildTools.matches(Regex("^[0-9]+(\\.[0-9]+)*$"))) {
            return "مسارات أو إصدار Build Tools في بيان المحرك غير صالح للتحقق من البصمات."
        }
        val required = listOf(
            json.optString("runtimeLauncher"),
            "runtime/PROOT_UPSTREAM_COMMIT.txt",
            "runtime/PROOT_BUILD_PROVENANCE.txt",
            "$rootfs/bin/sh",
            flutter,
            "$flutterRoot/bin/cache/dart-sdk/bin/dart",
            json.optString("javaExecutable"),
            "$sdk/cmdline-tools/latest/bin/sdkmanager",
            "$sdk/build-tools/$buildTools/aapt2",
            "$sdk/build-tools/$buildTools/aidl",
            "$sdk/build-tools/$buildTools/zipalign",
            "$sdk/build-tools/$buildTools/apksigner"
        ).distinct()
        if (required.size != 12 || hashes.length() != required.size) {
            return "قائمة بصمات المحرك لا تطابق الملفات الحرجة المطلوبة."
        }
        for (relative in required) {
            val expected = hashes.optString(relative)
            if (!expected.matches(Regex("^[a-fA-F0-9]{64}$"))) {
                return "بصمة SHA-256 مفقودة أو غير صالحة للملف: $relative"
            }
            val file = resolveInside(engineDirectory, relative)
                ?: return "مسار ملف حرج غير آمن في بيان المحرك: $relative"
            if (!file.isFile) return "الملف الحرج غير موجود: $relative"
            val actual = sha256File(file)
            if (!actual.equals(expected, ignoreCase = true)) {
                return "فشلت مطابقة SHA-256 للملف الحرج: $relative"
            }
        }
        return null
    }

    private fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun resolveInside(root: File, relativePath: String): File? {
        if (relativePath.isBlank() || relativePath.startsWith('/') || relativePath.contains('\\')) return null
        if (relativePath.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
        return try {
            val canonicalRoot = root.canonicalFile
            val candidate = File(canonicalRoot, relativePath).canonicalFile
            val prefix = canonicalRoot.path + File.separator
            if (candidate.path.startsWith(prefix)) candidate else null
        } catch (_: Exception) {
            null
        }
    }
}
}probe"
            IFS= read -r probe_value < "${'
            CURRENT_STAGE='تهيئة بيئة Flutter وAndroid'
            export HOME=/bisho-home
            export TMPDIR=/tmp
            export PUB_CACHE=/bisho-home/.pub-cache
            export GRADLE_USER_HOME=/bisho-home/.gradle
            export JAVA_HOME='${javaHome}'
            export ANDROID_HOME='${sdkGuest}'
            export ANDROID_SDK_ROOT='${sdkGuest}'
            export FLUTTER_SUPPRESS_ANALYTICS=true
            export CI=true
            export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'
            export PATH='/bisho-home/bin:${flutterBin}:${javaBin}:${sdkGuest}/cmdline-tools/latest/bin:${sdkGuest}/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
            test -x '${flutterGuest}'
            test -x '${javaGuest}'
            # Fail early if the RootFS id helper is missing or returns an empty UID.
            command -v id >/dev/null 2>&1 || { echo 'Required Linux utility id is unavailable in guest PATH.' >&2; exit 69; }
            GUEST_UID="${'$'}(id -u)"
            case "${'$'}GUEST_UID" in ''|*[!0-9]*) echo "Invalid UID from guest id: ${'$'}GUEST_UID" >&2; exit 69 ;; esac
            test "${'$'}GUEST_UID" = "0" || { echo "PRoot guest UID is not root: ${'$'}GUEST_UID" >&2; exit 69; }
            test -s '${sdkGuest}/licenses/android-sdk-license'
            test -d '${sdkGuest}/platforms'
            test -d '${sdkGuest}/build-tools'
            TOOLS=
            for candidate in ${'$'}(printf '%s\n' '${sdkGuest}'/build-tools/* | sort -Vr); do
              if [ -x "${'$'}candidate/aapt2" ] && [ -x "${'$'}candidate/aidl" ] && [ -x "${'$'}candidate/zipalign" ] && [ -x "${'$'}candidate/split-select" ] && [ -x "${'$'}candidate/apksigner" ]; then TOOLS="${'$'}candidate"; break; fi
            done
            test -n "${'$'}TOOLS"
            mkdir -p /bisho-home/.gradle
            touch /bisho-home/.gradle/gradle.properties
            if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties; then
              sed -i "s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=${'$'}TOOLS/aapt2|" /bisho-home/.gradle/gradle.properties
            else
              printf 'android.aapt2FromMavenOverride=%s\n' "${'$'}TOOLS/aapt2" >> /bisho-home/.gradle/gradle.properties
            fi
            CURRENT_STAGE='اختبار إصدار Flutter'
            echo 'BISHO_STAGE: اختبار إصدار Flutter'
            '${flutterGuest}' --version
            CURRENT_STAGE='اختبار إصدار Java'
            echo 'BISHO_STAGE: اختبار إصدار Java'
            '${javaGuest}' -version
            CURRENT_STAGE='اختبار Android SDK Manager'
            echo 'BISHO_STAGE: اختبار Android SDK Manager'
            '${sdkGuest}/cmdline-tools/latest/bin/sdkmanager' --version
            sed -i '/^org.gradle.daemon=/d; /^kotlin.compiler.execution.strategy=/d; /^org.gradle.workers.max=/d; /^org.gradle.parallel=/d' /bisho-home/.gradle/gradle.properties
            printf 'org.gradle.daemon=false\nkotlin.compiler.execution.strategy=in-process\norg.gradle.workers.max=2\norg.gradle.parallel=false\n' >> /bisho-home/.gradle/gradle.properties
            CURRENT_STAGE='تنزيل وتجهيز ملفات Flutter Android'
            echo 'BISHO_STAGE: تنزيل وتجهيز ملفات Flutter Android'
            '${flutterGuest}' precache --android
            CURRENT_STAGE='إنشاء مشروع Flutter تجريبي'
            echo 'BISHO_STAGE: إنشاء مشروع Flutter تجريبي'
            '${flutterGuest}' create --org com.bisho.engine --platforms=android --project-name bisho_engine_smoke --no-pub /bisho-engine-smoke/project
            cd /bisho-engine-smoke/project
            # The generated template adds cupertino_icons/flutter_lints from pub.dev.
            # Remove unused template dependencies, but resolve Flutter SDK pinned
            # packages online: a fresh engine has no guaranteed PUB_CACHE, and
            # offline mode fails even for the required vector_math package.
            sed -i '/^[[:space:]]*cupertino_icons:/d' pubspec.yaml
            awk '/^dev_dependencies:/ { skip=1; next } skip && /^[^[:space:]#]/ { skip=0 } !skip { print }' pubspec.yaml > pubspec.yaml.smoke
            mv pubspec.yaml.smoke pubspec.yaml
            CURRENT_STAGE='حل اعتمادات مشروع الاختبار'
            echo 'BISHO_STAGE: حل اعتمادات مشروع الاختبار'
            '${flutterGuest}' pub get
            # Gradle distributions are downloaded over mobile networks. Retry only
            # transient transport failures; never hide compilation or configuration errors.
            CURRENT_STAGE='بناء APK Debug عبر Gradle'
            echo 'BISHO_STAGE: بناء APK Debug عبر Gradle'
            BUILD_ATTEMPT=1
            BUILD_OK=0
            while [ "${'$'}BUILD_ATTEMPT" -le 4 ]; do
              if '${flutterGuest}' build apk --debug --target-platform android-arm64 > /bisho-home/gradle-build.log 2>&1; then
                cat /bisho-home/gradle-build.log
                BUILD_OK=1
                break
              else
                BUILD_STATUS=${'$'}?
              fi
              cat /bisho-home/gradle-build.log
              if ! grep -Eqi 'Connection reset|SocketException|Read timed out|Connect timed out|UnknownHostException|Could not (GET|HEAD)|timed out waiting for.*(download|connection)|network is unreachable' /bisho-home/gradle-build.log; then
                exit "${'$'}BUILD_STATUS"
              fi
              if [ "${'$'}BUILD_ATTEMPT" -ge 4 ]; then
                echo 'Gradle download failed after four attempts; check the network and retry the local test.' >&2
                exit "${'$'}BUILD_STATUS"
              fi
              WAIT_SECONDS=${'$'}((BUILD_ATTEMPT * 15))
              echo "Transient Gradle network failure; retrying in ${'$'}WAIT_SECONDS seconds (attempt ${'$'}((BUILD_ATTEMPT + 1))/4)." >&2
              sleep "${'$'}WAIT_SECONDS"
              BUILD_ATTEMPT=${'$'}((BUILD_ATTEMPT + 1))
            done
            test "${'$'}BUILD_OK" = "1"
            CURRENT_STAGE='التحقق من ملف APK'
            echo 'BISHO_STAGE: التحقق من ملف APK'
            APK=build/app/outputs/flutter-apk/app-debug.apk
            test -s "${'$'}APK"
            "${'$'}TOOLS/apksigner" verify --verbose "${'$'}APK"
            "${'$'}TOOLS/zipalign" -c -v 4 "${'$'}APK"
            BADGING="${'$'}("${'$'}TOOLS/aapt2" dump badging "${'$'}APK")"
            printf '%s\n' "${'$'}BADGING" > /bisho-home/aapt-badging.txt
            printf '%s\n' "${'$'}BADGING" | grep -q '^package:'
        """.trimIndent()
        prepareProotLauncher(launcher)
        val prootTmpDirectory = ensureProotTmpDirectory()
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
            "-b", "${prootTmpDirectory.absolutePath}:/tmp",
            "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
            "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
            "-b", "${smokeRoot.absolutePath}:/bisho-engine-smoke",
            "-b", "${persistentHome.absolutePath}:/bisho-home",
            "/bin/sh", "-c", script
        )
        for (hostPath in listOf("/dev", "/proc")) {
            if (File(hostPath).exists()) command.addAll(4, listOf("-b", hostPath))
        }
        val log = File(cacheDir, "bisho-engine-probe-${System.currentTimeMillis()}.log")
        return try {
            emitBuildEvent("بدأ اختبار البناء الحقيقي: إنشاء مشروع Flutter تجريبي داخل المحرك...")
            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = process
            val outputThread = Thread {
                try {
                    FileOutputStream(log).use { sink ->
                        process.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                sink.write((line + "\n").toByteArray(Charsets.UTF_8))
                                sink.flush()
                                emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                            }
                        }
                    }
                } catch (error: Exception) {
                    emitBuildEvent("تعذر قراءة سجل اختبار المحرك: ${error.message ?: "خطأ إدخال/إخراج"}", true)
                }
            }.apply { name = "bisho-engine-smoke-output"; isDaemon = true; start() }
            val completed = waitForProcessWithTimeout(process, 60, TimeUnit.MINUTES)
            if (!completed) process.destroyForcibly()
            outputThread.join(10000)
            if (!completed) {
                mapOf("success" to false, "message" to "انتهت مهلة اختبار بناء Debug التجريبي بعد 60 دقيقة. راجع السجل.", "log" to readProbeLog(log))
            } else if (process.exitValue() != 0) {
                val probeOutput = readProbeLog(log)
                val failedStage = Regex("(?m)^BISHO_STAGE_FAILURE: (.+)$")
                    .find(probeOutput)?.groupValues?.get(1)?.trim()
                val failureSummary = if (!failedStage.isNullOrBlank()) {
                    "فشل اختبار PRoot في المرحلة: $failedStage."
                } else {
                    "فشل بناء Flutter Debug التجريبي داخل PRoot (رمز ${process.exitValue()})."
                }
                val diagnostics = rootfsExecutionDiagnostics(rootfs, prootTmpDirectory)
                mapOf("success" to false, "message" to ("$failureSummary لم يتم اعتماد المحرك." + diagnostics),
                    "log" to (probeOutput + diagnostics))
            } else {
                val apk = File(projectHost, "build/app/outputs/flutter-apk/app-debug.apk")
                if (!apk.isFile || apk.length() < 64L * 1024L) {
                    throw IllegalStateException("اكتمل أمر Flutter دون APK تجريبي صالح بالحجم المتوقع.")
                }
                val badgingFile = File(persistentHome, "aapt-badging.txt")
                if (!badgingFile.isFile) throw IllegalStateException("لم يُحفظ ناتج aapt2 dump badging.")
                val badging = badgingFile.readText()
                val packageName = Regex("(?m)^package: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("تعذر استخراج اسم الحزمة من aapt2 dump badging.")
                val launchableActivity = Regex("(?m)^launchable-activity: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("APK لا يحتوي نشاطًا قابلًا للتشغيل وفق aapt2 dump badging.")
                installAndLaunchSmokeApk(apk, packageName, launchableActivity)
                if (!artifactRoot.exists() && !artifactRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة حفظ APK التجريبي.")
                val retained = File(artifactRoot, "bisho-debug-engine-smoke-${System.currentTimeMillis()}.apk")
                val temp = File(artifactRoot, "${retained.name}.pending")
                FileInputStream(apk).use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
                if (temp.length() != apk.length() || !temp.renameTo(retained)) {
                    temp.delete()
                    throw IllegalStateException("تعذر حفظ APK اختبار المحرك داخل مساحة التطبيق.")
                }
                val proofName = "local-build-debug-verification.json"
                val proof = File(engineDirectory, proofName)
                val proofTemp = File(engineDirectory, "$proofName.tmp")
                proofTemp.writeText(
                    JSONObject()
                        .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                        .put("mode", "debug")
                        .put("verifiedAt", System.currentTimeMillis())
                        .put("apkBytes", retained.length())
                        .put("artifactPath", retained.absolutePath)
                        .put("artifactSha256", sha256File(retained))
                        .put("manifestSha256", sha256File(manifest))
                        .put("flutterExecutable", json.optString("flutterExecutable"))
                        .put("signatureVerified", true)
                        .put("zipAligned", true)
                        .put("badgingVerified", true)
                        .put("installedAndLaunched", true)
                        .put("engineSmokeBuild", true)
                        .toString()
                )
                if (proof.exists() && !proof.delete()) throw IllegalStateException("تعذر تحديث إثبات اختبار المحرك.")
                if (!proofTemp.renameTo(proof)) throw IllegalStateException("تعذر اعتماد إثبات اختبار المحرك.")
                artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-debug-") && it.name.endsWith(".apk") }
                    ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
                mapOf(
                    "success" to true,
                    "activated" to true,
                    "debugBuildSupported" to true,
                    "releaseAotSupported" to json.optBoolean("releaseAotSupported", false),
                    "artifactBytes" to retained.length(),
                    "artifactSha256" to sha256File(retained),
                    "message" to "نجح بناء Flutter Android ARM64 Debug داخل PRoot، واجتاز التوقيع ومحاذاة ZIP وaapt2 badging، ثم ثُبّت تطبيق الاختبار وشُغّل على الهاتف. لم يتم اعتماد Release.",
                    "log" to readProbeLog(log)
                )
            }
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر تنفيذ اختبار البناء التجريبي."), "log" to readProbeLog(log))
        } finally {
            activeBuildProcess = null
            if (smokeRoot.exists()) smokeRoot.deleteRecursively()
            if (log.exists()) log.delete()
        }
    }

    /** Timeout polling compatible with the app's minSdk; Process.waitFor(timeout) is newer. */
    private fun waitForProcessWithTimeout(process: Process, timeout: Long, unit: TimeUnit): Boolean {
        val deadline = System.nanoTime() + unit.toNanos(timeout)
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                Thread.sleep(250)
            }
        }
    }

    private fun readProbeLog(log: File): String = try {
        if (log.isFile) log.readText().takeLast(16000) else ""
    } catch (_: Exception) { "" }

    /**
     * Repairs only app-owned, reproducible state. Never deletes projects, the active
     * engine, its previous known-good copy, or user-selected archives.
     */
    private fun repairSafeLocalBuildState(): Long {
        var freedBytes = 0L
        val cache = cacheDir
        cache.listFiles()?.filter { it.isFile && (
            it.name.startsWith("bisho-engine-probe-") ||
            it.name.startsWith("bisho-build-") ||
            it.name.endsWith(".pending")
        ) }?.forEach { file ->
            val length = file.length()
            if (file.delete()) freedBytes += length
        }

        // A staging directory is never an installed engine. It is safe to discard
        // only when no install is currently running (all native work is serialized).
        val staleStaging = File(filesDir, "bisho-local-build-engine.installing")
        if (staleStaging.exists()) {
            val length = staleStaging.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            if (staleStaging.deleteRecursively()) freedBytes += length
        }

        // Keep APKs referenced by valid proof records; remove only abandoned .pending
        // copies and unreferenced old smoke APKs created by this app.
        val engine = File(filesDir, "bisho-local-build-engine")
        val artifacts = File(filesDir, "bisho-local-build-artifacts")
        val protected = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protected.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val ownedSmokeArtifact = file.name.startsWith("bisho-debug-") && file.name.endsWith(".apk")
            val abandonedTemp = file.name.endsWith(".pending")
            if ((abandonedTemp || ownedSmokeArtifact) && file.canonicalPath !in protected) {
                val length = file.length()
                if (file.delete()) freedBytes += length
            }
        }
        return freedBytes
    }

    /**
     * Removes only regenerable, app-owned build data. The installed toolchain,
     * RootFS, rollback copies, signing material and verified proof APKs are never touched.
     */
    private fun cleanLocalBuildStorage(): Map<String, Any> {
        if (activeBuildProcess?.isAlive == true) {
            throw IllegalStateException("لا يمكن تنظيف ملفات البناء أثناء تشغيل Gradle؛ انتظر انتهاء البناء أولاً.")
        }
        var freedBytes = 0L
        var removedItems = 0
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val home = File(filesRoot, "bisho-local-build-home").canonicalFile
        if (!home.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ذاكرة البناء لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }

        fun removeOwned(target: File, ownerRoot: File): Boolean {
            val root = ownerRoot.canonicalFile
            val candidate = target.canonicalFile
            if (!candidate.path.startsWith(root.path + File.separator)) {
                throw SecurityException("رفض حذف مسار لا يقع داخل مساحة Bisho IDE المؤقتة.")
            }
            if (!candidate.exists()) return true
            val bytes = storageBytes(candidate)
            val deleted = if (candidate.isDirectory) candidate.deleteRecursively() else candidate.delete()
            if (deleted) {
                freedBytes += bytes
                removedItems++
            }
            return deleted
        }

        // All staged project copies are disposable snapshots. Original SAF projects
        // live outside filesDir and are never traversed or deleted here.
        removeOwned(File(filesRoot, "bisho-local-builds"), filesRoot)

        // Gradle and Pub data are reproducible downloads. Keep gradle.properties and
        // the small Bisho helper scripts so the next build can recreate its caches.
        val regenerableHomePaths = listOf(
            ".gradle/caches",
            ".gradle/daemon",
            ".gradle/native",
            ".gradle/kotlin",
            ".gradle/workers",
            ".gradle/notifications",
            ".gradle/wrapper/dists",
            ".pub-cache"
        )
        for (relative in regenerableHomePaths) {
            removeOwned(File(home, relative), home)
        }

        // PRoot scratch and the generated DNS overlay are recreated on demand.
        for (name in listOf("bisho-proot-tmp", "bisho-local-build-network")) {
            removeOwned(File(cacheRoot, name), cacheRoot)
        }
        cacheRoot.listFiles()?.filter {
            it.isFile && (it.name.startsWith("bisho-engine-probe-") ||
                it.name.startsWith("bisho-build-") || it.name.endsWith(".pending"))
        }?.forEach { removeOwned(it, cacheRoot) }

        // Keep every APK referenced by a valid Debug/Release proof record.
        val engine = File(filesRoot, "bisho-local-build-engine")
        val artifacts = File(filesRoot, "bisho-local-build-artifacts").canonicalFile
        if (!artifacts.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ملفات APK لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }
        val protectedArtifacts = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile && proof.length() <= 256L * 1024L) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protectedArtifacts.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val generatedArtifact = file.name.endsWith(".apk", true) ||
                file.name.endsWith(".pending") || file.name.endsWith(".tmp")
            if (generatedArtifact && file.canonicalPath !in protectedArtifacts) {
                removeOwned(file, artifacts)
            }
        }

        return mapOf(
            "success" to true,
            "freedBytes" to freedBytes,
            "removedItems" to removedItems,
            "message" to "تم تنظيف مخلفات البناء القابلة لإعادة الإنشاء. بقي المحرك وملفات إثباته سليمة."
        )
    }

    /** Restore executable mode bits on known toolchain entry points without changing file contents. */
    private fun repairKnownExecutablePermissions(engineDirectory: File, manifest: JSONObject): List<String> {
        val repaired = mutableListOf<String>()
        val relativePaths = mutableListOf(
            manifest.optString("flutterExecutable"),
            manifest.optString("javaExecutable"),
            manifest.optString("rootfsDirectory").trimEnd('/') + "/bin/sh",
            manifest.optString("androidSdkDirectory").trimEnd('/') + "/cmdline-tools/latest/bin/sdkmanager"
        )
        val sdk = manifest.optString("androidSdkDirectory").trimEnd('/')
        val buildTools = File(engineDirectory, sdk.removePrefix(engineDirectory.absolutePath).trimStart('/') + "/build-tools")
        buildTools.listFiles()?.filter { it.isDirectory }?.forEach { version ->
            for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                relativePaths.add(version.resolve(tool).relativeTo(engineDirectory).invariantSeparatorsPath)
            }
        }
        for (relative in relativePaths.filter { it.isNotBlank() }) {
            val file = resolveInside(engineDirectory, relative) ?: continue
            if (file.isFile && !file.canExecute()) {
                if (file.setExecutable(true, false) || file.canExecute()) repaired.add(relative)
            }
        }
        return repaired
    }

    private fun storageBytes(target: File): Long {
        if (!target.exists()) return 0L
        if (target.isFile) return target.length()
        var total = 0L
        target.walkTopDown().forEach { item ->
            if (item.isFile) total += item.length()
        }
        return total
    }

    /**
     * Read-only storage accounting. Keep active, previous and installing engine
     * trees separate so a retained rollback copy is visible.
     */
    private fun inspectStorageBreakdown(): List<Map<String, Any>> {
        val engine = File(filesDir, "bisho-local-build-engine")
        val rootfs = File(engine, "rootfs/alpine-aarch64")
        val engineBytes = storageBytes(engine)
        val rootfsBytes = storageBytes(rootfs)
        val known = setOf(
            "bisho-local-build-engine",
            "bisho-local-build-engine.previous",
            "bisho-local-build-engine.installing",
            "bisho-local-build-engine.failed",
            "bisho-local-build-home",
            "bisho-local-builds",
            "bisho-local-build-artifacts",
            "bisho-engine-downloads"
        )
        val otherBytes = filesDir.listFiles().orEmpty()
            .filter { it.name !in known }
            .sumOf { storageBytes(it) }
        return listOf(
            mapOf("label" to "Alpine RootFS", "bytes" to rootfsBytes),
            mapOf("label" to "أدوات Flutter وJava وAndroid SDK", "bytes" to (engineBytes - rootfsBytes).coerceAtLeast(0L)),
            mapOf("label" to "نسخة المحرك الاحتياطية", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.previous"))),
            mapOf("label" to "ملفات تثبيت المحرك المؤقتة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.installing"))),
            mapOf("label" to "نسخة المحرك الفاشلة المحفوظة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.failed"))),
            mapOf("label" to "ذاكرة Gradle وPub", "bytes" to storageBytes(File(filesDir, "bisho-local-build-home"))),
            mapOf("label" to "مشاريع البناء المرحلية", "bytes" to storageBytes(File(filesDir, "bisho-local-builds"))),
            mapOf("label" to "ملفات APK الناتجة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-artifacts"))),
            mapOf("label" to "تنزيلات المحرك", "bytes" to storageBytes(File(filesDir, "bisho-engine-downloads"))),
            mapOf("label" to "ملفات التطبيق الأخرى", "bytes" to otherBytes),
            mapOf("label" to "الملفات المؤقتة", "bytes" to storageBytes(cacheDir))
        )
    }

    private fun inspectLocalBuildEnvironment(): Map<String, Any> {
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        val freedBySafeRepair = repairSafeLocalBuildState()
        val storage = StatFs(filesDir.absolutePath).availableBytes
        val missing = mutableListOf<String>()

        val engineDirectory = File(filesDir, "bisho-local-build-engine")
        val manifest = File(engineDirectory, "engine-manifest.json")
        val engineJson = try { if (manifest.isFile) JSONObject(manifest.readText()) else null } catch (_: Exception) { null }
        val repairedExecutables = if (engineJson != null) repairKnownExecutablePermissions(engineDirectory, engineJson) else emptyList()
        val engineCheck = inspectToolchainManifest(engineDirectory, manifest, abi)
        val engineInstalled = engineCheck.first
        val requiredForCurrentState = if (engineInstalled) minimumBuildStorageBytes else engineInstallStorageBytes
        // Hardware compatibility is independent from temporary free-space readiness.
        // Low storage must not mislabel a supported ARM64 Android device as unsupported.
        val deviceSupported = abi == "arm64-v8a" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val storageReady = storage >= requiredForCurrentState

        if (abi != "arm64-v8a") {
            missing.add("المعمارية الحالية ($abi) غير مدعومة؛ المطلوب arm64-v8a.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            missing.add("يتطلب محرك البناء Android 10 أو أحدث.")
        }
        if (!storageReady) {
            missing.add(if (engineInstalled)
                "المساحة الحرة أقل من 2.5 GB؛ المشاريع الكبيرة قد تحتاج مساحة إضافية أثناء البناء."
            else "يلزم توفر حجم الحزمة الفعلية إضافة إلى 1 GB احتياطي؛ لا يوجد شرط ثابت قدره 20 GB.")
        }
        missing.addAll(engineCheck.second)

        fun verificationFailure(fileName: String, expectedMode: String): String? = try {
            val record = File(engineDirectory, fileName)
            if (!record.isFile || record.length() <= 0L) {
                "سجل إثبات $expectedMode غير موجود: $fileName"
            } else if (!manifest.isFile) {
                "بيان المحرك غير موجود أثناء فحص إثبات $expectedMode."
            } else {
                val verified = JSONObject(record.readText())
                val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
                val artifactPath = verified.optString("artifactPath")
                val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
                when {
                    artifact == null -> "سجل إثبات $expectedMode لا يحتوي مسار APK."
                    !artifact.path.startsWith(artifactRoot.path + File.separator) ->
                        "مسار APK المثبت في سجل إثبات $expectedMode خارج مساحة ملفات التطبيق."
                    !artifact.isFile || artifact.length() <= 0L ->
                        "ملف APK الذي يشير إليه سجل إثبات $expectedMode غير موجود أو فارغ."
                    verified.optString("abi") != abi ->
                        "معمارية سجل إثبات $expectedMode لا تطابق الجهاز الحالي."
                    verified.optString("mode") != expectedMode ->
                        "وضع البناء في سجل الإثبات لا يطابق $expectedMode."
                    verified.optLong("apkBytes", 0L) != artifact.length() ->
                        "حجم APK لا يطابق سجل إثبات $expectedMode."
                    !verified.optBoolean("signatureVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح التوقيع."
                    !verified.optBoolean("zipAligned", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح محاذاة ZIP."
                    !verified.optBoolean("badgingVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح aapt2 badging."
                    !verified.optBoolean("installedAndLaunched", false) ->
                        "سجل إثبات $expectedMode لا يؤكد تثبيت APK وتشغيله."
                    verified.optString("manifestSha256") != sha256File(manifest) ->
                        "تغير بيان المحرك بعد اختبار $expectedMode؛ أعد الاختبار للتحقق من النسخة الحالية."
                    !verified.optString("artifactSha256").matches(Regex("^[a-fA-F0-9]{64}$")) ->
                        "بصمة APK في سجل إثبات $expectedMode غير صالحة."
                    !verified.optString("artifactSha256").equals(sha256File(artifact), ignoreCase = true) ->
                        "تغيرت بايتات APK المحفوظة بعد اختبار $expectedMode؛ يلزم إعادة الاختبار."
                    else -> null
                }
            }
        } catch (error: Exception) {
            "تعذر قراءة سجل إثبات $expectedMode: ${error.message ?: "خطأ غير معروف"}"
        }
        // Keep Debug proof independent from Release/AOT proof and storage capacity.
        val releaseProofPresent = verificationFailure("local-build-verification.json", "release") == null
        val debugVerificationFailure = verificationFailure("local-build-debug-verification.json", "debug")
        val debugProofPresent = debugVerificationFailure == null
        val releaseBuildVerified = releaseProofPresent
        val runtimeVerified = releaseBuildVerified
        val debugBuildVerified = debugProofPresent
        val canBuildLocally = deviceSupported && storageReady && engineInstalled && debugBuildVerified
        val message = when {
            !deviceSupported ->
                "هذا الجهاز لا يحقق متطلبات بيئة البناء المحلية: ${missing.joinToString(" ")}"
            !engineInstalled ->
                "الجهاز يحقق متطلبات العتاد الأولية، لكن بيئة Flutter/JDK/Android SDK غير مكتملة داخل التطبيق. ${missing.joinToString(" ")}"
            !debugBuildVerified ->
                "لم يعتمد اختبار Debug لهذا المحرك. السبب المحدد: ${debugVerificationFailure ?: "سجل الإثبات غير صالح."}"
            !storageReady ->
                "المحرك مثبت واختبار Flutter Debug معتمد بنجاح، لكن البناء المحلي متوقف مؤقتاً لحماية التخزين. المتاح ${"%.2f".format(storage / (1024.0 * 1024.0 * 1024.0))} GB والمطلوب ${"%.2f".format(requiredForCurrentState / (1024.0 * 1024.0 * 1024.0))} GB."
            !releaseBuildVerified ->
                "المحرك جاهز لبناء Debug المحلي. لم يتم اعتماد Release/AOT، وهو وضع منفصل غير مطلوب لبناء Debug."
            else -> "اجتاز المحرك اختباري Debug وRelease وإثبات APK على هذا الجهاز."
        }

        return mapOf(
            "deviceAbi" to abi,
            "androidVersion" to Build.VERSION.SDK_INT,
            "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
            "requiredStorageBytes" to requiredForCurrentState,
            "storageBreakdown" to inspectStorageBreakdown(),
            "automaticallyFreedBytes" to freedBySafeRepair,
            "automaticallyRepairedPermissions" to repairedExecutables,
            "engineInstallStorageBytes" to minimumBuildStorageBytes,
            "deviceSupported" to deviceSupported,
            "storageReady" to storageReady,
            "engineInstalled" to engineInstalled,
            "engineActivated" to canBuildLocally,
            "debugEngineActivated" to (deviceSupported && engineInstalled && debugBuildVerified),
            "debugVerificationFailure" to (debugVerificationFailure ?: ""),
            "alpineRootfsInstalled" to File(engineDirectory, "rootfs/alpine-aarch64/etc/alpine-release").let { it.isFile && it.readText().trim().startsWith("3.24.4") },
            "runtimeVerified" to runtimeVerified,
            "debugBuildVerified" to debugBuildVerified,
            "releaseBuildVerified" to releaseBuildVerified,
            "canBuildLocally" to canBuildLocally,
            "missingRequirements" to missing,
            "message" to message
        )
    }

    /**
     * Validate the layout of a future toolchain bundle. This does not
     * claim that Linux executables can run on Android; runtime execution and a
     * successful local APK build still require a separate device-side probe.
     */
    private fun inspectToolchainManifest(
        engineDirectory: File,
        manifest: File,
        deviceAbi: String
    ): Pair<Boolean, List<String>> {
        val missing = mutableListOf<String>()
        if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
            missing.add("لم يتم تثبيت بيان محرك بناء صالح أو تجاوز حجمه الحد الآمن.")
            return Pair(false, missing)
        }

        return try {
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1) {
                missing.add("إصدار بيان محرك البناء غير مدعوم.")
            }
            if (json.optString("abi") != deviceAbi) {
                missing.add("حزمة محرك البناء لا تطابق معمارية الهاتف.")
            }
            if (!json.optBoolean("debugBuildSupported", false)) {
                missing.add("الحزمة لم تجتز اختبار بناء Flutter Debug حقيقي عند تجهيزها؛ أعد تجهيزها باستخدام validate_and_pack.sh.")
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                missing.add("بيان المحرك لا يفرض اختبار PRoot وبناء APK على الهاتف قبل التفعيل.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                missing.add("حقل releaseAotSupported في بيان المحرك يجب أن يكون true أو false.")
            }

            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
            val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
            val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))

            if (rootfs != null && rootfs.isDirectory) {
                val prefix = rootfs.canonicalPath + File.separator
                for ((label, candidate) in listOf("Flutter" to flutter, "Java" to java, "Android SDK" to sdk)) {
                    if (candidate != null && !candidate.canonicalPath.startsWith(prefix)) {
                        missing.add("مسار $label يجب أن يكون داخل نظام Linux الجذري.")
                    }
                }
            }

            if (launcher == null || !launcher.isFile || !launcher.canExecute()) {
                missing.add("مشغل بيئة Linux المدمجة غير موجود أو غير قابل للتنفيذ.")
            }
            if (rootfs == null || !rootfs.isDirectory) {
                missing.add("نظام ملفات Linux الجذري غير مثبت.")
            } else if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                missing.add("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            if (flutter == null || !flutter.isFile || !flutter.canExecute()) {
                missing.add("ملف Flutter التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (java == null || !java.isFile || !java.canExecute()) {
                missing.add("ملف Java التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (sdk == null || !sdk.isDirectory) {
                missing.add("مجلد Android SDK غير موجود.")
            } else {
                for (component in listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin")) {
                    if (!File(sdk, component).isDirectory) missing.add("Android SDK يفتقد مجلد $component.")
                }
                val hasAndroidLicense = File(sdk, "licenses/android-sdk-license").let { it.isFile && it.length() > 0L }
                if (!hasAndroidLicense) missing.add("ملف موافقة Android SDK license غير موجود؛ أكمِل قبول التراخيص ضمن حزمة المحرك.")
                val hasPlatformJar = File(sdk, "platforms").listFiles()?.any { platform ->
                    platform.isDirectory && File(platform, "android.jar").isFile
                } == true
                if (!hasPlatformJar) missing.add("Android SDK لا يحتوي منصة Android مكتملة بملف android.jar.")
                if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile ||
                    !File(sdk, "cmdline-tools/latest/bin/sdkmanager").canExecute()) {
                    missing.add("Android SDK يفتقد أداة sdkmanager القابلة للتنفيذ.")
                }
                val hasBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                    version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                        val file = File(version, tool)
                        file.isFile && file.canExecute()
                    }
                } == true
                if (!hasBuildTools) missing.add("لا توجد أدوات Build Tools كاملة قابلة للتنفيذ (aapt2/aidl/zipalign/apksigner).")
            }

            // Full SHA-256 validation runs before install/probe/build. Avoid hashing
            // multi-gigabyte toolchains during every screen-open readiness check.
            val valid = missing.isEmpty()
            Pair(valid, missing)
        } catch (_: Exception) {
            missing.add("تعذر قراءة بيان محرك البناء أو أن تنسيقه غير صالح.")
            Pair(false, missing)
        }
    }

    /** Install the smoke APK through Android's user-confirmed PackageInstaller flow, then launch it. */
    private fun installAndLaunchSmokeApk(apk: File, expectedPackageName: String, expectedActivityName: String) {
        if (!apk.isFile || apk.length() <= 0L) throw IllegalArgumentException("ملف APK التجريبي غير صالح.")
        if (expectedActivityName.isBlank()) throw IllegalArgumentException("اسم نشاط APK التجريبي غير صالح.")
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            emitBuildEvent("يلزم السماح لـBisho IDE بتثبيت تطبيق الاختبار؛ ستُفتح إعدادات Android لهذا المصدر.")
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            runOnUiThread { startActivity(settingsIntent) }
            var attempts = 0
            while (attempts < 180 && !packageManager.canRequestPackageInstalls()) {
                Thread.sleep(1000)
                attempts++
            }
            if (!packageManager.canRequestPackageInstalls()) {
                throw IllegalStateException("لم يُسمح لـBisho IDE بتثبيت تطبيق الاختبار؛ فعّل السماح بالتثبيت من هذا المصدر.")
            }
        }

        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(expectedPackageName)
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val action = "$packageName.BISHO_ENGINE_INSTALL_STATUS.$sessionId"
        val statusLatch = CountDownLatch(1)
        val statusCode = AtomicInteger(PackageInstaller.STATUS_FAILURE)
        val statusMessage = AtomicReference("")
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val confirmation = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                    }
                    if (confirmation == null) {
                        statusCode.set(PackageInstaller.STATUS_FAILURE)
                        statusMessage.set("لم يُرجع Android شاشة تأكيد تثبيت APK.")
                        statusLatch.countDown()
                    } else {
                        emitBuildEvent("بانتظار موافقتك على تثبيت تطبيق الاختبار في شاشة Android.")
                        runOnUiThread { startActivity(confirmation) }
                    }
                } else {
                    statusCode.set(status)
                    statusMessage.set(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "")
                    statusLatch.countDown()
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            this, sessionId, Intent(action).setPackage(packageName), pendingFlags
        )
        try {
            FileInputStream(apk).use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(callback.intentSender)
            if (!statusLatch.await(180, TimeUnit.SECONDS)) {
                throw IllegalStateException("انتهت مهلة تأكيد تثبيت APK التجريبي.")
            }
            if (statusCode.get() != PackageInstaller.STATUS_SUCCESS) {
                throw IllegalStateException("فشل تثبيت APK التجريبي: " + statusMessage.get())
            }
        } finally {
            session.close()
            try { unregisterReceiver(receiver) } catch (_: Exception) { }
        }

        val activityClass = when {
            expectedActivityName.startsWith(".") -> expectedPackageName + expectedActivityName
            !expectedActivityName.contains(".") -> "$expectedPackageName.$expectedActivityName"
            else -> expectedActivityName
        }
        if (!activityClass.startsWith("$expectedPackageName.")) {
            throw SecurityException("نشاط التشغيل في APK لا يتبع اسم الحزمة الذي تم التحقق منه.")
        }
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setComponent(ComponentName(expectedPackageName, activityClass))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launchLatch = CountDownLatch(1)
        val launchError = AtomicReference<String?>(null)
        runOnUiThread {
            try {
                startActivity(launchIntent)
            } catch (error: Exception) {
                launchError.set(error.message ?: "تعذر تشغيل تطبيق الاختبار.")
            } finally {
                launchLatch.countDown()
            }
        }
        if (!launchLatch.await(15, TimeUnit.SECONDS)) throw IllegalStateException("انتهت مهلة تشغيل تطبيق الاختبار.")
        launchError.get()?.let { throw IllegalStateException(it) }
        // Android 5+ restricts visibility of other apps' processes. On Android 11,
        // runningAppProcesses may omit a foreground smoke-test app even while its
        // Activity is visibly running. Verify installation and launchability through
        // PackageManager, then treat a successful explicit startActivity handoff as
        // the launch check instead of requiring cross-app process visibility.
        val installedApplication = try {
            packageManager.getApplicationInfo(expectedPackageName, 0)
        } catch (_: Exception) {
            throw IllegalStateException("أكد Android تثبيت APK، لكن تعذر العثور على حزمة تطبيق الاختبار.")
        }
        if (!installedApplication.enabled) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار لكنه معطّل في Android.")
        }
        val resolvedLaunch = packageManager.resolveActivity(launchIntent, 0)
        if (resolvedLaunch?.activityInfo?.packageName != expectedPackageName) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار، لكن Android لم يعد يتعرف على نشاط التشغيل.")
        }
        emitBuildEvent("أكد Android تثبيت تطبيق الاختبار وقَبِل طلب تشغيله: $expectedPackageName")
    }

    /** Resolve the immutable PRoot executable extracted by Android from the signed APK.
     * Android 10+ SELinux blocks execve() from writable app_data_file paths even
     * when chmod 0755 succeeds. Native libraries are extracted under /data/app
     * and carry the apk_data_file label that permits execution.
     */
    private fun resolveProotLauncher(engineDirectory: File, manifest: JSONObject): File {
        if (manifest.optString("runtimeLauncher") != "runtime/proot") {
            throw SecurityException("مسار PRoot في بيان المحرك غير مطابق.")
        }
        val archived = resolveInside(engineDirectory, "runtime/proot")
            ?: throw SecurityException("ملف PRoot داخل المحرك غير صالح.")
        if (!archived.isFile || archived.length() <= 0L) {
            throw IllegalStateException("ملف PRoot داخل حزمة المحرك غير موجود.")
        }
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        val executable = File(nativeDirectory, "libproot.so").canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            !executable.isFile || executable.length() <= 0L) {
            throw IllegalStateException(
                "ملف PRoot الأصلي غير مثبت داخل مكتبات APK؛ أعد تثبيت نسخة التطبيق التي تتضمن libproot.so."
            )
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("Android لم يمنح ملف PRoot المضمّن صلاحية التنفيذ من مجلد مكتبات APK.")
        }
        return executable
    }

    /** Verify that the APK-packaged PRoot is executable from Android's native library directory. */
    private fun prepareProotLauncher(launcher: File) {
        val executable = launcher.canonicalFile
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            executable.name != "libproot.so" || !executable.isFile) {
            throw SecurityException("يجب تشغيل PRoot من مجلد مكتبات APK الأصلي، وليس من ملفات المحرك القابلة للكتابة.")
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("ملف PRoot المضمّن في APK غير قابل للتنفيذ؛ تحقق من إعداد استخراج مكتبات APK.")
        }
    }

    /**
     * Alpine minirootfs archives may omit /tmp. PRoot needs a real guest /tmp,
     * while its glue-rootfs and f2fs probe files must live in writable Android
     * app cache. Keep the two temporary locations explicit and separate.
     */
    /**
     * Android extraction can preserve a shell symlink while leaving its target
     * without execute bits on some filesystems. PRoot then reports EACCES for
     * /usr/bin/sh even though /bin/sh exists. Repair the resolved shell and
     * every parent directory explicitly before any guest command is launched.
     */
    private fun ensureRootfsShellExecutable(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")

        fun makeSearchable(relative: String) {
            val path = File(root, relative)
            if (!path.exists() || !path.isDirectory) {
                throw IllegalStateException("مجلد تشغيل shell غير موجود: /$relative")
            }
            val canonical = path.canonicalFile
            if (!canonical.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مجلد تشغيل shell يشير خارج RootFS: /$relative")
            }
            // PRoot resolves /usr/bin/sh through every directory in this chain.
            // Repair search bits on the lexical path as well as on the final target.
            Os.chmod(canonical.absolutePath, 0x1ed) // 0755
            if (!Os.access(canonical.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("مجلد /$relative لا يملك صلاحية العبور والتنفيذ.")
            }
        }

        // Both Alpine's /bin/sh and the /usr/bin/sh path reported by PRoot
        // must be traversable. /usr/bin/sh is commonly a symlink to BusyBox.
        makeSearchable("bin")
        makeSearchable("usr")
        makeSearchable("usr/bin")

        val shellCandidates = listOf(File(root, "bin/sh"), File(root, "usr/bin/sh"))
        val validTargets = shellCandidates.mapNotNull { shell ->
            if (!shell.exists()) return@mapNotNull null
            val target = shell.canonicalFile
            if (!target.path.startsWith(root.path + File.separator) || !target.isFile) {
                throw SecurityException("هدف ${shell.relativeTo(root)} غير صالح أو خارج RootFS.")
            }
            Os.chmod(target.absolutePath, 0x1ed) // 0755
            var parent = target.parentFile
            while (parent != null && parent.canonicalFile != root) {
                if (!parent.isDirectory || !parent.canonicalPath.startsWith(root.path + File.separator)) {
                    throw SecurityException("مجلد أب غير صالح لملف shell.")
                }
                Os.chmod(parent.absolutePath, 0x1ed)
                parent = parent.parentFile
            }
            if (!Os.access(target.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف shell لا يملك صلاحية التنفيذ بعد إصلاح POSIX.")
            }
            target
        }
        if (validTargets.isEmpty()) throw IllegalStateException("لم يتم العثور على /bin/sh أو /usr/bin/sh داخل RootFS.")
        return validTargets.first()
    }

    /** Collect host-side evidence for PRoot EACCES without changing engine files. */
    private fun rootfsExecutionDiagnostics(rootfs: File, prootTmp: File): String {
        val root = rootfs.canonicalFile
        val out = StringBuilder("\n--- PRoot execution diagnostics ---\n")
        fun describe(label: String, file: File) {
            try {
                val stat = Os.stat(file.absolutePath)
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" canonical=").append(file.canonicalPath)
                    .append(" exists=").append(file.exists())
                    .append(" file=").append(file.isFile)
                    .append(" dir=").append(file.isDirectory)
                    .append(" readable=").append(Os.access(file.absolutePath, OsConstants.R_OK))
                    .append(" executable=").append(Os.access(file.absolutePath, OsConstants.X_OK))
                    .append(" mode=").append(Integer.toOctalString(stat.st_mode and 0xFFF))
                    .append(" uid=").append(stat.st_uid).append(" gid=").append(stat.st_gid).append('\n')
            } catch (e: Exception) {
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" ERROR=").append(e.message).append('\n')
            }
        }
        out.append("rootfs=").append(root.absolutePath).append('\n')
        listOf("", "bin", "bin/sh", "usr", "usr/bin", "usr/bin/sh").forEach { rel ->
            describe(if (rel.isEmpty()) "root" else "/$rel", if (rel.isEmpty()) root else File(root, rel))
        }
        for (rel in listOf("bin/sh", "usr/bin/sh")) {
            val file = File(root, rel)
            try {
                out.append("symlink /").append(rel).append(" -> ")
                    .append(Os.readlink(file.absolutePath)).append('\n')
            } catch (_: Exception) {
                out.append("symlink /").append(rel).append(": not-a-link-or-unreadable\n")
            }
        }
        describe("PROOT_TMP_DIR", prootTmp)
        try {
            val mounts = File("/proc/self/mountinfo").readLines()
            val candidates = mounts.filter { line ->
                val mountPoint = line.split(' ').getOrNull(4)?.replace("\\\\040", " ")
                mountPoint != null && (root.path.startsWith(mountPoint) || prootTmp.canonicalPath.startsWith(mountPoint))
            }.sortedByDescending { it.split(' ').getOrNull(4)?.length ?: 0 }.take(4)
            out.append("matching mounts:\n")
            candidates.forEach { out.append(it).append('\n') }
        } catch (e: Exception) {
            out.append("mountinfo ERROR=").append(e.message).append('\n')
        }
        return out.toString().take(9000)
    }

    private fun ensureGuestTmpDirectory(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")
        val directory = File(root, "tmp")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء /tmp داخل نظام Linux.")
        }
        val canonical = directory.canonicalFile
        if (!canonical.path.startsWith(root.path + File.separator) || !canonical.isDirectory) {
            throw SecurityException("مسار /tmp داخل RootFS غير آمن.")
        }
        Os.chmod(canonical.absolutePath, 0x3ff) // 01777: sticky, world-writable temp directory
        if (!canonical.canWrite()) {
            throw IllegalStateException("مجلد /tmp داخل Linux غير قابل للكتابة.")
        }
        return canonical
    }

    private fun ensureProotTmpDirectory(): File {
        val directory = File(cacheDir, "bisho-proot-tmp").canonicalFile
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد الملفات المؤقتة الخاص بـPRoot.")
        }
        if (!directory.isDirectory || !directory.canWrite()) {
            throw IllegalStateException("مجلد الملفات المؤقتة الخاص بـPRoot غير قابل للكتابة.")
        }
        // Verify the host bind-mount source independently before launching PRoot.
        val probe = File.createTempFile(".bisho-proot-host-write-", ".probe", directory)
        try {
            val expected = "bisho-proot-host-ok"
            FileOutputStream(probe, false).use { output ->
                output.write(expected.toByteArray(Charsets.UTF_8))
                output.fd.sync()
            }
            if (probe.readText(Charsets.UTF_8) != expected) {
                throw IllegalStateException("فشل التحقق من قراءة بيانات اختبار مجلد PRoot المؤقت على Android.")
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "فشل اختبار الكتابة والقراءة في مجلد PRoot المؤقت على Android: ${error.message ?: error.javaClass.simpleName}",
                error
            )
        } finally {
            if (probe.exists() && !probe.delete()) probe.deleteOnExit()
        }
        return directory
    }

    private data class GuestNetworkOverlay(val resolver: File, val hosts: File)

    /**
     * Resolve guest repository hosts through Android's active Network and keep
     * the result in app-owned cache files. PRoot bind-mounts these files over
     * /etc/resolv.conf and /etc/hosts, so the installed RootFS is never edited.
     */
    private fun refreshGuestResolver(): GuestNetworkOverlay {
        val connectivity = getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لاختبار تنزيل حزم Flutter.")
        val linkProperties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = linkProperties.dnsServers
            .mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }
            .distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا تعلن خوادم DNS قابلة للاستخدام.")
        }

        val overlayDirectory = File(cacheDir, "bisho-local-build-network").canonicalFile
        if (!overlayDirectory.exists() && !overlayDirectory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات الشبكة المؤقتة للبناء المحلي.")
        }
        val resolver = File(overlayDirectory, "resolv.conf")
        val hosts = File(overlayDirectory, "hosts")
        val resolverContent = dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        }
        FileOutputStream(resolver, false).use { output ->
            output.write(resolverContent.toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }

        // Rebuild hosts from scratch on every run: never retain stale IPs from
        // a previous Wi-Fi/mobile network or append duplicate entries forever.
        val repositories = listOf(
            "pub.dev", "storage.googleapis.com", "services.gradle.org",
            "downloads.gradle.org", "repo.maven.apache.org", "repo1.maven.org",
            "dl.google.com", "maven.google.com", "plugins.gradle.org",
            "plugins-artifacts.gradle.org", "github.com", "objects.githubusercontent.com",
            "raw.githubusercontent.com"
        )
        val hostEntries = StringBuilder("127.0.0.1 localhost\n::1 localhost\n")
        for (host in repositories) {
            try {
                network.getAllByName(host).forEach { address ->
                    hostEntries.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (error: Exception) {
                emitBuildEvent(
                    "تعذر حل اسم المستودع $host عبر DNS الخاص بـAndroid: ${error.message ?: "غير معروف"}",
                    true
                )
            }
        }
        FileOutputStream(hosts, false).use { output ->
            output.write(hostEntries.toString().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        return GuestNetworkOverlay(resolver, hosts)
    }

    /** Provide the id utility in guest PATH when a minimal RootFS omits it. */
    private fun ensureGuestIdHelper(rootfs: File, persistentHome: File) {
        val helperBin = File(persistentHome, "bin")
        if (!helperBin.exists() && !helperBin.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء أدوات مساعدة لبيئة Flutter.")
        }
        val guestId = listOf(File(rootfs, "usr/bin/id"), File(rootfs, "bin/id"))
            .any { it.isFile && it.canExecute() }
        if (guestId) return

        val shim = buildString {
            append("#!/bin/sh\n")
            append("case \"")
            append('$')
            append("1\" in\n")
            append("  -u|-ur) echo 0 ;;\n")
            append("  -g|-gr|-G) echo 0 ;;\n")
            append("  -un|-nu|-gn|-ng) echo root ;;\n")
            append("  *) echo 'uid=0(root) gid=0(root) groups=0(root)' ;;\n")
            append("esac\n")
        }
        val idShim = File(helperBin, "id")
        idShim.writeText(shim)
        if (!idShim.setExecutable(true, false) && !idShim.canExecute()) {
            throw IllegalStateException("تعذر تجهيز بديل id داخل مساحة البناء الخاصة بالتطبيق.")
        }

        // PRoot startup scripts may call id before HOME is mounted into PATH.
        // Supply the missing utility inside this app-owned RootFS without
        // changing any packaged binary or the signed PRoot executable.
        val guestBin = File(rootfs, "usr/bin")
        if (!guestBin.exists() && !guestBin.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز أدوات Linux المساعدة داخل RootFS.")
        }
        val guestShim = File(guestBin, "id")
        guestShim.writeText(shim)
        if (!guestShim.setExecutable(true, false) && !guestShim.canExecute()) {
            throw IllegalStateException("تعذر تفعيل أداة id داخل بيئة Linux.")
        }
    }

    private fun hasDeviceVerification(engineDirectory: File, manifest: File, mode: String): Boolean = try {
        val name = if (mode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
        val record = File(engineDirectory, name)
        if (!record.isFile || !manifest.isFile) false else {
            val verified = JSONObject(record.readText())
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            val artifactPath = verified.optString("artifactPath")
            val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
            artifact != null && artifact.path.startsWith(artifactRoot.path + File.separator) &&
                artifact.isFile && artifact.length() > 0L &&
                verified.optString("abi") == (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown") &&
                verified.optString("mode") == mode &&
                verified.optLong("apkBytes", 0L) == artifact.length() &&
                verified.optBoolean("signatureVerified", false) &&
                verified.optBoolean("zipAligned", false) &&
                verified.optBoolean("badgingVerified", false) &&
                verified.optBoolean("installedAndLaunched", false) &&
                verified.optString("manifestSha256") == sha256File(manifest) &&
                verified.optString("artifactSha256") == sha256File(artifact)
        }
    } catch (_: Exception) { false }

    private fun verifyCriticalFileHashes(engineDirectory: File, json: JSONObject): String? {
        if (json.optString("prootSource") != "termux/proot" || json.optString("prootVersion") != "5.1.107.80") {
            return "مصدر أو إصدار PRoot في بيان المحرك غير مطابق للإصدار المعتمد."
        }
        val hashes = json.optJSONObject("criticalFileSha256")
            ?: return "بيان المحرك يفتقد بصمات SHA-256 للملفات التنفيذية الحرجة."
        val rootfs = json.optString("rootfsDirectory").trimEnd('/')
        val sdk = json.optString("androidSdkDirectory").trimEnd('/')
        val prootCommit = json.optString("prootSourceCommit")
        val prootCommitFile = resolveInside(engineDirectory, "runtime/PROOT_UPSTREAM_COMMIT.txt")
        val prootLicense = resolveInside(engineDirectory, "runtime/PROOT_COPYING")
        val shmemLicense = resolveInside(engineDirectory, "runtime/PROOT_SHMEM_LICENSE")
        if (!prootCommit.matches(Regex("^[a-fA-F0-9]{40}$")) || prootCommitFile == null ||
            !prootCommitFile.isFile || prootCommitFile.readText().trim() != prootCommit ||
            prootLicense == null || !prootLicense.isFile || prootLicense.length() == 0L ||
            shmemLicense == null || !shmemLicense.isFile || shmemLicense.length() == 0L) {
            return "بصمة مصدر PRoot أو أحد ملفات الترخيص غير موجود أو لا يطابق بيان المحرك."
        }
        val flutter = json.optString("flutterExecutable")
        val flutterRoot = flutter.substringBeforeLast("/bin/flutter", "")
        val buildTools = json.optString("androidBuildToolsVersion")
        if (rootfs.isBlank() || sdk.isBlank() || flutterRoot.isBlank() ||
            !buildTools.matches(Regex("^[0-9]+(\\.[0-9]+)*$"))) {
            return "مسارات أو إصدار Build Tools في بيان المحرك غير صالح للتحقق من البصمات."
        }
        val required = listOf(
            json.optString("runtimeLauncher"),
            "runtime/PROOT_UPSTREAM_COMMIT.txt",
            "runtime/PROOT_BUILD_PROVENANCE.txt",
            "$rootfs/bin/sh",
            flutter,
            "$flutterRoot/bin/cache/dart-sdk/bin/dart",
            json.optString("javaExecutable"),
            "$sdk/cmdline-tools/latest/bin/sdkmanager",
            "$sdk/build-tools/$buildTools/aapt2",
            "$sdk/build-tools/$buildTools/aidl",
            "$sdk/build-tools/$buildTools/zipalign",
            "$sdk/build-tools/$buildTools/apksigner"
        ).distinct()
        if (required.size != 12 || hashes.length() != required.size) {
            return "قائمة بصمات المحرك لا تطابق الملفات الحرجة المطلوبة."
        }
        for (relative in required) {
            val expected = hashes.optString(relative)
            if (!expected.matches(Regex("^[a-fA-F0-9]{64}$"))) {
                return "بصمة SHA-256 مفقودة أو غير صالحة للملف: $relative"
            }
            val file = resolveInside(engineDirectory, relative)
                ?: return "مسار ملف حرج غير آمن في بيان المحرك: $relative"
            if (!file.isFile) return "الملف الحرج غير موجود: $relative"
            val actual = sha256File(file)
            if (!actual.equals(expected, ignoreCase = true)) {
                return "فشلت مطابقة SHA-256 للملف الحرج: $relative"
            }
        }
        return null
    }

    private fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun resolveInside(root: File, relativePath: String): File? {
        if (relativePath.isBlank() || relativePath.startsWith('/') || relativePath.contains('\\')) return null
        if (relativePath.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
        return try {
            val canonicalRoot = root.canonicalFile
            val candidate = File(canonicalRoot, relativePath).canonicalFile
            val prefix = canonicalRoot.path + File.separator
            if (candidate.path.startsWith(prefix)) candidate else null
        } catch (_: Exception) {
            null
        }
    }
}
}probe"
            test "${'
            CURRENT_STAGE='تهيئة بيئة Flutter وAndroid'
            export HOME=/bisho-home
            export TMPDIR=/tmp
            export PUB_CACHE=/bisho-home/.pub-cache
            export GRADLE_USER_HOME=/bisho-home/.gradle
            export JAVA_HOME='${javaHome}'
            export ANDROID_HOME='${sdkGuest}'
            export ANDROID_SDK_ROOT='${sdkGuest}'
            export FLUTTER_SUPPRESS_ANALYTICS=true
            export CI=true
            export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'
            export PATH='/bisho-home/bin:${flutterBin}:${javaBin}:${sdkGuest}/cmdline-tools/latest/bin:${sdkGuest}/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
            test -x '${flutterGuest}'
            test -x '${javaGuest}'
            # Fail early if the RootFS id helper is missing or returns an empty UID.
            command -v id >/dev/null 2>&1 || { echo 'Required Linux utility id is unavailable in guest PATH.' >&2; exit 69; }
            GUEST_UID="${'$'}(id -u)"
            case "${'$'}GUEST_UID" in ''|*[!0-9]*) echo "Invalid UID from guest id: ${'$'}GUEST_UID" >&2; exit 69 ;; esac
            test "${'$'}GUEST_UID" = "0" || { echo "PRoot guest UID is not root: ${'$'}GUEST_UID" >&2; exit 69; }
            test -s '${sdkGuest}/licenses/android-sdk-license'
            test -d '${sdkGuest}/platforms'
            test -d '${sdkGuest}/build-tools'
            TOOLS=
            for candidate in ${'$'}(printf '%s\n' '${sdkGuest}'/build-tools/* | sort -Vr); do
              if [ -x "${'$'}candidate/aapt2" ] && [ -x "${'$'}candidate/aidl" ] && [ -x "${'$'}candidate/zipalign" ] && [ -x "${'$'}candidate/split-select" ] && [ -x "${'$'}candidate/apksigner" ]; then TOOLS="${'$'}candidate"; break; fi
            done
            test -n "${'$'}TOOLS"
            mkdir -p /bisho-home/.gradle
            touch /bisho-home/.gradle/gradle.properties
            if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties; then
              sed -i "s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=${'$'}TOOLS/aapt2|" /bisho-home/.gradle/gradle.properties
            else
              printf 'android.aapt2FromMavenOverride=%s\n' "${'$'}TOOLS/aapt2" >> /bisho-home/.gradle/gradle.properties
            fi
            CURRENT_STAGE='اختبار إصدار Flutter'
            echo 'BISHO_STAGE: اختبار إصدار Flutter'
            '${flutterGuest}' --version
            CURRENT_STAGE='اختبار إصدار Java'
            echo 'BISHO_STAGE: اختبار إصدار Java'
            '${javaGuest}' -version
            CURRENT_STAGE='اختبار Android SDK Manager'
            echo 'BISHO_STAGE: اختبار Android SDK Manager'
            '${sdkGuest}/cmdline-tools/latest/bin/sdkmanager' --version
            sed -i '/^org.gradle.daemon=/d; /^kotlin.compiler.execution.strategy=/d; /^org.gradle.workers.max=/d; /^org.gradle.parallel=/d' /bisho-home/.gradle/gradle.properties
            printf 'org.gradle.daemon=false\nkotlin.compiler.execution.strategy=in-process\norg.gradle.workers.max=2\norg.gradle.parallel=false\n' >> /bisho-home/.gradle/gradle.properties
            CURRENT_STAGE='تنزيل وتجهيز ملفات Flutter Android'
            echo 'BISHO_STAGE: تنزيل وتجهيز ملفات Flutter Android'
            '${flutterGuest}' precache --android
            CURRENT_STAGE='إنشاء مشروع Flutter تجريبي'
            echo 'BISHO_STAGE: إنشاء مشروع Flutter تجريبي'
            '${flutterGuest}' create --org com.bisho.engine --platforms=android --project-name bisho_engine_smoke --no-pub /bisho-engine-smoke/project
            cd /bisho-engine-smoke/project
            # The generated template adds cupertino_icons/flutter_lints from pub.dev.
            # Remove unused template dependencies, but resolve Flutter SDK pinned
            # packages online: a fresh engine has no guaranteed PUB_CACHE, and
            # offline mode fails even for the required vector_math package.
            sed -i '/^[[:space:]]*cupertino_icons:/d' pubspec.yaml
            awk '/^dev_dependencies:/ { skip=1; next } skip && /^[^[:space:]#]/ { skip=0 } !skip { print }' pubspec.yaml > pubspec.yaml.smoke
            mv pubspec.yaml.smoke pubspec.yaml
            CURRENT_STAGE='حل اعتمادات مشروع الاختبار'
            echo 'BISHO_STAGE: حل اعتمادات مشروع الاختبار'
            '${flutterGuest}' pub get
            # Gradle distributions are downloaded over mobile networks. Retry only
            # transient transport failures; never hide compilation or configuration errors.
            CURRENT_STAGE='بناء APK Debug عبر Gradle'
            echo 'BISHO_STAGE: بناء APK Debug عبر Gradle'
            BUILD_ATTEMPT=1
            BUILD_OK=0
            while [ "${'$'}BUILD_ATTEMPT" -le 4 ]; do
              if '${flutterGuest}' build apk --debug --target-platform android-arm64 > /bisho-home/gradle-build.log 2>&1; then
                cat /bisho-home/gradle-build.log
                BUILD_OK=1
                break
              else
                BUILD_STATUS=${'$'}?
              fi
              cat /bisho-home/gradle-build.log
              if ! grep -Eqi 'Connection reset|SocketException|Read timed out|Connect timed out|UnknownHostException|Could not (GET|HEAD)|timed out waiting for.*(download|connection)|network is unreachable' /bisho-home/gradle-build.log; then
                exit "${'$'}BUILD_STATUS"
              fi
              if [ "${'$'}BUILD_ATTEMPT" -ge 4 ]; then
                echo 'Gradle download failed after four attempts; check the network and retry the local test.' >&2
                exit "${'$'}BUILD_STATUS"
              fi
              WAIT_SECONDS=${'$'}((BUILD_ATTEMPT * 15))
              echo "Transient Gradle network failure; retrying in ${'$'}WAIT_SECONDS seconds (attempt ${'$'}((BUILD_ATTEMPT + 1))/4)." >&2
              sleep "${'$'}WAIT_SECONDS"
              BUILD_ATTEMPT=${'$'}((BUILD_ATTEMPT + 1))
            done
            test "${'$'}BUILD_OK" = "1"
            CURRENT_STAGE='التحقق من ملف APK'
            echo 'BISHO_STAGE: التحقق من ملف APK'
            APK=build/app/outputs/flutter-apk/app-debug.apk
            test -s "${'$'}APK"
            "${'$'}TOOLS/apksigner" verify --verbose "${'$'}APK"
            "${'$'}TOOLS/zipalign" -c -v 4 "${'$'}APK"
            BADGING="${'$'}("${'$'}TOOLS/aapt2" dump badging "${'$'}APK")"
            printf '%s\n' "${'$'}BADGING" > /bisho-home/aapt-badging.txt
            printf '%s\n' "${'$'}BADGING" | grep -q '^package:'
        """.trimIndent()
        prepareProotLauncher(launcher)
        val prootTmpDirectory = ensureProotTmpDirectory()
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
            "-b", "${prootTmpDirectory.absolutePath}:/tmp",
            "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
            "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
            "-b", "${smokeRoot.absolutePath}:/bisho-engine-smoke",
            "-b", "${persistentHome.absolutePath}:/bisho-home",
            "/bin/sh", "-c", script
        )
        for (hostPath in listOf("/dev", "/proc")) {
            if (File(hostPath).exists()) command.addAll(4, listOf("-b", hostPath))
        }
        val log = File(cacheDir, "bisho-engine-probe-${System.currentTimeMillis()}.log")
        return try {
            emitBuildEvent("بدأ اختبار البناء الحقيقي: إنشاء مشروع Flutter تجريبي داخل المحرك...")
            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = process
            val outputThread = Thread {
                try {
                    FileOutputStream(log).use { sink ->
                        process.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                sink.write((line + "\n").toByteArray(Charsets.UTF_8))
                                sink.flush()
                                emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                            }
                        }
                    }
                } catch (error: Exception) {
                    emitBuildEvent("تعذر قراءة سجل اختبار المحرك: ${error.message ?: "خطأ إدخال/إخراج"}", true)
                }
            }.apply { name = "bisho-engine-smoke-output"; isDaemon = true; start() }
            val completed = waitForProcessWithTimeout(process, 60, TimeUnit.MINUTES)
            if (!completed) process.destroyForcibly()
            outputThread.join(10000)
            if (!completed) {
                mapOf("success" to false, "message" to "انتهت مهلة اختبار بناء Debug التجريبي بعد 60 دقيقة. راجع السجل.", "log" to readProbeLog(log))
            } else if (process.exitValue() != 0) {
                val probeOutput = readProbeLog(log)
                val failedStage = Regex("(?m)^BISHO_STAGE_FAILURE: (.+)$")
                    .find(probeOutput)?.groupValues?.get(1)?.trim()
                val failureSummary = if (!failedStage.isNullOrBlank()) {
                    "فشل اختبار PRoot في المرحلة: $failedStage."
                } else {
                    "فشل بناء Flutter Debug التجريبي داخل PRoot (رمز ${process.exitValue()})."
                }
                val diagnostics = rootfsExecutionDiagnostics(rootfs, prootTmpDirectory)
                mapOf("success" to false, "message" to ("$failureSummary لم يتم اعتماد المحرك." + diagnostics),
                    "log" to (probeOutput + diagnostics))
            } else {
                val apk = File(projectHost, "build/app/outputs/flutter-apk/app-debug.apk")
                if (!apk.isFile || apk.length() < 64L * 1024L) {
                    throw IllegalStateException("اكتمل أمر Flutter دون APK تجريبي صالح بالحجم المتوقع.")
                }
                val badgingFile = File(persistentHome, "aapt-badging.txt")
                if (!badgingFile.isFile) throw IllegalStateException("لم يُحفظ ناتج aapt2 dump badging.")
                val badging = badgingFile.readText()
                val packageName = Regex("(?m)^package: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("تعذر استخراج اسم الحزمة من aapt2 dump badging.")
                val launchableActivity = Regex("(?m)^launchable-activity: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("APK لا يحتوي نشاطًا قابلًا للتشغيل وفق aapt2 dump badging.")
                installAndLaunchSmokeApk(apk, packageName, launchableActivity)
                if (!artifactRoot.exists() && !artifactRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة حفظ APK التجريبي.")
                val retained = File(artifactRoot, "bisho-debug-engine-smoke-${System.currentTimeMillis()}.apk")
                val temp = File(artifactRoot, "${retained.name}.pending")
                FileInputStream(apk).use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
                if (temp.length() != apk.length() || !temp.renameTo(retained)) {
                    temp.delete()
                    throw IllegalStateException("تعذر حفظ APK اختبار المحرك داخل مساحة التطبيق.")
                }
                val proofName = "local-build-debug-verification.json"
                val proof = File(engineDirectory, proofName)
                val proofTemp = File(engineDirectory, "$proofName.tmp")
                proofTemp.writeText(
                    JSONObject()
                        .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                        .put("mode", "debug")
                        .put("verifiedAt", System.currentTimeMillis())
                        .put("apkBytes", retained.length())
                        .put("artifactPath", retained.absolutePath)
                        .put("artifactSha256", sha256File(retained))
                        .put("manifestSha256", sha256File(manifest))
                        .put("flutterExecutable", json.optString("flutterExecutable"))
                        .put("signatureVerified", true)
                        .put("zipAligned", true)
                        .put("badgingVerified", true)
                        .put("installedAndLaunched", true)
                        .put("engineSmokeBuild", true)
                        .toString()
                )
                if (proof.exists() && !proof.delete()) throw IllegalStateException("تعذر تحديث إثبات اختبار المحرك.")
                if (!proofTemp.renameTo(proof)) throw IllegalStateException("تعذر اعتماد إثبات اختبار المحرك.")
                artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-debug-") && it.name.endsWith(".apk") }
                    ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
                mapOf(
                    "success" to true,
                    "activated" to true,
                    "debugBuildSupported" to true,
                    "releaseAotSupported" to json.optBoolean("releaseAotSupported", false),
                    "artifactBytes" to retained.length(),
                    "artifactSha256" to sha256File(retained),
                    "message" to "نجح بناء Flutter Android ARM64 Debug داخل PRoot، واجتاز التوقيع ومحاذاة ZIP وaapt2 badging، ثم ثُبّت تطبيق الاختبار وشُغّل على الهاتف. لم يتم اعتماد Release.",
                    "log" to readProbeLog(log)
                )
            }
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر تنفيذ اختبار البناء التجريبي."), "log" to readProbeLog(log))
        } finally {
            activeBuildProcess = null
            if (smokeRoot.exists()) smokeRoot.deleteRecursively()
            if (log.exists()) log.delete()
        }
    }

    /** Timeout polling compatible with the app's minSdk; Process.waitFor(timeout) is newer. */
    private fun waitForProcessWithTimeout(process: Process, timeout: Long, unit: TimeUnit): Boolean {
        val deadline = System.nanoTime() + unit.toNanos(timeout)
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                Thread.sleep(250)
            }
        }
    }

    private fun readProbeLog(log: File): String = try {
        if (log.isFile) log.readText().takeLast(16000) else ""
    } catch (_: Exception) { "" }

    /**
     * Repairs only app-owned, reproducible state. Never deletes projects, the active
     * engine, its previous known-good copy, or user-selected archives.
     */
    private fun repairSafeLocalBuildState(): Long {
        var freedBytes = 0L
        val cache = cacheDir
        cache.listFiles()?.filter { it.isFile && (
            it.name.startsWith("bisho-engine-probe-") ||
            it.name.startsWith("bisho-build-") ||
            it.name.endsWith(".pending")
        ) }?.forEach { file ->
            val length = file.length()
            if (file.delete()) freedBytes += length
        }

        // A staging directory is never an installed engine. It is safe to discard
        // only when no install is currently running (all native work is serialized).
        val staleStaging = File(filesDir, "bisho-local-build-engine.installing")
        if (staleStaging.exists()) {
            val length = staleStaging.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            if (staleStaging.deleteRecursively()) freedBytes += length
        }

        // Keep APKs referenced by valid proof records; remove only abandoned .pending
        // copies and unreferenced old smoke APKs created by this app.
        val engine = File(filesDir, "bisho-local-build-engine")
        val artifacts = File(filesDir, "bisho-local-build-artifacts")
        val protected = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protected.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val ownedSmokeArtifact = file.name.startsWith("bisho-debug-") && file.name.endsWith(".apk")
            val abandonedTemp = file.name.endsWith(".pending")
            if ((abandonedTemp || ownedSmokeArtifact) && file.canonicalPath !in protected) {
                val length = file.length()
                if (file.delete()) freedBytes += length
            }
        }
        return freedBytes
    }

    /**
     * Removes only regenerable, app-owned build data. The installed toolchain,
     * RootFS, rollback copies, signing material and verified proof APKs are never touched.
     */
    private fun cleanLocalBuildStorage(): Map<String, Any> {
        if (activeBuildProcess?.isAlive == true) {
            throw IllegalStateException("لا يمكن تنظيف ملفات البناء أثناء تشغيل Gradle؛ انتظر انتهاء البناء أولاً.")
        }
        var freedBytes = 0L
        var removedItems = 0
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val home = File(filesRoot, "bisho-local-build-home").canonicalFile
        if (!home.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ذاكرة البناء لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }

        fun removeOwned(target: File, ownerRoot: File): Boolean {
            val root = ownerRoot.canonicalFile
            val candidate = target.canonicalFile
            if (!candidate.path.startsWith(root.path + File.separator)) {
                throw SecurityException("رفض حذف مسار لا يقع داخل مساحة Bisho IDE المؤقتة.")
            }
            if (!candidate.exists()) return true
            val bytes = storageBytes(candidate)
            val deleted = if (candidate.isDirectory) candidate.deleteRecursively() else candidate.delete()
            if (deleted) {
                freedBytes += bytes
                removedItems++
            }
            return deleted
        }

        // All staged project copies are disposable snapshots. Original SAF projects
        // live outside filesDir and are never traversed or deleted here.
        removeOwned(File(filesRoot, "bisho-local-builds"), filesRoot)

        // Gradle and Pub data are reproducible downloads. Keep gradle.properties and
        // the small Bisho helper scripts so the next build can recreate its caches.
        val regenerableHomePaths = listOf(
            ".gradle/caches",
            ".gradle/daemon",
            ".gradle/native",
            ".gradle/kotlin",
            ".gradle/workers",
            ".gradle/notifications",
            ".gradle/wrapper/dists",
            ".pub-cache"
        )
        for (relative in regenerableHomePaths) {
            removeOwned(File(home, relative), home)
        }

        // PRoot scratch and the generated DNS overlay are recreated on demand.
        for (name in listOf("bisho-proot-tmp", "bisho-local-build-network")) {
            removeOwned(File(cacheRoot, name), cacheRoot)
        }
        cacheRoot.listFiles()?.filter {
            it.isFile && (it.name.startsWith("bisho-engine-probe-") ||
                it.name.startsWith("bisho-build-") || it.name.endsWith(".pending"))
        }?.forEach { removeOwned(it, cacheRoot) }

        // Keep every APK referenced by a valid Debug/Release proof record.
        val engine = File(filesRoot, "bisho-local-build-engine")
        val artifacts = File(filesRoot, "bisho-local-build-artifacts").canonicalFile
        if (!artifacts.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ملفات APK لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }
        val protectedArtifacts = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile && proof.length() <= 256L * 1024L) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protectedArtifacts.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val generatedArtifact = file.name.endsWith(".apk", true) ||
                file.name.endsWith(".pending") || file.name.endsWith(".tmp")
            if (generatedArtifact && file.canonicalPath !in protectedArtifacts) {
                removeOwned(file, artifacts)
            }
        }

        return mapOf(
            "success" to true,
            "freedBytes" to freedBytes,
            "removedItems" to removedItems,
            "message" to "تم تنظيف مخلفات البناء القابلة لإعادة الإنشاء. بقي المحرك وملفات إثباته سليمة."
        )
    }

    /** Restore executable mode bits on known toolchain entry points without changing file contents. */
    private fun repairKnownExecutablePermissions(engineDirectory: File, manifest: JSONObject): List<String> {
        val repaired = mutableListOf<String>()
        val relativePaths = mutableListOf(
            manifest.optString("flutterExecutable"),
            manifest.optString("javaExecutable"),
            manifest.optString("rootfsDirectory").trimEnd('/') + "/bin/sh",
            manifest.optString("androidSdkDirectory").trimEnd('/') + "/cmdline-tools/latest/bin/sdkmanager"
        )
        val sdk = manifest.optString("androidSdkDirectory").trimEnd('/')
        val buildTools = File(engineDirectory, sdk.removePrefix(engineDirectory.absolutePath).trimStart('/') + "/build-tools")
        buildTools.listFiles()?.filter { it.isDirectory }?.forEach { version ->
            for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                relativePaths.add(version.resolve(tool).relativeTo(engineDirectory).invariantSeparatorsPath)
            }
        }
        for (relative in relativePaths.filter { it.isNotBlank() }) {
            val file = resolveInside(engineDirectory, relative) ?: continue
            if (file.isFile && !file.canExecute()) {
                if (file.setExecutable(true, false) || file.canExecute()) repaired.add(relative)
            }
        }
        return repaired
    }

    private fun storageBytes(target: File): Long {
        if (!target.exists()) return 0L
        if (target.isFile) return target.length()
        var total = 0L
        target.walkTopDown().forEach { item ->
            if (item.isFile) total += item.length()
        }
        return total
    }

    /**
     * Read-only storage accounting. Keep active, previous and installing engine
     * trees separate so a retained rollback copy is visible.
     */
    private fun inspectStorageBreakdown(): List<Map<String, Any>> {
        val engine = File(filesDir, "bisho-local-build-engine")
        val rootfs = File(engine, "rootfs/alpine-aarch64")
        val engineBytes = storageBytes(engine)
        val rootfsBytes = storageBytes(rootfs)
        val known = setOf(
            "bisho-local-build-engine",
            "bisho-local-build-engine.previous",
            "bisho-local-build-engine.installing",
            "bisho-local-build-engine.failed",
            "bisho-local-build-home",
            "bisho-local-builds",
            "bisho-local-build-artifacts",
            "bisho-engine-downloads"
        )
        val otherBytes = filesDir.listFiles().orEmpty()
            .filter { it.name !in known }
            .sumOf { storageBytes(it) }
        return listOf(
            mapOf("label" to "Alpine RootFS", "bytes" to rootfsBytes),
            mapOf("label" to "أدوات Flutter وJava وAndroid SDK", "bytes" to (engineBytes - rootfsBytes).coerceAtLeast(0L)),
            mapOf("label" to "نسخة المحرك الاحتياطية", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.previous"))),
            mapOf("label" to "ملفات تثبيت المحرك المؤقتة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.installing"))),
            mapOf("label" to "نسخة المحرك الفاشلة المحفوظة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.failed"))),
            mapOf("label" to "ذاكرة Gradle وPub", "bytes" to storageBytes(File(filesDir, "bisho-local-build-home"))),
            mapOf("label" to "مشاريع البناء المرحلية", "bytes" to storageBytes(File(filesDir, "bisho-local-builds"))),
            mapOf("label" to "ملفات APK الناتجة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-artifacts"))),
            mapOf("label" to "تنزيلات المحرك", "bytes" to storageBytes(File(filesDir, "bisho-engine-downloads"))),
            mapOf("label" to "ملفات التطبيق الأخرى", "bytes" to otherBytes),
            mapOf("label" to "الملفات المؤقتة", "bytes" to storageBytes(cacheDir))
        )
    }

    private fun inspectLocalBuildEnvironment(): Map<String, Any> {
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        val freedBySafeRepair = repairSafeLocalBuildState()
        val storage = StatFs(filesDir.absolutePath).availableBytes
        val missing = mutableListOf<String>()

        val engineDirectory = File(filesDir, "bisho-local-build-engine")
        val manifest = File(engineDirectory, "engine-manifest.json")
        val engineJson = try { if (manifest.isFile) JSONObject(manifest.readText()) else null } catch (_: Exception) { null }
        val repairedExecutables = if (engineJson != null) repairKnownExecutablePermissions(engineDirectory, engineJson) else emptyList()
        val engineCheck = inspectToolchainManifest(engineDirectory, manifest, abi)
        val engineInstalled = engineCheck.first
        val requiredForCurrentState = if (engineInstalled) minimumBuildStorageBytes else engineInstallStorageBytes
        // Hardware compatibility is independent from temporary free-space readiness.
        // Low storage must not mislabel a supported ARM64 Android device as unsupported.
        val deviceSupported = abi == "arm64-v8a" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val storageReady = storage >= requiredForCurrentState

        if (abi != "arm64-v8a") {
            missing.add("المعمارية الحالية ($abi) غير مدعومة؛ المطلوب arm64-v8a.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            missing.add("يتطلب محرك البناء Android 10 أو أحدث.")
        }
        if (!storageReady) {
            missing.add(if (engineInstalled)
                "المساحة الحرة أقل من 2.5 GB؛ المشاريع الكبيرة قد تحتاج مساحة إضافية أثناء البناء."
            else "يلزم توفر حجم الحزمة الفعلية إضافة إلى 1 GB احتياطي؛ لا يوجد شرط ثابت قدره 20 GB.")
        }
        missing.addAll(engineCheck.second)

        fun verificationFailure(fileName: String, expectedMode: String): String? = try {
            val record = File(engineDirectory, fileName)
            if (!record.isFile || record.length() <= 0L) {
                "سجل إثبات $expectedMode غير موجود: $fileName"
            } else if (!manifest.isFile) {
                "بيان المحرك غير موجود أثناء فحص إثبات $expectedMode."
            } else {
                val verified = JSONObject(record.readText())
                val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
                val artifactPath = verified.optString("artifactPath")
                val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
                when {
                    artifact == null -> "سجل إثبات $expectedMode لا يحتوي مسار APK."
                    !artifact.path.startsWith(artifactRoot.path + File.separator) ->
                        "مسار APK المثبت في سجل إثبات $expectedMode خارج مساحة ملفات التطبيق."
                    !artifact.isFile || artifact.length() <= 0L ->
                        "ملف APK الذي يشير إليه سجل إثبات $expectedMode غير موجود أو فارغ."
                    verified.optString("abi") != abi ->
                        "معمارية سجل إثبات $expectedMode لا تطابق الجهاز الحالي."
                    verified.optString("mode") != expectedMode ->
                        "وضع البناء في سجل الإثبات لا يطابق $expectedMode."
                    verified.optLong("apkBytes", 0L) != artifact.length() ->
                        "حجم APK لا يطابق سجل إثبات $expectedMode."
                    !verified.optBoolean("signatureVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح التوقيع."
                    !verified.optBoolean("zipAligned", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح محاذاة ZIP."
                    !verified.optBoolean("badgingVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح aapt2 badging."
                    !verified.optBoolean("installedAndLaunched", false) ->
                        "سجل إثبات $expectedMode لا يؤكد تثبيت APK وتشغيله."
                    verified.optString("manifestSha256") != sha256File(manifest) ->
                        "تغير بيان المحرك بعد اختبار $expectedMode؛ أعد الاختبار للتحقق من النسخة الحالية."
                    !verified.optString("artifactSha256").matches(Regex("^[a-fA-F0-9]{64}$")) ->
                        "بصمة APK في سجل إثبات $expectedMode غير صالحة."
                    !verified.optString("artifactSha256").equals(sha256File(artifact), ignoreCase = true) ->
                        "تغيرت بايتات APK المحفوظة بعد اختبار $expectedMode؛ يلزم إعادة الاختبار."
                    else -> null
                }
            }
        } catch (error: Exception) {
            "تعذر قراءة سجل إثبات $expectedMode: ${error.message ?: "خطأ غير معروف"}"
        }
        // Keep Debug proof independent from Release/AOT proof and storage capacity.
        val releaseProofPresent = verificationFailure("local-build-verification.json", "release") == null
        val debugVerificationFailure = verificationFailure("local-build-debug-verification.json", "debug")
        val debugProofPresent = debugVerificationFailure == null
        val releaseBuildVerified = releaseProofPresent
        val runtimeVerified = releaseBuildVerified
        val debugBuildVerified = debugProofPresent
        val canBuildLocally = deviceSupported && storageReady && engineInstalled && debugBuildVerified
        val message = when {
            !deviceSupported ->
                "هذا الجهاز لا يحقق متطلبات بيئة البناء المحلية: ${missing.joinToString(" ")}"
            !engineInstalled ->
                "الجهاز يحقق متطلبات العتاد الأولية، لكن بيئة Flutter/JDK/Android SDK غير مكتملة داخل التطبيق. ${missing.joinToString(" ")}"
            !debugBuildVerified ->
                "لم يعتمد اختبار Debug لهذا المحرك. السبب المحدد: ${debugVerificationFailure ?: "سجل الإثبات غير صالح."}"
            !storageReady ->
                "المحرك مثبت واختبار Flutter Debug معتمد بنجاح، لكن البناء المحلي متوقف مؤقتاً لحماية التخزين. المتاح ${"%.2f".format(storage / (1024.0 * 1024.0 * 1024.0))} GB والمطلوب ${"%.2f".format(requiredForCurrentState / (1024.0 * 1024.0 * 1024.0))} GB."
            !releaseBuildVerified ->
                "المحرك جاهز لبناء Debug المحلي. لم يتم اعتماد Release/AOT، وهو وضع منفصل غير مطلوب لبناء Debug."
            else -> "اجتاز المحرك اختباري Debug وRelease وإثبات APK على هذا الجهاز."
        }

        return mapOf(
            "deviceAbi" to abi,
            "androidVersion" to Build.VERSION.SDK_INT,
            "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
            "requiredStorageBytes" to requiredForCurrentState,
            "storageBreakdown" to inspectStorageBreakdown(),
            "automaticallyFreedBytes" to freedBySafeRepair,
            "automaticallyRepairedPermissions" to repairedExecutables,
            "engineInstallStorageBytes" to minimumBuildStorageBytes,
            "deviceSupported" to deviceSupported,
            "storageReady" to storageReady,
            "engineInstalled" to engineInstalled,
            "engineActivated" to canBuildLocally,
            "debugEngineActivated" to (deviceSupported && engineInstalled && debugBuildVerified),
            "debugVerificationFailure" to (debugVerificationFailure ?: ""),
            "alpineRootfsInstalled" to File(engineDirectory, "rootfs/alpine-aarch64/etc/alpine-release").let { it.isFile && it.readText().trim().startsWith("3.24.4") },
            "runtimeVerified" to runtimeVerified,
            "debugBuildVerified" to debugBuildVerified,
            "releaseBuildVerified" to releaseBuildVerified,
            "canBuildLocally" to canBuildLocally,
            "missingRequirements" to missing,
            "message" to message
        )
    }

    /**
     * Validate the layout of a future toolchain bundle. This does not
     * claim that Linux executables can run on Android; runtime execution and a
     * successful local APK build still require a separate device-side probe.
     */
    private fun inspectToolchainManifest(
        engineDirectory: File,
        manifest: File,
        deviceAbi: String
    ): Pair<Boolean, List<String>> {
        val missing = mutableListOf<String>()
        if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
            missing.add("لم يتم تثبيت بيان محرك بناء صالح أو تجاوز حجمه الحد الآمن.")
            return Pair(false, missing)
        }

        return try {
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1) {
                missing.add("إصدار بيان محرك البناء غير مدعوم.")
            }
            if (json.optString("abi") != deviceAbi) {
                missing.add("حزمة محرك البناء لا تطابق معمارية الهاتف.")
            }
            if (!json.optBoolean("debugBuildSupported", false)) {
                missing.add("الحزمة لم تجتز اختبار بناء Flutter Debug حقيقي عند تجهيزها؛ أعد تجهيزها باستخدام validate_and_pack.sh.")
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                missing.add("بيان المحرك لا يفرض اختبار PRoot وبناء APK على الهاتف قبل التفعيل.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                missing.add("حقل releaseAotSupported في بيان المحرك يجب أن يكون true أو false.")
            }

            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
            val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
            val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))

            if (rootfs != null && rootfs.isDirectory) {
                val prefix = rootfs.canonicalPath + File.separator
                for ((label, candidate) in listOf("Flutter" to flutter, "Java" to java, "Android SDK" to sdk)) {
                    if (candidate != null && !candidate.canonicalPath.startsWith(prefix)) {
                        missing.add("مسار $label يجب أن يكون داخل نظام Linux الجذري.")
                    }
                }
            }

            if (launcher == null || !launcher.isFile || !launcher.canExecute()) {
                missing.add("مشغل بيئة Linux المدمجة غير موجود أو غير قابل للتنفيذ.")
            }
            if (rootfs == null || !rootfs.isDirectory) {
                missing.add("نظام ملفات Linux الجذري غير مثبت.")
            } else if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                missing.add("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            if (flutter == null || !flutter.isFile || !flutter.canExecute()) {
                missing.add("ملف Flutter التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (java == null || !java.isFile || !java.canExecute()) {
                missing.add("ملف Java التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (sdk == null || !sdk.isDirectory) {
                missing.add("مجلد Android SDK غير موجود.")
            } else {
                for (component in listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin")) {
                    if (!File(sdk, component).isDirectory) missing.add("Android SDK يفتقد مجلد $component.")
                }
                val hasAndroidLicense = File(sdk, "licenses/android-sdk-license").let { it.isFile && it.length() > 0L }
                if (!hasAndroidLicense) missing.add("ملف موافقة Android SDK license غير موجود؛ أكمِل قبول التراخيص ضمن حزمة المحرك.")
                val hasPlatformJar = File(sdk, "platforms").listFiles()?.any { platform ->
                    platform.isDirectory && File(platform, "android.jar").isFile
                } == true
                if (!hasPlatformJar) missing.add("Android SDK لا يحتوي منصة Android مكتملة بملف android.jar.")
                if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile ||
                    !File(sdk, "cmdline-tools/latest/bin/sdkmanager").canExecute()) {
                    missing.add("Android SDK يفتقد أداة sdkmanager القابلة للتنفيذ.")
                }
                val hasBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                    version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                        val file = File(version, tool)
                        file.isFile && file.canExecute()
                    }
                } == true
                if (!hasBuildTools) missing.add("لا توجد أدوات Build Tools كاملة قابلة للتنفيذ (aapt2/aidl/zipalign/apksigner).")
            }

            // Full SHA-256 validation runs before install/probe/build. Avoid hashing
            // multi-gigabyte toolchains during every screen-open readiness check.
            val valid = missing.isEmpty()
            Pair(valid, missing)
        } catch (_: Exception) {
            missing.add("تعذر قراءة بيان محرك البناء أو أن تنسيقه غير صالح.")
            Pair(false, missing)
        }
    }

    /** Install the smoke APK through Android's user-confirmed PackageInstaller flow, then launch it. */
    private fun installAndLaunchSmokeApk(apk: File, expectedPackageName: String, expectedActivityName: String) {
        if (!apk.isFile || apk.length() <= 0L) throw IllegalArgumentException("ملف APK التجريبي غير صالح.")
        if (expectedActivityName.isBlank()) throw IllegalArgumentException("اسم نشاط APK التجريبي غير صالح.")
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            emitBuildEvent("يلزم السماح لـBisho IDE بتثبيت تطبيق الاختبار؛ ستُفتح إعدادات Android لهذا المصدر.")
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            runOnUiThread { startActivity(settingsIntent) }
            var attempts = 0
            while (attempts < 180 && !packageManager.canRequestPackageInstalls()) {
                Thread.sleep(1000)
                attempts++
            }
            if (!packageManager.canRequestPackageInstalls()) {
                throw IllegalStateException("لم يُسمح لـBisho IDE بتثبيت تطبيق الاختبار؛ فعّل السماح بالتثبيت من هذا المصدر.")
            }
        }

        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(expectedPackageName)
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val action = "$packageName.BISHO_ENGINE_INSTALL_STATUS.$sessionId"
        val statusLatch = CountDownLatch(1)
        val statusCode = AtomicInteger(PackageInstaller.STATUS_FAILURE)
        val statusMessage = AtomicReference("")
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val confirmation = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                    }
                    if (confirmation == null) {
                        statusCode.set(PackageInstaller.STATUS_FAILURE)
                        statusMessage.set("لم يُرجع Android شاشة تأكيد تثبيت APK.")
                        statusLatch.countDown()
                    } else {
                        emitBuildEvent("بانتظار موافقتك على تثبيت تطبيق الاختبار في شاشة Android.")
                        runOnUiThread { startActivity(confirmation) }
                    }
                } else {
                    statusCode.set(status)
                    statusMessage.set(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "")
                    statusLatch.countDown()
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            this, sessionId, Intent(action).setPackage(packageName), pendingFlags
        )
        try {
            FileInputStream(apk).use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(callback.intentSender)
            if (!statusLatch.await(180, TimeUnit.SECONDS)) {
                throw IllegalStateException("انتهت مهلة تأكيد تثبيت APK التجريبي.")
            }
            if (statusCode.get() != PackageInstaller.STATUS_SUCCESS) {
                throw IllegalStateException("فشل تثبيت APK التجريبي: " + statusMessage.get())
            }
        } finally {
            session.close()
            try { unregisterReceiver(receiver) } catch (_: Exception) { }
        }

        val activityClass = when {
            expectedActivityName.startsWith(".") -> expectedPackageName + expectedActivityName
            !expectedActivityName.contains(".") -> "$expectedPackageName.$expectedActivityName"
            else -> expectedActivityName
        }
        if (!activityClass.startsWith("$expectedPackageName.")) {
            throw SecurityException("نشاط التشغيل في APK لا يتبع اسم الحزمة الذي تم التحقق منه.")
        }
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setComponent(ComponentName(expectedPackageName, activityClass))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launchLatch = CountDownLatch(1)
        val launchError = AtomicReference<String?>(null)
        runOnUiThread {
            try {
                startActivity(launchIntent)
            } catch (error: Exception) {
                launchError.set(error.message ?: "تعذر تشغيل تطبيق الاختبار.")
            } finally {
                launchLatch.countDown()
            }
        }
        if (!launchLatch.await(15, TimeUnit.SECONDS)) throw IllegalStateException("انتهت مهلة تشغيل تطبيق الاختبار.")
        launchError.get()?.let { throw IllegalStateException(it) }
        // Android 5+ restricts visibility of other apps' processes. On Android 11,
        // runningAppProcesses may omit a foreground smoke-test app even while its
        // Activity is visibly running. Verify installation and launchability through
        // PackageManager, then treat a successful explicit startActivity handoff as
        // the launch check instead of requiring cross-app process visibility.
        val installedApplication = try {
            packageManager.getApplicationInfo(expectedPackageName, 0)
        } catch (_: Exception) {
            throw IllegalStateException("أكد Android تثبيت APK، لكن تعذر العثور على حزمة تطبيق الاختبار.")
        }
        if (!installedApplication.enabled) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار لكنه معطّل في Android.")
        }
        val resolvedLaunch = packageManager.resolveActivity(launchIntent, 0)
        if (resolvedLaunch?.activityInfo?.packageName != expectedPackageName) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار، لكن Android لم يعد يتعرف على نشاط التشغيل.")
        }
        emitBuildEvent("أكد Android تثبيت تطبيق الاختبار وقَبِل طلب تشغيله: $expectedPackageName")
    }

    /** Resolve the immutable PRoot executable extracted by Android from the signed APK.
     * Android 10+ SELinux blocks execve() from writable app_data_file paths even
     * when chmod 0755 succeeds. Native libraries are extracted under /data/app
     * and carry the apk_data_file label that permits execution.
     */
    private fun resolveProotLauncher(engineDirectory: File, manifest: JSONObject): File {
        if (manifest.optString("runtimeLauncher") != "runtime/proot") {
            throw SecurityException("مسار PRoot في بيان المحرك غير مطابق.")
        }
        val archived = resolveInside(engineDirectory, "runtime/proot")
            ?: throw SecurityException("ملف PRoot داخل المحرك غير صالح.")
        if (!archived.isFile || archived.length() <= 0L) {
            throw IllegalStateException("ملف PRoot داخل حزمة المحرك غير موجود.")
        }
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        val executable = File(nativeDirectory, "libproot.so").canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            !executable.isFile || executable.length() <= 0L) {
            throw IllegalStateException(
                "ملف PRoot الأصلي غير مثبت داخل مكتبات APK؛ أعد تثبيت نسخة التطبيق التي تتضمن libproot.so."
            )
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("Android لم يمنح ملف PRoot المضمّن صلاحية التنفيذ من مجلد مكتبات APK.")
        }
        return executable
    }

    /** Verify that the APK-packaged PRoot is executable from Android's native library directory. */
    private fun prepareProotLauncher(launcher: File) {
        val executable = launcher.canonicalFile
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            executable.name != "libproot.so" || !executable.isFile) {
            throw SecurityException("يجب تشغيل PRoot من مجلد مكتبات APK الأصلي، وليس من ملفات المحرك القابلة للكتابة.")
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("ملف PRoot المضمّن في APK غير قابل للتنفيذ؛ تحقق من إعداد استخراج مكتبات APK.")
        }
    }

    /**
     * Alpine minirootfs archives may omit /tmp. PRoot needs a real guest /tmp,
     * while its glue-rootfs and f2fs probe files must live in writable Android
     * app cache. Keep the two temporary locations explicit and separate.
     */
    /**
     * Android extraction can preserve a shell symlink while leaving its target
     * without execute bits on some filesystems. PRoot then reports EACCES for
     * /usr/bin/sh even though /bin/sh exists. Repair the resolved shell and
     * every parent directory explicitly before any guest command is launched.
     */
    private fun ensureRootfsShellExecutable(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")

        fun makeSearchable(relative: String) {
            val path = File(root, relative)
            if (!path.exists() || !path.isDirectory) {
                throw IllegalStateException("مجلد تشغيل shell غير موجود: /$relative")
            }
            val canonical = path.canonicalFile
            if (!canonical.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مجلد تشغيل shell يشير خارج RootFS: /$relative")
            }
            // PRoot resolves /usr/bin/sh through every directory in this chain.
            // Repair search bits on the lexical path as well as on the final target.
            Os.chmod(canonical.absolutePath, 0x1ed) // 0755
            if (!Os.access(canonical.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("مجلد /$relative لا يملك صلاحية العبور والتنفيذ.")
            }
        }

        // Both Alpine's /bin/sh and the /usr/bin/sh path reported by PRoot
        // must be traversable. /usr/bin/sh is commonly a symlink to BusyBox.
        makeSearchable("bin")
        makeSearchable("usr")
        makeSearchable("usr/bin")

        val shellCandidates = listOf(File(root, "bin/sh"), File(root, "usr/bin/sh"))
        val validTargets = shellCandidates.mapNotNull { shell ->
            if (!shell.exists()) return@mapNotNull null
            val target = shell.canonicalFile
            if (!target.path.startsWith(root.path + File.separator) || !target.isFile) {
                throw SecurityException("هدف ${shell.relativeTo(root)} غير صالح أو خارج RootFS.")
            }
            Os.chmod(target.absolutePath, 0x1ed) // 0755
            var parent = target.parentFile
            while (parent != null && parent.canonicalFile != root) {
                if (!parent.isDirectory || !parent.canonicalPath.startsWith(root.path + File.separator)) {
                    throw SecurityException("مجلد أب غير صالح لملف shell.")
                }
                Os.chmod(parent.absolutePath, 0x1ed)
                parent = parent.parentFile
            }
            if (!Os.access(target.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف shell لا يملك صلاحية التنفيذ بعد إصلاح POSIX.")
            }
            target
        }
        if (validTargets.isEmpty()) throw IllegalStateException("لم يتم العثور على /bin/sh أو /usr/bin/sh داخل RootFS.")
        return validTargets.first()
    }

    /** Collect host-side evidence for PRoot EACCES without changing engine files. */
    private fun rootfsExecutionDiagnostics(rootfs: File, prootTmp: File): String {
        val root = rootfs.canonicalFile
        val out = StringBuilder("\n--- PRoot execution diagnostics ---\n")
        fun describe(label: String, file: File) {
            try {
                val stat = Os.stat(file.absolutePath)
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" canonical=").append(file.canonicalPath)
                    .append(" exists=").append(file.exists())
                    .append(" file=").append(file.isFile)
                    .append(" dir=").append(file.isDirectory)
                    .append(" readable=").append(Os.access(file.absolutePath, OsConstants.R_OK))
                    .append(" executable=").append(Os.access(file.absolutePath, OsConstants.X_OK))
                    .append(" mode=").append(Integer.toOctalString(stat.st_mode and 0xFFF))
                    .append(" uid=").append(stat.st_uid).append(" gid=").append(stat.st_gid).append('\n')
            } catch (e: Exception) {
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" ERROR=").append(e.message).append('\n')
            }
        }
        out.append("rootfs=").append(root.absolutePath).append('\n')
        listOf("", "bin", "bin/sh", "usr", "usr/bin", "usr/bin/sh").forEach { rel ->
            describe(if (rel.isEmpty()) "root" else "/$rel", if (rel.isEmpty()) root else File(root, rel))
        }
        for (rel in listOf("bin/sh", "usr/bin/sh")) {
            val file = File(root, rel)
            try {
                out.append("symlink /").append(rel).append(" -> ")
                    .append(Os.readlink(file.absolutePath)).append('\n')
            } catch (_: Exception) {
                out.append("symlink /").append(rel).append(": not-a-link-or-unreadable\n")
            }
        }
        describe("PROOT_TMP_DIR", prootTmp)
        try {
            val mounts = File("/proc/self/mountinfo").readLines()
            val candidates = mounts.filter { line ->
                val mountPoint = line.split(' ').getOrNull(4)?.replace("\\\\040", " ")
                mountPoint != null && (root.path.startsWith(mountPoint) || prootTmp.canonicalPath.startsWith(mountPoint))
            }.sortedByDescending { it.split(' ').getOrNull(4)?.length ?: 0 }.take(4)
            out.append("matching mounts:\n")
            candidates.forEach { out.append(it).append('\n') }
        } catch (e: Exception) {
            out.append("mountinfo ERROR=").append(e.message).append('\n')
        }
        return out.toString().take(9000)
    }

    private fun ensureGuestTmpDirectory(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")
        val directory = File(root, "tmp")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء /tmp داخل نظام Linux.")
        }
        val canonical = directory.canonicalFile
        if (!canonical.path.startsWith(root.path + File.separator) || !canonical.isDirectory) {
            throw SecurityException("مسار /tmp داخل RootFS غير آمن.")
        }
        Os.chmod(canonical.absolutePath, 0x3ff) // 01777: sticky, world-writable temp directory
        if (!canonical.canWrite()) {
            throw IllegalStateException("مجلد /tmp داخل Linux غير قابل للكتابة.")
        }
        return canonical
    }

    private fun ensureProotTmpDirectory(): File {
        val directory = File(cacheDir, "bisho-proot-tmp").canonicalFile
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد الملفات المؤقتة الخاص بـPRoot.")
        }
        if (!directory.isDirectory || !directory.canWrite()) {
            throw IllegalStateException("مجلد الملفات المؤقتة الخاص بـPRoot غير قابل للكتابة.")
        }
        // Verify the host bind-mount source independently before launching PRoot.
        val probe = File.createTempFile(".bisho-proot-host-write-", ".probe", directory)
        try {
            val expected = "bisho-proot-host-ok"
            FileOutputStream(probe, false).use { output ->
                output.write(expected.toByteArray(Charsets.UTF_8))
                output.fd.sync()
            }
            if (probe.readText(Charsets.UTF_8) != expected) {
                throw IllegalStateException("فشل التحقق من قراءة بيانات اختبار مجلد PRoot المؤقت على Android.")
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "فشل اختبار الكتابة والقراءة في مجلد PRoot المؤقت على Android: ${error.message ?: error.javaClass.simpleName}",
                error
            )
        } finally {
            if (probe.exists() && !probe.delete()) probe.deleteOnExit()
        }
        return directory
    }

    private data class GuestNetworkOverlay(val resolver: File, val hosts: File)

    /**
     * Resolve guest repository hosts through Android's active Network and keep
     * the result in app-owned cache files. PRoot bind-mounts these files over
     * /etc/resolv.conf and /etc/hosts, so the installed RootFS is never edited.
     */
    private fun refreshGuestResolver(): GuestNetworkOverlay {
        val connectivity = getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لاختبار تنزيل حزم Flutter.")
        val linkProperties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = linkProperties.dnsServers
            .mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }
            .distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا تعلن خوادم DNS قابلة للاستخدام.")
        }

        val overlayDirectory = File(cacheDir, "bisho-local-build-network").canonicalFile
        if (!overlayDirectory.exists() && !overlayDirectory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات الشبكة المؤقتة للبناء المحلي.")
        }
        val resolver = File(overlayDirectory, "resolv.conf")
        val hosts = File(overlayDirectory, "hosts")
        val resolverContent = dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        }
        FileOutputStream(resolver, false).use { output ->
            output.write(resolverContent.toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }

        // Rebuild hosts from scratch on every run: never retain stale IPs from
        // a previous Wi-Fi/mobile network or append duplicate entries forever.
        val repositories = listOf(
            "pub.dev", "storage.googleapis.com", "services.gradle.org",
            "downloads.gradle.org", "repo.maven.apache.org", "repo1.maven.org",
            "dl.google.com", "maven.google.com", "plugins.gradle.org",
            "plugins-artifacts.gradle.org", "github.com", "objects.githubusercontent.com",
            "raw.githubusercontent.com"
        )
        val hostEntries = StringBuilder("127.0.0.1 localhost\n::1 localhost\n")
        for (host in repositories) {
            try {
                network.getAllByName(host).forEach { address ->
                    hostEntries.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (error: Exception) {
                emitBuildEvent(
                    "تعذر حل اسم المستودع $host عبر DNS الخاص بـAndroid: ${error.message ?: "غير معروف"}",
                    true
                )
            }
        }
        FileOutputStream(hosts, false).use { output ->
            output.write(hostEntries.toString().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        return GuestNetworkOverlay(resolver, hosts)
    }

    /** Provide the id utility in guest PATH when a minimal RootFS omits it. */
    private fun ensureGuestIdHelper(rootfs: File, persistentHome: File) {
        val helperBin = File(persistentHome, "bin")
        if (!helperBin.exists() && !helperBin.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء أدوات مساعدة لبيئة Flutter.")
        }
        val guestId = listOf(File(rootfs, "usr/bin/id"), File(rootfs, "bin/id"))
            .any { it.isFile && it.canExecute() }
        if (guestId) return

        val shim = buildString {
            append("#!/bin/sh\n")
            append("case \"")
            append('$')
            append("1\" in\n")
            append("  -u|-ur) echo 0 ;;\n")
            append("  -g|-gr|-G) echo 0 ;;\n")
            append("  -un|-nu|-gn|-ng) echo root ;;\n")
            append("  *) echo 'uid=0(root) gid=0(root) groups=0(root)' ;;\n")
            append("esac\n")
        }
        val idShim = File(helperBin, "id")
        idShim.writeText(shim)
        if (!idShim.setExecutable(true, false) && !idShim.canExecute()) {
            throw IllegalStateException("تعذر تجهيز بديل id داخل مساحة البناء الخاصة بالتطبيق.")
        }

        // PRoot startup scripts may call id before HOME is mounted into PATH.
        // Supply the missing utility inside this app-owned RootFS without
        // changing any packaged binary or the signed PRoot executable.
        val guestBin = File(rootfs, "usr/bin")
        if (!guestBin.exists() && !guestBin.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز أدوات Linux المساعدة داخل RootFS.")
        }
        val guestShim = File(guestBin, "id")
        guestShim.writeText(shim)
        if (!guestShim.setExecutable(true, false) && !guestShim.canExecute()) {
            throw IllegalStateException("تعذر تفعيل أداة id داخل بيئة Linux.")
        }
    }

    private fun hasDeviceVerification(engineDirectory: File, manifest: File, mode: String): Boolean = try {
        val name = if (mode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
        val record = File(engineDirectory, name)
        if (!record.isFile || !manifest.isFile) false else {
            val verified = JSONObject(record.readText())
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            val artifactPath = verified.optString("artifactPath")
            val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
            artifact != null && artifact.path.startsWith(artifactRoot.path + File.separator) &&
                artifact.isFile && artifact.length() > 0L &&
                verified.optString("abi") == (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown") &&
                verified.optString("mode") == mode &&
                verified.optLong("apkBytes", 0L) == artifact.length() &&
                verified.optBoolean("signatureVerified", false) &&
                verified.optBoolean("zipAligned", false) &&
                verified.optBoolean("badgingVerified", false) &&
                verified.optBoolean("installedAndLaunched", false) &&
                verified.optString("manifestSha256") == sha256File(manifest) &&
                verified.optString("artifactSha256") == sha256File(artifact)
        }
    } catch (_: Exception) { false }

    private fun verifyCriticalFileHashes(engineDirectory: File, json: JSONObject): String? {
        if (json.optString("prootSource") != "termux/proot" || json.optString("prootVersion") != "5.1.107.80") {
            return "مصدر أو إصدار PRoot في بيان المحرك غير مطابق للإصدار المعتمد."
        }
        val hashes = json.optJSONObject("criticalFileSha256")
            ?: return "بيان المحرك يفتقد بصمات SHA-256 للملفات التنفيذية الحرجة."
        val rootfs = json.optString("rootfsDirectory").trimEnd('/')
        val sdk = json.optString("androidSdkDirectory").trimEnd('/')
        val prootCommit = json.optString("prootSourceCommit")
        val prootCommitFile = resolveInside(engineDirectory, "runtime/PROOT_UPSTREAM_COMMIT.txt")
        val prootLicense = resolveInside(engineDirectory, "runtime/PROOT_COPYING")
        val shmemLicense = resolveInside(engineDirectory, "runtime/PROOT_SHMEM_LICENSE")
        if (!prootCommit.matches(Regex("^[a-fA-F0-9]{40}$")) || prootCommitFile == null ||
            !prootCommitFile.isFile || prootCommitFile.readText().trim() != prootCommit ||
            prootLicense == null || !prootLicense.isFile || prootLicense.length() == 0L ||
            shmemLicense == null || !shmemLicense.isFile || shmemLicense.length() == 0L) {
            return "بصمة مصدر PRoot أو أحد ملفات الترخيص غير موجود أو لا يطابق بيان المحرك."
        }
        val flutter = json.optString("flutterExecutable")
        val flutterRoot = flutter.substringBeforeLast("/bin/flutter", "")
        val buildTools = json.optString("androidBuildToolsVersion")
        if (rootfs.isBlank() || sdk.isBlank() || flutterRoot.isBlank() ||
            !buildTools.matches(Regex("^[0-9]+(\\.[0-9]+)*$"))) {
            return "مسارات أو إصدار Build Tools في بيان المحرك غير صالح للتحقق من البصمات."
        }
        val required = listOf(
            json.optString("runtimeLauncher"),
            "runtime/PROOT_UPSTREAM_COMMIT.txt",
            "runtime/PROOT_BUILD_PROVENANCE.txt",
            "$rootfs/bin/sh",
            flutter,
            "$flutterRoot/bin/cache/dart-sdk/bin/dart",
            json.optString("javaExecutable"),
            "$sdk/cmdline-tools/latest/bin/sdkmanager",
            "$sdk/build-tools/$buildTools/aapt2",
            "$sdk/build-tools/$buildTools/aidl",
            "$sdk/build-tools/$buildTools/zipalign",
            "$sdk/build-tools/$buildTools/apksigner"
        ).distinct()
        if (required.size != 12 || hashes.length() != required.size) {
            return "قائمة بصمات المحرك لا تطابق الملفات الحرجة المطلوبة."
        }
        for (relative in required) {
            val expected = hashes.optString(relative)
            if (!expected.matches(Regex("^[a-fA-F0-9]{64}$"))) {
                return "بصمة SHA-256 مفقودة أو غير صالحة للملف: $relative"
            }
            val file = resolveInside(engineDirectory, relative)
                ?: return "مسار ملف حرج غير آمن في بيان المحرك: $relative"
            if (!file.isFile) return "الملف الحرج غير موجود: $relative"
            val actual = sha256File(file)
            if (!actual.equals(expected, ignoreCase = true)) {
                return "فشلت مطابقة SHA-256 للملف الحرج: $relative"
            }
        }
        return null
    }

    private fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun resolveInside(root: File, relativePath: String): File? {
        if (relativePath.isBlank() || relativePath.startsWith('/') || relativePath.contains('\\')) return null
        if (relativePath.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
        return try {
            val canonicalRoot = root.canonicalFile
            val candidate = File(canonicalRoot, relativePath).canonicalFile
            val prefix = canonicalRoot.path + File.separator
            if (candidate.path.startsWith(prefix)) candidate else null
        } catch (_: Exception) {
            null
        }
    }
}
}probe_value" = 'bisho-proot-ok'
            CURRENT_STAGE='تهيئة بيئة Flutter وAndroid'
            export HOME=/bisho-home
            export TMPDIR=/tmp
            export PUB_CACHE=/bisho-home/.pub-cache
            export GRADLE_USER_HOME=/bisho-home/.gradle
            export JAVA_HOME='${javaHome}'
            export ANDROID_HOME='${sdkGuest}'
            export ANDROID_SDK_ROOT='${sdkGuest}'
            export FLUTTER_SUPPRESS_ANALYTICS=true
            export CI=true
            export JAVA_TOOL_OPTIONS='-XX:ActiveProcessorCount=2'
            export PATH='/bisho-home/bin:${flutterBin}:${javaBin}:${sdkGuest}/cmdline-tools/latest/bin:${sdkGuest}/platform-tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
            test -x '${flutterGuest}'
            test -x '${javaGuest}'
            # Fail early if the RootFS id helper is missing or returns an empty UID.
            command -v id >/dev/null 2>&1 || { echo 'Required Linux utility id is unavailable in guest PATH.' >&2; exit 69; }
            GUEST_UID="${'$'}(id -u)"
            case "${'$'}GUEST_UID" in ''|*[!0-9]*) echo "Invalid UID from guest id: ${'$'}GUEST_UID" >&2; exit 69 ;; esac
            test "${'$'}GUEST_UID" = "0" || { echo "PRoot guest UID is not root: ${'$'}GUEST_UID" >&2; exit 69; }
            test -s '${sdkGuest}/licenses/android-sdk-license'
            test -d '${sdkGuest}/platforms'
            test -d '${sdkGuest}/build-tools'
            TOOLS=
            for candidate in ${'$'}(printf '%s\n' '${sdkGuest}'/build-tools/* | sort -Vr); do
              if [ -x "${'$'}candidate/aapt2" ] && [ -x "${'$'}candidate/aidl" ] && [ -x "${'$'}candidate/zipalign" ] && [ -x "${'$'}candidate/split-select" ] && [ -x "${'$'}candidate/apksigner" ]; then TOOLS="${'$'}candidate"; break; fi
            done
            test -n "${'$'}TOOLS"
            mkdir -p /bisho-home/.gradle
            touch /bisho-home/.gradle/gradle.properties
            if grep -q '^android.aapt2FromMavenOverride=' /bisho-home/.gradle/gradle.properties; then
              sed -i "s|^android.aapt2FromMavenOverride=.*|android.aapt2FromMavenOverride=${'$'}TOOLS/aapt2|" /bisho-home/.gradle/gradle.properties
            else
              printf 'android.aapt2FromMavenOverride=%s\n' "${'$'}TOOLS/aapt2" >> /bisho-home/.gradle/gradle.properties
            fi
            CURRENT_STAGE='اختبار إصدار Flutter'
            echo 'BISHO_STAGE: اختبار إصدار Flutter'
            '${flutterGuest}' --version
            CURRENT_STAGE='اختبار إصدار Java'
            echo 'BISHO_STAGE: اختبار إصدار Java'
            '${javaGuest}' -version
            CURRENT_STAGE='اختبار Android SDK Manager'
            echo 'BISHO_STAGE: اختبار Android SDK Manager'
            '${sdkGuest}/cmdline-tools/latest/bin/sdkmanager' --version
            sed -i '/^org.gradle.daemon=/d; /^kotlin.compiler.execution.strategy=/d; /^org.gradle.workers.max=/d; /^org.gradle.parallel=/d' /bisho-home/.gradle/gradle.properties
            printf 'org.gradle.daemon=false\nkotlin.compiler.execution.strategy=in-process\norg.gradle.workers.max=2\norg.gradle.parallel=false\n' >> /bisho-home/.gradle/gradle.properties
            CURRENT_STAGE='تنزيل وتجهيز ملفات Flutter Android'
            echo 'BISHO_STAGE: تنزيل وتجهيز ملفات Flutter Android'
            '${flutterGuest}' precache --android
            CURRENT_STAGE='إنشاء مشروع Flutter تجريبي'
            echo 'BISHO_STAGE: إنشاء مشروع Flutter تجريبي'
            '${flutterGuest}' create --org com.bisho.engine --platforms=android --project-name bisho_engine_smoke --no-pub /bisho-engine-smoke/project
            cd /bisho-engine-smoke/project
            # The generated template adds cupertino_icons/flutter_lints from pub.dev.
            # Remove unused template dependencies, but resolve Flutter SDK pinned
            # packages online: a fresh engine has no guaranteed PUB_CACHE, and
            # offline mode fails even for the required vector_math package.
            sed -i '/^[[:space:]]*cupertino_icons:/d' pubspec.yaml
            awk '/^dev_dependencies:/ { skip=1; next } skip && /^[^[:space:]#]/ { skip=0 } !skip { print }' pubspec.yaml > pubspec.yaml.smoke
            mv pubspec.yaml.smoke pubspec.yaml
            CURRENT_STAGE='حل اعتمادات مشروع الاختبار'
            echo 'BISHO_STAGE: حل اعتمادات مشروع الاختبار'
            '${flutterGuest}' pub get
            # Gradle distributions are downloaded over mobile networks. Retry only
            # transient transport failures; never hide compilation or configuration errors.
            CURRENT_STAGE='بناء APK Debug عبر Gradle'
            echo 'BISHO_STAGE: بناء APK Debug عبر Gradle'
            BUILD_ATTEMPT=1
            BUILD_OK=0
            while [ "${'$'}BUILD_ATTEMPT" -le 4 ]; do
              if '${flutterGuest}' build apk --debug --target-platform android-arm64 > /bisho-home/gradle-build.log 2>&1; then
                cat /bisho-home/gradle-build.log
                BUILD_OK=1
                break
              else
                BUILD_STATUS=${'$'}?
              fi
              cat /bisho-home/gradle-build.log
              if ! grep -Eqi 'Connection reset|SocketException|Read timed out|Connect timed out|UnknownHostException|Could not (GET|HEAD)|timed out waiting for.*(download|connection)|network is unreachable' /bisho-home/gradle-build.log; then
                exit "${'$'}BUILD_STATUS"
              fi
              if [ "${'$'}BUILD_ATTEMPT" -ge 4 ]; then
                echo 'Gradle download failed after four attempts; check the network and retry the local test.' >&2
                exit "${'$'}BUILD_STATUS"
              fi
              WAIT_SECONDS=${'$'}((BUILD_ATTEMPT * 15))
              echo "Transient Gradle network failure; retrying in ${'$'}WAIT_SECONDS seconds (attempt ${'$'}((BUILD_ATTEMPT + 1))/4)." >&2
              sleep "${'$'}WAIT_SECONDS"
              BUILD_ATTEMPT=${'$'}((BUILD_ATTEMPT + 1))
            done
            test "${'$'}BUILD_OK" = "1"
            CURRENT_STAGE='التحقق من ملف APK'
            echo 'BISHO_STAGE: التحقق من ملف APK'
            APK=build/app/outputs/flutter-apk/app-debug.apk
            test -s "${'$'}APK"
            "${'$'}TOOLS/apksigner" verify --verbose "${'$'}APK"
            "${'$'}TOOLS/zipalign" -c -v 4 "${'$'}APK"
            BADGING="${'$'}("${'$'}TOOLS/aapt2" dump badging "${'$'}APK")"
            printf '%s\n' "${'$'}BADGING" > /bisho-home/aapt-badging.txt
            printf '%s\n' "${'$'}BADGING" | grep -q '^package:'
        """.trimIndent()
        prepareProotLauncher(launcher)
        val prootTmpDirectory = ensureProotTmpDirectory()
        val command = mutableListOf(
            launcher.absolutePath, "-0", "-r", rootfs.absolutePath,
            "-b", "${prootTmpDirectory.absolutePath}:/tmp",
            "-b", "${networkOverlay.resolver.absolutePath}:/etc/resolv.conf",
            "-b", "${networkOverlay.hosts.absolutePath}:/etc/hosts",
            "-b", "${smokeRoot.absolutePath}:/bisho-engine-smoke",
            "-b", "${persistentHome.absolutePath}:/bisho-home",
            "/bin/sh", "-c", script
        )
        for (hostPath in listOf("/dev", "/proc")) {
            if (File(hostPath).exists()) command.addAll(4, listOf("-b", hostPath))
        }
        val log = File(cacheDir, "bisho-engine-probe-${System.currentTimeMillis()}.log")
        return try {
            emitBuildEvent("بدأ اختبار البناء الحقيقي: إنشاء مشروع Flutter تجريبي داخل المحرك...")
            val process = ProcessBuilder(command).redirectErrorStream(true).apply {
                environment()["PROOT_TMP_DIR"] = prootTmpDirectory.absolutePath
                environment()["BISHO_PROOT_TMPDIR"] = prootTmpDirectory.absolutePath
                environment()["TMPDIR"] = prootTmpDirectory.absolutePath
            }.start()
            activeBuildProcess = process
            val outputThread = Thread {
                try {
                    FileOutputStream(log).use { sink ->
                        process.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                sink.write((line + "\n").toByteArray(Charsets.UTF_8))
                                sink.flush()
                                emitBuildEvent(line.take(2000), line.contains("error", true) || line.contains("FAIL", true))
                            }
                        }
                    }
                } catch (error: Exception) {
                    emitBuildEvent("تعذر قراءة سجل اختبار المحرك: ${error.message ?: "خطأ إدخال/إخراج"}", true)
                }
            }.apply { name = "bisho-engine-smoke-output"; isDaemon = true; start() }
            val completed = waitForProcessWithTimeout(process, 60, TimeUnit.MINUTES)
            if (!completed) process.destroyForcibly()
            outputThread.join(10000)
            if (!completed) {
                mapOf("success" to false, "message" to "انتهت مهلة اختبار بناء Debug التجريبي بعد 60 دقيقة. راجع السجل.", "log" to readProbeLog(log))
            } else if (process.exitValue() != 0) {
                val probeOutput = readProbeLog(log)
                val failedStage = Regex("(?m)^BISHO_STAGE_FAILURE: (.+)$")
                    .find(probeOutput)?.groupValues?.get(1)?.trim()
                val failureSummary = if (!failedStage.isNullOrBlank()) {
                    "فشل اختبار PRoot في المرحلة: $failedStage."
                } else {
                    "فشل بناء Flutter Debug التجريبي داخل PRoot (رمز ${process.exitValue()})."
                }
                val diagnostics = rootfsExecutionDiagnostics(rootfs, prootTmpDirectory)
                mapOf("success" to false, "message" to ("$failureSummary لم يتم اعتماد المحرك." + diagnostics),
                    "log" to (probeOutput + diagnostics))
            } else {
                val apk = File(projectHost, "build/app/outputs/flutter-apk/app-debug.apk")
                if (!apk.isFile || apk.length() < 64L * 1024L) {
                    throw IllegalStateException("اكتمل أمر Flutter دون APK تجريبي صالح بالحجم المتوقع.")
                }
                val badgingFile = File(persistentHome, "aapt-badging.txt")
                if (!badgingFile.isFile) throw IllegalStateException("لم يُحفظ ناتج aapt2 dump badging.")
                val badging = badgingFile.readText()
                val packageName = Regex("(?m)^package: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("تعذر استخراج اسم الحزمة من aapt2 dump badging.")
                val launchableActivity = Regex("(?m)^launchable-activity: name='([^']+)'").find(badging)?.groupValues?.get(1)
                    ?: throw IllegalStateException("APK لا يحتوي نشاطًا قابلًا للتشغيل وفق aapt2 dump badging.")
                installAndLaunchSmokeApk(apk, packageName, launchableActivity)
                if (!artifactRoot.exists() && !artifactRoot.mkdirs()) throw IllegalStateException("تعذر إنشاء مساحة حفظ APK التجريبي.")
                val retained = File(artifactRoot, "bisho-debug-engine-smoke-${System.currentTimeMillis()}.apk")
                val temp = File(artifactRoot, "${retained.name}.pending")
                FileInputStream(apk).use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
                if (temp.length() != apk.length() || !temp.renameTo(retained)) {
                    temp.delete()
                    throw IllegalStateException("تعذر حفظ APK اختبار المحرك داخل مساحة التطبيق.")
                }
                val proofName = "local-build-debug-verification.json"
                val proof = File(engineDirectory, proofName)
                val proofTemp = File(engineDirectory, "$proofName.tmp")
                proofTemp.writeText(
                    JSONObject()
                        .put("abi", Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown")
                        .put("mode", "debug")
                        .put("verifiedAt", System.currentTimeMillis())
                        .put("apkBytes", retained.length())
                        .put("artifactPath", retained.absolutePath)
                        .put("artifactSha256", sha256File(retained))
                        .put("manifestSha256", sha256File(manifest))
                        .put("flutterExecutable", json.optString("flutterExecutable"))
                        .put("signatureVerified", true)
                        .put("zipAligned", true)
                        .put("badgingVerified", true)
                        .put("installedAndLaunched", true)
                        .put("engineSmokeBuild", true)
                        .toString()
                )
                if (proof.exists() && !proof.delete()) throw IllegalStateException("تعذر تحديث إثبات اختبار المحرك.")
                if (!proofTemp.renameTo(proof)) throw IllegalStateException("تعذر اعتماد إثبات اختبار المحرك.")
                artifactRoot.listFiles()?.filter { it.isFile && it.name.startsWith("bisho-debug-") && it.name.endsWith(".apk") }
                    ?.sortedByDescending { it.lastModified() }?.drop(3)?.forEach { it.delete() }
                mapOf(
                    "success" to true,
                    "activated" to true,
                    "debugBuildSupported" to true,
                    "releaseAotSupported" to json.optBoolean("releaseAotSupported", false),
                    "artifactBytes" to retained.length(),
                    "artifactSha256" to sha256File(retained),
                    "message" to "نجح بناء Flutter Android ARM64 Debug داخل PRoot، واجتاز التوقيع ومحاذاة ZIP وaapt2 badging، ثم ثُبّت تطبيق الاختبار وشُغّل على الهاتف. لم يتم اعتماد Release.",
                    "log" to readProbeLog(log)
                )
            }
        } catch (error: Exception) {
            mapOf("success" to false, "message" to (error.message ?: "تعذر تنفيذ اختبار البناء التجريبي."), "log" to readProbeLog(log))
        } finally {
            activeBuildProcess = null
            if (smokeRoot.exists()) smokeRoot.deleteRecursively()
            if (log.exists()) log.delete()
        }
    }

    /** Timeout polling compatible with the app's minSdk; Process.waitFor(timeout) is newer. */
    private fun waitForProcessWithTimeout(process: Process, timeout: Long, unit: TimeUnit): Boolean {
        val deadline = System.nanoTime() + unit.toNanos(timeout)
        while (true) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                if (System.nanoTime() >= deadline) return false
                Thread.sleep(250)
            }
        }
    }

    private fun readProbeLog(log: File): String = try {
        if (log.isFile) log.readText().takeLast(16000) else ""
    } catch (_: Exception) { "" }

    /**
     * Repairs only app-owned, reproducible state. Never deletes projects, the active
     * engine, its previous known-good copy, or user-selected archives.
     */
    private fun repairSafeLocalBuildState(): Long {
        var freedBytes = 0L
        val cache = cacheDir
        cache.listFiles()?.filter { it.isFile && (
            it.name.startsWith("bisho-engine-probe-") ||
            it.name.startsWith("bisho-build-") ||
            it.name.endsWith(".pending")
        ) }?.forEach { file ->
            val length = file.length()
            if (file.delete()) freedBytes += length
        }

        // A staging directory is never an installed engine. It is safe to discard
        // only when no install is currently running (all native work is serialized).
        val staleStaging = File(filesDir, "bisho-local-build-engine.installing")
        if (staleStaging.exists()) {
            val length = staleStaging.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            if (staleStaging.deleteRecursively()) freedBytes += length
        }

        // Keep APKs referenced by valid proof records; remove only abandoned .pending
        // copies and unreferenced old smoke APKs created by this app.
        val engine = File(filesDir, "bisho-local-build-engine")
        val artifacts = File(filesDir, "bisho-local-build-artifacts")
        val protected = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protected.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val ownedSmokeArtifact = file.name.startsWith("bisho-debug-") && file.name.endsWith(".apk")
            val abandonedTemp = file.name.endsWith(".pending")
            if ((abandonedTemp || ownedSmokeArtifact) && file.canonicalPath !in protected) {
                val length = file.length()
                if (file.delete()) freedBytes += length
            }
        }
        return freedBytes
    }

    /**
     * Removes only regenerable, app-owned build data. The installed toolchain,
     * RootFS, rollback copies, signing material and verified proof APKs are never touched.
     */
    private fun cleanLocalBuildStorage(): Map<String, Any> {
        if (activeBuildProcess?.isAlive == true) {
            throw IllegalStateException("لا يمكن تنظيف ملفات البناء أثناء تشغيل Gradle؛ انتظر انتهاء البناء أولاً.")
        }
        var freedBytes = 0L
        var removedItems = 0
        val filesRoot = filesDir.canonicalFile
        val cacheRoot = cacheDir.canonicalFile
        val home = File(filesRoot, "bisho-local-build-home").canonicalFile
        if (!home.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ذاكرة البناء لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }

        fun removeOwned(target: File, ownerRoot: File): Boolean {
            val root = ownerRoot.canonicalFile
            val candidate = target.canonicalFile
            if (!candidate.path.startsWith(root.path + File.separator)) {
                throw SecurityException("رفض حذف مسار لا يقع داخل مساحة Bisho IDE المؤقتة.")
            }
            if (!candidate.exists()) return true
            val bytes = storageBytes(candidate)
            val deleted = if (candidate.isDirectory) candidate.deleteRecursively() else candidate.delete()
            if (deleted) {
                freedBytes += bytes
                removedItems++
            }
            return deleted
        }

        // All staged project copies are disposable snapshots. Original SAF projects
        // live outside filesDir and are never traversed or deleted here.
        removeOwned(File(filesRoot, "bisho-local-builds"), filesRoot)

        // Gradle and Pub data are reproducible downloads. Keep gradle.properties and
        // the small Bisho helper scripts so the next build can recreate its caches.
        val regenerableHomePaths = listOf(
            ".gradle/caches",
            ".gradle/daemon",
            ".gradle/native",
            ".gradle/kotlin",
            ".gradle/workers",
            ".gradle/notifications",
            ".gradle/wrapper/dists",
            ".pub-cache"
        )
        for (relative in regenerableHomePaths) {
            removeOwned(File(home, relative), home)
        }

        // PRoot scratch and the generated DNS overlay are recreated on demand.
        for (name in listOf("bisho-proot-tmp", "bisho-local-build-network")) {
            removeOwned(File(cacheRoot, name), cacheRoot)
        }
        cacheRoot.listFiles()?.filter {
            it.isFile && (it.name.startsWith("bisho-engine-probe-") ||
                it.name.startsWith("bisho-build-") || it.name.endsWith(".pending"))
        }?.forEach { removeOwned(it, cacheRoot) }

        // Keep every APK referenced by a valid Debug/Release proof record.
        val engine = File(filesRoot, "bisho-local-build-engine")
        val artifacts = File(filesRoot, "bisho-local-build-artifacts").canonicalFile
        if (!artifacts.path.startsWith(filesRoot.path + File.separator)) {
            throw SecurityException("رفض تنظيف ملفات APK لأنها تشير إلى مسار خارج مساحة التطبيق.")
        }
        val protectedArtifacts = mutableSetOf<String>()
        for (proofName in listOf("local-build-debug-verification.json", "local-build-verification.json")) {
            try {
                val proof = File(engine, proofName)
                if (proof.isFile && proof.length() <= 256L * 1024L) {
                    val path = JSONObject(proof.readText()).optString("artifactPath")
                    if (path.isNotBlank()) protectedArtifacts.add(File(path).canonicalPath)
                }
            } catch (_: Exception) { }
        }
        artifacts.listFiles()?.filter { it.isFile }?.forEach { file ->
            val generatedArtifact = file.name.endsWith(".apk", true) ||
                file.name.endsWith(".pending") || file.name.endsWith(".tmp")
            if (generatedArtifact && file.canonicalPath !in protectedArtifacts) {
                removeOwned(file, artifacts)
            }
        }

        return mapOf(
            "success" to true,
            "freedBytes" to freedBytes,
            "removedItems" to removedItems,
            "message" to "تم تنظيف مخلفات البناء القابلة لإعادة الإنشاء. بقي المحرك وملفات إثباته سليمة."
        )
    }

    /** Restore executable mode bits on known toolchain entry points without changing file contents. */
    private fun repairKnownExecutablePermissions(engineDirectory: File, manifest: JSONObject): List<String> {
        val repaired = mutableListOf<String>()
        val relativePaths = mutableListOf(
            manifest.optString("flutterExecutable"),
            manifest.optString("javaExecutable"),
            manifest.optString("rootfsDirectory").trimEnd('/') + "/bin/sh",
            manifest.optString("androidSdkDirectory").trimEnd('/') + "/cmdline-tools/latest/bin/sdkmanager"
        )
        val sdk = manifest.optString("androidSdkDirectory").trimEnd('/')
        val buildTools = File(engineDirectory, sdk.removePrefix(engineDirectory.absolutePath).trimStart('/') + "/build-tools")
        buildTools.listFiles()?.filter { it.isDirectory }?.forEach { version ->
            for (tool in listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner")) {
                relativePaths.add(version.resolve(tool).relativeTo(engineDirectory).invariantSeparatorsPath)
            }
        }
        for (relative in relativePaths.filter { it.isNotBlank() }) {
            val file = resolveInside(engineDirectory, relative) ?: continue
            if (file.isFile && !file.canExecute()) {
                if (file.setExecutable(true, false) || file.canExecute()) repaired.add(relative)
            }
        }
        return repaired
    }

    private fun storageBytes(target: File): Long {
        if (!target.exists()) return 0L
        if (target.isFile) return target.length()
        var total = 0L
        target.walkTopDown().forEach { item ->
            if (item.isFile) total += item.length()
        }
        return total
    }

    /**
     * Read-only storage accounting. Keep active, previous and installing engine
     * trees separate so a retained rollback copy is visible.
     */
    private fun inspectStorageBreakdown(): List<Map<String, Any>> {
        val engine = File(filesDir, "bisho-local-build-engine")
        val rootfs = File(engine, "rootfs/alpine-aarch64")
        val engineBytes = storageBytes(engine)
        val rootfsBytes = storageBytes(rootfs)
        val known = setOf(
            "bisho-local-build-engine",
            "bisho-local-build-engine.previous",
            "bisho-local-build-engine.installing",
            "bisho-local-build-engine.failed",
            "bisho-local-build-home",
            "bisho-local-builds",
            "bisho-local-build-artifacts",
            "bisho-engine-downloads"
        )
        val otherBytes = filesDir.listFiles().orEmpty()
            .filter { it.name !in known }
            .sumOf { storageBytes(it) }
        return listOf(
            mapOf("label" to "Alpine RootFS", "bytes" to rootfsBytes),
            mapOf("label" to "أدوات Flutter وJava وAndroid SDK", "bytes" to (engineBytes - rootfsBytes).coerceAtLeast(0L)),
            mapOf("label" to "نسخة المحرك الاحتياطية", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.previous"))),
            mapOf("label" to "ملفات تثبيت المحرك المؤقتة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.installing"))),
            mapOf("label" to "نسخة المحرك الفاشلة المحفوظة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-engine.failed"))),
            mapOf("label" to "ذاكرة Gradle وPub", "bytes" to storageBytes(File(filesDir, "bisho-local-build-home"))),
            mapOf("label" to "مشاريع البناء المرحلية", "bytes" to storageBytes(File(filesDir, "bisho-local-builds"))),
            mapOf("label" to "ملفات APK الناتجة", "bytes" to storageBytes(File(filesDir, "bisho-local-build-artifacts"))),
            mapOf("label" to "تنزيلات المحرك", "bytes" to storageBytes(File(filesDir, "bisho-engine-downloads"))),
            mapOf("label" to "ملفات التطبيق الأخرى", "bytes" to otherBytes),
            mapOf("label" to "الملفات المؤقتة", "bytes" to storageBytes(cacheDir))
        )
    }

    private fun inspectLocalBuildEnvironment(): Map<String, Any> {
        val abi = Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"
        val freedBySafeRepair = repairSafeLocalBuildState()
        val storage = StatFs(filesDir.absolutePath).availableBytes
        val missing = mutableListOf<String>()

        val engineDirectory = File(filesDir, "bisho-local-build-engine")
        val manifest = File(engineDirectory, "engine-manifest.json")
        val engineJson = try { if (manifest.isFile) JSONObject(manifest.readText()) else null } catch (_: Exception) { null }
        val repairedExecutables = if (engineJson != null) repairKnownExecutablePermissions(engineDirectory, engineJson) else emptyList()
        val engineCheck = inspectToolchainManifest(engineDirectory, manifest, abi)
        val engineInstalled = engineCheck.first
        val requiredForCurrentState = if (engineInstalled) minimumBuildStorageBytes else engineInstallStorageBytes
        // Hardware compatibility is independent from temporary free-space readiness.
        // Low storage must not mislabel a supported ARM64 Android device as unsupported.
        val deviceSupported = abi == "arm64-v8a" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val storageReady = storage >= requiredForCurrentState

        if (abi != "arm64-v8a") {
            missing.add("المعمارية الحالية ($abi) غير مدعومة؛ المطلوب arm64-v8a.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            missing.add("يتطلب محرك البناء Android 10 أو أحدث.")
        }
        if (!storageReady) {
            missing.add(if (engineInstalled)
                "المساحة الحرة أقل من 2.5 GB؛ المشاريع الكبيرة قد تحتاج مساحة إضافية أثناء البناء."
            else "يلزم توفر حجم الحزمة الفعلية إضافة إلى 1 GB احتياطي؛ لا يوجد شرط ثابت قدره 20 GB.")
        }
        missing.addAll(engineCheck.second)

        fun verificationFailure(fileName: String, expectedMode: String): String? = try {
            val record = File(engineDirectory, fileName)
            if (!record.isFile || record.length() <= 0L) {
                "سجل إثبات $expectedMode غير موجود: $fileName"
            } else if (!manifest.isFile) {
                "بيان المحرك غير موجود أثناء فحص إثبات $expectedMode."
            } else {
                val verified = JSONObject(record.readText())
                val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
                val artifactPath = verified.optString("artifactPath")
                val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
                when {
                    artifact == null -> "سجل إثبات $expectedMode لا يحتوي مسار APK."
                    !artifact.path.startsWith(artifactRoot.path + File.separator) ->
                        "مسار APK المثبت في سجل إثبات $expectedMode خارج مساحة ملفات التطبيق."
                    !artifact.isFile || artifact.length() <= 0L ->
                        "ملف APK الذي يشير إليه سجل إثبات $expectedMode غير موجود أو فارغ."
                    verified.optString("abi") != abi ->
                        "معمارية سجل إثبات $expectedMode لا تطابق الجهاز الحالي."
                    verified.optString("mode") != expectedMode ->
                        "وضع البناء في سجل الإثبات لا يطابق $expectedMode."
                    verified.optLong("apkBytes", 0L) != artifact.length() ->
                        "حجم APK لا يطابق سجل إثبات $expectedMode."
                    !verified.optBoolean("signatureVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح التوقيع."
                    !verified.optBoolean("zipAligned", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح محاذاة ZIP."
                    !verified.optBoolean("badgingVerified", false) ->
                        "سجل إثبات $expectedMode لا يؤكد نجاح aapt2 badging."
                    !verified.optBoolean("installedAndLaunched", false) ->
                        "سجل إثبات $expectedMode لا يؤكد تثبيت APK وتشغيله."
                    verified.optString("manifestSha256") != sha256File(manifest) ->
                        "تغير بيان المحرك بعد اختبار $expectedMode؛ أعد الاختبار للتحقق من النسخة الحالية."
                    !verified.optString("artifactSha256").matches(Regex("^[a-fA-F0-9]{64}$")) ->
                        "بصمة APK في سجل إثبات $expectedMode غير صالحة."
                    !verified.optString("artifactSha256").equals(sha256File(artifact), ignoreCase = true) ->
                        "تغيرت بايتات APK المحفوظة بعد اختبار $expectedMode؛ يلزم إعادة الاختبار."
                    else -> null
                }
            }
        } catch (error: Exception) {
            "تعذر قراءة سجل إثبات $expectedMode: ${error.message ?: "خطأ غير معروف"}"
        }
        // Keep Debug proof independent from Release/AOT proof and storage capacity.
        val releaseProofPresent = verificationFailure("local-build-verification.json", "release") == null
        val debugVerificationFailure = verificationFailure("local-build-debug-verification.json", "debug")
        val debugProofPresent = debugVerificationFailure == null
        val releaseBuildVerified = releaseProofPresent
        val runtimeVerified = releaseBuildVerified
        val debugBuildVerified = debugProofPresent
        val canBuildLocally = deviceSupported && storageReady && engineInstalled && debugBuildVerified
        val message = when {
            !deviceSupported ->
                "هذا الجهاز لا يحقق متطلبات بيئة البناء المحلية: ${missing.joinToString(" ")}"
            !engineInstalled ->
                "الجهاز يحقق متطلبات العتاد الأولية، لكن بيئة Flutter/JDK/Android SDK غير مكتملة داخل التطبيق. ${missing.joinToString(" ")}"
            !debugBuildVerified ->
                "لم يعتمد اختبار Debug لهذا المحرك. السبب المحدد: ${debugVerificationFailure ?: "سجل الإثبات غير صالح."}"
            !storageReady ->
                "المحرك مثبت واختبار Flutter Debug معتمد بنجاح، لكن البناء المحلي متوقف مؤقتاً لحماية التخزين. المتاح ${"%.2f".format(storage / (1024.0 * 1024.0 * 1024.0))} GB والمطلوب ${"%.2f".format(requiredForCurrentState / (1024.0 * 1024.0 * 1024.0))} GB."
            !releaseBuildVerified ->
                "المحرك جاهز لبناء Debug المحلي. لم يتم اعتماد Release/AOT، وهو وضع منفصل غير مطلوب لبناء Debug."
            else -> "اجتاز المحرك اختباري Debug وRelease وإثبات APK على هذا الجهاز."
        }

        return mapOf(
            "deviceAbi" to abi,
            "androidVersion" to Build.VERSION.SDK_INT,
            "availableBytes" to StatFs(filesDir.absolutePath).availableBytes,
            "requiredStorageBytes" to requiredForCurrentState,
            "storageBreakdown" to inspectStorageBreakdown(),
            "automaticallyFreedBytes" to freedBySafeRepair,
            "automaticallyRepairedPermissions" to repairedExecutables,
            "engineInstallStorageBytes" to minimumBuildStorageBytes,
            "deviceSupported" to deviceSupported,
            "storageReady" to storageReady,
            "engineInstalled" to engineInstalled,
            "engineActivated" to canBuildLocally,
            "debugEngineActivated" to (deviceSupported && engineInstalled && debugBuildVerified),
            "debugVerificationFailure" to (debugVerificationFailure ?: ""),
            "alpineRootfsInstalled" to File(engineDirectory, "rootfs/alpine-aarch64/etc/alpine-release").let { it.isFile && it.readText().trim().startsWith("3.24.4") },
            "runtimeVerified" to runtimeVerified,
            "debugBuildVerified" to debugBuildVerified,
            "releaseBuildVerified" to releaseBuildVerified,
            "canBuildLocally" to canBuildLocally,
            "missingRequirements" to missing,
            "message" to message
        )
    }

    /**
     * Validate the layout of a future toolchain bundle. This does not
     * claim that Linux executables can run on Android; runtime execution and a
     * successful local APK build still require a separate device-side probe.
     */
    private fun inspectToolchainManifest(
        engineDirectory: File,
        manifest: File,
        deviceAbi: String
    ): Pair<Boolean, List<String>> {
        val missing = mutableListOf<String>()
        if (!manifest.isFile || manifest.length() == 0L || manifest.length() > 1024L * 1024L) {
            missing.add("لم يتم تثبيت بيان محرك بناء صالح أو تجاوز حجمه الحد الآمن.")
            return Pair(false, missing)
        }

        return try {
            val json = JSONObject(manifest.readText())
            if (json.optInt("schemaVersion", -1) != 1) {
                missing.add("إصدار بيان محرك البناء غير مدعوم.")
            }
            if (json.optString("abi") != deviceAbi) {
                missing.add("حزمة محرك البناء لا تطابق معمارية الهاتف.")
            }
            if (!json.optBoolean("debugBuildSupported", false)) {
                missing.add("الحزمة لم تجتز اختبار بناء Flutter Debug حقيقي عند تجهيزها؛ أعد تجهيزها باستخدام validate_and_pack.sh.")
            }
            if (json.opt("deviceRuntimeTestRequired") != true) {
                missing.add("بيان المحرك لا يفرض اختبار PRoot وبناء APK على الهاتف قبل التفعيل.")
            }
            if (json.has("releaseAotSupported") && json.opt("releaseAotSupported") !is Boolean) {
                missing.add("حقل releaseAotSupported في بيان المحرك يجب أن يكون true أو false.")
            }

            val launcher = resolveProotLauncher(engineDirectory, json)
            val rootfs = resolveInside(engineDirectory, json.optString("rootfsDirectory"))
            val flutter = resolveInside(engineDirectory, json.optString("flutterExecutable"))
            val java = resolveInside(engineDirectory, json.optString("javaExecutable"))
            val sdk = resolveInside(engineDirectory, json.optString("androidSdkDirectory"))

            if (rootfs != null && rootfs.isDirectory) {
                val prefix = rootfs.canonicalPath + File.separator
                for ((label, candidate) in listOf("Flutter" to flutter, "Java" to java, "Android SDK" to sdk)) {
                    if (candidate != null && !candidate.canonicalPath.startsWith(prefix)) {
                        missing.add("مسار $label يجب أن يكون داخل نظام Linux الجذري.")
                    }
                }
            }

            if (launcher == null || !launcher.isFile || !launcher.canExecute()) {
                missing.add("مشغل بيئة Linux المدمجة غير موجود أو غير قابل للتنفيذ.")
            }
            if (rootfs == null || !rootfs.isDirectory) {
                missing.add("نظام ملفات Linux الجذري غير مثبت.")
            } else if (!File(rootfs, "bin/sh").isFile || !File(rootfs, "bin/sh").canExecute()) {
                missing.add("نظام Linux الجذري لا يحتوي /bin/sh قابلًا للتنفيذ.")
            }
            if (flutter == null || !flutter.isFile || !flutter.canExecute()) {
                missing.add("ملف Flutter التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (java == null || !java.isFile || !java.canExecute()) {
                missing.add("ملف Java التنفيذي غير موجود أو لا يملك صلاحية التنفيذ.")
            }
            if (sdk == null || !sdk.isDirectory) {
                missing.add("مجلد Android SDK غير موجود.")
            } else {
                for (component in listOf("platforms", "build-tools", "platform-tools", "licenses", "cmdline-tools/latest/bin")) {
                    if (!File(sdk, component).isDirectory) missing.add("Android SDK يفتقد مجلد $component.")
                }
                val hasAndroidLicense = File(sdk, "licenses/android-sdk-license").let { it.isFile && it.length() > 0L }
                if (!hasAndroidLicense) missing.add("ملف موافقة Android SDK license غير موجود؛ أكمِل قبول التراخيص ضمن حزمة المحرك.")
                val hasPlatformJar = File(sdk, "platforms").listFiles()?.any { platform ->
                    platform.isDirectory && File(platform, "android.jar").isFile
                } == true
                if (!hasPlatformJar) missing.add("Android SDK لا يحتوي منصة Android مكتملة بملف android.jar.")
                if (!File(sdk, "cmdline-tools/latest/bin/sdkmanager").isFile ||
                    !File(sdk, "cmdline-tools/latest/bin/sdkmanager").canExecute()) {
                    missing.add("Android SDK يفتقد أداة sdkmanager القابلة للتنفيذ.")
                }
                val hasBuildTools = File(sdk, "build-tools").listFiles()?.any { version ->
                    version.isDirectory && listOf("aapt2", "aidl", "zipalign", "split-select", "apksigner").all { tool ->
                        val file = File(version, tool)
                        file.isFile && file.canExecute()
                    }
                } == true
                if (!hasBuildTools) missing.add("لا توجد أدوات Build Tools كاملة قابلة للتنفيذ (aapt2/aidl/zipalign/apksigner).")
            }

            // Full SHA-256 validation runs before install/probe/build. Avoid hashing
            // multi-gigabyte toolchains during every screen-open readiness check.
            val valid = missing.isEmpty()
            Pair(valid, missing)
        } catch (_: Exception) {
            missing.add("تعذر قراءة بيان محرك البناء أو أن تنسيقه غير صالح.")
            Pair(false, missing)
        }
    }

    /** Install the smoke APK through Android's user-confirmed PackageInstaller flow, then launch it. */
    private fun installAndLaunchSmokeApk(apk: File, expectedPackageName: String, expectedActivityName: String) {
        if (!apk.isFile || apk.length() <= 0L) throw IllegalArgumentException("ملف APK التجريبي غير صالح.")
        if (expectedActivityName.isBlank()) throw IllegalArgumentException("اسم نشاط APK التجريبي غير صالح.")
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            emitBuildEvent("يلزم السماح لـBisho IDE بتثبيت تطبيق الاختبار؛ ستُفتح إعدادات Android لهذا المصدر.")
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            runOnUiThread { startActivity(settingsIntent) }
            var attempts = 0
            while (attempts < 180 && !packageManager.canRequestPackageInstalls()) {
                Thread.sleep(1000)
                attempts++
            }
            if (!packageManager.canRequestPackageInstalls()) {
                throw IllegalStateException("لم يُسمح لـBisho IDE بتثبيت تطبيق الاختبار؛ فعّل السماح بالتثبيت من هذا المصدر.")
            }
        }

        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(expectedPackageName)
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val action = "$packageName.BISHO_ENGINE_INSTALL_STATUS.$sessionId"
        val statusLatch = CountDownLatch(1)
        val statusCode = AtomicInteger(PackageInstaller.STATUS_FAILURE)
        val statusMessage = AtomicReference("")
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val confirmation = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                    }
                    if (confirmation == null) {
                        statusCode.set(PackageInstaller.STATUS_FAILURE)
                        statusMessage.set("لم يُرجع Android شاشة تأكيد تثبيت APK.")
                        statusLatch.countDown()
                    } else {
                        emitBuildEvent("بانتظار موافقتك على تثبيت تطبيق الاختبار في شاشة Android.")
                        runOnUiThread { startActivity(confirmation) }
                    }
                } else {
                    statusCode.set(status)
                    statusMessage.set(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "")
                    statusLatch.countDown()
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            this, sessionId, Intent(action).setPackage(packageName), pendingFlags
        )
        try {
            FileInputStream(apk).use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(callback.intentSender)
            if (!statusLatch.await(180, TimeUnit.SECONDS)) {
                throw IllegalStateException("انتهت مهلة تأكيد تثبيت APK التجريبي.")
            }
            if (statusCode.get() != PackageInstaller.STATUS_SUCCESS) {
                throw IllegalStateException("فشل تثبيت APK التجريبي: " + statusMessage.get())
            }
        } finally {
            session.close()
            try { unregisterReceiver(receiver) } catch (_: Exception) { }
        }

        val activityClass = when {
            expectedActivityName.startsWith(".") -> expectedPackageName + expectedActivityName
            !expectedActivityName.contains(".") -> "$expectedPackageName.$expectedActivityName"
            else -> expectedActivityName
        }
        if (!activityClass.startsWith("$expectedPackageName.")) {
            throw SecurityException("نشاط التشغيل في APK لا يتبع اسم الحزمة الذي تم التحقق منه.")
        }
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setComponent(ComponentName(expectedPackageName, activityClass))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val launchLatch = CountDownLatch(1)
        val launchError = AtomicReference<String?>(null)
        runOnUiThread {
            try {
                startActivity(launchIntent)
            } catch (error: Exception) {
                launchError.set(error.message ?: "تعذر تشغيل تطبيق الاختبار.")
            } finally {
                launchLatch.countDown()
            }
        }
        if (!launchLatch.await(15, TimeUnit.SECONDS)) throw IllegalStateException("انتهت مهلة تشغيل تطبيق الاختبار.")
        launchError.get()?.let { throw IllegalStateException(it) }
        // Android 5+ restricts visibility of other apps' processes. On Android 11,
        // runningAppProcesses may omit a foreground smoke-test app even while its
        // Activity is visibly running. Verify installation and launchability through
        // PackageManager, then treat a successful explicit startActivity handoff as
        // the launch check instead of requiring cross-app process visibility.
        val installedApplication = try {
            packageManager.getApplicationInfo(expectedPackageName, 0)
        } catch (_: Exception) {
            throw IllegalStateException("أكد Android تثبيت APK، لكن تعذر العثور على حزمة تطبيق الاختبار.")
        }
        if (!installedApplication.enabled) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار لكنه معطّل في Android.")
        }
        val resolvedLaunch = packageManager.resolveActivity(launchIntent, 0)
        if (resolvedLaunch?.activityInfo?.packageName != expectedPackageName) {
            throw IllegalStateException("تم تثبيت تطبيق الاختبار، لكن Android لم يعد يتعرف على نشاط التشغيل.")
        }
        emitBuildEvent("أكد Android تثبيت تطبيق الاختبار وقَبِل طلب تشغيله: $expectedPackageName")
    }

    /** Resolve the immutable PRoot executable extracted by Android from the signed APK.
     * Android 10+ SELinux blocks execve() from writable app_data_file paths even
     * when chmod 0755 succeeds. Native libraries are extracted under /data/app
     * and carry the apk_data_file label that permits execution.
     */
    private fun resolveProotLauncher(engineDirectory: File, manifest: JSONObject): File {
        if (manifest.optString("runtimeLauncher") != "runtime/proot") {
            throw SecurityException("مسار PRoot في بيان المحرك غير مطابق.")
        }
        val archived = resolveInside(engineDirectory, "runtime/proot")
            ?: throw SecurityException("ملف PRoot داخل المحرك غير صالح.")
        if (!archived.isFile || archived.length() <= 0L) {
            throw IllegalStateException("ملف PRoot داخل حزمة المحرك غير موجود.")
        }
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        val executable = File(nativeDirectory, "libproot.so").canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            !executable.isFile || executable.length() <= 0L) {
            throw IllegalStateException(
                "ملف PRoot الأصلي غير مثبت داخل مكتبات APK؛ أعد تثبيت نسخة التطبيق التي تتضمن libproot.so."
            )
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("Android لم يمنح ملف PRoot المضمّن صلاحية التنفيذ من مجلد مكتبات APK.")
        }
        return executable
    }

    /** Verify that the APK-packaged PRoot is executable from Android's native library directory. */
    private fun prepareProotLauncher(launcher: File) {
        val executable = launcher.canonicalFile
        val nativeDirectory = File(applicationInfo.nativeLibraryDir).canonicalFile
        if (!executable.path.startsWith(nativeDirectory.path + File.separator) ||
            executable.name != "libproot.so" || !executable.isFile) {
            throw SecurityException("يجب تشغيل PRoot من مجلد مكتبات APK الأصلي، وليس من ملفات المحرك القابلة للكتابة.")
        }
        if (!Os.access(executable.absolutePath, OsConstants.X_OK)) {
            throw SecurityException("ملف PRoot المضمّن في APK غير قابل للتنفيذ؛ تحقق من إعداد استخراج مكتبات APK.")
        }
    }

    /**
     * Alpine minirootfs archives may omit /tmp. PRoot needs a real guest /tmp,
     * while its glue-rootfs and f2fs probe files must live in writable Android
     * app cache. Keep the two temporary locations explicit and separate.
     */
    /**
     * Android extraction can preserve a shell symlink while leaving its target
     * without execute bits on some filesystems. PRoot then reports EACCES for
     * /usr/bin/sh even though /bin/sh exists. Repair the resolved shell and
     * every parent directory explicitly before any guest command is launched.
     */
    private fun ensureRootfsShellExecutable(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")

        fun makeSearchable(relative: String) {
            val path = File(root, relative)
            if (!path.exists() || !path.isDirectory) {
                throw IllegalStateException("مجلد تشغيل shell غير موجود: /$relative")
            }
            val canonical = path.canonicalFile
            if (!canonical.path.startsWith(root.path + File.separator)) {
                throw SecurityException("مجلد تشغيل shell يشير خارج RootFS: /$relative")
            }
            // PRoot resolves /usr/bin/sh through every directory in this chain.
            // Repair search bits on the lexical path as well as on the final target.
            Os.chmod(canonical.absolutePath, 0x1ed) // 0755
            if (!Os.access(canonical.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("مجلد /$relative لا يملك صلاحية العبور والتنفيذ.")
            }
        }

        // Both Alpine's /bin/sh and the /usr/bin/sh path reported by PRoot
        // must be traversable. /usr/bin/sh is commonly a symlink to BusyBox.
        makeSearchable("bin")
        makeSearchable("usr")
        makeSearchable("usr/bin")

        val shellCandidates = listOf(File(root, "bin/sh"), File(root, "usr/bin/sh"))
        val validTargets = shellCandidates.mapNotNull { shell ->
            if (!shell.exists()) return@mapNotNull null
            val target = shell.canonicalFile
            if (!target.path.startsWith(root.path + File.separator) || !target.isFile) {
                throw SecurityException("هدف ${shell.relativeTo(root)} غير صالح أو خارج RootFS.")
            }
            Os.chmod(target.absolutePath, 0x1ed) // 0755
            var parent = target.parentFile
            while (parent != null && parent.canonicalFile != root) {
                if (!parent.isDirectory || !parent.canonicalPath.startsWith(root.path + File.separator)) {
                    throw SecurityException("مجلد أب غير صالح لملف shell.")
                }
                Os.chmod(parent.absolutePath, 0x1ed)
                parent = parent.parentFile
            }
            if (!Os.access(target.absolutePath, OsConstants.X_OK)) {
                throw IllegalStateException("ملف shell لا يملك صلاحية التنفيذ بعد إصلاح POSIX.")
            }
            target
        }
        if (validTargets.isEmpty()) throw IllegalStateException("لم يتم العثور على /bin/sh أو /usr/bin/sh داخل RootFS.")
        return validTargets.first()
    }

    /** Collect host-side evidence for PRoot EACCES without changing engine files. */
    private fun rootfsExecutionDiagnostics(rootfs: File, prootTmp: File): String {
        val root = rootfs.canonicalFile
        val out = StringBuilder("\n--- PRoot execution diagnostics ---\n")
        fun describe(label: String, file: File) {
            try {
                val stat = Os.stat(file.absolutePath)
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" canonical=").append(file.canonicalPath)
                    .append(" exists=").append(file.exists())
                    .append(" file=").append(file.isFile)
                    .append(" dir=").append(file.isDirectory)
                    .append(" readable=").append(Os.access(file.absolutePath, OsConstants.R_OK))
                    .append(" executable=").append(Os.access(file.absolutePath, OsConstants.X_OK))
                    .append(" mode=").append(Integer.toOctalString(stat.st_mode and 0xFFF))
                    .append(" uid=").append(stat.st_uid).append(" gid=").append(stat.st_gid).append('\n')
            } catch (e: Exception) {
                out.append(label).append(": path=").append(file.absolutePath)
                    .append(" ERROR=").append(e.message).append('\n')
            }
        }
        out.append("rootfs=").append(root.absolutePath).append('\n')
        listOf("", "bin", "bin/sh", "usr", "usr/bin", "usr/bin/sh").forEach { rel ->
            describe(if (rel.isEmpty()) "root" else "/$rel", if (rel.isEmpty()) root else File(root, rel))
        }
        for (rel in listOf("bin/sh", "usr/bin/sh")) {
            val file = File(root, rel)
            try {
                out.append("symlink /").append(rel).append(" -> ")
                    .append(Os.readlink(file.absolutePath)).append('\n')
            } catch (_: Exception) {
                out.append("symlink /").append(rel).append(": not-a-link-or-unreadable\n")
            }
        }
        describe("PROOT_TMP_DIR", prootTmp)
        try {
            val mounts = File("/proc/self/mountinfo").readLines()
            val candidates = mounts.filter { line ->
                val mountPoint = line.split(' ').getOrNull(4)?.replace("\\\\040", " ")
                mountPoint != null && (root.path.startsWith(mountPoint) || prootTmp.canonicalPath.startsWith(mountPoint))
            }.sortedByDescending { it.split(' ').getOrNull(4)?.length ?: 0 }.take(4)
            out.append("matching mounts:\n")
            candidates.forEach { out.append(it).append('\n') }
        } catch (e: Exception) {
            out.append("mountinfo ERROR=").append(e.message).append('\n')
        }
        return out.toString().take(9000)
    }

    private fun ensureGuestTmpDirectory(rootfs: File): File {
        val root = rootfs.canonicalFile
        if (!root.isDirectory) throw IllegalStateException("نظام Linux الجذري غير موجود.")
        val directory = File(root, "tmp")
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء /tmp داخل نظام Linux.")
        }
        val canonical = directory.canonicalFile
        if (!canonical.path.startsWith(root.path + File.separator) || !canonical.isDirectory) {
            throw SecurityException("مسار /tmp داخل RootFS غير آمن.")
        }
        Os.chmod(canonical.absolutePath, 0x3ff) // 01777: sticky, world-writable temp directory
        if (!canonical.canWrite()) {
            throw IllegalStateException("مجلد /tmp داخل Linux غير قابل للكتابة.")
        }
        return canonical
    }

    private fun ensureProotTmpDirectory(): File {
        val directory = File(cacheDir, "bisho-proot-tmp").canonicalFile
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء مجلد الملفات المؤقتة الخاص بـPRoot.")
        }
        if (!directory.isDirectory || !directory.canWrite()) {
            throw IllegalStateException("مجلد الملفات المؤقتة الخاص بـPRoot غير قابل للكتابة.")
        }
        // Verify the host bind-mount source independently before launching PRoot.
        val probe = File.createTempFile(".bisho-proot-host-write-", ".probe", directory)
        try {
            val expected = "bisho-proot-host-ok"
            FileOutputStream(probe, false).use { output ->
                output.write(expected.toByteArray(Charsets.UTF_8))
                output.fd.sync()
            }
            if (probe.readText(Charsets.UTF_8) != expected) {
                throw IllegalStateException("فشل التحقق من قراءة بيانات اختبار مجلد PRoot المؤقت على Android.")
            }
        } catch (error: Exception) {
            throw IllegalStateException(
                "فشل اختبار الكتابة والقراءة في مجلد PRoot المؤقت على Android: ${error.message ?: error.javaClass.simpleName}",
                error
            )
        } finally {
            if (probe.exists() && !probe.delete()) probe.deleteOnExit()
        }
        return directory
    }

    private data class GuestNetworkOverlay(val resolver: File, val hosts: File)

    /**
     * Resolve guest repository hosts through Android's active Network and keep
     * the result in app-owned cache files. PRoot bind-mounts these files over
     * /etc/resolv.conf and /etc/hosts, so the installed RootFS is never edited.
     */
    private fun refreshGuestResolver(): GuestNetworkOverlay {
        val connectivity = getSystemService(ConnectivityManager::class.java)
            ?: throw IllegalStateException("تعذر الوصول إلى إعدادات شبكة Android.")
        val network = connectivity.activeNetwork
            ?: throw IllegalStateException("لا توجد شبكة نشطة لاختبار تنزيل حزم Flutter.")
        val linkProperties = connectivity.getLinkProperties(network)
            ?: throw IllegalStateException("تعذر قراءة إعدادات DNS للشبكة النشطة.")
        val dnsServers = linkProperties.dnsServers
            .mapNotNull { it.hostAddress?.substringBefore('%') }
            .filter { it.isNotBlank() }
            .distinct()
        if (dnsServers.isEmpty()) {
            throw IllegalStateException("الشبكة النشطة لا تعلن خوادم DNS قابلة للاستخدام.")
        }

        val overlayDirectory = File(cacheDir, "bisho-local-build-network").canonicalFile
        if (!overlayDirectory.exists() && !overlayDirectory.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء إعدادات الشبكة المؤقتة للبناء المحلي.")
        }
        val resolver = File(overlayDirectory, "resolv.conf")
        val hosts = File(overlayDirectory, "hosts")
        val resolverContent = dnsServers.joinToString(separator = "\n", postfix = "\n") {
            "nameserver $it"
        }
        FileOutputStream(resolver, false).use { output ->
            output.write(resolverContent.toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }

        // Rebuild hosts from scratch on every run: never retain stale IPs from
        // a previous Wi-Fi/mobile network or append duplicate entries forever.
        val repositories = listOf(
            "pub.dev", "storage.googleapis.com", "services.gradle.org",
            "downloads.gradle.org", "repo.maven.apache.org", "repo1.maven.org",
            "dl.google.com", "maven.google.com", "plugins.gradle.org",
            "plugins-artifacts.gradle.org", "github.com", "objects.githubusercontent.com",
            "raw.githubusercontent.com"
        )
        val hostEntries = StringBuilder("127.0.0.1 localhost\n::1 localhost\n")
        for (host in repositories) {
            try {
                network.getAllByName(host).forEach { address ->
                    hostEntries.append(address.hostAddress.substringBefore('%'))
                        .append(' ').append(host).append('\n')
                }
            } catch (error: Exception) {
                emitBuildEvent(
                    "تعذر حل اسم المستودع $host عبر DNS الخاص بـAndroid: ${error.message ?: "غير معروف"}",
                    true
                )
            }
        }
        FileOutputStream(hosts, false).use { output ->
            output.write(hostEntries.toString().toByteArray(Charsets.UTF_8))
            output.fd.sync()
        }
        return GuestNetworkOverlay(resolver, hosts)
    }

    /** Provide the id utility in guest PATH when a minimal RootFS omits it. */
    private fun ensureGuestIdHelper(rootfs: File, persistentHome: File) {
        val helperBin = File(persistentHome, "bin")
        if (!helperBin.exists() && !helperBin.mkdirs()) {
            throw IllegalStateException("تعذر إنشاء أدوات مساعدة لبيئة Flutter.")
        }
        val guestId = listOf(File(rootfs, "usr/bin/id"), File(rootfs, "bin/id"))
            .any { it.isFile && it.canExecute() }
        if (guestId) return

        val shim = buildString {
            append("#!/bin/sh\n")
            append("case \"")
            append('$')
            append("1\" in\n")
            append("  -u|-ur) echo 0 ;;\n")
            append("  -g|-gr|-G) echo 0 ;;\n")
            append("  -un|-nu|-gn|-ng) echo root ;;\n")
            append("  *) echo 'uid=0(root) gid=0(root) groups=0(root)' ;;\n")
            append("esac\n")
        }
        val idShim = File(helperBin, "id")
        idShim.writeText(shim)
        if (!idShim.setExecutable(true, false) && !idShim.canExecute()) {
            throw IllegalStateException("تعذر تجهيز بديل id داخل مساحة البناء الخاصة بالتطبيق.")
        }

        // PRoot startup scripts may call id before HOME is mounted into PATH.
        // Supply the missing utility inside this app-owned RootFS without
        // changing any packaged binary or the signed PRoot executable.
        val guestBin = File(rootfs, "usr/bin")
        if (!guestBin.exists() && !guestBin.mkdirs()) {
            throw IllegalStateException("تعذر تجهيز أدوات Linux المساعدة داخل RootFS.")
        }
        val guestShim = File(guestBin, "id")
        guestShim.writeText(shim)
        if (!guestShim.setExecutable(true, false) && !guestShim.canExecute()) {
            throw IllegalStateException("تعذر تفعيل أداة id داخل بيئة Linux.")
        }
    }

    private fun hasDeviceVerification(engineDirectory: File, manifest: File, mode: String): Boolean = try {
        val name = if (mode == "release") "local-build-verification.json" else "local-build-debug-verification.json"
        val record = File(engineDirectory, name)
        if (!record.isFile || !manifest.isFile) false else {
            val verified = JSONObject(record.readText())
            val artifactRoot = File(filesDir, "bisho-local-build-artifacts").canonicalFile
            val artifactPath = verified.optString("artifactPath")
            val artifact = if (artifactPath.isBlank()) null else File(artifactPath).canonicalFile
            artifact != null && artifact.path.startsWith(artifactRoot.path + File.separator) &&
                artifact.isFile && artifact.length() > 0L &&
                verified.optString("abi") == (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown") &&
                verified.optString("mode") == mode &&
                verified.optLong("apkBytes", 0L) == artifact.length() &&
                verified.optBoolean("signatureVerified", false) &&
                verified.optBoolean("zipAligned", false) &&
                verified.optBoolean("badgingVerified", false) &&
                verified.optBoolean("installedAndLaunched", false) &&
                verified.optString("manifestSha256") == sha256File(manifest) &&
                verified.optString("artifactSha256") == sha256File(artifact)
        }
    } catch (_: Exception) { false }

    private fun verifyCriticalFileHashes(engineDirectory: File, json: JSONObject): String? {
        if (json.optString("prootSource") != "termux/proot" || json.optString("prootVersion") != "5.1.107.80") {
            return "مصدر أو إصدار PRoot في بيان المحرك غير مطابق للإصدار المعتمد."
        }
        val hashes = json.optJSONObject("criticalFileSha256")
            ?: return "بيان المحرك يفتقد بصمات SHA-256 للملفات التنفيذية الحرجة."
        val rootfs = json.optString("rootfsDirectory").trimEnd('/')
        val sdk = json.optString("androidSdkDirectory").trimEnd('/')
        val prootCommit = json.optString("prootSourceCommit")
        val prootCommitFile = resolveInside(engineDirectory, "runtime/PROOT_UPSTREAM_COMMIT.txt")
        val prootLicense = resolveInside(engineDirectory, "runtime/PROOT_COPYING")
        val shmemLicense = resolveInside(engineDirectory, "runtime/PROOT_SHMEM_LICENSE")
        if (!prootCommit.matches(Regex("^[a-fA-F0-9]{40}$")) || prootCommitFile == null ||
            !prootCommitFile.isFile || prootCommitFile.readText().trim() != prootCommit ||
            prootLicense == null || !prootLicense.isFile || prootLicense.length() == 0L ||
            shmemLicense == null || !shmemLicense.isFile || shmemLicense.length() == 0L) {
            return "بصمة مصدر PRoot أو أحد ملفات الترخيص غير موجود أو لا يطابق بيان المحرك."
        }
        val flutter = json.optString("flutterExecutable")
        val flutterRoot = flutter.substringBeforeLast("/bin/flutter", "")
        val buildTools = json.optString("androidBuildToolsVersion")
        if (rootfs.isBlank() || sdk.isBlank() || flutterRoot.isBlank() ||
            !buildTools.matches(Regex("^[0-9]+(\\.[0-9]+)*$"))) {
            return "مسارات أو إصدار Build Tools في بيان المحرك غير صالح للتحقق من البصمات."
        }
        val required = listOf(
            json.optString("runtimeLauncher"),
            "runtime/PROOT_UPSTREAM_COMMIT.txt",
            "runtime/PROOT_BUILD_PROVENANCE.txt",
            "$rootfs/bin/sh",
            flutter,
            "$flutterRoot/bin/cache/dart-sdk/bin/dart",
            json.optString("javaExecutable"),
            "$sdk/cmdline-tools/latest/bin/sdkmanager",
            "$sdk/build-tools/$buildTools/aapt2",
            "$sdk/build-tools/$buildTools/aidl",
            "$sdk/build-tools/$buildTools/zipalign",
            "$sdk/build-tools/$buildTools/apksigner"
        ).distinct()
        if (required.size != 12 || hashes.length() != required.size) {
            return "قائمة بصمات المحرك لا تطابق الملفات الحرجة المطلوبة."
        }
        for (relative in required) {
            val expected = hashes.optString(relative)
            if (!expected.matches(Regex("^[a-fA-F0-9]{64}$"))) {
                return "بصمة SHA-256 مفقودة أو غير صالحة للملف: $relative"
            }
            val file = resolveInside(engineDirectory, relative)
                ?: return "مسار ملف حرج غير آمن في بيان المحرك: $relative"
            if (!file.isFile) return "الملف الحرج غير موجود: $relative"
            val actual = sha256File(file)
            if (!actual.equals(expected, ignoreCase = true)) {
                return "فشلت مطابقة SHA-256 للملف الحرج: $relative"
            }
        }
        return null
    }

    private fun sha256File(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun resolveInside(root: File, relativePath: String): File? {
        if (relativePath.isBlank() || relativePath.startsWith('/') || relativePath.contains('\\')) return null
        if (relativePath.split('/').any { it.isBlank() || it == "." || it == ".." }) return null
        return try {
            val canonicalRoot = root.canonicalFile
            val candidate = File(canonicalRoot, relativePath).canonicalFile
            val prefix = canonicalRoot.path + File.separator
            if (candidate.path.startsWith(prefix)) candidate else null
        } catch (_: Exception) {
            null
        }
    }
}
