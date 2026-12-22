// Run from the Flutter project root. See docs/release/evidence/motion/README.md.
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

private func fixture(_ url: URL) async throws {
    let w = 1170, h = 2532
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoExpectedSourceFrameRateKey: 24]
    ])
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
    // Deterministic layered ripples with scrolling fine texture and slowly changing chroma.
    let sine = (0..<1024).map { Int(64 * sin(Double($0) * Double.pi / 512)) }
    var texture = [Int](repeating: 0, count: 1024 * 1024)
    var state: UInt32 = 59308
    for i in texture.indices {
        state = 1664525 &* state &+ 1013904223
        texture[i] = Int(state >> 27) - 16
    }
    func appendVideo(_ frame: Int) throws {
        var pixel: CVPixelBuffer?
        try check(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixel) == kCVReturnSuccess, "frame")
        let ref = pixel!
        CVPixelBufferLockBaseAddress(ref, [])
        let luma = CVPixelBufferGetBaseAddressOfPlane(ref, 0)!
        let stride = CVPixelBufferGetBytesPerRowOfPlane(ref, 0)
        let chroma = CVPixelBufferGetBaseAddressOfPlane(ref, 1)!
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(ref, 1)
        for y in 0..<h {
            let row = luma.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            let warp = sine[(y * 2 + frame * 7) & 1023] * 3
            let drift = sine[(y * 4 - frame * 5) & 1023]
            let grainRow = ((y + frame * 2) & 1023) * 1024
            for x in 0..<w {
                let wave = sine[(x + warp + frame * 6) & 1023]
                let glint = sine[(x * 15 + y * 6 + wave * 9 + drift * 4 + frame * 8) & 1023]
                let grain = texture[grainRow + ((x + frame * 3 + warp / 5) & 1023)]
                row[x] = UInt8(128 + wave + glint / 3 + grain)
            }
            if y.isMultiple(of: 2) {
                let uv = chroma.advanced(by: y / 2 * chromaStride).assumingMemoryBound(to: UInt8.self)
                for x in Swift.stride(from: 0, to: w, by: 2) {
                    uv[x] = UInt8(128 + sine[(x + warp + frame * 4) & 1023] / 2)
                    uv[x + 1] = UInt8(128 + sine[(x + y + frame * 5) & 1023] / 2)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(ref, [])
        guard adaptor.append(ref, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else {
            throw writer.error ?? Failure("fixture video")
        }
    }
    let start = Date()
    var pictures = 0, audioChunks = 0
    while pictures < 120 || audioChunks < 120 {
        guard writer.status == .writing, Date().timeIntervalSince(start) < 45 else {
            throw writer.error ?? Failure("fixture timed out")
        }
        if pictures < 120 && video.isReadyForMoreMediaData {
            try appendVideo(pictures)
            pictures += 1
            if pictures == 120 { video.markAsFinished() }
        }
        if audioChunks < 120 && audio.isReadyForMoreMediaData {
            guard audio.append(try pcm(start: audioChunks * 2000, frames: 2000, format: format!)) else {
                throw writer.error ?? Failure("fixture audio")
            }
            audioChunks += 1
            if audioChunks == 120 { audio.markAsFinished() }
        }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    writer.endSession(atSourceTime: CMTime(value: 5, timescale: 1))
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

@main
private enum Motion {
    static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let input = folder.appendingPathComponent("source.mp4")
        try await fixture(input)
        let engine = VideoEngine()
        let original = try await samples(input, .video)
        let sound = try await samples(input, .audio)
        let bytes = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        try check(original.packets.count == 120 && !sound.packets.isEmpty, "sample tracks")
        for mode in ["source", "high", "small"] {
            let url = folder.appendingPathComponent(mode + ".mp4")
            var info: [String: Any]
            if mode == "source" {
                info = try await engine.inspect(input)
            } else {
                info = try await engine.convert(input: input, output: url, mode: mode) { _ in }
            }
            let video = try await samples(url, .video)
            let audio = try await samples(url, .audio)
            try check(audio.packets == sound.packets, "AAC packet mismatch")
            try check(video.times.count == 120, "lost video frames")
            let drift = zip(video.times.sorted(), original.times.sorted()).map { abs($0 - $1) }.max()!
            try check(drift < 1.0/24, "timing")
            let fileBytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize!
            let duration = info["duration"] as! Double
            let videoBytes = video.packets.reduce(0) { $0 + $1.count }
            info["videoMbps"] = Double(videoBytes) * 8.0 / duration / 1_000_000
            info["fileMbps"] = Double(fileBytes) * 8.0 / duration / 1_000_000
            info["savedPercent"] = (1.0 - Double(fileBytes) / Double(bytes)) * 100.0
            info["maxFrameDriftSeconds"] = drift
            info["frames"] = video.times.count
            info["equalAACPackets"] = audio.packets.count
            let json = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
            print(mode, String(data: json, encoding: .utf8)!)
        }
    }
}
