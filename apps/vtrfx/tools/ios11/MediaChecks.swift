// macOS AVFoundation harness for the iOS VideoEngine. Use a new output folder per run.
import AVFoundation
import Foundation
import VideoToolbox

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

private func pcm(start: Int, frequency: Double, format: CMAudioFormatDescription) throws -> CMSampleBuffer {
    let frames = 2_000
    var samples = [Int16]()
    for i in start..<(start + frames) {
        let t = 2.0 * Double.pi * Double(i) / 48000
        samples.append(Int16(sin(frequency * t) * 9000))
        samples.append(Int16(sin(frequency * t) * 9000))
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

private let patches = [64, 160, 280, 420, 560, 720, 820, 940]
private func fixture(_ url: URL, transfer: String?) async throws {
    let w = 640, h = 360
    let hdr = transfer != nil
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    var settings: [String: Any] = [
        AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
        AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_200_000]
    ]
    if let transfer {
        settings[AVVideoCompressionPropertiesKey] = [
            AVVideoAverageBitRateKey: 1_200_000,
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel] as [String: Any]
        settings[AVVideoColorPropertiesKey] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
            AVVideoTransferFunctionKey: transfer,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
    }
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let fmt = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        kCVPixelBufferPixelFormatTypeKey as String: fmt])
    writer.add(video)
    var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 4,
        mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    let status = CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    try check(status == noErr, "audio format")
    var inputs = [AVAssetWriterInput]()
    for (index, lang) in ["eng", "zho"].enumerated() {
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: index == 0 ? 128_000 : 96_000
        ])
        audio.languageCode = lang
        inputs.append(audio)
        try check(writer.canAdd(audio), "cannot add AAC")
        writer.add(audio)
    }
    let group = AVAssetWriterInputGroup(inputs: inputs, defaultInput: inputs.first)
    try check(writer.canAdd(group), "cannot add AAC group")
    writer.add(group)
    guard writer.startWriting() else { throw writer.error ?? Failure("fixture start") }
    writer.startSession(atSourceTime: .zero)
    func appendVideo(_ frame: Int) throws {
        var pixel: CVPixelBuffer?
        try check(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixel) == kCVReturnSuccess, "frame")
        let ref = pixel!
        CVPixelBufferLockBaseAddress(ref, [])
        for plane in 0..<2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(ref, plane)!
            let stride = CVPixelBufferGetBytesPerRowOfPlane(ref, plane)
            for y in 0..<CVPixelBufferGetHeightOfPlane(ref, plane) {
                let row = base.advanced(by: y * stride)
                for x in 0..<w {
                    let bars = patches[x * patches.count / w]
                    let moving = 64 + ((x + frame*3) ^ (y + frame)) % 864
                    let value = plane == 1 ? 512 : y > h * 3 / 4 ? moving : bars
                    if hdr { row.storeBytes(of: UInt16(value << 6), toByteOffset: x * 2, as: UInt16.self) }
                    else { row.storeBytes(of: UInt8(value >> 2), toByteOffset: x, as: UInt8.self) }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(ref, [])
        guard adaptor.append(ref, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else {
            throw writer.error ?? Failure("fixture video")
        }
    }
    let start = Date()
    var pictures = 0, chunks = [0, 0]
    while pictures < 48 || chunks.min()! < 48 {
        guard writer.status == .writing, Date().timeIntervalSince(start) < 45 else {
            throw writer.error ?? Failure("fixture timed out")
        }
        if pictures < 48 && video.isReadyForMoreMediaData {
            try appendVideo(pictures)
            pictures += 1
            if pictures == 48 { video.markAsFinished() }
        }
        for i in inputs.indices where chunks[i] < 48 && inputs[i].isReadyForMoreMediaData {
            guard inputs[i].append(try pcm(start: chunks[i] * 2000, frequency: i == 0 ? 440 : 880, format: format!))
            else { throw writer.error ?? Failure("fixture audio") }
            chunks[i] += 1
            if chunks[i] == 48 { inputs[i].markAsFinished() }
        }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? Failure("fixture finalization") }
}

private func samples(_ url: URL, _ role: AVMediaType, index: Int = 0) async throws -> [Data] {
    let asset = AVURLAsset(url: url)
    let track = try await asset.loadTracks(withMediaType: role)[index]
    let reader = try AVAssetReader(asset: asset)
    let input = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(input)
    guard reader.startReading() else { throw reader.error ?? Failure("read start") }
    var result = [Data]()
    while let sample = input.copyNextSampleBuffer() {
        if sample.numSamples == 0 { continue }
        guard let block = sample.dataBuffer else { throw Failure("missing block") }
        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
        }
        try check(status == noErr, "block copy")
        var offset = 0
        for i in 0..<sample.numSamples {
            let count = CMSampleBufferGetSampleSize(sample, at: i)
            result.append(data.subdata(in: offset..<(offset + count)))
            offset += count
        }
        try check(offset == data.count, "packet accounting")
    }
    guard reader.status == .completed else { throw reader.error ?? Failure("read completion") }
    return result
}

