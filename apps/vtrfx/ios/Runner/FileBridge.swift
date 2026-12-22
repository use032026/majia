import AVKit
import Flutter
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Serializes UIKit presentations. File-provider copies and inbox handoff stay off the UI thread.
@MainActor
final class FileBridge: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate,
                        UIAdaptivePresentationControllerDelegate {
    private let queue = DispatchQueue(label: "com.vtrfx.lite.incoming", qos: .userInitiated)
    private var pending: (method: String, source: URL?, result: FlutterResult)?
    private var folderAccess: URL?
    private weak var picker: UIViewController?

    private var presenter: UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .compactMap { $0.keyWindow?.rootViewController }
            .first
    }

    private func finish(_ value: Any?) {
        let reply = pending?.result
        pending = nil
        picker = nil
        reply?(value)
    }

    private func fail(_ code: String) {
        finish(FlutterError(code: code, message: "File operation failed (\(code)).", details: nil))
    }

    private func deliver<T>(_ received: Result<T, Error>) {
        switch received {
        case .success(let item): finish(item)
        case .failure(let error): fail(IncomingMedia.Issue.map(error).rawValue)
        }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "releaseFolder" {
            folderAccess?.stopAccessingSecurityScopedResource()
            folderAccess = nil
            result(true)
            return
        }
        guard pending == nil else {
            result(FlutterError(code: "busy", message: "A file operation is in progress.", details: nil))
            return
        }
        let path = (call.arguments as? [String: Any])?["path"] as? String
        let url = path.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        pending = (call.method, url, result)

        if call.method == "acknowledge", let id = call.arguments as? String {
            queue.async {
                let answer = Result { try IncomingMedia.acknowledge(id); return true }
                DispatchQueue.main.async { self.deliver(answer) }
            }
            return
        }
        if call.method == "inbox" {
            queue.async {
                let received = Result { try IncomingMedia.take() }
                DispatchQueue.main.async { self.deliver(received) }
            }
            return
        }
        guard let presenter, presenter.presentedViewController == nil,
              presenter.viewIfLoaded?.window != nil else { return fail("unavailable") }

        switch call.method {
        case "pickVideo", "pickBatch":
            var config = PHPickerConfiguration()
            let batch = call.method == "pickBatch"
            config.selectionLimit = batch ? 20 : 1
            if batch { config.selection = .ordered }
            config.filter = .videos
            config.preferredAssetRepresentationMode = .current
            let photos = PHPickerViewController(configuration: config)
            photos.delegate = self
            presentPicker(photos, on: presenter)
        case "pickFile":
            let files = UIDocumentPickerViewController(
                forOpeningContentTypes: [.movie, IncomingMedia.playlistType, .m3uPlaylist], asCopy: false)
            files.delegate = self
            presentPicker(files, on: presenter)
        case "pickFolder":
            guard let url, url.pathExtension.lowercased() == "m3u8" else { return fail("invalid") }
            let folder = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            folder.delegate = self
            presentPicker(folder, on: presenter)
        case "saveFile", "savePhoto", "share", "play":
            guard let url, FileManager.default.isReadableFile(atPath: url.path) else { return fail("read") }
            switch call.method {
            case "saveFile":
                let export = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                export.delegate = self
                presentPicker(export, on: presenter)
            case "savePhoto":
                addToPhotos(url)
            case "share":
                let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let popover = share.popoverPresentationController {
                    popover.sourceView = presenter.view
                    popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY,
                                                width: 1, height: 1)
                    popover.permittedArrowDirections = []
                }
                share.completionWithItemsHandler = { _, completed, _, error in
                    DispatchQueue.main.async {
                        if error != nil { self.fail("share") }
                        else { self.finish(completed) }
                    }
                }
                presenter.present(share, animated: true)
            default:
                let screen = VideoPreview(url: url) { [weak self] success in
                    if success { self?.finish(true) }
                    else { self?.fail("play") }
                }
                presenter.present(screen, animated: true)
            }
        default:
            finish(FlutterMethodNotImplemented)
        }
    }

    private func presentPicker(_ controller: UIViewController, on presenter: UIViewController) {
        picker = controller
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    private func cancelPicker() {
        if pending?.method == "saveFile" { finish(false) } else { finish(nil) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === picker { cancelPicker() }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard picker === self.picker else { return }
        self.picker = nil
        picker.dismiss(animated: true) {
            if self.pending?.method == "pickBatch" {
                self.receiveBatch(results[...], imported: [])
                return
            }
            guard let provider = results.first?.itemProvider else { return self.finish(nil) }
            IncomingMedia.receive(provider, shared: false) { received in
                DispatchQueue.main.async { self.deliver(received) }
            }
        }
    }

    // Read in the user's selection order. Stage just one provider file at a time to
    // avoid materializing every iCloud asset concurrently.
    private func receiveBatch(_ remaining: ArraySlice<PHPickerResult>, imported: [IncomingMedia.Entry]) {
        guard let next = remaining.first else { return finish(imported) }
        IncomingMedia.receive(next.itemProvider, shared: false) { received in
            DispatchQueue.main.async {
                switch received {
                case .success(let item):
                    self.receiveBatch(remaining.dropFirst(), imported: imported + [item])
                case .failure(let error):
                    self.queue.async {
                        IncomingMedia.discardIncompleteBatch(imported)
                        DispatchQueue.main.async { self.fail(IncomingMedia.Issue.map(error).rawValue) }
                    }
                }
            }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard controller === picker else { return }
        cancelPicker()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker else { return }
        picker = nil
        guard let file = urls.first else { return cancelPicker() }
        if pending?.method == "saveFile" { return finish(true) }
        if pending?.method == "pickFolder", let original = pending?.source {
            return openFolder(file, original: original)
        }
        queue.async {
            let received = Result {
                let scope = file.startAccessingSecurityScopedResource()
                defer { if scope { file.stopAccessingSecurityScopedResource() } }
                var error: NSError?
                var copied: Result<IncomingMedia.Entry, Error>?
                NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { local in
                    copied = Result { try IncomingMedia.copy(local, shared: false, suggested: file.lastPathComponent) }
                }
                guard let copied else { throw error ?? IncomingMedia.Issue.read }
                return try copied.get()
            }
            DispatchQueue.main.async { self.deliver(received) }
        }
    }

    /// The returned path is read-only. It belongs to the user, never to Ferry's temporary storage.
    private func openFolder(_ folder: URL, original: URL) {
        let access = folder.startAccessingSecurityScopedResource()
        queue.async {
            let candidate = folder.appendingPathComponent(original.lastPathComponent)
            let resolved = candidate.resolvingSymlinksInPath()
            let exists = resolved.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path &&
                (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true &&
                FileManager.default.contentsEqual(atPath: original.path, andPath: candidate.path)
            DispatchQueue.main.async {
                guard exists else {
                    if access { folder.stopAccessingSecurityScopedResource() }
                    return self.fail("folder")
                }
                self.folderAccess?.stopAccessingSecurityScopedResource()
                self.folderAccess = access ? folder : nil
                self.finish(candidate.path)
            }
        }
    }

    private func addToPhotos(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.fail("photoDenied") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: url, options: nil)
            }) { success, error in
                DispatchQueue.main.async {
                    if success { self.finish(true) }
                    else if let error, IncomingMedia.Issue.map(error) == .storage { self.fail("storage") }
                    else { self.fail("save") }
                }
            }
        }
    }
}

