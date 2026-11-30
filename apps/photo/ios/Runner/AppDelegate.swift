import Flutter
import Photos
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var privacyPolicyChannel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JufuPrivacyPolicy") {
      let channel = FlutterMethodChannel(
        name: "jufu/privacy_policy",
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
          url.scheme == "https", url.host == "lunelleglobal.com", url.path == "/privacy.html",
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
    let photosChannel = FlutterMethodChannel(
      name: "jufu/photos",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    photosChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveImage",
            let arguments = call.arguments as? [String: Any],
            let typedData = arguments["bytes"] as? FlutterStandardTypedData else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.saveToPhotoLibrary(typedData.data, result: result)
    }
  }

  private func saveToPhotoLibrary(_ data: Data, result: @escaping FlutterResult) {
    guard let image = UIImage(data: data) else {
      result(FlutterError(code: "invalid_image", message: "The generated image could not be read.", details: nil))
      return
    }
    let save: () -> Void = {
      PHPhotoLibrary.shared().performChanges({
        PHAssetChangeRequest.creationRequestForAsset(from: image)
      }) { success, error in
        DispatchQueue.main.async {
          success ? result(true) : result(FlutterError(code: "save_failed", message: error?.localizedDescription ?? "Could not save the photo.", details: nil))
        }
      }
    }
    if #available(iOS 14, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        guard status == .authorized || status == .limited else {
          result(FlutterError(code: "photo_permission_denied", message: "Photo Library access is required to save the edited image.", details: nil))
          return
        }
        save()
      }
    } else {
      PHPhotoLibrary.requestAuthorization { status in
        guard status == .authorized else {
          result(FlutterError(code: "photo_permission_denied", message: "Photo Library access is required to save the edited image.", details: nil))
          return
        }
        save()
      }
    }
  }
}
