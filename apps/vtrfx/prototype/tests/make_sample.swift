// Standalone media fixture with a moving band. Run from prototype with swift tests/make_sample.swift.
import AVFoundation
import CoreVideo
import Foundation
let dest = URL(fileURLWithPath: "tests/samples/shore.mp4")
let writer = try AVAssetWriter(url: dest, fileType: .mp4)
let w = 640, h = 360
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
  AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey:h,
  AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
])
let pix = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,sourcePixelBufferAttributes:[
  kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
  kCVPixelBufferWidthKey as String:w, kCVPixelBufferHeightKey as String:h])
writer.add(input)
guard writer.startWriting() else {fatalError(writer.error!.localizedDescription)}
writer.startSession(atSourceTime: .zero)
for frame in 0..<72 {
    while !input.isReadyForMoreMediaData && writer.status == .writing { Thread.sleep(forTimeInterval:0.01) }
    var ref:CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pix.pixelBufferPool!, &ref)
    let b = ref!
    CVPixelBufferLockBaseAddress(b, [])
    let stride = CVPixelBufferGetBytesPerRow(b)
    let data = CVPixelBufferGetBaseAddress(b)!
    for y in 0..<h {
        let row = data.advanced(by:y*stride).assumingMemoryBound(to:UInt32.self)
        let k = y < 205 ? UInt32(0xff88cfd3) : UInt32(0xff117474)
        row.initialize(repeating:k,count:w)
        row.advanced(by:frame*8).initialize(repeating:y < 205 ? 0xffffc37b : 0xff68b9a9,count:42)
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    if !pix.append(b,withPresentationTime:CMTime(value:Int64(frame),timescale:24)){fatalError("write error")}
}
input.markAsFinished()
let done = DispatchSemaphore(value:0)
writer.finishWriting {done.signal()}
done.wait()
guard writer.status == .completed else {fatalError("incomplete")}
print("Created",dest.lastPathComponent)
