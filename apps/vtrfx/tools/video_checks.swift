// Run from the Flutter project root. See docs/release/evidence/media/README.md.
import AVFoundation
import Foundation

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

private func pcm(start: Int, frames: Int, format: CMAudioFormatDescription) throws -> CMSampleBuffer {
    var samples = [Int16]()
    for i in start..<(start + frames) {
        let t = 2.0 * Double.pi * Double(i) / 48000
        samples.append(Int16(sin(440 * t) * 9000))
        samples.append(Int16(sin(660 * t) * 9000))
    }
    let size = frames * 4
    var block: CMBlockBuffer?
    let status = CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size,
        blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block)
    try check(status == noErr, "PCM block allocation")
    let result = samples.withUnsafeBytes {
        CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: size)
    }
    try check(result == noErr, "PCM block copy")
    var sample: CMSampleBuffer?
    let time = CMTime(value: Int64(start), timescale: 48_000)
    let build = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!,
        formatDescription: format, sampleCount: frames, presentationTimeStamp: time,
        packetDescriptions: nil, sampleBufferOut: &sample)
    try check(build == noErr, "PCM creation")
    return sample!
}

private func fixture(_ url: URL, codec: AVVideoCodecType, rotate: Bool) async throws {
    let w = rotate ? 2532 : 1170, h = rotate ? 1170 : 2532
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000]
    ])
    if rotate { video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0) }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
    writer.add(video)
    var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 4,
        mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    let status = CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    try check(status == noErr, "audio format")
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 128_000
    ])
    writer.add(audio)
    guard writer.startWriting() else { throw writer.error ?? Failure("fixture start") }
    writer.startSession(atSourceTime: .zero)
    func appendVideo(_ frame: Int) throws {
        var pixel: CVPixelBuffer?
        try check(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixel) == kCVReturnSuccess, "frame")
        let ref = pixel!
        CVPixelBufferLockBaseAddress(ref, [])
        let luma = CVPixelBufferGetBaseAddressOfPlane(ref, 0)!
        let stride = CVPixelBufferGetBytesPerRowOfPlane(ref, 0)
        for y in 0..<h {
            let row = luma.advanced(by: y * stride)
            memset(row, 0, w / 4)
            memset(row.advanced(by: w / 4), Int32((frame * 4 + y / 20) % 256), w / 2)
            memset(row.advanced(by: 3 * w / 4), 255, w - 3 * w / 4)
        }
        memset(CVPixelBufferGetBaseAddressOfPlane(ref, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(ref, 1) * h / 2)
        CVPixelBufferUnlockBaseAddress(ref, [])
        guard adaptor.append(ref, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else {
            throw writer.error ?? Failure("fixture video")
        }
    }
    let start = Date()
    var pictures = 0, audioChunks = 0
    while pictures < 48 || audioChunks < 48 {
        guard writer.status == .writing, Date().timeIntervalSince(start) < 45 else {
            throw writer.error ?? Failure("fixture timed out")
        }
        if pictures < 48 && video.isReadyForMoreMediaData {
            try appendVideo(pictures)
            pictures += 1
            if pictures == 48 { video.markAsFinished() }
        }
        if audioChunks < 48 && audio.isReadyForMoreMediaData {
            guard audio.append(try pcm(start: audioChunks * 2000, frames: 2000, format: format!)) else {
                throw writer.error ?? Failure("fixture audio")
            }
            audioChunks += 1
            if audioChunks == 48 { audio.markAsFinished() }
        }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? Failure("fixture finalization") }
}

private struct Samples {
    var packets = [Data]()
    var times = [Double]()
}

private func samples(_ url: URL, _ role: AVMediaType) async throws -> Samples {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: role).first else { return Samples() }
    let reader = try AVAssetReader(asset: asset)
    let input = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(input)
    guard reader.startReading() else { throw reader.error ?? Failure("read start") }
    var result = Samples()
    while let sample = input.copyNextSampleBuffer() {
        if sample.numSamples == 0 { continue; }
        guard let block = sample.dataBuffer else { throw Failure("missing block") }
        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
        }
        try check(status == noErr, "block copy")
        // Compare presentation time after applying the MP4 edit list. An encoder may
        // shift raw media PTS to accommodate B frames without shifting playback.
        var offset = 0
        for i in 0..<sample.numSamples {
            let count = CMSampleBufferGetSampleSize(sample, at: i)
            result.packets.append(data.subdata(in: offset..<(offset + count)))
            result.times.append(sample.outputPresentationTimeStamp.seconds + Double(i) * sample.duration.seconds / Double(sample.numSamples))
            offset += count
        }
        try check(offset == data.count, "packet accounting")
    }
    guard reader.status == .completed else { throw reader.error ?? Failure("read completion") }
    return result
}

