import UIKit

/// Saving into the App Group is the extension's only job. The host remains in control.
final class ShareViewController: UIViewController {
    private let heading = UILabel()
    private let detail = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let done = UIButton(type: .system)
    private var started = false
    private var received = false
    private let chinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true

    private func text(_ zh: String, _ en: String) -> String { chinese ? zh : en }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 360, height: 320)
        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [spinner, heading, detail, done])
        stack.axis = .vertical
        stack.spacing = 20
        for label in [heading, detail] {
            label.textAlignment = .center
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.accessibilityTraits.insert(.header)
        heading.text = text("正在接收", "Receiving item")
        detail.font = .preferredFont(forTextStyle: .body)
        detail.textColor = .secondaryLabel
        detail.text = text("正在复制到 VTRFX，请稍候。", "Copying to VTRFX. Keep this sheet open.")
        spinner.startAnimating()
        done.configuration = .filled()
        done.tintColor = UIColor(red: 0, green: 0.41, blue: 0.37, alpha: 1)
        done.addTarget(self, action: #selector(finish), for: .touchUpInside)
        done.isHidden = true

        view.addSubview(scroll)
        scroll.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        guard providers.count == 1, let provider = providers.first else {
            return display(.failure(IncomingMedia.Issue.unsupported))
        }
        IncomingMedia.receive(provider, shared: true) { [weak self] result in
            DispatchQueue.main.async { self?.display(result) }
        }
    }

    private func display(_ result: Result<IncomingMedia.Entry, Error>) {
        spinner.stopAnimating()
        switch result {
        case .success(let item):
            received = true
            heading.text = text("已接收", "Item received")
            let name = item["name"] ?? ""
            detail.text = name + "\n" + text("打开 VTRFX，选择转换方式。", "Open VTRFX to choose how to convert it.")
        case .failure(let error):
            heading.text = text("未能接收", "Couldn’t receive this item")
            switch IncomingMedia.Issue.map(error) {
            case .unsupported:
                detail.text = text("每次请分享一个视频、M3U8 文件或 HTTPS 点播清单直链。",
                                   "Share one video, M3U8 file, or direct HTTPS playlist link at a time.")
            case .group:
                detail.text = text("共享容器不可用，请在 VTRFX 中直接导入。",
                                   "Shared storage is unavailable. Import directly in VTRFX.")
            case .storage:
                detail.text = text("空间不足，请腾出空间后重试。", "Free up storage and try again.")
            default:
                detail.text = text("请检查文件是否可用，或在 VTRFX 中直接导入。",
                                   "Check the file or import directly in VTRFX.")
            }
        }
        done.setTitle(text("完成", "Done"), for: .normal)
        done.isHidden = false
        UIAccessibility.post(notification: .layoutChanged, argument: heading)
    }

    @objc private func finish() {
        done.isEnabled = false
        if received {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }
}
