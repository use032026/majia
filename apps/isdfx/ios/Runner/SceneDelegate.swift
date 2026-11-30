import Flutter
import UIKit

@objc class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    guard let window else { return }

    if let background = UIColor(named: "LaunchBackground") {
      window.backgroundColor = background
      window.rootViewController?.viewIfLoaded?.backgroundColor = background
    }
  }
}
