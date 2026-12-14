package com.bisho.myapp

import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Device-level integration: the app's production extractors install Alpine and
 * the pinned Node runtime; the production optional-package installer activates
 * TypeScript LS; the production PRoot process bridge then speaks real LSP.
 */
@RunWith(AndroidJUnit4::class)
class LanguageServerProotIntegrationTest {
    private val runtimeTag = "runtime-packs-alpine-3.23-0edc11808429e4430ce789fdbf112cc23c5d6060"
    private val serverTag = "language-server-packs-d5b2dc21e01de39827c204407d5c80e59553d258"

    @Test
    fun installsRuntimeAndServerThenExercisesRealLspInsideProot() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val downloads = File(context.filesDir, "bisho-language-runtimes-downloads").apply { mkdirs() }
        val rootName = "alpine-minirootfs-3.23.8-aarch64.tar.gz"
        val rootBase = "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/aarch64/"
        val checksumText = URL(rootBase + "sha256sums.txt").readText()
        val checksumLine = checksumText.lineSequence().firstOrNull { it.contains(rootName) }
            ?: throw AssertionError("Official Alpine SHA-256 entry was not found for $rootName")
        val rootSha = Regex("([a-fA-F0-9]{64})").find(checksumLine)?.groupValues?.get(1)
            ?: throw AssertionError("Official Alpine SHA-256 entry is malformed")
        val rootArchive = download(rootBase + rootName, File(downloads, rootName))
        val rootDigest = sha256(rootArchive)
        assertEquals(rootSha.lowercase(), rootDigest)

