import Foundation
import UniformTypeIdentifiers

/// Both processes use the same rules for the single input they exchange.
/// A hidden staging directory becomes visible to Runner only after the copy succeeds.
enum IncomingMedia {
    enum Issue: String, Error {
        case unsupported, read, storage, group, folder

        static func map(_ error: Error) -> Issue {
            if let known = error as? Issue { return known }
            var cause: NSError? = error as NSError
            for _ in 0..<5 {
                guard let e = cause else { break }
                if (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError) ||
                    (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC)) { return .storage }
                cause = e.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            return .read
        }
    }

    typealias Entry = [String: String]
    typealias Completion = (Result<Entry, Error>) -> Void
    static let playlistType = UTType(filenameExtension: "m3u8") ?? .m3uPlaylist
    private static let mediaTypes: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    private static let fm = FileManager.default
    private static let linkFile = "shared-link.txt"

    private static func directory(shared: Bool) throws -> URL {
        var root: URL
        if shared {
            guard let group = fm.containerURL(
                forSecurityApplicationGroupIdentifier: "group.com.vtrfx.lite"
            ) else { throw Issue.group }
            root = group.appendingPathComponent("Inbox", isDirectory: true)
        } else {
            let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            root = support.appendingPathComponent("Ferry", isDirectory: true)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        return root
    }

    /// Never reuse a provider's path, and never write next to the user's file.
    private static func stage(name: String, shared: Bool, write: (URL) throws -> Void) throws -> URL {
        let root = try directory(shared: shared)
        let id = UUID().uuidString
        let pending = root.appendingPathComponent("." + id, isDirectory: true)
        let ready = root.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: pending, withIntermediateDirectories: false)
        do {
            let dest = pending.appendingPathComponent("receiving.partial")
            try write(dest)
            try fm.moveItem(at: dest, to: pending.appendingPathComponent(name))
            try fm.moveItem(at: pending, to: ready)
            return ready.appendingPathComponent(name)
        } catch {
            try? fm.removeItem(at: pending)
            throw error
        }
    }

    static func copy(_ source: URL, shared: Bool, suggested: String? = nil, type: UTType? = nil) throws -> Entry {
        guard source.isFileURL else { throw Issue.unsupported }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              (values.fileSize ?? 0) > 0 else { throw Issue.read }
        var name = source.lastPathComponent
        if let suggested, !suggested.contains("/"), !suggested.contains("\\"),
           !suggested.contains("\0"), !suggested.hasPrefix("."), suggested.utf8.count <= 255,
           mediaTypes.contains((suggested as NSString).pathExtension.lowercased()) {
            name = suggested
        }
        if !mediaTypes.contains((name as NSString).pathExtension.lowercased()) {
            if type?.conforms(to: .movie) == true {
                name = type?.conforms(to: .quickTimeMovie) == true ? "Video.mov" : "Video.mp4"
            } else if type == playlistType {
                name = "Playlist.m3u8"
            } else {
                throw Issue.unsupported
            }
        }
        let saved = try stage(name: name, shared: shared) { try fm.copyItem(at: source, to: $0) }
        return ["name": name, "path": saved.path]
    }

    /// Only roll back private UUID copies made by stage() for the unfinished selection.
    static func discardIncompleteBatch(_ imported: [Entry]) {
        guard let root = try? directory(shared: false).standardizedFileURL else { return }
        for item in imported {
            guard let path = item["path"] else { continue }
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
            guard dir.deletingLastPathComponent().path == root.path,
                  UUID(uuidString: dir.lastPathComponent) != nil else { continue }
            try? fm.removeItem(at: dir)
        }
    }

    private static func playlistURL(_ string: String) throws -> Entry {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 8192, text.lowercased().hasPrefix("https://"), !text.contains("\\"),
              !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.pathExtension.lowercased() == "m3u8" else { throw Issue.unsupported }
        return ["name": host, "url": text]
    }

    private static func storeURL(_ text: String) throws -> Entry {
        let entry = try playlistURL(text)
        _ = try stage(name: linkFile, shared: true) { dest in
            try Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
                .write(to: dest, options: .completeFileProtection)
        }
        return entry
    }

    static func receive(_ provider: NSItemProvider, shared: Bool, complete: @escaping Completion) {
        let ids = provider.registeredTypeIdentifiers
        let hint = provider.suggestedName
        let fileType = ids.compactMap(UTType.init).first {
            $0.conforms(to: .movie) || $0 == playlistType || $0 == .m3uPlaylist
        }
        if let type = fileType {
            // loadFileRepresentation's temporary URL expires when this callback returns.
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, error in
                complete(Result {
                    guard let file else { throw error ?? Issue.read }
                    return try copy(file, shared: shared, suggested: hint, type: type)
                })
            }
        } else if shared && provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                complete(Result {
                    let file = (item as? URL) ?? (item as? Data).flatMap {
                        URL(dataRepresentation: $0, relativeTo: nil)
                    }
                    guard let file, file.isFileURL else { throw error ?? Issue.read }
                    return try copy(file, shared: true, suggested: hint)
                })
            }
        } else if shared && provider.canLoadObject(ofClass: NSURL.self) {
            provider.loadObject(ofClass: NSURL.self) { object, error in
                complete(Result {
                    guard let url = object as? URL else { throw error ?? Issue.read }
                    if url.isFileURL { return try copy(url, shared: true, suggested: hint) }
                    return try storeURL(url.absoluteString)
                })
            }
        } else if shared && provider.canLoadObject(ofClass: NSString.self) {
            provider.loadObject(ofClass: NSString.self) { object, error in
                complete(Result {
                    guard let string = object as? String else { throw error ?? Issue.read }
                    return try storeURL(string)
                })
            }
        } else if shared && provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.data.identifier) { file, error in
                complete(Result {
                    guard let file else { throw error ?? Issue.read }
                    return try copy(file, shared: true, suggested: hint)
                })
            }
        } else {
            complete(.failure(Issue.unsupported))
        }
    }

    /// The caller serializes polling. Only remove a ready entry after a successful handoff.
    static func acknowledge(_ id: String) throws {
        guard let uuid = UUID(uuidString: id) else { throw Issue.read }
        let item = try directory(shared: true).appendingPathComponent(uuid.uuidString)
        guard fm.fileExists(atPath: item.appendingPathComponent(linkFile).path) else { return }
        try fm.removeItem(at: item)
    }

    static func take() throws -> Entry? {
        let root: URL
        do { root = try directory(shared: true) }
        catch Issue.group { return nil }
        let ready = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey],
                                               options: .skipsHiddenFiles)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .sorted {
                let a = try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate
                let b = try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate
                return (a ?? .distantPast) < (b ?? .distantPast)
            }
        guard let item = ready.first else { return nil }
        let contents = try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)
        guard contents.count == 1, let file = contents.first else { throw Issue.read }
        let entry: Entry
        if file.lastPathComponent == linkFile {
            var link = try playlistURL(String(contentsOf: file, encoding: .utf8))
            link["receipt"] = item.lastPathComponent
            return link
        } else {
            entry = try copy(file, shared: false)
        }
        try fm.removeItem(at: item)
        return entry
    }
}
