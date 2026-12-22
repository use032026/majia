import Foundation
import UniformTypeIdentifiers

/// Stores local selections from the photo and document pickers in private app storage.
enum IncomingMedia {
    enum Issue: String, Error {
        case unsupported, read, storage, folder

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

    private static func directory() throws -> URL {
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
        var root = support.appendingPathComponent("Ferry", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        return root
    }

    /// Never reuse a provider's path, and never write next to the user's file.
    private static func stage(_ source: URL, name: String) throws -> URL {
        let root = try directory()
        let id = UUID().uuidString
        let pending = root.appendingPathComponent("." + id, isDirectory: true)
        let ready = root.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: pending, withIntermediateDirectories: false)
        do {
            try fm.copyItem(at: source, to: pending.appendingPathComponent(name))
            try fm.moveItem(at: pending, to: ready)
            return ready.appendingPathComponent(name)
        } catch {
            try? fm.removeItem(at: pending)
            throw error
        }
    }

    static func copy(_ source: URL, suggested: String? = nil, type: UTType? = nil) throws -> Entry {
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
        let saved = try stage(source, name: name)
        return ["name": name, "path": saved.path]
    }

    /// Only roll back private UUID copies made by stage() for the unfinished selection.
    static func discardIncompleteBatch(_ imported: [Entry]) {
        guard let root = try? directory().standardizedFileURL else { return }
        for item in imported {
            guard let path = item["path"] else { continue }
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
            guard dir.deletingLastPathComponent().path == root.path,
                  UUID(uuidString: dir.lastPathComponent) != nil else { continue }
            try? fm.removeItem(at: dir)
        }
    }

    static func receive(_ provider: NSItemProvider, complete: @escaping Completion) {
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
                    return try copy(file, suggested: hint, type: type)
                })
            }
        } else {
            complete(.failure(Issue.unsupported))
        }
    }
}
