import Flutter
import ImageIO
import QuickLook
import UIKit

/// Keep all photo reads and pagination off the platform thread. iOS provides
/// its own multilingual fonts, PDF preview, and printing without a download.
final class ReportRenderer: NSObject, QLPreviewControllerDataSource {
    private let channel: FlutterMethodChannel
    private var previewURL: URL?
    private var current: RenderJob?
    private weak var visiblePreview: QLPreviewController?
    private var printing = false


    private init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "cocfx/reports", binaryMessenger: messenger)
    }

    static func register(with messenger: FlutterBinaryMessenger) {
        let renderer = ReportRenderer(messenger: messenger)
        NotificationCenter.default.addObserver(renderer, selector: #selector(hideReport(_:)),
                                               name: UIScene.didEnterBackgroundNotification, object: nil)
        renderer.channel.setMethodCallHandler { call, result in
            renderer.handle(call, result: result)
        }
    }

    // Quick Look is presented above Flutter's lock screen. Dismiss it when
    // protected so a resumed session cannot display the report before unlock.
    @objc private func hideReport(_ notification: Notification) {
        guard SceneDelegate.maskEnabled else { return }
        visiblePreview?.presentingViewController?.dismiss(animated: false)
        visiblePreview = nil
        previewURL = nil
        if printing { UIPrintInteractionController.shared.dismiss(animated: false) }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        if call.method == "cancel" {
            current?.cancel()
            result(nil)
            return
        }
        guard let path = args["path"] as? String else {
            result(FlutterError(code: "missing_file", message: nil, details: nil))
            return
        }
        let url = URL(fileURLWithPath: path)
        switch call.method {
        case "render":
            guard current == nil else {
                result(FlutterError(code: "busy", message: nil, details: nil))
                return
            }
            let job = RenderJob(args: args)
            current = job
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = job.write(to: url) { fraction in
                    DispatchQueue.main.async {
                        if self.current === job {
                            self.channel.invokeMethod("progress", arguments: fraction)
                        }
                    }
                }
                if !ok { try? FileManager.default.removeItem(at: url) }
                DispatchQueue.main.async {
                    self.current = nil
                    result(ok)
                }
            }
        case "preview", "print":
            guard let presenter = topController, FileManager.default.fileExists(atPath: path) else {
                result(false)
                return
            }
            if call.method == "preview" {
                previewURL = url
                let preview = QLPreviewController()
                visiblePreview = preview
                preview.dataSource = self
                presenter.present(preview, animated: true) { result(true) }
            } else {
                let printer = UIPrintInteractionController.shared
                guard UIPrintInteractionController.isPrintingAvailable, UIPrintInteractionController.canPrint(url) else {
                    result(false)
                    return
                }
                printer.printingItem = url
                let rect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 55, width: 1, height: 1)
                printing = true
                let presented = printer.present(from: rect, in: presenter.view, animated: true) { _, _, error in
                    guard self.printing else { return }
                    self.printing = false
                    result(error == nil)
                }
                if !presented, printing {
                    printing = false
                    result(false)
                }
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private var topController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        (previewURL ?? URL(fileURLWithPath: "/")) as NSURL
    }
}

private final class RenderJob {
    private let lock = NSLock()
    private var stopped = false
    private let args: [String: Any]
    private var failed = false
    private let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
    private let green = UIColor(red: 0.02, green: 0.35, blue: 0.28, alpha: 1)
    private var y: CGFloat = 0
    private var page = 0

    init(args: [String: Any]) { self.args = args }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func write(to output: URL, progress: (Double) -> Void) -> Bool {
        guard let stream = args["stream"] as? String, let input = fopen(stream, "r"),
              let count = args["count"] as? Int else { return false }
        defer { fclose(input) }
        var line: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(line) }
        var index = 0
        do {
            try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: output) { context in
                begin(context)
                for item in args["summary"] as? [String] ?? [] {
                    text(item, in: context, bold: true)
                }
                while !cancelled && !failed {
                    let length = getline(&line, &capacity, input)
                    guard length > 0, let pointer = line else { break }
                    autoreleasepool {
                        let data = Data(bytes: pointer, count: length)
                        guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let heading = row["title"] as? String,
                              let lines = row["lines"] as? [String],
                              let photos = row["photos"] as? [String] else {
                            failed = true
                            return
                        }
                        if y > 724 { begin(context) }
                        y += 12
                        text(heading, in: context, bold: true)
                        for item in lines { text(item, in: context) }
                        for file in photos where !cancelled && !failed {
                            autoreleasepool { drawPhoto(file, in: context) }
                        }
                    }
                    index += 1
                    if index % max(1, count / 100) == 0 { progress(Double(index) / Double(max(count, 1))) }
                }
            }
            return !failed && !cancelled && count == index
        } catch { return false }
    }

    private func begin(_ context: UIGraphicsPDFRendererContext) {
        context.beginPage()
        page += 1
        green.setFill()
        context.fill(CGRect(x: 38, y: 31, width: 519, height: 3))
        let label: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: green]
        ((args["title"] as? String ?? "") as NSString).draw(at: CGPoint(x: 38, y: 44), withAttributes: label)
        ("\(page)" as NSString).draw(at: CGPoint(x: 520, y: 44), withAttributes: label)
        ((args["notice"] as? String ?? "") as NSString).draw(
            in: CGRect(x: 38, y: 792, width: 519, height: 32),
            withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray])
        y = 72
    }

    /// Typeset user-supplied text line by line, including unusually long notes.
    /// Separating the fragments before page breaks prevents text loss.
    private func text(_ value: String, in context: UIGraphicsPDFRendererContext, bold: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        let font = UIFont.systemFont(ofSize: bold ? 13 : 10, weight: bold ? .semibold : .regular)
        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: bold ? green : UIColor.black, .font: font, .paragraphStyle: style]
        let storage = NSTextStorage(string: value, attributes: attributes)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 519, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, used, _, range, stop in
            if self.cancelled { stop.pointee = true; return }
            if self.y + used.height > 778 { self.begin(context) }
            layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: 38, y: self.y - used.minY))
            self.y += used.height + 2
        }
        y += bold ? 6 : 2
    }

    private func drawPhoto(_ file: String, in context: UIGraphicsPDFRendererContext) {
        guard !file.isEmpty, file == (file as NSString).lastPathComponent,
              let directory = args["photoDir"] as? String,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: directory).appendingPathComponent(file) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 950,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { failed = true; return }
        let scale = min(519 / CGFloat(image.width), 210 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        if y + size.height + 8 > 778 { begin(context) }
        UIImage(cgImage: image).draw(in: CGRect(origin: CGPoint(x: 38, y: y + 4), size: size))
        y += size.height + 8
    }
}
