import BackgroundTasks
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let files = FileBridge()
  private let engine = VideoEngine()
  private var work: Task<Void, Never>?
  private var channel: FlutterMethodChannel?
  private let background = PlaylistBackgroundTime()

  func didInitializeImplicitFlutterEngine(_ bridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: bridge.pluginRegistry)
    let api = FlutterMethodChannel(name: "frame_ferry/media",
                                   binaryMessenger: bridge.applicationRegistrar.messenger())
    channel = api
    api.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "root":
      do {
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask, appropriateFor: nil, create: true)
        for name in ["Ferry", "Outputs"] {
          var url = root.appendingPathComponent(name, isDirectory: true)
          try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try url.setResourceValues(values)
        }
        result(root.path)
      } catch { result(FlutterError(code: "storage", message: nil, details: nil)) }
    case "backgroundStart":
      result(background.start { [weak self] in
        self?.channel?.invokeMethod("backgroundExpired", arguments:nil)
      })
    case "backgroundProgress":
      background.update((call.arguments as? NSNumber)?.doubleValue ?? 0)
      result(true)
    case "backgroundEnd":
      background.finish(success: call.arguments as? Bool)
      result(true)
    case "cancel": work?.cancel(); result(nil)
    case "inspect", "convert":
      guard work == nil else { result(FlutterError(code: "busy",message:nil,details:nil)); return }
      guard let args = call.arguments as? [String:Any], let path = args["path"] as? String else {
        result(FlutterError(code: "invalid",message:nil,details:nil)); return
      }
      let input = URL(fileURLWithPath:path)
      let track = args["audioIndex"] as? Int ?? 0
      work = Task { @MainActor [weak self] in
        guard let self = self else { return }
        defer { self.work = nil }
        do {
          if call.method == "convert" {
            guard let out = args["output"] as? String, let mode = args["mode"] as? String else {
              result(FlutterError(code: "invalid",message:nil,details:nil)); return
            }
            let info = try await self.engine.convert(input:input, output:URL(fileURLWithPath:out),
                                                      mode:mode, audioIndex:track,
                                                      videoBitrate:args["videoBitrate"] as? Int,
                                                      toneMap:args["toneMap"] as? Bool ?? false) { [weak self] percent in
              DispatchQueue.main.async { self?.channel?.invokeMethod("progress", arguments:percent) }
            }
            result(info)
          } else {
            result(try await self.engine.inspect(input, audioIndex:track))
          }
        } catch is CancellationError {
          result(FlutterError(code:"cancelled",message:nil,details:nil))
        } catch {
          let e = error as NSError
          result(FlutterError(code:"video_\(e.code)",message:e.localizedDescription,details:nil))
        }
      }
    default: files.handle(call,result:result)
    }
  }
}

/// The Flutter coordinator owns the transfer, cache and resume policy. This class
/// only requests execution time for one explicit user action. The system may
/// revoke it at any time, including when the user stops the Live Activity.
@MainActor
private final class PlaylistBackgroundTime {
  private var expiration: (() -> Void)?
  private var shortTask = UIBackgroundTaskIdentifier.invalid
  private let identifier = (Bundle.main.bundleIdentifier ?? "") + ".playlist"
  private var registered = false
  private var submitted = false
  private var continued: BGTask?
  private var completed: Int64 = 0
  private var generation = UUID()

  func start(onExpiration: @escaping () -> Void) -> Bool {
    guard expiration == nil, UIApplication.shared.applicationState == .active else { return false }
    let token = UUID()
    generation = token
    expiration = onExpiration
    completed = 0
    if #available(iOS 26.0, *), requestContinuedProcessing() { return true }
    shortTask = UIApplication.shared.beginBackgroundTask(withName: "VTRFX playlist") { [weak self] in
      self?.expire(token)
    }
    if shortTask == .invalid { expiration = nil }
    return shortTask != .invalid
  }

  @available(iOS 26.0, *)
  private func requestContinuedProcessing() -> Bool {
    let scheduler = BGTaskScheduler.shared
    if !registered {
      registered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
        guard let self, self.submitted, self.expiration != nil, self.continued == nil,
              let activity = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self.continued = activity
        let token = self.generation
        activity.expirationHandler = { [weak self] in
          DispatchQueue.main.async { self?.expire(token) }
        }
        activity.progress.totalUnitCount = 1000
        activity.progress.completedUnitCount = self.completed
      }
    }
    guard registered else { return false }
    let chinese = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
    let request = BGContinuedProcessingTaskRequest(
      identifier: identifier, title: chinese ? "VTRFX · 合并点播" : "VTRFX · Merge playlist",
      subtitle: chinese ? "正在获取分片并生成 MP4" : "Fetching segments and creating an MP4")
    // Never enqueue a delayed job after the foreground operation has finished.
    request.strategy = .fail
    do {
      submitted = true
      try scheduler.submit(request)
      return true
    } catch {
      submitted = false
      return false
    }
  }

  func update(_ value: Double) {
    guard expiration != nil, value.isFinite else { return }
    completed = max(completed, Int64((max(0, min(value, 1)) * 1000).rounded()))
    if #available(iOS 26.0, *), let activity = continued as? BGContinuedProcessingTask {
      activity.progress.completedUnitCount = completed
    }
  }

  private func expire(_ token: UUID) {
    guard generation == token, let onExpiration = expiration else { return }
    onExpiration()
    finish(success: false)
  }

  func finish(success: Bool?) {
    let done = success ?? (completed == 1000)
    if done { update(1) }
    expiration = nil
    generation = UUID()
    if shortTask != .invalid {
      UIApplication.shared.endBackgroundTask(shortTask)
      shortTask = .invalid
    }
    if let task = continued {
      task.expirationHandler = nil
      task.setTaskCompleted(success: done)
      continued = nil
    } else if submitted {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    submitted = false
  }
}
