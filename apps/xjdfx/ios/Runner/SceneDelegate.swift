import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var curtain: UIVisualEffectView?

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    guard let window = (scene as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }),
          curtain == nil else { return }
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
