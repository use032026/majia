
// Simulator-only test host. The build script prepends the unmodified app
// PlaylistBackgroundTime class to this file so the two cannot drift.
@main
final class CheckDelegate: UIResponder, UIApplicationDelegate {
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                   options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
    configuration.delegateClass = CheckScene.self
    return configuration
  }
}

@MainActor
final class CheckScene: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  private let background = PlaylistBackgroundTime()
  private var running = false
  private var rounds = 0
  private let log = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("record.txt")

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    guard let ui = scene as? UIWindowScene else { return }
    window = UIWindow(windowScene: ui)
    let vc = UIViewController()
    vc.view.backgroundColor = .systemBackground
    window?.rootViewController = vc
    window?.makeKeyAndVisible()
    try? "".write(to: log, atomically: true, encoding: .utf8)
    record("host loaded")
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    record("scene active")
    guard !running else { return }
    running = true
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      await test(duration: 2)
      try? await Task.sleep(nanoseconds: 750_000_000)
      await test(duration: ProcessInfo.processInfo.arguments.contains("--expire") ? 120 : 12)
      record("host finished")
    }
  }

  func sceneDidEnterBackground(_ scene: UIScene) { record("scene entered background") }

  private func test(duration: Int) async {
    rounds += 1
    let n = rounds
    var expired = false
    let accepted = background.start {
      expired = true
      self.record("expired round \(n)")
    }
    record("round \(n) accepted=\(accepted) \(background.testStatus)")
    guard accepted else { return }
    let duplicate = background.start {}
    record("duplicate=\(duplicate)")
    for index in 1...duration {
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      if expired { return }
      background.update(Double(index)/Double(duration))
      record("tick \(index)/\(duration) appInBackground=\(UIApplication.shared.applicationState == .background) \(background.testStatus)")
    }
    background.finish(success: true)
    record("round \(n) finished \(background.testStatus)")
  }

  private func record(_ text: String) {
    let line = String(format: "%.2f", Date().timeIntervalSince1970) + " " + text + "\n"
    let file = try? FileHandle(forWritingTo: log)
    _ = try? file?.seekToEnd()
    try? file?.write(contentsOf: Data(line.utf8))
    try? file?.close()
  }
}

private extension PlaylistBackgroundTime {
  var testStatus: String {
    "registered=\(registered) submitted=\(submitted) activity=\(continued != nil) short=\(shortTask != .invalid) progress=\(completed)"
  }
}
