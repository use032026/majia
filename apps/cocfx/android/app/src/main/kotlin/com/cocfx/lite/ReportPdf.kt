package com.cocfx.lite

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import org.json.JSONObject
import java.io.File
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

/** A4 pages in PDF points. Only one NDJSON row and one decoded attachment are read at a time. */
internal class ReportPdf(private val args: Map<*, *>, private val cancelled: AtomicBoolean) {
    private val pdf = PdfDocument()
    private var page: PdfDocument.Page? = null
    private var number = 0
    private var y = 0f
    private val green = Color.rgb(7, 89, 72)
    private val heading = paint(13f, green, true)
    private val regular = paint(10f, Color.BLACK)
    private val label = paint(10f, green, true)
    private val footer = paint(9f, Color.DKGRAY)
    private val photoPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val canvas: Canvas get() = checkNotNull(page).canvas

    private fun paint(size: Float, color: Int, bold: Boolean = false) =
        TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = size
            this.color = color
            typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        }

    private fun active() {
        if (cancelled.get()) throw CancellationException()
    }

    fun write(output: File, stream: File, photos: File, progress: (Double) -> Unit) {
        var partial: File? = null
        try {
            val count = (args["count"] as Number).toInt()
            require(count > 0)
            begin()
            for (line in args["summary"] as List<*>) text(line as String, heading)
            stream.bufferedReader().use { input ->
                repeat(count) { index ->
                    active()
                    val row = JSONObject(requireNotNull(input.readLine()))
                    if (y > 720f) begin()
                    y += 12f
                    text(row.getString("title"), heading)
                    val lines = row.getJSONArray("lines")
                    for (i in 0 until lines.length()) text(lines.getString(i), regular)
                    val files = row.getJSONArray("photos")
                    for (i in 0 until files.length()) photo(photos, files.getString(i))
                    if (index % maxOf(1, count / 100) == 0) {
                        progress(0.95 * (index + 1) / count)
                    }
                }
                require(input.readLine() == null)
            }
            finish()
            active()
            val temp = File.createTempFile("report-", ".part", output.parentFile)
            partial = temp
            temp.outputStream().buffered().use { pdf.writeTo(it) }
            active()
            check(temp.length() > 0 && temp.renameTo(output))
            progress(1.0)
        } finally {
            partial?.delete()
            finish()
            pdf.close()
        }
    }

    private fun finish() {
        page?.let { pdf.finishPage(it) }
        page = null
    }

    private fun begin() {
        active()
        finish()
        page = pdf.startPage(PdfDocument.PageInfo.Builder(595, 842, ++number).create())
        canvas.drawRect(38f, 31f, 557f, 34f, label)
        canvas.drawText(args["title"] as String, 38f, 53f, label)
        val index = number.toString()
        canvas.drawText(index, 557f - label.measureText(index), 53f, label)
        canvas.drawText(args["notice"] as String, 38f, 805f, footer)
        y = 72f
    }

    private fun text(value: String, style: TextPaint) {
        active()
        val layout = StaticLayout.Builder.obtain(value, 0, value.length, style, 519)
            .setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
            .setLineSpacing(2f, 1f)
            .setIncludePad(false)
            .build()
        // Draw complete lines, retaining multilingual shaping across page breaks.
        var start = 0
        while (start < layout.lineCount) {
            active()
            val top = layout.getLineTop(start)
            if (y + layout.getLineBottom(start) - top > 778f) begin()
            var end = start + 1
            while (end < layout.lineCount && y + layout.getLineBottom(end) - top <= 778f) end++
            val height = layout.getLineTop(end) - top
            canvas.save()
            canvas.clipRect(38f, y, 557f, y + height)
            canvas.translate(38f, y - top)
            layout.draw(canvas)
            canvas.restore()
            y += height
            start = end
        }
        y += if (style === heading) 6f else 3f
    }

    private fun photo(folder: File, name: String) {
        active()
        require(name.matches(Regex("""[\w-]+\.[A-Za-z0-9]+""")))
        val file = File(folder, name).canonicalFile
        require(file.parentFile == folder && file.isFile)
        val image = ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val w = info.size.width
            val h = info.size.height
            val factor = 950f / maxOf(w, h)
            if (factor < 1f) decoder.setTargetSize(maxOf(1, (w * factor).toInt()), maxOf(1, (h * factor).toInt()))
        }
        try {
            active()
            val scale = minOf(519f / image.width, 210f / image.height)
            val height = image.height * scale
            if (y + height + 8f > 778f) begin()
            val bounds = RectF(38f, y + 4f, 38f + image.width * scale, y + 4f + height)
            canvas.drawBitmap(image, null, bounds, photoPaint)
            y += height + 8f
        } finally {
            image.recycle()
        }
    }
}
