import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
  func testMissingMediaDoesNotCreateOutput() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let output = folder.appendingPathComponent("result.mp4")
    do {
      _ = try await VideoEngine().convert(input: folder.appendingPathComponent("missing.mp4"),
                                          output: output, mode: "copy", progress: { _ in })
      XCTFail("A missing input cannot succeed")
    } catch {
      XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
  }
}