private func luma(_ url: URL, hdr: Bool) async throws -> [Int] {
    let asset = AVURLAsset(url: url)
    let track = try await asset.loadTracks(withMediaType: .video)[0]
    let reader = try AVAssetReader(asset: asset)
    let fmt = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let read = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: fmt])
    reader.add(read)
    guard reader.startReading(), let sample = read.copyNextSampleBuffer(), let ref = sample.imageBuffer
    else { throw reader.error ?? Failure("decode first frame") }
    defer { reader.cancelReading() }
    CVPixelBufferLockBaseAddress(ref, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(ref, .readOnly) }
    let base = CVPixelBufferGetBaseAddressOfPlane(ref, 0)!
    let stride = CVPixelBufferGetBytesPerRowOfPlane(ref, 0), mid = CVPixelBufferGetHeight(ref) / 2
    let width = CVPixelBufferGetWidth(ref)
    return patches.indices.map { n in
        let x = (n * 2 + 1) * width / patches.count / 2
        var sum = 0
        for y in (mid - 16)..<(mid + 16) {
            let row = base.advanced(by: y * stride)
            for i in (x - 16)..<(x + 16) {
                sum += hdr ? Int(row.load(fromByteOffset: i * 2, as: UInt16.self)) >> 8 :
                             Int(row.load(fromByteOffset: i, as: UInt8.self))
            }
        }
        return (sum + 512) / 1024
    }
}

private func report(_ prefix: String, _ values: [String: Any]) throws {
    print(prefix, String(data: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), encoding: .utf8)!)
}

@main
private enum Checks {
    static func main() async {
        do { try await run() }
        catch {
            print("FAIL", error, error.localizedDescription)
            exit(1)
        }
    }
    static func run() async throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let files = FileManager.default
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        let engine = VideoEngine()
        let cases: [(String, String?)] = [
            ("sdr", nil), ("hlg", AVVideoTransferFunction_ITU_R_2100_HLG), ("pq", AVVideoTransferFunction_SMPTE_ST_2084_PQ)
        ]
        for (type, transfer) in cases {
            let hdr = transfer != nil
            let file = dir.appendingPathComponent(type + "-dual.mp4")
            try await fixture(file, transfer: transfer)
            let info = try await engine.inspect(file, audioIndex: 1)
            try report("source \(type)", info)
            try check(info["hdr"] as? Bool == hdr, "wrong HDR report")
            try check(info["audioIndex"] as? Int == 1, "wrong track index")
            try check((info["audioTracks"] as? [[String:Any]])?.count == 2, "input count")
            let originalVideo = try await samples(file, .video)
            let audios = try await [samples(file, .audio), samples(file, .audio, index: 1)]
            try check(audios[0] != audios[1] && !audios[0].isEmpty && !audios[1].isEmpty, "distinct audios")
            let originalRamp = try await luma(file, hdr: hdr)
            print("  decoded luma normalized to 8-bit", originalRamp)
            for (mode, track) in [("copy", 0), ("copy", 1), ("target", 1)] {
                let out = dir.appendingPathComponent("\(type)-\(mode)-\(track).mp4")
                let result = try await engine.convert(input: file, output: out, mode: mode,
                    audioIndex: track, videoBitrate: 360_000, toneMap: hdr && mode != "copy") { _ in }
                try report("  \(mode) \(track)", result)
                try check((result["audioTracks"] as? [[String:Any]])?.count == 1, "output audio count")
                let video = try await samples(out, .video)
                let audio = try await samples(out, .audio)
                try check(video.count == 48 && video.count == originalVideo.count, "retained frame count")
                try check(audio == audios[track], "wrong AAC track or modified bytes")
                print("  \(video.count) frames and \(audio.count) AAC packets, every packet matched track \(track)")
                if mode == "copy" {
                    try check(video == originalVideo, "unaltered video packets")
                } else {
                    let outRamp = try await luma(out, hdr: false)
                    print("  decoded SDR luma", outRamp)
                    try check(result["hdr"] as? Bool == false && result["pixel"] as? String == "yuv420p", "SDR")
                    if hdr {
                        let delta = zip(originalRamp, outRamp).map { abs($0 - $1) }.max()!
                        try check(delta > 8 && outRamp == outRamp.sorted() && Set(outRamp).count >= 5,
                                  "no measurable tone mapping or gradient damage")
                    }
                }
            }
            for (index, rate, tone, code) in [(2, 360_000, true, 3), (1, 0, true, 4), (1, 360_000, false, 5)] {
                if code == 5 && !hdr { continue }
                let denied = dir.appendingPathComponent("denied.mp4")
                do {
                    _ = try await engine.convert(input: file, output: denied, mode: "target", audioIndex: index,
                        videoBitrate: rate, toneMap: tone) { _ in }
                    throw Failure("expected validation error \(code)")
                } catch let error as NSError where error.domain == "FrameFerry.Video" && error.code == code {}
                try check(!files.fileExists(atPath: denied.path), "validation left an output")
            }
        }
        let motion = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/release/evidence/motion/samples/source.mp4")
        var sizes = [Int]()
        for rate in [1_200_000, 3_600_000] {
            let out = dir.appendingPathComponent("motion-\(rate).mp4")
            let result = try await engine.convert(input: motion, output: out, mode: "target",
                                                   videoBitrate: rate) { _ in }
            try report("  bps \(rate)", result)
            sizes.append((result["bytes"] as! NSNumber).intValue)
        }
        try check(sizes[0] < sizes[1], "target rate had no impact")
        print("PASS: 3 dual-AAC files, 11 successful conversions, 8 expected rejections")
    }
}
