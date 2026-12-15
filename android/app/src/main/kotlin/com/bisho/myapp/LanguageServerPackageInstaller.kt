package com.bisho.myapp

import android.content.Context
import android.os.StatFs
import android.system.Os
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.nio.file.Files
import java.nio.file.Paths
import org.apache.commons.compress.archivers.tar.TarArchiveInputStream
import org.apache.commons.compress.compressors.gzip.GzipCompressorInputStream

/** Installs isolated LSP packages into the existing Alpine rootfs. */
internal class LanguageServerPackageInstaller(
    private val context: Context,
    private val runtimeHost: LanguageRuntimeHost
) {
    companion object {
        private const val MAX_ENTRIES = 30000
        private const val MAX_EXPANDED_BYTES = 1024L * 1024L * 1024L
        private const val SAFETY_RESERVE_BYTES = 256L * 1024L * 1024L
        private const val SAFETY_RESERVE_INODES = 4096L
    }

    /** Remove only an allow-listed optional server package from the shared rootfs. */
    fun remove(packageId: String): Map<String, Any> {
        val allowed = setOf("pyright", "typescript-language-server", "gopls", "clangd", "rust-analyzer")
        if (packageId !in allowed) {
            throw IllegalArgumentException("معرّف حزمة خادم اللغة غير معتمد.")
        }
        if (!runtimeHost.rootfsInstalled()) {
            throw IllegalStateException("محرك Alpine الحالي غير جاهز.")
        }
        val root = runtimeHost.rootfsDirectory().canonicalFile
        val serversRoot = File(root, "opt/bisho/language-servers").canonicalFile
        if (!serversRoot.path.startsWith(root.path + File.separator)) {
            throw SecurityException("مسار حزم خوادم اللغات غير صالح.")
        }
        val expectedPackageDirectory = File(serversRoot, packageId).absoluteFile.toPath().normalize().toFile()
        val packageDirectory = File(serversRoot, packageId).canonicalFile
        if (packageDirectory.path != expectedPackageDirectory.path) {
            throw SecurityException("تم رفض رابط رمزي لمسار حزمة خادم اللغة.")
        }
        if (!packageDirectory.exists()) {
            return mapOf(
                "success" to true,
                "packageId" to packageId,
                "removed" to false,
                "message" to "حزمة خادم اللغة غير مثبتة بالفعل."
            )
        }
        if (!packageDirectory.deleteRecursively()) {
            throw IllegalStateException("تعذر إزالة ملفات خادم اللغة؛ لم يتم تغيير حزم المحركات المشتركة.")
        }
        return mapOf(
            "success" to true,
            "packageId" to packageId,
            "removed" to true,
            "message" to "تمت إزالة خادم اللغة الاختياري وتحرير مساحته من محرك Alpine الحالي."
        )
    }

    fun install(archivePath: String, manifestJson: String, expectedPackageId: String): Map<String, Any> {
        if (!runtimeHost.rootfsInstalled()) {
            throw IllegalStateException("يجب تجهيز محرك Alpine الحالي أولاً.")
        }
        val metadata = LanguageServerPackagePolicy.parse(manifestJson, expectedPackageId)
        for (dependency in metadata.runtimeDependencies) {
            if (!runtimeHost.isRuntimePackInstalled(dependency)) {
                throw IllegalStateException(
                    "يتطلب " + metadata.packageId + " حزمة " + dependency +
                        " المثبتة مسبقاً. ثبّت بيئة اللغة أولاً؛ لن يتم تنزيلها تلقائياً."
                )
            }
        }

        val downloads = File(context.filesDir, "bisho-language-server-downloads").canonicalFile
        val archive = File(archivePath).canonicalFile
        if (!archive.path.startsWith(downloads.path + File.separator) ||
            !archive.isFile || archive.length() != metadata.archiveSizeBytes) {
            throw SecurityException("ملف حزمة خادم اللغة خارج مجلد التنزيل أو حجمه غير مطابق.")
        }
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(archive).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
        if (actualSha != metadata.sha256) {
            throw SecurityException("فشلت مطابقة SHA-256 لحزمة " + metadata.packageId + ".")
        }

        val stat = StatFs(context.filesDir.absolutePath)
        val availableInodes = Os.statvfs(context.filesDir.absolutePath).f_favail
        val requiredBytes = metadata.archiveSizeBytes + metadata.expandedSizeBytes + SAFETY_RESERVE_BYTES
        if (stat.availableBytes < requiredBytes) {
            throw IllegalStateException(
                "المساحة غير كافية لتثبيت " + metadata.packageId + ": " +
                    "المطلوب " + requiredBytes / (1024 * 1024) + " MB، " +
                    "المتاح " + stat.availableBytes / (1024 * 1024) + " MB."
            )
        }
        if (availableInodes < SAFETY_RESERVE_INODES) {
            throw IllegalStateException("عدد inodes المتاح منخفض جداً لتثبيت خادم اللغة بأمان.")
        }

        val root = runtimeHost.rootfsDirectory().canonicalFile
        if (!root.isDirectory || !root.path.startsWith(context.filesDir.canonicalPath + File.separator)) {
            throw SecurityException("جذر Alpine غير صالح لتثبيت حزمة خادم اللغة.")
        }
        val prefixRelative = metadata.installPrefix.removePrefix("/")
        val target = File(root, prefixRelative).canonicalFile
        val parent = target.parentFile ?: throw SecurityException("مسار حزمة خادم اللغة غير صالح.")
        val staging = File(parent, metadata.version + ".installing").canonicalFile
        val previous = File(parent, metadata.version + ".previous").canonicalFile
        val serversRoot = File(root, "opt/bisho/language-servers").canonicalFile
        if (!serversRoot.path.startsWith(root.path + File.separator)) {
            throw SecurityException("جذر حزم خوادم اللغات غير صالح.")
        }
        val expectedServerBase = File(serversRoot, metadata.packageId).absoluteFile.toPath().normalize().toFile()
        val serverBase = File(serversRoot, metadata.packageId).canonicalFile
        if (serverBase.path != expectedServerBase.path) {
            throw SecurityException("تم رفض رابط رمزي لمسار حزمة خادم اللغة.")
        }
        if (!target.path.startsWith(serverBase.path + File.separator) ||
            !staging.path.startsWith(serverBase.path + File.separator) ||
            !previous.path.startsWith(serverBase.path + File.separator)) {
            throw SecurityException("مسار تثبيت خادم اللغة يخرج عن مجلد الحزم المعتمد.")
        }
        if (staging.exists() && !staging.deleteRecursively()) {
            throw IllegalStateException("تعذر تنظيف تثبيت سابق غير مكتمل.")
        }
        if (!staging.mkdirs()) throw IllegalStateException("تعذر إنشاء مجلد التثبيت المؤقت.")
        var expanded = 0L
        var entryCount = 0
        val seen = HashSet<String>()
        val stagingPath = staging.toPath().normalize()
        val prefixPath = Paths.get(prefixRelative).normalize()
        try {
            TarArchiveInputStream(
                GzipCompressorInputStream(BufferedInputStream(FileInputStream(archive), 256 * 1024))
            ).use { tar ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    val entry = tar.nextTarEntry ?: break
                    entryCount++
                    if (entryCount > MAX_ENTRIES) {
                        throw SecurityException("أرشيف خادم اللغة يحتوي عدداً مفرطاً من العناصر.")
                    }
                    var clean = entry.name.replace('\\', '/').removeSuffix("/")
                    while (clean.startsWith("./")) clean = clean.removePrefix("./")
                    if (clean.isBlank() || clean.startsWith("/") || clean.contains('\u0000') ||
                        clean.split('/').any { it.isBlank() || it == "." || it == ".." }) {
                        throw SecurityException("مسار TAR غير آمن: " + entry.name)
                    }
                    val archiveEntryPath = Paths.get(clean).normalize()
                    if (archiveEntryPath.startsWith("..")) {
                        throw SecurityException("عنصر TAR يخرج عن جذر الحزمة.")
                    }
                    if (archiveEntryPath == prefixPath || prefixPath.startsWith(archiveEntryPath)) {
                        if (!entry.isDirectory) {
                            throw SecurityException("عنصر غير مجلد أعلى مسار الحزمة.")
                        }
                        continue
                    }
                    if (!archiveEntryPath.startsWith(prefixPath)) {
                        throw SecurityException("عنصر خارج مسار خادم اللغة: " + clean)
                    }
                    val relative = prefixPath.relativize(archiveEntryPath)
                    if (relative.toString().isBlank()) continue
                    val destination = stagingPath.resolve(relative).normalize()
                    if (!destination.startsWith(stagingPath) || !seen.add(destination.toString())) {
                        throw SecurityException("مسار TAR مكرر أو خارج الحزمة: " + clean)
                    }
                    if (entry.isSymbolicLink || entry.isLink ||
                        entry.isCharacterDevice || entry.isBlockDevice || entry.isFIFO) {
                        throw SecurityException("روابط TAR والملفات الخاصة غير مسموحة في حزم خوادم اللغة.")
                    }
                    if (entry.isDirectory) {
                        Files.createDirectories(destination)
                        continue
                    }
                    if (!entry.isFile || entry.size < 0L) {
                        throw SecurityException("نوع عنصر TAR غير مدعوم: " + clean)
                    }
                    expanded += entry.size
                    if (expanded > MAX_EXPANDED_BYTES || expanded > metadata.expandedSizeBytes) {
                        throw SecurityException("الحجم المفكوك تجاوز الحد أو الحجم المعلن.")
                    }
                    Files.createDirectories(destination.parent)
                    FileOutputStream(destination.toFile()).use { output ->
                        var copied = 0L
                        while (true) {
                            val count = tar.read(buffer)
                            if (count < 0) break
                            copied += count
                            if (copied > entry.size) throw SecurityException("بيانات TAR تجاوزت الحجم المعلن.")
                            output.write(buffer, 0, count)
                        }
                        if (copied != entry.size) throw SecurityException("ملف TAR غير مكتمل.")
                        output.fd.sync()
                    }
                    val mode = entry.mode
                    destination.toFile().setReadable(mode and 0x124 != 0, false)
                    destination.toFile().setWritable(mode and 0x092 != 0, false)
                    destination.toFile().setExecutable(mode and 0x049 != 0, false)
                }
            }
            if (expanded != metadata.expandedSizeBytes) {
                throw SecurityException(
                    "الحجم المفكوك الفعلي " + expanded +
                        " لا يطابق المعلن " + metadata.expandedSizeBytes + "."
                )
            }
            val executableRelative = metadata.executable
                .removePrefix(metadata.installPrefix).removePrefix("/")
            val stagedExecutable = File(staging, executableRelative).canonicalFile
            if (!stagedExecutable.path.startsWith(staging.path + File.separator) || !stagedExecutable.isFile) {
                throw SecurityException("ملف تشغيل خادم اللغة غير موجود داخل الحزمة.")
            }
            if (!stagedExecutable.setExecutable(true, false) || !stagedExecutable.canExecute()) {
                throw IllegalStateException("تعذر تفعيل صلاحية تشغيل خادم اللغة.")
            }

            parent.mkdirs()
            if (previous.exists() && !previous.deleteRecursively()) {
                throw IllegalStateException("تعذر حذف النسخة الاحتياطية القديمة.")
            }
            val hadTarget = target.exists()
            if (hadTarget && !target.renameTo(previous)) {
                throw IllegalStateException("تعذر حفظ النسخة السابقة قبل تحديث خادم اللغة.")
            }
            if (!staging.renameTo(target)) {
                if (hadTarget && previous.exists()) previous.renameTo(target)
                throw IllegalStateException("تعذر تفعيل ملفات خادم اللغة بعد فكها.")
            }

            val smokeResult = try {
                runtimeHost.verifyLanguageServerPackage(metadata)
            } catch (error: Exception) {
                target.deleteRecursively()
                if (hadTarget && previous.exists()) previous.renameTo(target)
                throw error
            }

            val activeVersion = File(serverBase, ".active-version")
            val activeTemp = File(serverBase, ".active-version.tmp")
            val activeBackup = File(serverBase, ".active-version.previous")
            val hadActiveMarker = activeVersion.exists()
            try {
                serverBase.mkdirs()
                if (activeBackup.exists() && !activeBackup.delete()) {
                    throw IllegalStateException("تعذر تنظيف مؤشر الإصدار الاحتياطي.")
                }
                if (hadActiveMarker && !activeVersion.renameTo(activeBackup)) {
                    throw IllegalStateException("تعذر حفظ مؤشر الإصدار السابق.")
                }
                activeTemp.writeText(metadata.version, Charsets.UTF_8)
                if (!activeTemp.renameTo(activeVersion)) {
                    throw IllegalStateException("تعذر تفعيل إصدار خادم اللغة.")
                }
                if (activeBackup.exists()) activeBackup.delete()
            } catch (error: Exception) {
                if (activeVersion.exists()) activeVersion.delete()
                if (hadActiveMarker && activeBackup.exists()) activeBackup.renameTo(activeVersion)
                target.deleteRecursively()
                if (hadTarget && previous.exists()) previous.renameTo(target)
                throw error
            }
            if (previous.exists()) previous.deleteRecursively()
            return mapOf(
                "success" to true,
                "packageId" to metadata.packageId,
                "version" to metadata.version,
                "executable" to metadata.executable,
                "expandedBytes" to expanded,
                "entries" to entryCount,
                "smokeTest" to smokeResult,
                "message" to "تم التحقق من حزمة خادم اللغة وتثبيتها داخل محرك Alpine الحالي."
            )
        } catch (error: Exception) {
            if (staging.exists()) staging.deleteRecursively()
            throw error
        }
    }
}
