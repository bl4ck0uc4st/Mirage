import AppKit
import Combine
import Foundation

/// Where Mirage keeps its files: ~/Library/Application Support/Mirage
struct LibraryPaths: Sendable {
    let root: URL

    var media: URL { root.appendingPathComponent("Wallpapers", isDirectory: true) }
    var thumbnails: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    var stills: URL { root.appendingPathComponent("Stills", isDirectory: true) }
    var libraryFile: URL { root.appendingPathComponent("library.json") }

    func thumbnail(for id: UUID) -> URL { thumbnails.appendingPathComponent("\(id.uuidString).jpg") }
    func still(for id: UUID) -> URL { stills.appendingPathComponent("\(id.uuidString).jpg") }

    static var standard: LibraryPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return LibraryPaths(root: base.appendingPathComponent("Mirage", isDirectory: true))
    }

    func createDirectories() {
        for directory in [root, media, thumbnails, stills] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var wallpapers: [Wallpaper] = []
    /// Bumped when a thumbnail file changes so views reload it.
    @Published private(set) var thumbnailRevisions: [UUID: Int] = [:]

    let paths: LibraryPaths
    /// Mirage Engine opens the library read-only: only the Mirage app writes library.json.
    let readOnly: Bool

    private struct LibraryFile: Codable {
        var version: Int
        var wallpapers: [Wallpaper]
    }

    init(paths: LibraryPaths = .standard, readOnly: Bool = false) {
        self.paths = paths
        self.readOnly = readOnly
        paths.createDirectories()
        load()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: paths.libraryFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(LibraryFile.self, from: data) {
            wallpapers = file.wallpapers
        } else if !readOnly {
            // Keep the unreadable file for recovery instead of overwriting it.
            let backup = paths.root.appendingPathComponent("library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: paths.libraryFile, to: backup)
        }
    }

    /// Reads library.json again after the Mirage app saved it (used by Mirage Engine).
    func reload() {
        load()
    }

    func save() {
        guard !readOnly else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(LibraryFile(version: 1, wallpapers: wallpapers)) else { return }
        try? data.write(to: paths.libraryFile, options: .atomic)
        EngineLink.post(.libraryChanged)
    }

    // MARK: Queries

    func wallpaper(_ id: UUID?) -> Wallpaper? {
        guard let id else { return nil }
        return wallpapers.first { $0.id == id }
    }

    var importSignatures: Set<String> {
        Set(wallpapers.compactMap { $0.importSignature })
    }

    func mediaURL(for wallpaper: Wallpaper) -> URL? {
        guard let storedName = wallpaper.storedName else { return nil }
        return paths.media.appendingPathComponent(storedName)
    }

    func soundtrackURL(for wallpaper: Wallpaper) -> URL? {
        guard let file = wallpaper.soundtrackName,
              file.hasPrefix(wallpaper.id.uuidString + ".soundtrack."),
              !file.contains("/") else { return nil }
        return paths.media.appendingPathComponent(file)
    }

    func mediaSource(for wallpaper: Wallpaper) -> MediaSource? {
        switch wallpaper.kind {
        case .video:
            guard let url = mediaURL(for: wallpaper) else { return nil }
            return .video(url)
        case .image:
            guard let url = mediaURL(for: wallpaper) else { return nil }
            return .image(url)
        case .scene:
            guard wallpaper.storedName == wallpaper.id.uuidString + ".scene",
                  let folder = mediaURL(for: wallpaper) else { return nil }
            return .scene(folder)
        case .webVideo:
            guard let page = wallpaper.entryFile else { return nil }
            return .webVideo(page: paths.media.appendingPathComponent(page), readAccess: paths.media)
        case .webFolder:
            guard let folder = wallpaper.storedName else { return nil }
            let root = paths.media.appendingPathComponent(folder, isDirectory: true)
            return .localWeb(page: root.appendingPathComponent(wallpaper.entryFile ?? "index.html"), readAccess: root)
        case .website:
            guard let url = wallpaper.remoteURL else { return nil }
            return .website(url)
        }
    }

    // MARK: Changes

    func add(_ items: [Wallpaper]) {
        guard !items.isEmpty else { return }
        wallpapers.append(contentsOf: items)
        save()
    }

    func update(_ id: UUID, persist: Bool = true, _ change: (inout Wallpaper) -> Void) {
        guard let index = wallpapers.firstIndex(where: { $0.id == id }) else { return }
        change(&wallpapers[index])
        if persist { save() }
    }

    /// Removes the entry and every file Mirage made for it. The user's original download is never touched.
    func remove(_ id: UUID) {
        guard let item = wallpaper(id) else { return }
        wallpapers.removeAll { $0.id == id }
        save()
        let fileManager = FileManager.default
        if let storedName = item.storedName {
            try? fileManager.removeItem(at: paths.media.appendingPathComponent(storedName))
        }
        if item.kind == .webVideo, let page = item.entryFile {
            try? fileManager.removeItem(at: paths.media.appendingPathComponent(page))
        }
        if let audio = soundtrackURL(for: item) { try? fileManager.removeItem(at: audio) }
        try? fileManager.removeItem(at: paths.thumbnail(for: id))
        try? fileManager.removeItem(at: paths.still(for: id))
    }

    func bumpThumbnail(_ id: UUID) {
        thumbnailRevisions[id, default: 0] += 1
    }

    /// Saves a snapshot as the thumbnail when a wallpaper doesn't have one yet (websites, WebM).
    func storeSnapshot(_ image: NSImage, for id: UUID) {
        let destination = paths.thumbnail(for: id)
        guard wallpaper(id) != nil,
              !FileManager.default.fileExists(atPath: destination.path),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        Task { @MainActor [weak self] in
            let saved = await Task.detached(priority: .utility) { () -> Bool in
                let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID()).jpg")
                defer { try? FileManager.default.removeItem(at: staging) }
                do {
                    try MediaTools.writeJPEG(cgImage, to: staging, quality: 0.82, maxPixel: 960)
                    try FileManager.default.moveItem(at: staging, to: destination)
                    return true
                } catch { return false }
            }.value
            guard saved, let self else { return }
            if self.readOnly {
                EngineLink.post(.thumbnailChanged, ["id": id.uuidString])
            } else {
                self.bumpThumbnail(id)
            }
        }
    }

    func updateVideoMetadata(_ id: UUID, width: Int, height: Int, duration: Double) {
        guard let current = wallpaper(id), current.pixelWidth == nil || current.duration == nil else { return }
        update(id) { wallpaper in
            if width > 0, height > 0 {
                wallpaper.pixelWidth = width
                wallpaper.pixelHeight = height
            }
            if duration.isFinite, duration > 0 {
                wallpaper.duration = duration
            }
        }
    }
}
