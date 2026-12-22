import AVFoundation
import Foundation

/// Local files only. Emit progress on the work executor; the channel owns UI dispatch.
final class VideoEngine {
    private enum Issue: Int, Error {
        case unreadable = 1, protected, tracks, unsupported, hdr, processing, verification, exists, space

        var message: String {
            switch self {
            case .unreadable: return "Choose a complete, readable local video."
            case .protected: return "Protected videos are not supported."
            case .tracks: return "Choose one video track, an available audio track and no subtitles."
            case .unsupported: return "This codec, frame size, or conversion is not supported on this device."
            case .hdr: return "Enable HDR to SDR conversion, or keep the original HDR streams."
            case .processing: return "Could not finish the conversion. Check the source and try again."
            case .verification: return "The exported video failed verification. No file was saved."
            case .exists: return "Choose another output name. The existing file was kept."
            case .space: return "Free up storage and try again."
            }
        }

        static func translate(_ error: Error, fallback: Issue) -> Error {
            if error is CancellationError || Task.isCancelled { return CancellationError() }
            var issue = (error as? Issue) ?? fallback
            var cause: NSError? = error as NSError
            for _ in 0..<5 {
                guard let e = cause else { break }
                if (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError) ||
                    (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC)) ||
                    (e.domain == AVFoundationErrorDomain && e.code == AVError.diskFull.rawValue) {
                    issue = .space
                    break
                }
                if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteFileExistsError { issue = .exists }
                cause = e.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            return NSError(domain: "FrameFerry.Video", code: issue.rawValue,
                           userInfo: [NSLocalizedDescriptionKey: issue.message])
        }
    }

    private struct Source {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let audio: AVAssetTrack?
        let format: CMFormatDescription
        let audioFormat: CMFormatDescription?
        let transform: CGAffineTransform
        let duration: CMTime
        let fps: Double
        let videoRange: CMTimeRange
        let audioRange: CMTimeRange?
        let size: CGSize
        let codec: String
        let pixel: String
        let audioLabel: String
        let bytes: Int64
        let audioTracks: [[String: Any]]
        let audioIndex: Int
        let audioLanguage: String?