/// Use AVKit's playback controls and keep the Flutter call pending until dismissal.
private final class VideoPreview: UIViewController {
    private let playback = AVPlayerViewController()
    private let player: AVPlayer
    private let reply: (Bool) -> Void
    private var observation: NSKeyValueObservation?
    private var finished = false

    init(url: URL, reply: @escaping (Bool) -> Void) {
        self.player = AVPlayer(url: url)
        self.reply = reply
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        playback.player = player
        playback.allowsPictureInPicturePlayback = false
        addChild(playback)
        view.addSubview(playback.view)
        playback.didMove(toParent: self)
        playback.view.translatesAutoresizingMaskIntoConstraints = false
        let done = UIButton(type: .close)
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        done.overrideUserInterfaceStyle = .dark
        done.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(done)
        NSLayoutConstraint.activate([
            done.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            done.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            playback.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            playback.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playback.view.topAnchor.constraint(equalTo: done.bottomAnchor),
            playback.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard observation == nil else { return }
        observation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            if item.status == .failed { DispatchQueue.main.async { self?.complete(false) } }
        }
        player.play()
    }

    @objc private func close() { complete(true) }

    private func complete(_ success: Bool) {
        guard !finished else { return }
        finished = true
        observation = nil
        player.pause()
        dismiss(animated: true) { self.reply(success) }
    }
}
