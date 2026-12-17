import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  @MainActor
  func testPrivacyCurtainOnlyCoversBackgroundScenes() throws {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let delegate = try XCTUnwrap(scene.delegate as? SceneDelegate)
    let window = try XCTUnwrap(delegate.window)
    let lifecycle: UISceneDelegate = delegate
    let original = window.subviews

    // A permission prompt interrupts interaction without entering the background.
    lifecycle.sceneWillResignActive?(scene)
    XCTAssertEqual(window.subviews, original)
    lifecycle.sceneDidBecomeActive?(scene)
    XCTAssertEqual(window.subviews, original)

    lifecycle.sceneWillResignActive?(scene)
    lifecycle.sceneDidEnterBackground?(scene)
    let cover = window.subviews.last as? UIVisualEffectView
    XCTAssertEqual(cover?.frame, window.bounds)
    XCTAssertEqual(window.subviews.count, original.count + 1)
    lifecycle.sceneWillEnterForeground?(scene)
    XCTAssertTrue(cover?.superview === window)
    lifecycle.sceneDidBecomeActive?(scene)
    XCTAssertEqual(window.subviews, original)
  }
}
