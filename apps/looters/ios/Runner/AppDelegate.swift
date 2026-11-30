import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var privacyPolicyChannel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaceJarPrivacyPolicy") {
      let channel = FlutterMethodChannel(
        name: "pace_jar/privacy_policy",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "openPrivacyPolicy" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard
          let arguments = call.arguments as? [String: Any],
          let address = arguments["url"] as? String,
          let url = URL(string: address),
          url.scheme == "https", let host = url.host, !host.isEmpty,
          let chinese = arguments["chinese"] as? Bool,
          let presenter = registrar.viewController,
          presenter.presentedViewController == nil
        else {
          result(false)
          return
        }
        let policy = PrivacyPolicyViewController(url: url, chinese: chinese)
        let navigation = UINavigationController(rootViewController: policy)
        navigation.modalPresentationStyle = .fullScreen
        presenter.present(navigation, animated: true) { result(true) }
      }
      privacyPolicyChannel = channel
    }
  }
}
