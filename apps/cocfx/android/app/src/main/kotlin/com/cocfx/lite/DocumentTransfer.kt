package com.cocfx.lite

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Only the user-selected document is opened. Backup verification and replacement stay in Dart. */
class DocumentTransfer(private val activity: Activity) {
    private data class Request(val file: File, val importing: Boolean, val result: MethodChannel.Result)
    private var request: Request? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val pickerCode = 0x51B4

    fun start(call: MethodCall, result: MethodChannel.Result) {
        if (request != null) return result.error("busy", null, null)
        try {
            val importing = call.method == "import"
            val file = File(call.arguments as String).canonicalFile
            val root = File(activity.filesDir, "CoCFX").canonicalFile
            val directory = File(root, if (file.extension == "zip") "backups" else "exports")
            require(file.parentFile?.parentFile == directory)
            require(if (importing) file.name == "input.zip" && !file.exists() else file.isFile)
            val mime = when (file.extension) {
                "zip" -> "application/zip"
                "pdf" -> "application/pdf"
                "csv" -> "text/csv"
                else -> error("Unsupported document")
            }
            val intent = if (importing) {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES,
                        arrayOf(mime, "application/x-zip-compressed", "application/octet-stream"))
                }
            } else {
                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    type = mime
                    putExtra(Intent.EXTRA_TITLE, file.name)
                }
            }
            request = Request(file, importing, result)
            activity.startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), pickerCode)
        } catch (_: Exception) {
            request = null
            result.error("picker", null, null)
        }
    }

    fun handle(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != pickerCode) return false
        val pending = request ?: return true
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            request = null
            pending.result.success(null)
            return true
        }
        val resolver = activity.contentResolver
        worker.execute {
            val ok = try {
                require(uri.scheme == ContentResolver.SCHEME_CONTENT)
                if (pending.importing) {
                    requireNotNull(resolver.openInputStream(uri)).use { input ->
                        pending.file.outputStream().buffered().use { input.copyTo(it) }
                    }
                } else {
                    pending.file.inputStream().buffered().use { input ->
                        requireNotNull(resolver.openOutputStream(uri, "wt")).use { input.copyTo(it) }
                    }
                }
                true
            } catch (_: Exception) {
                if (pending.importing) pending.file.delete()
                false
            }
            activity.runOnUiThread {
                if (request === pending) {
                    request = null
                    if (ok) pending.result.success(uri.toString())
                    else pending.result.error("transfer", null, null)
                }
            }
        }
        return true
    }

    fun dispose() {
        request?.result?.success(null)
        request = null
        worker.shutdown()
    }
}
