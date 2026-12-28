package com.cocfx.lite

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.File
import java.io.OutputStream
import java.util.concurrent.Executor

/** Print only after a user gesture. The spooler receives bytes, never a private file path. */
internal class ReportPrint(
    private val activity: Activity,
    private val worker: Executor,
    private val file: File,
    zh: Boolean,
    private val complete: (Boolean) -> Unit
) : PrintDocumentAdapter() {
    private val title = if (zh) "CoCFX 温度巡检记录" else "CoCFX Temperature Log"
    private val failure = if (zh) "无法读取报告" else "Could not read the report"
    @Volatile private var closed = false
    private var pageCount = 0

    fun open() {
        try {
            val manager = activity.getSystemService(PrintManager::class.java)
            val settings = PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).build()
            if (manager?.print(title, this, settings) == null) close(false)
        } catch (_: Exception) {
            close(false)
        }
    }

    fun close(ok: Boolean = true) {
        if (closed) return
        closed = true
        complete(ok)
    }

    override fun onFinish() = close()

    override fun onLayout(
        oldAttributes: PrintAttributes?, newAttributes: PrintAttributes,
        cancellationSignal: CancellationSignal, callback: LayoutResultCallback, extras: Bundle?
    ) {
        if (closed) {
            callback.onLayoutCancelled()
            return
        }
        worker.execute {
            try {
                if (pageCount == 0) pageCount = withPdf(file) { it.pageCount }
                if (closed || cancellationSignal.isCanceled) {
                    callback.onLayoutCancelled()
                } else {
                    val info = PrintDocumentInfo.Builder("$title.pdf")
                        .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                        .setPageCount(pageCount).build()
                    callback.onLayoutFinished(info, oldAttributes != newAttributes)
                }
            } catch (_: Exception) {
                callback.onLayoutFailed(failure)
            }
        }
    }

    override fun onWrite(
        pages: Array<PageRange>, destination: ParcelFileDescriptor,
        cancellationSignal: CancellationSignal, callback: WriteResultCallback
    ) {
        if (closed) {
            destination.close()
            callback.onWriteCancelled()
            return
        }
        worker.execute {
            val all = pages.any { it.start == 0 && it.end >= pageCount - 1 }
            val ok = try {
                ParcelFileDescriptor.AutoCloseOutputStream(destination).use { output ->
                    if (all) {
                        // Preserve original vector text when printing the full document.
                        file.inputStream().use { input ->
                            val buffer = ByteArray(64 * 1024)
                            while (!closed && !cancellationSignal.isCanceled) {
                                val read = input.read(buffer)
                                if (read < 0) break
                                output.write(buffer, 0, read)
                            }
                        }
                    } else {
                        printSelection(output, pages, cancellationSignal)
                    }
                }
                true
            } catch (_: Exception) {
                false
            } catch (_: OutOfMemoryError) {
                false
            }
            when {
                closed || cancellationSignal.isCanceled -> callback.onWriteCancelled()
                !ok -> callback.onWriteFailed(failure)
                else -> callback.onWriteFinished(if (all) arrayOf(PageRange.ALL_PAGES) else pages)
            }
        }
    }

    private fun printSelection(output: OutputStream, pages: Array<PageRange>, signal: CancellationSignal) {
        val selected = PdfDocument()
        try {
            withPdf(file) { source ->
                var written = 0
                for (index in 0 until source.pageCount) {
                    if (closed || signal.isCanceled) return
                    if (pages.none { index in it.start..it.end }) continue
                    source.openPage(index).use { page ->
                        val w = page.width
                        val h = page.height
                        val bitmap = Bitmap.createBitmap(w * 3, h * 3, Bitmap.Config.ARGB_8888)
                        try {
                            bitmap.eraseColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                            val target = selected.startPage(PdfDocument.PageInfo.Builder(w, h, ++written).create())
                            try {
                                target.canvas.drawBitmap(bitmap, null, Rect(0, 0, w, h), Paint(Paint.FILTER_BITMAP_FLAG))
                            } finally {
                                selected.finishPage(target)
                            }
                        } finally {
                            bitmap.recycle()
                        }
                    }
                }
                require(written > 0)
                if (!closed && !signal.isCanceled) selected.writeTo(output)
            }
        } finally {
            selected.close()
        }
    }
}
