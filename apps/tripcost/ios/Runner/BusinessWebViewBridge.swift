import Flutter
import WebKit
import webview_flutter_wkwebview

@MainActor
final class BusinessWebViewBridge {
  private static let channelName = "s86/business_webview"

  private let registry: FlutterPluginRegistry
  private let messenger: FlutterBinaryMessenger
  private var handlers: [Int64: BusinessWebViewMessageHandler] = [:]

  init(registry: FlutterPluginRegistry, messenger: FlutterBinaryMessenger) {
    self.registry = registry
    self.messenger = messenger
    FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else {
          result(FlutterMethodNotImplemented)
          return
        }
        self.handle(call, result: result)
      }
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "attach":
      guard let arguments = call.arguments as? [String: Any],
            let identifier = arguments["id"] as? Int64,
            let rawOrigin = arguments["origin"] as? String,
            let url = URL(string: rawOrigin),
            let origin = BusinessWebOrigin(url: url),
            (url.path.isEmpty || url.path == "/"),
            url.query == nil, url.fragment == nil,
            let source = arguments["script"] as? String,
            !source.isEmpty,
            let webView = FWFWebViewFlutterWKWebViewExternalAPI.webView(
              forIdentifier: identifier, withPluginRegistry: registry
            )
      else {
        result(false)
        return
      }
      if let existing = handlers[identifier] {
        if existing.webView != nil {
          result(existing.webView === webView && existing.origin == origin && existing.script.source == source)
          return
        }
        handlers.removeValue(forKey: identifier)
      }
      let channel = FlutterMethodChannel(
        name: "\(Self.channelName)/\(identifier)",
        binaryMessenger: messenger
      )
      handlers[identifier] = BusinessWebViewMessageHandler(
        webView: webView, origin: origin, source: source, channel: channel
      )
      result(true)
    case "detach":
      if let arguments = call.arguments as? [String: Any],
         let identifier = arguments["id"] as? Int64 {
        handlers.removeValue(forKey: identifier)?.detach()
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

private final class BusinessWebViewMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
  private static let name = "S86BusinessBridge"

  private(set) weak var webView: WKWebView?
  let origin: BusinessWebOrigin
  let script: WKUserScript
  private let channel: FlutterMethodChannel
  private var active = true

  init(webView: WKWebView, origin: BusinessWebOrigin, source: String, channel: FlutterMethodChannel) {
    self.webView = webView
    self.origin = origin
    self.channel = channel
    script = WKUserScript(
      source: source,
      injectionTime: .atDocumentStart,
      forMainFrameOnly: true
    )
    super.init()
    let content = webView.configuration.userContentController
    content.addScriptMessageHandler(self, contentWorld: .page, name: Self.name)
    content.addUserScript(script)
  }

  func detach() {
    active = false
    guard let content = webView?.configuration.userContentController else { return }
    content.removeScriptMessageHandler(forName: Self.name, contentWorld: .page)
    // WebKit has no per-script removal. Preserve the Flutter plugin's scripts.
    let scripts = content.userScripts
    let remaining = scripts.filter { $0.source != script.source }
    if remaining.count != scripts.count {
      content.removeAllUserScripts()
      remaining.forEach { content.addUserScript($0) }
    }
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage,
    replyHandler: @escaping (Any?, String?) -> Void
  ) {
    guard active,
          let webView,
          message.webView === webView,
          message.frameInfo.isMainFrame,
          BusinessWebOrigin(securityOrigin: message.frameInfo.securityOrigin) == origin,
          let documentURL = message.frameInfo.request.url,
          BusinessWebOrigin(url: documentURL) == origin,
          let currentURL = webView.url,
          BusinessWebOrigin(url: currentURL) == origin,
          let envelope = message.body as? String
    else {
      replyHandler(nil, nil)
      return
    }
    channel.invokeMethod("message", arguments: [
      "origin": origin.value,
      "documentUrl": documentURL.absoluteString,
      "webViewUrl": currentURL.absoluteString,
      "envelope": envelope,
      "packageName": Bundle.main.bundleIdentifier ?? ""
    ]) { [weak self, weak webView] reply in
      guard let self, self.active, webView?.url == currentURL else {
        replyHandler(nil, nil)
        return
      }
      replyHandler(reply as? String, nil)
    }
  }
}

private struct BusinessWebOrigin: Equatable {
  private let host: String
  private let port: Int

  init?(url: URL) {
    guard url.user == nil, url.password == nil else { return nil }
    self.init(scheme: url.scheme, host: url.host, port: url.port ?? 443)
  }

  @MainActor
  init?(securityOrigin: WKSecurityOrigin) {
    self.init(
      scheme: securityOrigin.protocol,
      host: securityOrigin.host,
      port: securityOrigin.port == 0 ? 443 : securityOrigin.port
    )
  }

  private init?(scheme: String?, host: String?, port: Int) {
    guard scheme?.lowercased() == "https",
          let host, !host.isEmpty,
          (1...65_535).contains(port)
    else { return nil }
    self.host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    self.port = port
  }

  var value: String {
    let authority = host.contains(":") ? "[\(host)]" : host
    return "https://\(authority)\(port == 443 ? "" : ":\(port)")"
  }
}
