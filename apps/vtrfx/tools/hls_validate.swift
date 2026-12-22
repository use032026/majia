import AVFoundation
import Foundation

// Offline verification using the same media framework that reads the app's MP4.
enum ValidationError: Error { case unreadable, missingSamples }

@main
struct Check {
    static func main() async throws {
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable) else { throw ValidationError.unreadable }
            let duration = try await asset.load(.duration)
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            guard video.count == 1, audio.count == 1 else { throw ValidationError.missingSamples }
            print(url.lastPathComponent, "seconds", duration.seconds)
            for track in video + audio {
                let reader = try AVAssetReader(asset: asset)
                let settings: [String: Any] = track.mediaType == .audio
                    ? [AVFormatIDKey: kAudioFormatLinearPCM]
                    : [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
                reader.add(output)
                guard reader.startReading() else { throw ValidationError.unreadable }
                var count = 0, edits = 0
                while let sample = output.copyNextSampleBuffer() {
                    if track.mediaType == .video && CMSampleBufferGetImageBuffer(sample) == nil {
                        edits += 1
                    } else {
                        count += CMSampleBufferGetNumSamples(sample)
                    }
                }
                guard count > 0, reader.status == .completed else { throw ValidationError.missingSamples }
                print(track.mediaType.rawValue, "decoded", count, "non-image video buffers", edits)
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
            for t in [0, duration.seconds/2, duration.seconds - 0.08] {
                let frame = try await generator.image(at: CMTime(seconds: max(t,0), preferredTimescale: 600))
                print("seek", t, "actual", frame.actualTime.seconds, "frame", frame.image.width, "x", frame.image.height)
            }
        }
    }
}
