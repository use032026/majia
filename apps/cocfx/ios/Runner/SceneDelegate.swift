import Flutter
import LocalAuthentication
import UIKit

/// A separate window covers presented native controllers as well as Flutter.
class SceneDelegate: FlutterSceneDelegate {
  static var maskEnabled = true
  static var lockEnabled = false
  static var unlockTitle = "Unlock CoCFX"
  private var cover: UIWindow?
  private var locked = false
  private var authentication: LAContext?
  private var button: UIButton?

  override init() {
    super.init()
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(coverWindow), name: UIScene.willDeactivateNotification, object: nil)
    center.addObserver(self, selector: #selector(background), name: UIScene.didEnterBackgroundNotification, object: nil)
    center.addObserver(self, selector: #selector(activate), name: UIScene.didActivateNotification, object: nil)
  }

  @objc private func coverWindow(_ notification: Notification) {
    guard Self.maskEnabled, cover == nil, let scene = notification.object as? UIWindowScene,
          scene === window?.windowScene else { return }
    window?.endEditing(true)
    let shield = UIWindow(windowScene: scene)
    shield.windowLevel = .alert + 1
    let controller = UIViewController()
    controller.view.backgroundColor = UIColor(red: 0.03, green: 0.23, blue: 0.19, alpha: 1)
    controller.view.accessibilityViewIsModal = true
    let control = UIButton(type: .system)
    control.translatesAutoresizingMaskIntoConstraints = false
    control.setTitle("CoCFX", for: .normal)
    control.setTitleColor(UIColor(red: 0.75, green: 0.96, blue: 0.76, alpha: 1), for: .normal)
    control.titleLabel?.font = .preferredFont(forTextStyle: .title2)
    control.addTarget(self, action: #selector(unlock), for: .touchUpInside)
    controller.view.addSubview(control)
    NSLayoutConstraint.activate([
      control.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
      control.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
      control.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
    ])
    button = control
    shield.rootViewController = controller
    shield.isHidden = false
    cover = shield
  }

  @objc private func background(_ note: Notification) {
    guard note.object as? UIScene === window?.windowScene, Self.lockEnabled else { return }
    coverWindow(note)
    authentication?.invalidate()
    authentication = nil
    locked = true
    window?.accessibilityElementsHidden = true
    button?.setTitle(Self.unlockTitle, for: .normal)
  }

  @objc private func activate(_ note: Notification) {
    guard note.object as? UIScene === window?.windowScene else { return }
    if !locked { uncover() }
  }

  @objc private func unlock() {
    guard locked, authentication == nil else { return }
    let context = LAContext()
    authentication = context
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: Self.unlockTitle) { [weak self] success, _ in
      DispatchQueue.main.async {
        guard let self, self.authentication === context else { return }
        self.authentication = nil
        if success {
          self.locked = false
          if self.window?.windowScene?.activationState == .foregroundActive { self.uncover() }
        }
      }
    }
  }

  private func uncover() {
    window?.accessibilityElementsHidden = false
    cover?.isHidden = true
    cover = nil
    button = nil
  }
}
