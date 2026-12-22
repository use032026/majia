package com.vtrfx.lite

import android.media.MediaExtractor
import java.io.File
import java.nio.ByteBuffer

/** Instrument the real platform engine with synthetic files on an isolated API 29+ emulator. */
object CodecProbe {
    private fun track(file: File, kind: String, index: Int): Int {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(file.path)
            (0 until extractor.trackCount).filter {
                extractor.getTrackFormat(it).getString("mime")?.startsWith(kind) == true
            }[index]
        } finally {
            extractor.release()
        }
    }

    private fun sameSamples(a: File, aTrack: Int, b: File, bTrack: Int) {
        val src = MediaExtractor()
        val dest = MediaExtractor()
        try {
            src.setDataSource(a.path)
            src.selectTrack(aTrack)
            dest.setDataSource(b.path)
            dest.selectTrack(bTrack)
            var count = 0
            var maxDelta = 0L
            val buf1 = ByteBuffer.allocate(4 * 1024 * 1024)
            val buf2 = ByteBuffer.allocate(4 * 1024 * 1024)
            while (src.sampleTrackIndex >= 0) {
                check(dest.sampleTrackIndex >= 0)
                maxDelta = maxOf(maxDelta, kotlin.math.abs(src.sampleTime - dest.sampleTime))
                buf1.clear()
                buf2.clear()
                val n = src.readSampleData(buf1, 0)
                check(n == dest.readSampleData(buf2, 0)) { "size mismatch track=$aTrack frame=$count" }
                check(buf1 == buf2) { "data mismatch track=$aTrack frame=$count" }
                count++
                src.advance()
                dest.advance()
            }
            check(dest.sampleTrackIndex < 0)
            println("  track $aTrack → $bTrack identical packets=$count maximum timestamp change=${maxDelta}us")
        } finally {
            src.release()
            dest.release()
        }
    }

    @JvmStatic fun main(args: Array<String>) {
        val root = File(args.first())
        var failures = 0
        var jobs = 0
        for (item in args.drop(1)) {
            val parts = item.split(":")
            val input = File(root, parts.first() + ".mp4")
            val audioIndex = parts.getOrNull(2)?.toInt() ?: 0
            val mode = parts[1]
            val output = File(root, "result-${parts.first()}-$mode-$audioIndex.mp4")
            if (output.exists()) check(output.delete())
            jobs++
            var reports = 0
            lateinit var engine: VideoEngine
            engine = VideoEngine { percent ->
                if (mode == "cancel" && percent > .15) engine.cancel()
                reports++
            }
            val expectedFailure = parts.getOrNull(3)
            println("Case $item")
            try {
                println("  source " + engine.inspect(input.path, audioIndex))
                val params = mapOf("path" to input.path, "output" to output.path,
                    "mode" to (if (mode == "cancel") "copy" else mode), "audioIndex" to audioIndex,
                    "videoBitrate" to 320_000, "toneMap" to (mode != "small"))
                val result = engine.convert(params)
                println("  result $result progress reports=$reports")
                check(expectedFailure == null)
                check(output.length() == result["bytes"])
                check(reports > 1)
                if (mode == "copy") sameSamples(input, track(input,"video/",0), output, track(output,"video/",0))
                if (result["audio"] != "None") {
                    sameSamples(input, track(input,"audio/",audioIndex), output, track(output,"audio/",0))
                }
                val size = output.length()
                val error = runCatching { engine.convert(params) }.exceptionOrNull() as? VideoEngine.Failure
                check(error?.code == "video_8" && output.length() == size)
            } catch (e: Exception) {
                if (e is VideoEngine.Failure && e.code == expectedFailure && !output.exists()) {
                    println("  refused " + e.code + ", no partial file")
                } else {
                    e.printStackTrace(System.out)
                    failures++
                }
            }
        }
        println("jobs=$jobs unexpected failures=$failures")
        check(failures == 0)
    }
}
