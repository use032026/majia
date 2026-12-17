import Flutter
import UIKit
import LocalAuthentication
import UserNotifications
import SQLite3

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Resolve the system SQLite library for Dart FFI even with dead stripping.
    guard sqlite3_libversion_number() > 0 else { return false }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RepairDevice")!
    let channel = FlutterMethodChannel(name: "xjdfx/device", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let center = UNUserNotificationCenter.current()
      func finish(_ value: Bool) {
        DispatchQueue.main.async { result(value) }
      }
      switch call.method {
      case "unlock":
        let auth = LAContext()
        guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
          result(false)
          return
        }
        auth.evaluatePolicy(.deviceOwnerAuthentication,
          localizedReason: args["reason"] as? String ?? "XJDFX") { ok, _ in finish(ok) }
      case "authorize":
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in finish(ok) }
      case "clear":
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        result(true)
      case "remind":
        guard let id = args["id"] as? String else { result(false); return }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        guard let stamp = args["time"] as? Double, stamp > Date().timeIntervalSince1970 else {
          result(true)
          return
        }
        let content = UNMutableNotificationContent()
        content.title = "XJDFX"
        content.body = args["body"] as? String ?? ""
        content.sound = .default
        let date = Date(timeIntervalSince1970: stamp)
        let parts = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute,.second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        center.requestAuthorization(options: [.alert,.sound]) { ok, _ in
          guard ok else { finish(false); return }
          center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) {
            error in finish(error == nil)
          }
        }
      case "excludeFromBackup":
        guard let path = args["path"] as? String else { result(false); return }
        var url = URL(fileURLWithPath: path)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        do { try url.setResourceValues(options); result(true) } catch { result(false) }
      case "openPrivacyPolicy":
        guard let link = args["url"] as? String,
              link == "https://xdjfx1.com/privacy.html?lang=zh" ||
              link == "https://xdjfx1.com/privacy.html?lang=en",
              let url = URL(string: link) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: finish)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}