        val scenario = ActivityScenario.launch(MainActivity::class.java)
        try {
            val activityRef = java.util.concurrent.atomic.AtomicReference<MainActivity>()
            scenario.onActivity { activityRef.set(it) }
            val rootfsInstall = MainActivity::class.java.getDeclaredMethod(
                "installLanguageRuntimeRootfs", String::class.java, String::class.java
            ).apply { isAccessible = true }
            val rootfsResult = rootfsInstall.invoke(activityRef.get(), rootArchive.absolutePath, rootSha) as Map<*, *>
            assertEquals(true, rootfsResult["success"])
            assertEquals("3.23.8", rootfsResult["release"])

            val host = LanguageRuntimeHost(context)
            assertTrue("Alpine rootfs must be installed by the production extractor", host.rootfsInstalled())

            val runtimeManifestUrl = "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$runtimeTag/runtime-manifest-node.json"
            val runtimeManifest = downloadText(runtimeManifestUrl)
            val runtimeArchiveName = "node-3.23-android-linux-aarch64-musl.tar.gz"
            val runtimeArchiveUrl = "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$runtimeTag/$runtimeArchiveName"
            val runtimeArchive = download(runtimeArchiveUrl, File(downloads, runtimeArchiveName))
            val runtimeInstall = MainActivity::class.java.getDeclaredMethod(
                "installLanguageRuntimePack", String::class.java, String::class.java
            ).apply { isAccessible = true }
            val runtimeResult = runtimeInstall.invoke(activityRef.get(), runtimeArchive.absolutePath, runtimeManifest) as Map<*, *>
            assertEquals(true, runtimeResult["success"])
            assertEquals("node", runtimeResult["runtimeId"])
            assertTrue("Pinned Node runtime pack must be active", host.isRuntimePackInstalled("node"))

            val serverDownloads = File(context.filesDir, "bisho-language-server-downloads").apply { mkdirs() }
            val manifestName = "typescript-language-server-5.1.3.json"
            val archiveName = "typescript-language-server-5.1.3.tar.gz"
            val manifest = downloadText(
                "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$serverTag/$manifestName"
            )
            val serverArchive = download(
                "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/$serverTag/$archiveName",
                File(serverDownloads, archiveName)
            )
            val installResult = LanguageServerPackageInstaller(context, host)
                .install(serverArchive.absolutePath, manifest, "typescript-language-server")
            assertEquals(true, installResult["success"])
            assertNotNull("Active executable must resolve from the version marker",
                host.languageServerExecutable("typescript-language-server"))

            val workspace = File(context.filesDir, "bisho-local-builds/lsp-integration").apply { mkdirs() }
            File(workspace, "tsconfig.json").writeText(
                """{"compilerOptions":{"target":"ES2020","module":"commonjs","strict":true},"include":["src/**/*.ts"]}"""
            )
            val sourceDir = File(workspace, "src").apply { mkdirs() }
            val utilText = "export const greet=(name:string)=>{return \"Hello \"+name}\n"
            val mainText = "import { greet } from \"./util\";\nconst message = greet(\"Bisho\");\nconst mathValue = Math.\nconst invalid: number = \"wrong\";\n"
            File(sourceDir, "util.ts").writeText(utilText)
            File(sourceDir, "main.ts").writeText(mainText)

            val events = ConcurrentLinkedQueue<Map<*, *>>()
            val manager = LanguageServerProcessManager(host)
            manager.setEventSink(object : EventChannel.EventSink {
                override fun success(event: Any?) {
                    if (event is Map<*, *>) events.offer(event)
                }
                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    events.offer(mapOf("type" to "eventError", "message" to errorMessage.orEmpty()))
                }
                override fun endOfStream() = Unit
            })
            var sessionId: String? = null
            try {
                val started = manager.start(
                    "typescript-language-server", workspace.absolutePath, "/workspace/project"
                )
                sessionId = started["sessionId"] as String
                val wire = LspWire(manager, sessionId, events)
                val rootUri = "file:///workspace/project"
                val initialized = wire.request(1, "initialize", JSONObject()
                    .put("processId", JSONObject.NULL)
                    .put("rootUri", rootUri)
                    .put("workspaceFolders", JSONArray().put(JSONObject()
                        .put("uri", rootUri).put("name", "project")))
                    .put("capabilities", JSONObject()
                        .put("workspace", JSONObject().put("applyEdit", true)
                            .put("workspaceEdit", JSONObject().put("documentChanges", true)))
                        .put("textDocument", JSONObject()
                            .put("completion", JSONObject().put("completionItem", JSONObject().put("snippetSupport", false)))
                            .put("definition", JSONObject()).put("references", JSONObject())
                            .put("rename", JSONObject()).put("documentFormatting", JSONObject()))))
                assertNotNull("Real server initialize response", initialized.optJSONObject("result"))
                wire.notify("initialized", JSONObject())

                val utilUri = "$rootUri/src/util.ts"
                val mainUri = "$rootUri/src/main.ts"
                wire.notify("textDocument/didOpen", JSONObject().put("textDocument", JSONObject()
                    .put("uri", utilUri).put("languageId", "typescript").put("version", 1).put("text", utilText)))
                wire.notify("textDocument/didOpen", JSONObject().put("textDocument", JSONObject()
                    .put("uri", mainUri).put("languageId", "typescript").put("version", 1).put("text", mainText)))

                val completionLine = "const mathValue = Math."
                val completion = wire.request(2, "textDocument/completion", JSONObject()
                    .put("textDocument", JSONObject().put("uri", mainUri))
                    .put("position", JSONObject().put("line", 2).put("character", completionLine.length)))
                val completionResult = completion.opt("result")
                val completionItems = if (completionResult is JSONObject) completionResult.optJSONArray("items")
                    else completionResult as? JSONArray
                assertNotNull("Completion must return real TypeScript symbols", completionItems)
                assertTrue("Completion list must not be empty", completionItems!!.length() > 0)

                val greetLine = "const message = greet(\"Bisho\");"
                val greetPosition = greetLine.indexOf("greet") + 2
                val definition = wire.request(3, "textDocument/definition", JSONObject()
                    .put("textDocument", JSONObject().put("uri", mainUri))
                    .put("position", JSONObject().put("line", 1).put("character", greetPosition)))
                assertTrue("Definition must resolve into util.ts", definition.toString().contains("util.ts"))

                val references = wire.request(4, "textDocument/references", JSONObject()
                    .put("textDocument", JSONObject().put("uri", mainUri))
                    .put("position", JSONObject().put("line", 1).put("character", greetPosition))
                    .put("context", JSONObject().put("includeDeclaration", true)))
                assertTrue("References must include project locations", references.toString().contains("util.ts"))

                val rename = wire.request(5, "textDocument/rename", JSONObject()
                    .put("textDocument", JSONObject().put("uri", mainUri))
                    .put("position", JSONObject().put("line", 1).put("character", greetPosition))
                    .put("newName", "welcome"))
                assertTrue("Rename must return a multi-file WorkspaceEdit",
                    rename.toString().contains("util.ts") && rename.toString().contains("main.ts"))

                val formatting = wire.request(6, "textDocument/formatting", JSONObject()
                    .put("textDocument", JSONObject().put("uri", utilUri))
                    .put("options", JSONObject().put("tabSize", 2).put("insertSpaces", true)))
                val formatEdits = formatting.optJSONArray("result")
                assertNotNull("Formatting must return TextEdits", formatEdits)
                assertTrue("Formatting must return at least one edit", formatEdits!!.length() > 0)

                val diagnostics = wire.awaitNotification("textDocument/publishDiagnostics", 45_000, mainUri)
                assertTrue("Diagnostics must refer to the open main.ts document", diagnostics.toString().contains(mainUri))
                wire.request(7, "shutdown", JSONObject())
                wire.notify("exit", JSONObject())
            } finally {
                sessionId?.let { try { manager.stop(it) } catch (_: Exception) { } }
                manager.shutdown()
            }
        } finally {
            scenario.close()
        }
    }


    @Test
    fun realSafTreeGrantPersistsAndResolvesNestedProjectFile() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        SafTreePickerTestActivity.grantedTreeUri = null
        val picker = ActivityScenario.launch(SafTreePickerTestActivity::class.java)
        try {
            val device = UiDevice.getInstance(instrumentation)
            device.findObject(By.text("Choose test folder")).click()
            assertTrue("DocumentsUI did not open its storage roots",
                device.wait(Until.hasObject(By.descContains("Show roots")), 15_000) ||
                    device.wait(Until.hasObject(By.textContains("Internal storage")), 5_000))
            val rootsButton = device.findObject(By.descContains("Show roots"))
            if (rootsButton != null) rootsButton.click()
            val internal = device.findObject(By.textContains("Internal storage"))
                ?: device.findObject(By.textContains("Pixel 2"))
                ?: throw AssertionError("Internal storage root is not visible in DocumentsUI")
            internal.click()
            val downloadsRow = device.wait(Until.findObject(By.text("Download")), 10_000)
                ?: device.wait(Until.findObject(By.text("Downloads")), 5_000)
                ?: throw AssertionError("Downloads folder is not visible in DocumentsUI")
            downloadsRow.click()
            val useFolder = device.wait(Until.findObject(By.textContains("Use this folder")), 10_000)
                ?: throw AssertionError("DocumentsUI did not offer the selected folder")
            useFolder.click()
            val allow = device.wait(Until.findObject(By.textContains("Allow")), 10_000)
            allow?.click()
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
            var treeUri = SafTreePickerTestActivity.grantedTreeUri
            while (treeUri == null && System.nanoTime() < deadline) {
                Thread.sleep(100)
                treeUri = SafTreePickerTestActivity.grantedTreeUri
            }
            assertNotNull("SAF picker must return a tree URI", treeUri)
            val tree = treeUri!!
            val permission = context.contentResolver.persistedUriPermissions.firstOrNull {
                it.uri == tree && it.isReadPermission && it.isWritePermission
            }
            assertNotNull("Both read and write SAF grants must be persisted", permission)

            val rootId = DocumentsContract.getTreeDocumentId(tree)
            val rootDocument = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
            val project = DocumentsContract.createDocument(
                context.contentResolver, rootDocument, DocumentsContract.Document.MIME_TYPE_DIR,
                "Bisho-SAF-Integration"
            ) ?: throw AssertionError("SAF provider refused to create project directory")
            val source = DocumentsContract.createDocument(
                context.contentResolver, project, DocumentsContract.Document.MIME_TYPE_DIR, "src"
            ) ?: throw AssertionError("SAF provider refused to create nested src directory")
            val sourceFile = DocumentsContract.createDocument(
                context.contentResolver, source, "text/plain", "main.ts"
            ) ?: throw AssertionError("SAF provider refused to create nested source file")
            context.contentResolver.openOutputStream(sourceFile, "wt")!!.use {
                it.write("export const safReady = true;".toByteArray(Charsets.UTF_8))
            }

            val mainActivity = ActivityScenario.launch(MainActivity::class.java)
            try {
                val activityRef = java.util.concurrent.atomic.AtomicReference<MainActivity>()
                mainActivity.onActivity { activityRef.set(it) }
                val resolve = MainActivity::class.java.getDeclaredMethod(
                    "resolveLspDocumentRelativePath", String::class.java, String::class.java
                ).apply { isAccessible = true }
                val relative = resolve.invoke(activityRef.get(), tree.toString(), sourceFile.toString()) as String
                assertEquals("Bisho-SAF-Integration/src/main.ts", relative)
                assertTrue("The persisted tree grant must still be available after reopening the IDE",
                    context.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission && it.isWritePermission })
            } finally {
                mainActivity.close()
            }
        } finally {
            picker.close()
        }
    }

    private fun downloadText(url: String): String {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.connectTimeout = 30_000
        connection.readTimeout = 120_000
        return try {
            connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally { connection.disconnect() }
    }

    private fun download(url: String, destination: File): File {
        destination.parentFile?.mkdirs()
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.connectTimeout = 30_000
        connection.readTimeout = 180_000
        connection.instanceFollowRedirects = true
        try {
            connection.inputStream.use { input ->
                destination.outputStream().buffered().use { output -> input.copyTo(output, 256 * 1024) }
            }
        } finally { connection.disconnect() }
        assertTrue("Downloaded file is empty: $url", destination.isFile && destination.length() > 0)
        return destination
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private class LspWire(
        private val manager: LanguageServerProcessManager,
        private val sessionId: String,
        private val events: ConcurrentLinkedQueue<Map<*, *>>
    ) {
        private val pending = ByteArrayOutputStream()

        fun request(id: Int, method: String, params: JSONObject): JSONObject {
            send(JSONObject().put("jsonrpc", "2.0").put("id", id).put("method", method).put("params", params))
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(45)
            while (System.nanoTime() < deadline) {
                val message = nextMessage(deadline)
                if (message.optInt("id", -1) == id) {
                    if (message.has("error")) throw AssertionError("LSP $method failed: ${message.opt("error")}")
                    return message
                }
            }
            throw AssertionError("Timed out waiting for LSP response: $method")
        }

        fun notify(method: String, params: JSONObject) {
            send(JSONObject().put("jsonrpc", "2.0").put("method", method).put("params", params))
        }

        fun awaitNotification(method: String, timeoutMillis: Long, expectedText: String? = null): JSONObject {
            val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMillis)
            while (System.nanoTime() < deadline) {
                val message = nextMessage(deadline)
                if (message.optString("method") == method && (expectedText == null || message.toString().contains(expectedText))) return message
            }
            throw AssertionError("Timed out waiting for LSP notification: $method")
        }

        private fun send(message: JSONObject) {
            val body = message.toString().toByteArray(StandardCharsets.UTF_8)
            val header = "Content-Length: ${body.size}\r\n\r\n".toByteArray(StandardCharsets.US_ASCII)
            assertTrue("LSP stdin write failed", manager.write(sessionId, header + body))
        }

        private fun nextMessage(deadline: Long): JSONObject {
            while (System.nanoTime() < deadline) {
                val bytes = pending.toByteArray()
                val marker = indexOf(bytes, byteArrayOf(13, 10, 13, 10))
                if (marker >= 0) {
                    val header = String(bytes, 0, marker, StandardCharsets.US_ASCII)
                    val length = Regex("(?im)^Content-Length:\\s*(\\d+)\\s*$")
                        .find(header)?.groupValues?.get(1)?.toInt()
                        ?: throw AssertionError("Malformed LSP response header: $header")
                    val bodyStart = marker + 4
                    if (bytes.size >= bodyStart + length) {
                        val body = bytes.copyOfRange(bodyStart, bodyStart + length)
                        val remaining = bytes.copyOfRange(bodyStart + length, bytes.size)
                        pending.reset()
                        pending.write(remaining)
                        return JSONObject(String(body, StandardCharsets.UTF_8))
                    }
                }
                val event = events.poll(200, TimeUnit.MILLISECONDS) ?: continue
                if (event["type"] == "stdout" && event["bytes"] is ByteArray) {
                    pending.write(event["bytes"] as ByteArray)
                } else if (event["type"] == "exit") {
                    throw AssertionError("LSP process exited: ${event["code"]}")
                } else if (event["type"] == "ioError") {
                    throw AssertionError("LSP stdio failed: ${event["message"]}")
                }
            }
            throw AssertionError("Timed out waiting for an LSP frame")
        }

        private fun indexOf(haystack: ByteArray, needle: ByteArray): Int {
            if (haystack.size < needle.size) return -1
            for (i in 0..haystack.size - needle.size) {
                var matched = true
                for (j in needle.indices) if (haystack[i + j] != needle[j]) { matched = false; break }
                if (matched) return i
            }
            return -1
        }
    }
}
