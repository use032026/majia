package com.vtrfx.lite

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.SystemClock
import android.system.ErrnoException
import android.system.OsConstants
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/** One job at a time on the media executor. Only cancel() runs on the UI thread. */
class VideoEngine(private val onProgress: (Double) -> Unit) {
    class Failure(val code: String, cause: Throwable? = null) : Exception(code, cause)

    @Volatile private var cancelled = false

    fun cancel() { cancelled = true }

    private fun checkActive() {
        if (cancelled || Thread.currentThread().isInterrupted) throw Failure("cancelled")
    }

    private inline fun <T> guarded(fallback: String, action: () -> T): T {
        try {
            return action()
        } catch (e: Failure) {
            throw e
        } catch (e: Exception) {
            checkActive()
            val full = generateSequence<Throwable>(e) { it.cause }.take(6).any {
                (it is ErrnoException && it.errno == OsConstants.ENOSPC) ||
                    it.message?.contains("ENOSPC") == true
            }
            throw Failure(if (full) "video_9" else fallback, e)
        }
    }

    private inline fun <T> readFile(path: String, action: (MediaExtractor) -> T): T {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(path)
            action(extractor)
        } finally {
            extractor.release()
        }
    }

    private data class Track(val index: Int, val format: MediaFormat) {
        val mime = format.getString(MediaFormat.KEY_MIME).orEmpty()
        val length = format.getLong(MediaFormat.KEY_DURATION, 0L)
        val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT, 0)
        val language = format.getString(MediaFormat.KEY_LANGUAGE).orEmpty()
            .take(20).takeUnless { it == "und" }.orEmpty()

        fun audioInfo(position: Int): Map<String, Any> = mapOf(
            "index" to position,
            "label" to listOf(language, "AAC ${channels}ch").filter { it.isNotBlank() }.joinToString(" · "),
            "bitrate" to format.getInteger(MediaFormat.KEY_BIT_RATE, 0).coerceAtLeast(0)
        )
    }

    private data class Source(
        val path: String,
        val video: Track,
        val tracks: List<Track>,
        val audioIndex: Int
    ) {
        val audio = tracks.getOrNull(audioIndex)
        val format get() = video.format
        val width = format.getInteger(MediaFormat.KEY_WIDTH)
        val height = format.getInteger(MediaFormat.KEY_HEIGHT)
        val rotation = format.getInteger(MediaFormat.KEY_ROTATION, 0)
        val fps = (format.getNumber(MediaFormat.KEY_FRAME_RATE)?.toDouble() ?: 30.0)
            .takeIf { it in 1.0..240.0 } ?: 30.0
        val hdr = when (format.getInteger(MediaFormat.KEY_COLOR_TRANSFER, 0)) {
            MediaFormat.COLOR_TRANSFER_ST2084, MediaFormat.COLOR_TRANSFER_HLG -> true
            else -> format.containsKey(MediaFormat.KEY_HDR_STATIC_INFO)
        }
        private val profile = format.getInteger(MediaFormat.KEY_PROFILE, 0)
        private val vertical = rotation == 90 || rotation == 270
        private val codec = if (video.mime == MediaFormat.MIMETYPE_VIDEO_HEVC) "HEVC" else when (profile) {
            CodecProfileLevel.AVCProfileHigh, CodecProfileLevel.AVCProfileConstrainedHigh -> "H.264 High"
            CodecProfileLevel.AVCProfileMain -> "H.264 Main"
            CodecProfileLevel.AVCProfileBaseline, CodecProfileLevel.AVCProfileConstrainedBaseline -> "H.264 Baseline"
            else -> "H.264"
        }
        private val pixel = when {
            video.mime == MediaFormat.MIMETYPE_VIDEO_HEVC &&
                profile in listOf(CodecProfileLevel.HEVCProfileMain10, CodecProfileLevel.HEVCProfileMain10HDR10,
                    CodecProfileLevel.HEVCProfileMain10HDR10Plus) -> "yuv420p10le"
            format.getInteger(MediaFormat.KEY_COLOR_RANGE, 0) == MediaFormat.COLOR_RANGE_FULL -> "yuvj420p"
            format.getInteger(MediaFormat.KEY_COLOR_RANGE, 0) == MediaFormat.COLOR_RANGE_LIMITED -> "yuv420p"
            else -> "Unknown"
        }
        fun info(): Map<String, Any> = mapOf(
            "width" to if (vertical) height else width,
            "height" to if (vertical) width else height,
            "duration" to video.length / 1_000_000.0,
            "bytes" to File(path).length(), "codec" to codec, "pixel" to pixel, "hdr" to hdr,
            "audio" to (audio?.let { "AAC ${it.channels}ch" } ?: "None"),
            "audioIndex" to audioIndex,
            "audioTracks" to tracks.mapIndexed { i, track -> track.audioInfo(i) }
        )
    }

    private fun source(path: String, audioIndex: Int) = guarded("video_1") {
        val file = File(path)
        if (!file.isAbsolute || !file.isFile || file.length() == 0L) throw Failure("video_1")
        readFile(path) { input ->
            checkActive()
            if (input.drmInitData != null) throw Failure("video_2")
            val all = List(input.trackCount) { Track(it, input.getTrackFormat(it)) }
            // Android can expose an iPhone HLG track twice: Dolby Vision and its
            // compatible HEVC base representation. Never collapse distinct video tracks.
            val videos = all.filter { track ->
                track.mime.startsWith("video/") &&
                    !(track.mime == MediaFormat.MIMETYPE_VIDEO_DOLBY_VISION && all.any { base ->
                        base.mime == MediaFormat.MIMETYPE_VIDEO_HEVC &&
                            base.format.getInteger(MediaFormat.KEY_TRACK_ID, -1) ==
                            track.format.getInteger(MediaFormat.KEY_TRACK_ID, -2)
                    })
            }
            val audios = all.filter { it.mime.startsWith("audio/") }
            if (videos.size != 1 || all.any { it.mime.startsWith("text/") || it.mime.startsWith("application/") } ||
                audioIndex !in 0 until max(1, audios.size)) throw Failure("video_3")
            val video = videos.single()
            if (video.mime != MediaFormat.MIMETYPE_VIDEO_AVC && video.mime != MediaFormat.MIMETYPE_VIDEO_HEVC ||
                audios.any { it.mime != MediaFormat.MIMETYPE_AUDIO_AAC || it.channels <= 0 }) throw Failure("video_4")
            val result = Source(path, video, audios, audioIndex)
            if (video.length <= 0 || result.width <= 0 || result.height <= 0 ||
                result.rotation !in listOf(0, 90, 180, 270)) throw Failure("video_1")
            result
        }
    }

    fun inspect(path: String, audioIndex: Int = 0): Map<String, Any> {
        cancelled = false
        return source(path, audioIndex).info()
    }

    fun convert(args: Map<String, Any?>): Map<String, Any> = guarded("video_6") {
        cancelled = false
        val input = args["path"] as? String ?: throw Failure("video_1")
        val output = File(args["output"] as? String ?: throw Failure("video_6"))
        val original = source(input, (args["audioIndex"] as? Number)?.toInt() ?: 0)
        val mode = args["mode"] as? String ?: throw Failure("video_4")
        val rate = when (mode) {
            "copy" -> 0
            "target" -> (args["videoBitrate"] as? Number)?.toInt()?.takeIf { it in 100_000..50_000_000 }
                ?: throw Failure("video_4")
            "high", "small" -> (original.width * original.fps * original.height *
                (if (mode == "high") .085 else .036)).coerceIn(250_000.0, 60_000_000.0).roundToInt()
            else -> throw Failure("video_4")
        }
        if (original.hdr && rate > 0 && (args["toneMap"] != true || Build.VERSION.SDK_INT < 31)) {
            throw Failure("video_5")
        }
        checkActive()
        // Dart supplies a unique staging filename. Never remove an existing file on failure.
        if (!output.isAbsolute || !output.createNewFile()) throw Failure("video_8")
        var verified = false
        try {
            onProgress(0.0)
            val muxer = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            try {
                muxer.setOrientationHint(original.rotation)
                readFile(input) { video ->
                    video.selectTrack(original.video.index)
                    val audio = original.audio?.let { track ->
                        val extractor = MediaExtractor()
                        try {
                            extractor.setDataSource(input)
                            extractor.selectTrack(track.index)
                            extractor
                        } catch (e: Exception) {
                            extractor.release()
                            throw e
                        }
                    }
                    try {
                        val writer = Writer(muxer, original, audio)
                        if (rate == 0) writer.copy(video)
                        else transcode(video, original, rate, mode != "high", writer)
                        writer.finish()
                    } finally {
                        audio?.release()
                    }
                }
            } finally {
                muxer.release()
            }
            checkActive()
            onProgress(.98)
            val result = source(output.path, 0)
            verify(original, result, rate == 0)
            checkActive()
            onProgress(1.0)
            val info = result.info()
            verified = true
            info
        } finally {
            if (!verified) output.delete()
        }
    }

    private fun verify(before: Source, after: Source, copy: Boolean) {
        val tolerance = max(1_000_000.0 / before.fps, 24_000.0) + 2_000
        val videoCount = before.format.getInteger("frame-count", 0)
        if (before.width != after.width || before.height != after.height || before.rotation != after.rotation ||
            before.audio?.channels != after.audio?.channels ||
            before.audio?.format?.getInteger(MediaFormat.KEY_SAMPLE_RATE) !=
                after.audio?.format?.getInteger(MediaFormat.KEY_SAMPLE_RATE) ||
            abs(before.video.length - after.video.length) > tolerance ||
            abs((before.audio?.length ?: 0L) - (after.audio?.length ?: 0L)) > tolerance ||
            (videoCount > 0 && after.format.getInteger("frame-count", videoCount) != videoCount) ||
            (copy && (before.video.mime != after.video.mime || before.hdr != after.hdr)) ||
            (!copy && (after.video.mime != MediaFormat.MIMETYPE_VIDEO_AVC || after.hdr))) {
            throw Failure("video_7")
        }
        // Container duration alone cannot detect a shifted first frame or a delayed AAC track.
        fun startTime(source: Source, track: Track): Long = readFile(source.path) { file ->
            file.selectTrack(track.index)
            if (file.sampleTrackIndex < 0) throw Failure("video_7")
            file.sampleTime
        }
        val videoShift = startTime(after, after.video) - startTime(before, before.video)
        val audioShift = if (before.audio != null && after.audio != null) {
            startTime(after, after.audio) - startTime(before, before.audio)
        } else 0L
        if (abs(videoShift) > tolerance || abs(audioShift) > tolerance ||
            abs(videoShift - audioShift) > tolerance) throw Failure("video_7")
    }

    private fun MediaExtractor.readInto(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
        checkActive()
        if (sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED != 0) throw Failure("video_2")
        if (sampleSize !in 1..buffer.capacity().toLong()) throw Failure("video_4")
        buffer.clear()
        val n = readSampleData(buffer, 0)
        if (n <= 0) throw Failure("video_1")
        val flags = if (sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
        info.set(0, n, sampleTime, flags)
    }

    /** Pull a separate AAC cursor up to each written frame, without buffering the entire track. */
    private inner class Writer(
        val muxer: MediaMuxer,
        val input: Source,
        val audio: MediaExtractor?
    ) {
        private var videoId = -1
        private var audioId = -1
        private var lastReport = 0.0
        private var firstVideoTime = Long.MAX_VALUE
        private var lastVideoTime = Long.MIN_VALUE
        private var videoOffset = 0L
        private var bytes = ByteBuffer.allocateDirect(64 * 1024)
        private val sample = MediaCodec.BufferInfo()
        var frames = 0
            private set

        fun start(format: MediaFormat) {
            videoId = muxer.addTrack(format)
            input.audio?.let { audioId = muxer.addTrack(it.format) }
            muxer.start()
        }

        private fun transfer(cursor: MediaExtractor, id: Int) {
            val length = cursor.sampleSize
            if (length > bytes.capacity()) {
                if (length > 48L * 1024 * 1024) throw Failure("video_4")
                bytes = ByteBuffer.allocateDirect(length.toInt())
            }
            cursor.readInto(bytes, sample)
            if (id == videoId) sample.presentationTimeUs -= videoOffset
            muxer.writeSampleData(id, bytes, sample)
            cursor.advance()
        }

        fun copy(video: MediaExtractor) {
            start(input.format)
            // Some HLS exports begin with a fractional-frame AAC lead-in. MediaMuxer can
            // turn that into a much larger B-frame edit. Snap only a sub-frame, one-packet
            // lead-in to zero, keeping every compressed packet and all subsequent intervals.
            val hz = input.audio?.format?.getInteger(MediaFormat.KEY_SAMPLE_RATE, 0) ?: 0
            if (hz > 0 && audio?.sampleTime == 0L &&
                video.sampleTime in 1..minOf((1_000_000 / input.fps).toLong(), 1_024_000_000L / hz)) {
                videoOffset = video.sampleTime
            }
            while (video.sampleTrackIndex >= 0) {
                val pts = video.sampleTime - videoOffset
                transfer(video, videoId)
                afterVideo(pts)
            }
        }

        fun write(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
            if (videoId < 0) throw Failure("video_6")
            muxer.writeSampleData(videoId, buffer, info)
            afterVideo(info.presentationTimeUs)
        }

        private fun afterVideo(time: Long) {
            frames++
            firstVideoTime = minOf(firstVideoTime, time)
            lastVideoTime = maxOf(lastVideoTime, time)
            if (audio != null) {
                while (audio.sampleTrackIndex >= 0 && audio.sampleTime <= time) transfer(audio, audioId)
            }
            val fraction = (time.toDouble() / input.video.length).coerceIn(0.0, .96)
            if (fraction >= lastReport + .005) {
                onProgress(fraction)
                lastReport = fraction
            }
        }

        fun finish() {
            if (frames == 0) throw Failure("video_7")
            if (audio != null) while (audio.sampleTrackIndex >= 0) transfer(audio, audioId)
            checkActive()
            // B-frames can be out of display order. Specify the real end time so the muxer
            // does not infer a nearly zero duration for the last frame from decode order.
            val end = firstVideoTime + input.video.length
            if (end > lastVideoTime) {
                sample.set(0, 0, end, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                muxer.writeSampleData(videoId, bytes, sample)
            }
            muxer.stop()
        }
    }

    private fun transcode(
        input: MediaExtractor, source: Source, bitrate: Int, preferConstantRate: Boolean, writer: Writer
    ) {
        if (source.width % 2 != 0 || source.height % 2 != 0) throw Failure("video_4")
        val avc = MediaFormat.MIMETYPE_VIDEO_AVC
        val spec = MediaFormat.createVideoFormat(avc, source.width, source.height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, source.fps.roundToInt())
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            val standard = source.format.getInteger(MediaFormat.KEY_COLOR_STANDARD, 0)
            if (source.hdr || standard > 0) {
                setInteger(MediaFormat.KEY_COLOR_STANDARD, if (source.hdr) MediaFormat.COLOR_STANDARD_BT709 else standard)
            }
        }
        val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
        val name = list.findEncoderForFormat(spec) ?: throw Failure("video_4")
        val encoderInfo = list.codecInfos.first { it.name == name }
        val capabilities = encoderInfo.getCapabilitiesForType(avc)
        // A VBR encoder can enforce a quality floor and ignore low requested rates.
        // Prefer CBR for size-sensitive jobs and still measure the result afterwards.
        val cbr = MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR
        if (preferConstantRate && capabilities.encoderCapabilities?.isBitrateModeSupported(cbr) == true) {
            spec.setInteger(MediaFormat.KEY_BITRATE_MODE, cbr)
        }
        val profiles = capabilities.profileLevels
        listOf(CodecProfileLevel.AVCProfileHigh, CodecProfileLevel.AVCProfileMain,
            CodecProfileLevel.AVCProfileBaseline).firstOrNull { p -> profiles.any { it.profile == p } }?.let {
            spec.setInteger(MediaFormat.KEY_PROFILE, it)
        }
        val decoderSpec = input.getTrackFormat(source.video.index)
        // Keep the encoded raster unrotated; orientation is written once in MP4 metadata.
        decoderSpec.setInteger(MediaFormat.KEY_ROTATION, 0)
        decoderSpec.setInteger(MediaFormat.KEY_ALLOW_FRAME_DROP, 0)
        if (source.hdr && Build.VERSION.SDK_INT >= 31) {
            decoderSpec.setInteger(MediaFormat.KEY_COLOR_TRANSFER_REQUEST, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
        }
        val encoder = MediaCodec.createByCodecName(name)
        try {
            val surface = guarded("video_4") {
                encoder.configure(spec, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                encoder.createInputSurface()
            }
            try {
                encoder.start()
                // Keep a software encoder on the software path when possible. Some virtual
                // hardware decoders return B-frames in decode order on an encoder Surface.
                val software = if (encoderInfo.isSoftwareOnly && !source.hdr) list.codecInfos.firstOrNull {
                    !it.isEncoder && it.isSoftwareOnly && !it.isAlias && source.video.mime in it.supportedTypes &&
                        it.getCapabilitiesForType(source.video.mime).videoCapabilities
                            ?.isSizeSupported(source.width, source.height) == true
                } else null
                val decoder = if (software != null) MediaCodec.createByCodecName(software.name)
                    else MediaCodec.createDecoderByType(source.video.mime)
                try {
                    guarded(if (source.hdr) "video_5" else "video_4") {
                        decoder.configure(decoderSpec, surface, null, 0)
                        if (source.hdr && Build.VERSION.SDK_INT >= 31 &&
                            decoder.inputFormat.getInteger(MediaFormat.KEY_COLOR_TRANSFER_REQUEST, 0) !=
                                MediaFormat.COLOR_TRANSFER_SDR_VIDEO) throw Failure("video_5")
                        decoder.start()
                    }
                    pump(input, decoder, encoder, writer)
                } finally {
                    decoder.release()
                }
            } finally {
                surface.release()
            }
        } finally {
            encoder.release()
        }
    }

    /** Drain each stage before sending more input so a slow encoder can't strand the decoder. */
    private fun pump(input: MediaExtractor, decoder: MediaCodec, encoder: MediaCodec, writer: Writer) {
        val encoded = MediaCodec.BufferInfo()
        val decoded = MediaCodec.BufferInfo()
        val sample = MediaCodec.BufferInfo()
        var inputDone = false
        var decoderDone = false
        var submitted = 0
        var last = SystemClock.elapsedRealtime()
        val eos = MediaCodec.BUFFER_FLAG_END_OF_STREAM
        val config = MediaCodec.BUFFER_FLAG_CODEC_CONFIG
        while (true) {
            checkActive()
            var advanced = false
            val index = encoder.dequeueOutputBuffer(encoded, if (decoderDone) 10_000L else 0L)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> writer.start(encoder.outputFormat)
                index >= 0 -> {
                    try {
                        if (encoded.size > 0 && encoded.flags and config == 0) {
                            writer.write(encoder.getOutputBuffer(index) ?: throw Failure("video_6"), encoded)
                        }
                    } finally {
                        encoder.releaseOutputBuffer(index, false)
                    }
                    if (encoded.flags and eos != 0) {
                        if (submitted != writer.frames) throw Failure("video_7")
                        return
                    }
                    last = SystemClock.elapsedRealtime()
                    continue
                }
            }
            if (!decoderDone) {
                val out = decoder.dequeueOutputBuffer(decoded, if (inputDone) 10_000L else 1_000L)
                if (out >= 0) {
                    if (decoded.size > 0 && decoded.flags and config == 0) {
                        decoder.releaseOutputBuffer(out, decoded.presentationTimeUs * 1000L)
                    } else decoder.releaseOutputBuffer(out, false)
                    if (decoded.flags and eos != 0) {
                        decoderDone = true
                        encoder.signalEndOfInputStream()
                    }
                    advanced = true
                }
            }
            if (!inputDone) {
                val slot = decoder.dequeueInputBuffer(1_000L)
                if (slot >= 0) {
                    if (input.sampleTrackIndex < 0) {
                        decoder.queueInputBuffer(slot, 0, 0, 0, eos)
                        inputDone = true
                    } else {
                        input.readInto(decoder.getInputBuffer(slot) ?: throw Failure("video_4"), sample)
                        decoder.queueInputBuffer(slot, 0, sample.size, sample.presentationTimeUs, 0)
                        input.advance()
                        submitted++
                    }
                    advanced = true
                }
            }
            if (advanced) last = SystemClock.elapsedRealtime()
            if (SystemClock.elapsedRealtime() - last > 30_000) throw Failure("video_6")
        }
    }
}
