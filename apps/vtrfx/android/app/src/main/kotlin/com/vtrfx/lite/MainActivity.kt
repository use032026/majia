package com.vtrfx.lite

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

@Suppress("DEPRECATION")
class MainActivity : FlutterActivity() {
    private val disk = Executors.newSingleThreadExecutor()
    private val files by lazy { MediaFiles(applicationContext) }
    private var channel: MethodChannel? = null
    private val engine = VideoEngine { value ->
        runOnUiThread { channel?.invokeMethod("progress", value) }
    }

    private data class Picker(val op: String, val path: String?, val result: MethodChannel.Result)
    private var picker: Picker? = null
    private var askedNotification = false
    private var transferring = false

    private fun clips(intent: Intent): List<Uri> {
        val data = intent.clipData ?: return emptyList()
        if (data.itemCount > 20) throw MediaError("unsupported")
        return (0 until data.itemCount).mapNotNull { data.getItemAt(it).uri }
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
                    startActivity(Intent.createChooser(send, null))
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
