import XCTest

/// For a dedicated, disposable test simulator only. Commands are placed inside this runner's own sandbox.
final class NativeUI: XCTestCase {
    func testSystemControls() throws {
        continueAfterFailure = true
        let files = FileManager.default
        let directory = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let request = directory.appendingPathComponent("request")
        let response = directory.appendingPathComponent("response")
        let tree = directory.appendingPathComponent("screen.txt")
        let app = XCUIApplication(bundleIdentifier: "com.vtrfx.lite")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        var source = app
        print(directory.path)
        for _ in 0..<3500 {
            Thread.sleep(forTimeInterval: 0.1)
            guard let line = try? String(contentsOf: request, encoding: .utf8) else { continue }
            try files.removeItem(at: request)
            for command in line.components(separatedBy: ";") {
                let tokens = command.components(separatedBy: " ")
                let p = XCUIScreen.main.screenshot().image.size
                switch tokens[0] {
                case "end": return
                case "launch": source = app; app.launch()
                case "photos": source = photos; photos.activate()
                case "system": source = springboard
                case "ferry": source = app
                case "activate": source = app; app.activate()
                case "back": XCUIDevice.shared.press(.home)
                case "tree": try source.debugDescription.write(to: tree, atomically: true, encoding: .utf8)
                case "tap" where tokens.count == 3:
                    let x = Double(tokens[1])! / p.width
                    let y = Double(tokens[2])! / p.height
                    source.coordinate(withNormalizedOffset: CGVector(dx: x, dy:y)).tap()
                case "wait": Thread.sleep(forTimeInterval: Double(tokens[1]) ?? 0)
                case "up": source.swipeUp()
                case "down": source.swipeDown()
                case "left" where tokens.count == 2:
                    let origin = source.coordinate(withNormalizedOffset: CGVector(dx:0.85,dy:Double(tokens[1])! / p.height))
                    origin.press(forDuration:0.1, thenDragTo: origin.withOffset(CGVector(dx:-250,dy:0)))
                default: XCTFail("Unexpected test command")
                }
            }
            try Data("complete".utf8).write(to: response,options:.atomic)
        }
    }
}
