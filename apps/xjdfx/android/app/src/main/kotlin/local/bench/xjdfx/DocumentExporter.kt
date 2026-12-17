package local.bench.xjdfx

import android.app.Activity
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.webkit.MimeTypeMap
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** The system picker grants access to just the selected document. */
internal class DocumentExporter(private val activity: MainActivity) {
    private class Request(val source: String, val length: Long, val result: MethodChannel.Result) {
        val signal = CancellationSignal()

        fun stagedFile(context: Context): File {
            val root = context.cacheDir.canonicalFile
            val file = File(root, source)
            check(file.canonicalFile == file && file.isFile && file.length() == length)
            return file
        }

        fun copy(context: Context, uri: Uri) {
            signal.throwIfCanceled()
            stagedFile(context).inputStream().use { input ->
                val provider = context.contentResolver
                val target = checkNotNull(provider.openAssetFileDescriptor(uri, "wt", signal))
                target.use {
                    it.createOutputStream().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var copied = 0L
                        while (true) {
                            signal.throwIfCanceled()
                            val count = input.read(buffer)
                            if (count < 0) break
                            copied += count
                            check(copied <= length)
                            output.write(buffer, 0, count)
                        }
                        check(copied == length)
                    }
                }
            }
        }
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: Request? = null
    private val picker = activity.registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { response ->
        val request = pending ?: return@registerForActivityResult
        val uri = response.data?.data
        when {
            response.resultCode == Activity.RESULT_CANCELED -> finish(request, false)
            response.resultCode != Activity.RESULT_OK || uri == null ||
                uri.scheme != ContentResolver.SCHEME_CONTENT || uri.authority.isNullOrBlank() ->
                finish(request, null)
            else -> {
                val context = activity.applicationContext
                worker.execute {
                    val saved = try {
                        request.copy(context, uri)
                        true
                    } catch (_: Exception) {
                        null
                    }
                    main.post { finish(request, saved) }
                }
            }
        }
    }

    fun save(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null || activity.isFinishing || activity.isDestroyed || worker.isShutdown) {
            result.error("export_unavailable", "Document picker unavailable.", null)
            return
        }
        val source = call.argument<String>("source").orEmpty()
        val name = call.argument<String>("name").orEmpty()
        val length = call.argument<Number>("length")?.toLong() ?: -1L
        if (!SOURCE.matches(source) || !NAME.matches(name) || length < 0) {
            result.error("export_invalid", "Invalid export request.", null)
            return
        }
        val request = Request(source, length, result)
        pending = request
        try {
            val extension = name.substringAfterLast('.', "").lowercase()
            val mime = when (extension) {
                "csv" -> "text/csv"
                "zip" -> "application/zip"
                else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                    ?: "application/octet-stream"
            }
            picker.launch(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            })
        } catch (_: RuntimeException) {
            finish(request, null)
        }
    }

    private fun finish(request: Request, saved: Boolean?) {
        if (pending !== request) return
        pending = null
        if (saved == null) {
            request.result.error("export_failed", "Could not save the document.", null)
        } else {
            request.result.success(saved)
        }
    }

    fun close() {
        pending?.let { request ->
            request.signal.cancel()
            // Dart normally removes its own cache copy in finally. Its isolate
            // may be torn down here. Never delete a provider URI or user file.
            val context = activity.applicationContext
            worker.execute { runCatching { request.stagedFile(context).delete() } }
            finish(request, false)
        }
        worker.shutdown()
    }

    private companion object {
        val SOURCE = Regex("XJDFX-out-save-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
        val NAME = Regex("XJDFX-out-[0-9a-f]{8}-[a-zA-Z0-9_.-]{0,90}")
    }
}