        var hdr: Bool {
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey:
                kCMFormatDescriptionExtension_TransferFunction) as? String
            return transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) ||
                   transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        }

        var isRec709: Bool {
            let tags = [
                (kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2),
                (kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2),
                (kCMFormatDescriptionExtension_YCbCrMatrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
            ]
            return tags.allSatisfy {
                CMFormatDescriptionGetExtension(format, extensionKey: $0.0) as? String == $0.1 as String
            }
        }

        var info: [String: Any] {
            let display = size.applying(transform)
            return ["width": Int(abs(display.width.rounded())), "height": Int(abs(display.height.rounded())),
                    "duration": duration.seconds, "codec": codec, "pixel": pixel,
                    "audio": audioLabel, "bytes": bytes, "hdr": hdr,
                    "audioIndex": audioIndex, "audioTracks": audioTracks]
        }

        var tolerance: Double {
            let rate = audioFormat.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0) }?.pointee
            let packet = rate.map { Double($0.mFramesPerPacket) / max(1, $0.mSampleRate) } ?? 0
            return max(1 / fps, packet) + 0.001
        }
    }

    private func describe(_ format: CMFormatDescription) throws -> (String, String) {
        let atoms = CMFormatDescriptionGetExtension(format, extensionKey:
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        let full = CMFormatDescriptionGetExtension(format, extensionKey:
            kCMFormatDescriptionExtension_FullRangeVideo) as? Bool ?? false
        let eightBit = full ? "yuvj420p" : "yuv420p"
        switch CMFormatDescriptionGetMediaSubType(format) {
        case kCMVideoCodecType_HEVC:
            guard let hvcc = atoms?["hvcC"] as? Data, hvcc.count >= 19, hvcc[16] & 3 == 1,
                  hvcc[17] & 7 == hvcc[18] & 7 else { return ("HEVC", "Unknown") }
            let depth = 8 + (hvcc[17] & 7)
            return ("HEVC", depth == 8 ? eightBit : "yuv420p\(depth)le")
        case kCMVideoCodecType_H264:
            guard let avcc = atoms?["avcC"] as? Data, avcc.count > 1 else { return ("H.264", "Unknown") }
            let profiles: [UInt8: String] = [66: "Baseline", 77: "Main", 88: "Extended", 100: "High", 110: "High 10"]
            let name = profiles[avcc[1]].map { "H.264 " + $0 } ?? "H.264"
            return (name, [66, 77, 88, 100].contains(avcc[1]) ? eightBit : "Unknown")
        default:
            throw Issue.unsupported
        }
    }

    private func source(_ url: URL, audioIndex: Int = 0) async throws -> Source {
        try Task.checkCancellation()
        guard url.isFileURL,
              let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0
        else { throw Issue.unreadable }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        if try await asset.load(.hasProtectedContent) { throw Issue.protected }
        let tracks = try await asset.load(.tracks)
        let videos = tracks.filter { $0.mediaType == .video }
        let audios = tracks.filter { $0.mediaType == .audio }
        guard let video = videos.first else { throw Issue.unreadable }
        guard videos.count == 1, audios.isEmpty ? audioIndex == 0 : audios.indices.contains(audioIndex),
              tracks.allSatisfy({ [.video, .audio, .metadata, .timecode].contains($0.mediaType) })
        else { throw Issue.tracks }
        let formats = try await video.load(.formatDescriptions)
        guard formats.count == 1, let format = formats.first else { throw Issue.unsupported }
        let (codec, pixel) = try describe(format)
        let duration = try await asset.load(.duration)
        let (size, transform, nominal, range) = try await video.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange)
        let display = size.applying(transform)
        guard duration.seconds.isFinite, duration.seconds > 0,
              size.width > 0, size.height > 0,
              (1...100_000).contains(abs(display.width)), (1...100_000).contains(abs(display.height))
        else { throw Issue.unreadable }
        var audioLabel = "None"
        var audioFormat: CMFormatDescription?
        var audioRange: CMTimeRange?
        var audioLanguage: String?
        var audioTracks = [[String: Any]]()
        for (index, audio) in audios.enumerated() {
            try Task.checkCancellation()
            let descriptions = try await audio.load(.formatDescriptions)
            guard descriptions.count == 1, let description = descriptions.first,
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2].contains(stream.mFormatID)
            else { throw Issue.unsupported }
            let language = try? await audio.load(.languageCode)
            let tag = try? await audio.load(.extendedLanguageTag)
            let bitrate = (try? await audio.load(.estimatedDataRate)) ?? 0
            let label = "AAC \(stream.mChannelsPerFrame)ch"
            let displayLanguage = [tag, language].compactMap { $0 }.first { !$0.isEmpty && $0 != "und" }
            let audioName = [displayLanguage, label].compactMap { $0 }.joined(separator: " · ")
            audioTracks.append(["index": index, "label": audioName,
                                "bitrate": (1...100_000_000).contains(bitrate) ? Int(bitrate.rounded()) : 0])
            if index == audioIndex {
                audioFormat = description
                audioRange = try await audio.load(.timeRange)
                audioLabel = label
                audioLanguage = language
            }
        }
        try Task.checkCancellation()
        // An unselected, longer alternate audio track must not create an empty tail.
        let end = audios.count > 1 ? CMTimeMaximum(range.end, audioRange?.end ?? .zero) : duration
        guard end.seconds.isFinite, end.seconds > 0 else { throw Issue.unreadable }
        return Source(asset: asset, video: video, audio: audios.isEmpty ? nil : audios[audioIndex],
                      format: format, audioFormat: audioFormat,
                      transform: transform, duration: end, fps: nominal > 0 && nominal.isFinite ? Double(nominal) : 30,
                      videoRange: range, audioRange: audioRange, size: size, codec: codec,
                      pixel: pixel, audioLabel: audioLabel, bytes: Int64(bytes),
                      audioTracks: audioTracks, audioIndex: audioIndex, audioLanguage: audioLanguage)
    }

    func inspect(_ url: URL, audioIndex: Int = 0) async throws -> [String: Any] {
        do { return try await source(url, audioIndex: audioIndex).info }
        catch { throw Issue.translate(error, fallback: .unreadable) }
    }

    func convert(input: URL, output: URL, mode: String,
                 audioIndex: Int = 0, videoBitrate: Int? = nil, toneMap: Bool = false,
                 progress: @escaping (Double) -> Void) async throws -> [String: Any] {
        let files = FileManager.default
        var fallback = Issue.unreadable
        do {
            try Task.checkCancellation()
            guard input.isFileURL, output.isFileURL, ["copy", "high", "small", "target"].contains(mode),
                  mode != "target" || (100_000...50_000_000).contains(videoBitrate ?? 0)
            else { throw Issue.unsupported }
            guard !files.fileExists(atPath: output.path) else { throw Issue.exists }
            let original = try await source(input, audioIndex: audioIndex)
            if original.hdr && mode != "copy" && !toneMap { throw Issue.hdr }
            fallback = .processing
            // AVAssetWriter may create a sibling scratch file, e.g. when cancelled. Keep both
            // inside a private staging directory and commit only the verified output.
            let stage = output.deletingLastPathComponent().appendingPathComponent(".stage-" + UUID().uuidString)
            try files.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: stage) }
            let temporary = stage.appendingPathComponent("video.mp4")
            try await write(original, to: temporary, mode: mode,
                            videoBitrate: mode == "target" ? videoBitrate : nil, progress: progress)
            try Task.checkCancellation()
            fallback = .verification
            let result = try await source(temporary)
            try verify(original, result, copy: mode == "copy")
            try Task.checkCancellation()
            fallback = .processing
            try files.moveItem(at: temporary, to: output)
            progress(1)
            return result.info
        } catch {
            throw Issue.translate(error, fallback: fallback)
        }
    }

    private func verify(_ before: Source, _ after: Source, copy: Bool) throws {
        func aligned(_ lhs: CMTimeRange, _ rhs: CMTimeRange) -> Bool {
            abs((lhs.start - rhs.start).seconds) <= before.tolerance &&
            abs((lhs.end - rhs.end).seconds) <= before.tolerance
        }
        guard before.size == after.size, before.transform == after.transform,
              after.audioTracks.count <= 1, before.audioLabel == after.audioLabel, aligned(before.videoRange, after.videoRange),
              abs((before.duration - after.duration).seconds) <= before.tolerance
        else { throw Issue.verification }
        if let a = before.audioRange, let b = after.audioRange, !aligned(a, b) { throw Issue.verification }
        if copy {
            guard before.codec == after.codec, before.pixel == after.pixel, before.hdr == after.hdr else { throw Issue.verification }
        } else {
            guard after.codec == "H.264 High", after.pixel == "yuv420p", !after.hdr,
                  !before.hdr || after.isRec709 else { throw Issue.verification }
        }
    }

    private static let rec709 = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
    ]

    private func h264Settings(_ source: Source, mode: String, videoBitrate: Int?) throws -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(source.format)
        let w = Int(dimensions.width), h = Int(dimensions.height)
        guard w > 0, h > 0, w.isMultiple(of: 2), h.isMultiple(of: 2),
              CGSize(width: w, height: h) == source.size else { throw Issue.unsupported }
        // Preserve the source timestamps and raster. Compression changes only the bit budget.
        let bpp = mode == "high" ? 0.085 : 0.036
        let rate = videoBitrate ?? Int(min(60_000_000, max(250_000, Double(w) * Double(h) * source.fps * bpp)))
        var settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate,
                                                  AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
        if source.hdr { settings[AVVideoColorPropertiesKey] = Self.rec709 }
        return settings
    }

    private func write(_ source: Source, to url: URL, mode: String, videoBitrate: Int?,
                       progress: @escaping (Double) -> Void) async throws {
        let reader = try AVAssetReader(asset: source.asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        typealias Pipe = (read: AVAssetReaderTrackOutput, write: AVAssetWriterInput)
        func pipe(_ track: AVAssetTrack, _ format: CMFormatDescription, encode: Bool) throws -> Pipe {
            var decode: [String: Any]? = encode
                ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] : nil
            // Transform the extended-range pixels during decode, before reducing bit depth.
            // Writer color tags alone cannot convert HDR into SDR.
            if encode && source.hdr { decode?[AVVideoColorPropertiesKey] = Self.rec709 }
            let settings = encode ? try h264Settings(source, mode: mode, videoBitrate: videoBitrate) : nil
            if let settings, !writer.canApply(outputSettings: settings, forMediaType: .video) {
                throw Issue.unsupported
            }
            let from = AVAssetReaderTrackOutput(track: track, outputSettings: decode)
            from.alwaysCopiesSampleData = false
            let to = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: settings,
                                        sourceFormatHint: encode ? nil : format)
            if track.mediaType == .video { to.transform = source.transform }
            if track.mediaType == .audio, let language = source.audioLanguage, language.utf8.count == 3 {
                to.languageCode = language
            }
            guard reader.canAdd(from), writer.canAdd(to) else { throw Issue.unsupported }
            reader.add(from)
            writer.add(to)
            return (from, to)
        }
        var pipes = [try pipe(source.video, source.format, encode: mode != "copy")]
        if let audio = source.audio, let format = source.audioFormat {
            pipes.append(try pipe(audio, format, encode: false))
        }
        guard reader.startReading() else { throw reader.error ?? Issue.unreadable }
        guard writer.startWriting() else { throw writer.error ?? Issue.processing }
        writer.startSession(atSourceTime: .zero)
        var last = 0.0
        var lastWrite = ProcessInfo.processInfo.systemUptime
        progress(0)
        // Interleave tracks and respect writer backpressure. Never buffer an entire video in memory.
        while !pipes.isEmpty {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? Issue.processing }
            guard reader.status != .failed else { throw reader.error ?? Issue.unreadable }
            var advanced = false
            for i in pipes.indices.reversed() where pipes[i].write.isReadyForMoreMediaData {
                advanced = true
                let pair = pipes[i]
                try autoreleasepool {
                    guard let sample = pair.read.copyNextSampleBuffer() else {
                        pair.write.markAsFinished()
                        pipes.remove(at: i)
                        return
                    }
                    guard pair.write.append(sample) else { throw writer.error ?? Issue.processing }
                    if pair.write.mediaType == .video {
                        let fraction = sample.outputPresentationTimeStamp.seconds / source.duration.seconds
                        if fraction.isFinite, fraction > last + 0.005, last < 0.97 {
                            last = min(0.97, fraction)
                            progress(last)
                        }
                    }
                }
            }
            if advanced {
                lastWrite = ProcessInfo.processInfo.systemUptime
            } else {
                guard ProcessInfo.processInfo.systemUptime - lastWrite < 60 else { throw Issue.processing }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        guard reader.status == .completed else { throw reader.error ?? Issue.unreadable }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: source.duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Issue.processing }
        progress(0.98)
    }
}
