import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var curtain: UIVisualEffectView?

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    // Permission prompts and Face ID only interrupt interaction. Cover the
    // scene's own window before iOS captures its app switcher snapshot.
    guard let window = self.window, curtain == nil else { return }
    let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    cover.frame = window.bounds
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.94)
    window.addSubview(cover)
    curtain = cover
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    curtain?.removeFromSuperview()
    curtain = nil
  }
}
