import XCTest

/// Run only on a fresh simulator installation of the standard app.
final class LaunchTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "local.rounds.cocfx")
    func capture(_ name: String) {
        let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }
    func locate(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: label == "Fridge 1" || label == "4.0 °C" ? "label CONTAINS %@" : "label == %@", label)).firstMatch
    }
    func testReturningUser() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let skip = locate("Skip")
        if skip.waitForExistence(timeout: 2) {
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        capture("welcome")
        skip.tap()
        XCTAssertTrue(locate("Add checkpoint").waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        let start = locate("Add checkpoint")
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertFalse(skip.exists)
        capture("returning")
        start.tap()
        let save = locate("Save")
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        save.tap()
        }
        let point = locate("Fridge 1")
        print(app.debugDescription)
        XCTAssertTrue(point.waitForExistence(timeout: 6))
        point.tap()
        let four = locate("4")
        XCTAssertTrue(four.waitForExistence(timeout: 5))
        four.tap()
        XCTAssertTrue(locate("4 °C").waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(point.waitForExistence(timeout: 10))
        point.tap()
        XCTAssertTrue(locate("Draft restored").waitForExistence(timeout: 5))
        capture("restored-draft")
        locate("Save reading").tap()
        XCTAssertTrue(locate("4.0 °C").waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(locate("4.0 °C").waitForExistence(timeout: 10))
        capture("persisted")
    }
}