private func endpoints(_ url: URL) async throws -> [UInt8] {
    let asset = AVURLAsset(url: url)
    let track = try await asset.loadTracks(withMediaType: .video)[0]
    let reader = try AVAssetReader(asset: asset)
    let read = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(read)
    guard reader.startReading(), let sample = read.copyNextSampleBuffer(), let ref = sample.imageBuffer
    else { throw reader.error ?? Failure("decode first frame") }
    defer { reader.cancelReading() }
    CVPixelBufferLockBaseAddress(ref, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(ref, .readOnly) }
    // Average a 32x32 patch in the middle of each uniform region in decoded RGB.
    let base = CVPixelBufferGetBaseAddress(ref)!
    let stride = CVPixelBufferGetBytesPerRow(ref), mid = CVPixelBufferGetHeight(ref) / 2
    let width = CVPixelBufferGetWidth(ref)
    return [width / 8, 7 * width / 8].map { x in
        var sum = 0
        for y in (mid - 16)..<(mid + 16) {
            let row = base.advanced(by: y * stride)
            for i in (x - 16)..<(x + 16) {
                sum += Int(row.load(fromByteOffset: i * 4, as: UInt8.self))
            }
        }
        return UInt8((sum + 512) / 1024)
    }
}

private func report(_ prefix: String, _ values: [String: Any]) throws {
    print(prefix, String(data: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), encoding: .utf8)!)
}

@main
private enum VideoChecks {
    static func main() async {
        do { try await run() }
        catch {
            print("FAILED:", error, error.localizedDescription)
            exit(1)
        }
    }

    static func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let dir = root.appendingPathComponent(".codex-build/media/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let engine = VideoEngine()
        let shore = root.appendingPathComponent("prototype/tests/samples/shore.mp4")
        let hevc = dir.appendingPathComponent("portrait-hevc.mp4")
        let h264 = dir.appendingPathComponent("portrait-avc.mp4")
        try await fixture(hevc, codec: .hevc, rotate: true)
        try await fixture(h264, codec: .h264, rotate: false)
        for file in [shore, hevc, h264] {
            let info = try await engine.inspect(file)
            try report("source \(file.lastPathComponent)", info)
            let originalVideo = try await samples(file, .video)
            let originalAudio = try await samples(file, .audio)
            if file != shore {
                try check(info["width"] as? Int == 1170 && info["height"] as? Int == 2532, "display size")
                try check(info["audio"] as? String == "AAC 2ch", "AAC label")
                try check(originalVideo.packets.count == 48 && !originalAudio.packets.isEmpty, "original tracks")
            }
            let reference = file == shore ? [] : try await endpoints(file)
            if !reference.isEmpty { print("  decoded source black / white", reference) }
            for mode in ["copy", "high", "small"] {
                let out = dir.appendingPathComponent(mode + "-" + file.lastPathComponent)
                var progress = [Double]()
                let result = try await engine.convert(input: file, output: out, mode: mode) { progress.append($0) }
                try report("  \(mode)", result)
                try check(progress.first == 0 && progress.last == 1 && progress == progress.sorted(), "progress")
                let video = try await samples(out, .video)
                let audio = try await samples(out, .audio)
                try check(video.times.count == originalVideo.times.count, "retained frame count")
                let drift = zip(video.times.sorted(), originalVideo.times.sorted()).map { abs($0 - $1) }.max() ?? 0
                let audioDrift = zip(audio.times, originalAudio.times).map { abs($0 - $1) }.max() ?? 0
                print("    \(video.times.count) frames, \(audio.times.count) audio packets, max presentation drift v/a \(drift) / \(audioDrift) s")
                try check(drift < 1.0/24 && audioDrift < 1024.0/48000, "presentation timestamps")
                try check(originalAudio.packets == audio.packets, "unaltered audio packets")
                if mode == "copy" { try check(originalVideo.packets == video.packets, "unaltered video packets") }
                if file != shore {
                    let extrema = try await endpoints(out)
                    print("    decoded black / white", extrema)
                    let error = zip(extrema, reference).map { abs(Int($0) - Int($1)) }.max()!
                    try check(error <= 6, "black/white level shift")
                }
            }
        }
        let cancelled = dir.appendingPathComponent("cancelled.mp4")
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let task = Task {
            try await engine.convert(input: hevc, output: cancelled, mode: "high") { progress in
                if progress > 0.1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await task.value; throw Failure("expected cancellation") }
        catch is CancellationError {}
        let after = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        if after != before { print("before", before, "after", after) }
        try check(after == before, "cancelled output or temporary file")
        let sentinel = Data("kept".utf8)
        try sentinel.write(to: cancelled)
        do { _ = try await engine.convert(input: hevc, output: cancelled, mode: "copy") { _ in }; throw Failure("expected conflict") }
        catch let error as NSError where error.domain == "FrameFerry.Video" && error.code == 8 {}
        try check(try Data(contentsOf: cancelled) == sentinel, "existing file preserved")
        do { _ = try await engine.inspect(cancelled); throw Failure("invalid file was accepted") }
        catch let error as NSError where error.domain == "FrameFerry.Video" && error.code == 1 {}
        print("PASS: 9 conversions, packet equality for copied tracks, cancellation cleanup, no overwrite, invalid input.")
    }
}
