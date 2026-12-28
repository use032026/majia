package com.cocfx.lite

import android.app.Activity
import android.app.Dialog
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.pdf.PdfRenderer
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.Window
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.Executor

/** No viewer intent or public URI. Render a single PDF page or bounded CSV chunk at a time. */
internal class ReportPreview(
    activity: Activity,
    private val worker: Executor,
    private val file: File,
    private val zh: Boolean,
    private val complete: (Boolean) -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    private val dialog = Dialog(activity)
    private val context = dialog.context
    private val pdf = file.extension == "pdf"
    private val title = TextView(context).apply { textSize = 17f }
    private val scroll = ScrollView(context)
    private val pan = HorizontalScrollView(context)
    private val image = ImageView(context)
    private val text = TextView(context).apply {
        typeface = Typeface.MONOSPACE
        textSize = 14f
    }
    private val previous = button("上一页", "Previous") { load(index - 1) }
    private val next = button("下一页", "Next") { load(index + 1) }
    private val zoom = button("放大", "Zoom") {
        enlarged = !enlarged
        zoomLabel()
        fitPage()
    }
    private var enlarged = false
    private var index = 0
    private var closed = false
    private val offsets = mutableListOf(0L)

    private fun button(cn: String, en: String, action: () -> Unit) = Button(context).apply {
        this.text = if (zh) cn else en
        isAllCaps = false
        setOnClickListener { action() }
    }

    private fun zoomLabel() {
        zoom.text = if (enlarged) {
            if (zh) "适宽" else "Fit"
        } else if (zh) "放大" else "Zoom"
    }

    private fun fitPage() {
        val drawable = image.drawable ?: return
        val width = scroll.width * if (enlarged) 2 else 1
        if (width == 0) return
        val height = width * drawable.intrinsicHeight / drawable.intrinsicWidth
        if (image.layoutParams.width == width && image.layoutParams.height == height) return
        image.layoutParams = FrameLayout.LayoutParams(width, height)
        pan.scrollTo(0, 0)
    }

    fun open() {
        try {
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
            dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            dialog.setOnDismissListener { close() }
            val body = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                val pad = (12 * resources.displayMetrics.density).toInt()
                setPadding(pad, pad, pad, pad)
            }
            val bar = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }
            bar.addView(title, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            bar.addView(button("关闭", "Close") { close() })
            body.addView(bar)
            if (pdf) {
                pan.addView(image)
                scroll.addView(pan)
                scroll.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> fitPage() }
            } else {
                scroll.addView(text)
            }
            body.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
            val controls = LinearLayout(context)
            val buttons = if (pdf) listOf(previous, zoom, next) else listOf(previous, next)
            for (button in buttons) controls.addView(button, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            body.addView(controls)
            dialog.setContentView(body)
            dialog.show()
            dialog.window?.setLayout(MATCH_PARENT, MATCH_PARENT)
            load(0)
        } catch (_: Exception) {
            close(false)
        }
    }

    fun close(ok: Boolean = true) {
        if (closed) return
        closed = true
        dialog.setOnDismissListener(null)
        dialog.dismiss()
        image.setImageDrawable(null)
        text.text = ""
        complete(ok)
    }

    private fun load(page: Int) {
        if (closed) return
        index = page
        val offset = if (pdf) 0L else offsets[page]
        previous.isEnabled = false
        next.isEnabled = false
        zoom.isEnabled = false
        title.text = if (zh) "正在加载…" else "Loading…"
        worker.execute {
            try {
                if (pdf) {
                    withPdf(file) { renderer ->
                        val count = renderer.pageCount
                        val bitmap = renderer.openPage(page).use { source ->
                            val target = Bitmap.createBitmap(
                                1600, 1600 * source.height / source.width, Bitmap.Config.ARGB_8888
                            )
                            target.eraseColor(Color.WHITE)
                            source.render(target, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            target
                        }
                        main.post {
                            if (closed) {
                                bitmap.recycle()
                            } else {
                                image.setImageBitmap(bitmap)
                                fitPage()
                                ready("PDF · ${page + 1} / $count", page + 1 < count)
                            }
                        }
                    }
                } else {
                    csvPage(offset)
                }
            } catch (_: Exception) {
                main.post { close(false) }
            } catch (_: OutOfMemoryError) {
                main.post { close(false) }
            }
        }
    }

    private fun csvPage(offset: Long) {
        RandomAccessFile(file, "r").use { input ->
            input.seek(offset)
            val bytes = ByteArray(minOf(8193L, input.length() - offset).toInt())
            input.readFully(bytes)
            val more = bytes.size > 8192
            var end = bytes.size
            if (more) {
                // Prefer a line break. A long note may span pages, but never split a UTF-8 character.
                end = 8192
                while (end > 0 && bytes[end - 1] != '\n'.code.toByte()) end--
                if (end == 0) {
                    end = 8192
                    while (end > 0 && (bytes[end].toInt() and 0xc0) == 0x80) end--
                    require(end > 0)
                }
            }
            val chunk = String(bytes, 0, end, Charsets.UTF_8)
            main.post {
                if (!closed) {
                    if (more && offsets.size == index + 1) offsets.add(offset + end)
                    text.text = if (offset == 0L) chunk.removePrefix("\uFEFF") else chunk
                    ready("CSV · ${index + 1}", more)
                }
            }
        }
    }

    private fun ready(label: String, more: Boolean) {
        scroll.scrollTo(0, 0)
        pan.scrollTo(0, 0)
        title.text = label
        image.contentDescription = label
        previous.isEnabled = index > 0
        next.isEnabled = more
        zoom.isEnabled = true
    }
}

internal inline fun <T> withPdf(file: File, action: (PdfRenderer) -> T): T =
    ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
        PdfRenderer(descriptor).use(action)
    }
