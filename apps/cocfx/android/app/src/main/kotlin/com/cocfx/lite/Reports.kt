package com.cocfx.lite

import android.app.Activity
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** The Dart export route owns the private report directory and removes it on exit. */
class Reports(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "cocfx/reports")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var current: AtomicBoolean? = null
    private var preview: ReportPreview? = null
    private var printing: ReportPrint? = null
    private var disposed = false

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "cancel") {
            current?.set(true)
            result.success(null)
            return
        }
        if (call.method !in listOf("render", "preview", "print")) {
            result.notImplemented()
            return
        }
        if (disposed || activity.isFinishing || activity.isDestroyed) {
            result.success(false)
            return
        }
        try {
            val args = call.arguments as Map<*, *>
            val file = File(args["path"] as String).canonicalFile
            val exports = requireNotNull(file.parentFile?.parentFile)
            // Allow isolated integration-test logs under cache as well as the live log.
            val roots = listOf(activity.filesDir, activity.cacheDir, activity.noBackupFilesDir)
            require(roots.any { file.toPath().startsWith(it.canonicalFile.toPath()) })
            require(exports.name == "exports")
            require(file.extension == "pdf" || (call.method == "preview" && file.extension == "csv"))
            if (call.method == "render") {
                if (current != null) {
                    result.error("busy", null, null)
                    return
                }
                val stream = File(args["stream"] as String).canonicalFile
                val photos = File(args["photoDir"] as String).canonicalFile
                require(stream == File(file.parentFile, "rows.ndjson") && stream.isFile)
                require(photos.name == "photos" && photos.parentFile?.parentFile == exports.parentFile)
                render(file, stream, photos, args, result)
                return
            }

            require(file.isFile && file.length() > 0 && preview == null && printing == null)
            val zh = args["zh"] as? Boolean ?: (activity.resources.configuration.locales[0].language == "zh")
            if (call.method == "preview") {
                val sheet = ReportPreview(activity, worker, file, zh) { ok ->
                    preview = null
                    if (!disposed) result.success(ok)
                }
                preview = sheet
                sheet.open()
            } else {
                val printer = ReportPrint(activity, worker, file, zh) { ok ->
                    printing = null
                    if (!disposed) result.success(ok)
                }
                printing = printer
                printer.open()
            }
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun render(
        output: File, stream: File, photos: File,
        args: Map<*, *>, result: MethodChannel.Result
    ) {
        val cancelled = AtomicBoolean()
        current = cancelled
        worker.execute {
            val written = try {
                ReportPdf(args, cancelled).write(output, stream, photos) { fraction ->
                    main.post {
                        if (current === cancelled && !cancelled.get() && !disposed) {
                            channel.invokeMethod("progress", fraction)
                        }
                    }
                }
                true
            } catch (_: Exception) {
                false
            } catch (_: OutOfMemoryError) {
                false
            }
            main.post {
                if (written && cancelled.get()) output.delete()
                if (current === cancelled) current = null
                if (!disposed) result.success(written && !cancelled.get())
            }
        }
    }

    fun onBackground(protected: Boolean) {
        // The preview is a separate Android window above Flutter's lock screen.
        // Android owns its print dialog after the user chooses Print.
        if (protected) preview?.close()
    }

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        current?.set(true)
        preview?.close()
        printing?.close()
        worker.shutdown()
    }
}
