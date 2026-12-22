package com.vtrfx.lite

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URI
import java.util.UUID
import java.util.concurrent.Executors

@Suppress("DEPRECATION")
class MainActivity : FlutterActivity() {
    private val disk = Executors.newSingleThreadExecutor()
    private val files by lazy { MediaFiles(applicationContext) }
    private var channel: MethodChannel? = null
    private val engine = VideoEngine { value ->
        runOnUiThread { channel?.invokeMethod("progress", value) }
    }

    // Access to the incoming queue, provider files and engine is serialized.
    private val incoming = ArrayDeque<Result<Map<String, String>>>()
    private data class Picker(val op: String, val path: String?, val result: MethodChannel.Result)
    private var picker: Picker? = null
    private val links get() = File(noBackupFilesDir, "shared-links")
    private var askedNotification = false
    private var transferring = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null &&
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE, Intent.ACTION_VIEW)) return
        // Avoid retaining a shared URI or processing it again on task restoration.
        setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
        disk.execute {
            val item = runCatching {
                val input = when (intent.action) {
                    Intent.ACTION_VIEW -> listOfNotNull(intent.data)
                    Intent.ACTION_SEND_MULTIPLE ->
                        intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
                    else -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
                }.ifEmpty { clips(intent) }.distinct()
                if (input.isNotEmpty()) {
                    // The first opens immediately. Additional videos are already in Recent tasks.
                    files.importAll(input, input.size > 1).first()
                } else {
                    val raw = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
                    val uri = runCatching { URI(raw) }.getOrNull()
                    if (raw.length > 8192 || uri == null || uri.scheme?.lowercase() != "https" ||
                        uri.host.isNullOrBlank() || uri.userInfo != null || uri.fragment != null ||
                        uri.path?.endsWith(".m3u8", true) != true) throw MediaError("unsupported")
                    links.mkdirs()
                    val id = UUID.randomUUID().toString()
                    val temp = File(links, ".$id")
                    temp.writeText(raw)
                    if (!temp.renameTo(File(links, id))) throw MediaError("storage")
                    null
                }
            }
            item.onSuccess { if (it != null) incoming.addLast(Result.success(it)) }
                .onFailure { incoming.addLast(Result.failure(it)) }
            runOnUiThread { channel?.invokeMethod("inboxReady", null) }
        }
    }

    private fun clips(intent: Intent): List<Uri> {
        val data = intent.clipData ?: return emptyList()
        if (data.itemCount > 20) throw MediaError("unsupported")
        return (0 until data.itemCount).mapNotNull { data.getItemAt(it).uri }
    }

    private fun take(): Map<String, String>? {
        if (incoming.isNotEmpty()) return incoming.removeFirst().getOrThrow()
        val first = links.listFiles()?.filter { !it.name.startsWith('.') && it.isFile }
            ?.minByOrNull { it.lastModified() } ?: return null
        return mapOf("receipt" to first.name, "url" to first.readText())
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "frame_ferry/media")
            .also { it.setMethodCallHandler(::handle) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        if (transferring) stopService(Intent(this, TransferService::class.java))
        engine.cancel()
        disk.shutdownNow()
        super.onDestroy()
    }

    private fun async(reply: MethodChannel.Result, fallback: String = "read", action: () -> Any?) {
        disk.execute {
            try {
                reply.success(action())
            } catch (e: Exception) {
                val error = when (e) {
                    is VideoEngine.Failure -> e.code
                    is MediaError -> e.code
                    else -> if (e.message.orEmpty().contains("ENOSPC")) "storage" else fallback
                }
                reply.error(error, null, null)
            }
        }
    }

    private fun handle(call: MethodCall, reply: MethodChannel.Result) {
        val args = (call.arguments as? Map<*, *>)?.entries?.associate { it.key.toString() to it.value }.orEmpty()
        val path = args["path"] as? String
        try {
            when (call.method) {
                "root" -> async(reply, "storage") { files.root() }
                "inspect" -> async(reply) {
                    engine.inspect(files.local(path).path, (args["audioIndex"] as? Number)?.toInt() ?: 0)
                }
                "convert" -> async(reply, "video_6") {
                    files.local(path)
                    val output = File(args["output"] as? String ?: throw MediaError("save")).canonicalFile
                    if (output.parentFile != File(filesDir, "Outputs").canonicalFile) throw MediaError("save")
                    engine.convert(args)
                }
                "cancel" -> { engine.cancel(); reply.success(true) }
                "inbox" -> async(reply) { take() }
                "acknowledge" -> async(reply) {
                    val id = UUID.fromString(call.arguments as String)
                    val target = File(links, id.toString())
                    !target.exists() || target.delete()
                }
                "pickVideo", "pickFile", "pickBatch", "pickFolder", "saveFile", "play" ->
                    pick(Picker(call.method, path, reply))
                "releaseFolder" -> async(reply) { files.releaseFolder(); true }
                "savePhoto" -> async(reply, "save") { files.saveToGallery(files.local(path)); true }
                "share" -> {
                    val file = files.local(path)
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = if (file.extension.equals("mov", true)) "video/quicktime" else "video/mp4"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = ClipData.newUri(contentResolver, file.name, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(send, null)
                        .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(componentName)))
                    reply.success(true)
                }
                "backgroundStart" -> {
                    startForegroundService(Intent(this, TransferService::class.java))
                    transferring = true
                    if (Build.VERSION.SDK_INT >= 33 && !askedNotification &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        askedNotification = true
                        runCatching { requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 8124) }
                    }
                    reply.success(true)
                }
                "backgroundEnd" -> {
                    stopService(Intent(this, TransferService::class.java))
                    transferring = false
                    reply.success(true)
                }
                else -> reply.notImplemented()
            }
        } catch (_: Exception) {
            if (call.method.startsWith("background")) reply.success(false)
            else reply.error(when (call.method) {
                "share" -> "share"
                "saveFile" -> "save"
                "play" -> "play"
                else -> "read"
            }, null, null)
        }
    }

    private fun pick(request: Picker) {
        if (picker != null) throw MediaError("busy")
        val action = when (request.op) {
            "play" -> Intent(this, Playback::class.java).putExtra("path", files.local(request.path).path)
            "pickFolder" -> Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
            "saveFile" -> Intent(Intent.ACTION_CREATE_DOCUMENT)
                .setType("video/mp4").addCategory(Intent.CATEGORY_OPENABLE)
                .putExtra(Intent.EXTRA_TITLE, files.local(request.path).name)
            "pickFile" -> Intent(Intent.ACTION_OPEN_DOCUMENT)
                .setType("*/*").addCategory(Intent.CATEGORY_OPENABLE)
            "pickVideo" -> if (Build.VERSION.SDK_INT >= 33) {
                Intent(MediaStore.ACTION_PICK_IMAGES).setType("video/*")
            } else Intent(Intent.ACTION_GET_CONTENT).setType("video/*").addCategory(Intent.CATEGORY_OPENABLE)
            else -> Intent(Intent.ACTION_OPEN_DOCUMENT)
                .setType("video/*").addCategory(Intent.CATEGORY_OPENABLE)
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(action, REQUEST)
        picker = request
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST) return super.onActivityResult(requestCode, resultCode, data)
        val request = picker ?: return
        picker = null
        if (request.op == "play") {
            if (resultCode == Activity.RESULT_OK) request.result.success(true)
            else request.result.error("play", null, null)
            return
        }
        if (resultCode != Activity.RESULT_OK || data == null) {
            request.result.success(if (request.op == "saveFile") false else null)
            return
        }
        async(request.result, if (request.op == "saveFile") "save" else "read") {
            val uris = (listOfNotNull(data.data) + clips(data)).distinct()
            val uri = uris.firstOrNull() ?: throw MediaError("read")
            when (request.op) {
                "saveFile" -> { files.save(files.local(request.path), uri); true }
                "pickFolder" -> files.folder(uri, files.local(request.path))
                "pickBatch" -> files.importAll(uris, true)
                else -> files.importAll(listOf(uri), request.op == "pickVideo").first()
            }
        }
    }

    private companion object {
        const val REQUEST = 8123
    }
}
