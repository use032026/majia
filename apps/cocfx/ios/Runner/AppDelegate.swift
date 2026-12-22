import Flutter
import LocalAuthentication
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let services = DeviceServices()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = services
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    let registry = engineBridge.pluginRegistry
    GeneratedPluginRegistrant.register(with: registry)
    ReportRenderer.register(with: registry.registrar(forPlugin: "CoCFXReports")!.messenger())
    let messenger = registry.registrar(forPlugin: "CoCFXDevice")!.messenger()
    FlutterMethodChannel(name: "cocfx/device", binaryMessenger: messenger)
      .setMethodCallHandler(services.handle)
  }
}

private final class DeviceServices: NSObject, UIDocumentPickerDelegate,
  UNUserNotificationCenterDelegate {
  private var pickerResult: FlutterResult?
  private var authentication: LAContext?
  private var importTarget: URL?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "authenticate":
      guard let reason = call.arguments as? String, !reason.isEmpty,
            authentication == nil else { return result(false) }
      let context = LAContext()
      guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
      else { return result(false) }
      authentication = context
      context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
        DispatchQueue.main.async {
          self.authentication = nil
          result(success)
        }
      }
    case "mask":
      let prefs = call.arguments as? [String: Any]
      SceneDelegate.lockEnabled = prefs?["lock"] as? Bool ?? false
      SceneDelegate.maskEnabled = SceneDelegate.lockEnabled || (prefs?["mask"] as? Bool ?? true)
      SceneDelegate.unlockTitle = prefs?["title"] as? String ?? "Unlock CoCFX"
      result(nil)
    case "exclude":
      guard let path = call.arguments as? String else { return result(false) }
      var directory = URL(fileURLWithPath: path, isDirectory: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try directory.setResourceValues(values)
        result(true)
      } catch {
        result(false)
      }
    case "reminders":
      guard let args = call.arguments as? [String: Any],
            let items = args["items"] as? [[String: Any]] else { return result(false) }
      Task { @MainActor in
        let success = await self.updateReminders(items, ask: args["request"] as? Bool == true)
        result(success)
      }
    case "clearDelivered":
      UNUserNotificationCenter.current().removeAllDeliveredNotifications()
      result(nil)
    case "export", "import":
      // The document picker streams file URLs directly. Backup photos never
      // need to be copied into one large Flutter method-channel message.
      let exporting = call.method == "export"
      let path = call.arguments as? String
      guard pickerResult == nil,
            let host = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
              .first(where: { $0.activationState == .foregroundActive })?
              .keyWindow?.rootViewController,
            host.presentedViewController == nil, !exporting || path != nil else {
        return result(FlutterError(code: "picker", message: nil, details: nil))
      }
      let picker: UIDocumentPickerViewController
      if let path, exporting {
        picker = UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: path)], asCopy: true)
      } else {
        picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
      }
      importTarget = exporting ? nil : path.map { URL(fileURLWithPath: $0) }
      pickerResult = result
      picker.delegate = self
      picker.allowsMultipleSelection = false
      host.present(picker, animated: true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let completion = pickerResult
    pickerResult = nil
    defer { importTarget = nil }
    guard let target = importTarget, let copy = urls.first else {
      completion?(urls.first?.path)
      return
    }
    do {
      // asCopy supplies a private temporary file. Never move the original.
      try FileManager.default.moveItem(at: copy, to: target)
      completion?(target.path)
    } catch {
      completion?(FlutterError(code: "read", message: nil, details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let completion = pickerResult
    pickerResult = nil
    importTarget = nil
    completion?(nil)
  }

  private func updateReminders(_ items: [[String: Any]], ask: Bool) async -> Bool {
    let center = UNUserNotificationCenter.current()
    do {
      if ask { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
      let settings = await center.notificationSettings()
      guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
      else {
        center.removeAllPendingNotificationRequests()
        return items.isEmpty && !ask
      }
      let existing = await center.pendingNotificationRequests()
      let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.identifier, $0) })
      let desired = Set(items.compactMap { $0["id"] as? String })
      let obsolete = existing.map(\.identifier).filter { !desired.contains($0) }
      center.removePendingNotificationRequests(withIdentifiers: obsolete)
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = TimeZone.gmt
      for item in items {
        guard let id = item["id"] as? String,
              let timestamp = item["at"] as? NSNumber,
              let title = item["title"] as? String,
              let body = item["body"] as? String else { continue }
        let date = Date(timeIntervalSince1970: timestamp.doubleValue / 1000)
        guard date > Date() else { continue }
        if let previous = byID[id], previous.content.title == title,
           previous.content.body == body,
           let scheduled = (previous.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
           abs(scheduled.timeIntervalSince(date)) < 1 { continue }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Absolute instants preserve the intended occurrence across DST folds.
        let components = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
      }
      return true
    } catch {
      return false
    }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter,
                              willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .sound])
  }
}
