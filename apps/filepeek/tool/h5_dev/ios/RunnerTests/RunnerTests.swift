import Flutter
import XCTest
@testable import stmini_flutter

final class RunnerTests: XCTestCase {
  @MainActor
  func testSessionNotificationKeepsOnlyItsAcknowledgementValid() {
    let engine = FlutterEngine(name: "FyltoSessionAcknowledgementTest")
    let channel = FlutterMethodChannel(name: "fylto_session_test", binaryMessenger: engine.binaryMessenger)
    let plugin = StminiFlutterPlugin()
    plugin.bindOnlineWebBridgeChannel(channel)

    let acknowledgement = plugin.captureOnlineWebBridgeOwnership(for: "web_notifySessionChanged")
    let ordinaryReply = plugin.captureOnlineWebBridgeOwnership(for: "open")
    XCTAssertTrue(acknowledgement())
    XCTAssertTrue(ordinaryReply())

    let notificationFinished = expectation(description: "Session notification completed")
    plugin.handle(FlutterMethodCall(methodName: "notifyWebSessionChanged", arguments: ["reason": "login"])) { value in
      XCTAssertEqual(value as? Int, 0)
      XCTAssertTrue(acknowledgement())
      XCTAssertFalse(ordinaryReply())
      notificationFinished.fulfill()
    }
    wait(for: [notificationFinished], timeout: 2)

    plugin.handle(FlutterMethodCall(methodName: "initialize", arguments: [:])) { _ in }
    XCTAssertFalse(acknowledgement())

    let currentAcknowledgement = plugin.captureOnlineWebBridgeOwnership(for: "web_notifySessionChanged")
    plugin.bindOnlineWebBridgeChannel(channel)
    XCTAssertFalse(currentAcknowledgement())
  }
}
