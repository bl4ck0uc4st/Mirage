import Foundation

struct ImportFailure: Sendable {
    let name: String
    let reason: String
}

struct ImportOutcome: Sendable {
    var added: [Wallpaper] = []
    var failures: [ImportFailure] = []
    var duplicates = 0
}

/// Turns dropped files, folders and downloads into library entries.
/// Everything here runs off the main thread.
enum Importer {
    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov"]
    static let webVideoExtensions: Set<String> = ["webm"]
    static let imageExtensions: Set<String> = ["gif", "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp"]
    static let htmlExtensions: Set<String> = ["html", "htm"]
    static let unplayableVideoExtensions: Set<String> = ["mkv", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "3gp", "ogv"]

    static let supportedExtensions: Set<String> = videoExtensions
        .union(webVideoExtensions)
        .union(imageExtensions)
        .union(htmlExtensions)

    /// What the Downloads scanner looks for.
    static let downloadableExtensions: Set<String> = videoExtensions.union(webVideoExtensions).union(["gif"])

    /// Links that are downloaded and imported when dragged or pasted in.
    static let linkDownloadExtensions: Set<String> = downloadableExtensions.union(imageExtensions)

    private enum Item {
        case file(URL)
        case wallpaperEngine(URL)
        case webFolder(URL)

        var name: String {
            switch self {
            case .file(let url), .wallpaperEngine(let url), .webFolder(let url):
                return url.lastPathComponent
            }
        }
    }

    static func run(_ urls: [URL],
                    paths: LibraryPaths,
                    existing: Set<String>,
                    sourceURL: String?,
                    progress: @escaping @Sendable (Int, Int) -> Void) async -> ImportOutcome {
        var outcome = ImportOutcome()
        var signatures = existing
        let items = expand(urls)
        for (index, item) in items.enumerated() {
            progress(index, items.count)
            do {
                if let wallpaper = try await importItem(item, paths: paths, signatures: &signatures, sourceURL: sourceURL) {
                    outcome.added.append(wallpaper)
                } else {
                    outcome.duplicates += 1
                }
            } catch {
                outcome.failures.append(ImportFailure(name: item.name, reason: error.localizedDescription))
            }
        }
        return outcome
    }

    // MARK: Expanding drops

    private static func expand(_ urls: [URL]) -> [Item] {
        let fileManager = FileManager.default
        var items: [Item] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else {
                items.append(.file(url))
                continue
            }
            if let item = folderItem(url) {
                items.append(item)
                continue
            }
            // A plain folder: take the wallpapers inside it (one level deep).
            let children = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                var childIsDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: child.path, isDirectory: &childIsDirectory) else { continue }
                if childIsDirectory.boolValue {
                    if let item = folderItem(child) { items.append(item) }
                } else if supportedExtensions.contains(child.pathExtension.lowercased()) {
                    items.append(.file(child))
                }
            }
        }
        return items
    }

    private static func folderItem(_ folder: URL) -> Item? {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: folder.appendingPathComponent("project.json").path) {
            return .wallpaperEngine(folder)
        }
        if fileManager.fileExists(atPath: folder.appendingPathComponent("index.html").path) {
            return .webFolder(folder)
        }
        return nil
    }

    private static func importItem(_ item: Item,
                                   paths: LibraryPaths,
                                   signatures: inout Set<String>,
                                   sourceURL: String?) async throws -> Wallpaper? {
        switch item {
        case .file(let url):
            return try await importFile(url, paths: paths, signatures: &signatures, sourceURL: sourceURL)
        case .wallpaperEngine(let folder):
            return try await importWallpaperEngine(folder, paths: paths, signatures: &signatures)
        case .webFolder(let folder):
            return try importWebFolder(folder, entry: "index.html", name: prettyName(folder.lastPathComponent), paths: paths, preview: nil)
        }
    }

    // MARK: Files

    private static func importFile(_ url: URL,
                                   paths: LibraryPaths,
                                   signatures: inout Set<String>,
                                   sourceURL: String?,
                                   preferredName: String? = nil) async throws -> Wallpaper? {
        let fileManager = FileManager.default
        let ext = url.pathExtension.lowercased()
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        let signature = "\(url.lastPathComponent)|\(size)"
        if signatures.contains(signature) { return nil }

        if unplayableVideoExtensions.contains(ext) {
            throw MediaError.unsupported("\(ext.uppercased()) files can't be played by macOS. Download the MP4 version instead.")
        }
        guard supportedExtensions.contains(ext) else {
            throw MediaError.unsupported("Mirage doesn't know what to do with .\(ext) files.")
        }

        let id = UUID()
        var wallpaper = Wallpaper(id: id,
                                  name: preferredName ?? prettyName(url.deletingPathExtension().lastPathComponent),
                                  kind: .video,
                                  dateAdded: Date())
        wallpaper.originalFileName = url.lastPathComponent
        wallpaper.fileSize = size
        wallpaper.sourceURL = MediaTools.downloadSource(of: url) ?? sourceURL
        let thumbnail = paths.thumbnail(for: id)

        if videoExtensions.contains(ext) {
            let stored = "\(id.uuidString).\(ext)"
            let destination = paths.media.appendingPathComponent(stored)
            try fileManager.copyItem(at: url, to: destination)
            do {
                let info = try await MediaTools.videoInfo(destination)
                wallpaper.kind = .video
                wallpaper.storedName = stored
                wallpaper.duration = info.duration
                wallpaper.pixelWidth = info.width
                wallpaper.pixelHeight = info.height
                try? await MediaTools.writeVideoFrame(destination, to: thumbnail, at: min(1.0, info.duration * 0.2), maxPixel: 960)
            } catch {
                try? fileManager.removeItem(at: destination)
                throw error
            }
        } else if webVideoExtensions.contains(ext) {
            let stored = "\(id.uuidString).webm"
            let page = "\(id.uuidString).player.html"
            try fileManager.copyItem(at: url, to: paths.media.appendingPathComponent(stored))
            try WebVideoPage.html(videoFileName: stored)
                .write(to: paths.media.appendingPathComponent(page), atomically: true, encoding: .utf8)
            wallpaper.kind = .webVideo
            wallpaper.storedName = stored
            wallpaper.entryFile = page
        } else if imageExtensions.contains(ext) {
            if MediaTools.frameCount(url) > 1 {
                let stored = "\(id.uuidString).mp4"
                let destination = paths.media.appendingPathComponent(stored)
                do {
                    let info = try await MediaTools.convertAnimatedImageToVideo(url, to: destination)
                    wallpaper.kind = .video
                    wallpaper.storedName = stored
                    wallpaper.duration = info.duration
                    wallpaper.pixelWidth = info.width
                    wallpaper.pixelHeight = info.height
                    wallpaper.convertedFrom = ext.uppercased()
                    try? await MediaTools.writeVideoFrame(destination, to: thumbnail, at: 0, maxPixel: 960)
                } catch {
                    try? fileManager.removeItem(at: destination)
                    throw error
                }
            } else {
                let stored = "\(id.uuidString).\(ext)"
                let destination = paths.media.appendingPathComponent(stored)
                try fileManager.copyItem(at: url, to: destination)
                do {
                    let info = try MediaTools.imageInfo(destination, thumbnail: thumbnail, maxPixel: 960)
                    wallpaper.kind = .image
                    wallpaper.storedName = stored
                    wallpaper.pixelWidth = info.width
                    wallpaper.pixelHeight = info.height
                } catch {
                    try? fileManager.removeItem(at: destination)
                    throw error
                }
            }
        } else {
            // A single HTML file: give it a folder of its own.
            let folder = id.uuidString
            let folderURL = paths.media.appendingPathComponent(folder, isDirectory: true)
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try fileManager.copyItem(at: url, to: folderURL.appendingPathComponent("index.html"))
            wallpaper.kind = .webFolder
            wallpaper.storedName = folder
            wallpaper.entryFile = "index.html"
        }

        signatures.insert(signature)
        return wallpaper
    }

    // MARK: Wallpaper Engine projects

    private static func importWallpaperEngine(_ folder: URL,
                                              paths: LibraryPaths,
                                              signatures: inout Set<String>) async throws -> Wallpaper? {
        let data = try Data(contentsOf: folder.appendingPathComponent("project.json"))
        guard let project = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MediaError.unreadable("Its project.json couldn't be read.")
        }
        let type = (project["type"] as? String)?.lowercased() ?? ""
        let rawTitle = (project["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? prettyName(folder.lastPathComponent) : rawTitle
        let file = project["file"] as? String
        let preview = (project["preview"] as? String).map { folder.appendingPathComponent($0) }

        switch type {
        case "video":
            guard let file else { throw MediaError.unreadable("“\(title)” doesn't say which video to play.") }
            return try await importFile(folder.appendingPathComponent(file),
                                        paths: paths,
                                        signatures: &signatures,
                                        sourceURL: nil,
                                        preferredName: title)
        case "web":
            return try importWebFolder(folder, entry: file ?? "index.html", name: title, paths: paths, preview: preview)
        case "scene":
            throw MediaError.unsupported("“\(title)” is a Wallpaper Engine scene. Scenes only run inside Wallpaper Engine; look for a video version.")
        default:
            let kind = type.isEmpty ? "project" : type
            throw MediaError.unsupported("“\(title)” is a Wallpaper Engine \(kind), which only runs inside Wallpaper Engine.")
        }
    }

    private static func importWebFolder(_ folder: URL,
                                        entry: String,
                                        name: String,
                                        paths: LibraryPaths,
                                        preview: URL?) throws -> Wallpaper {
        let id = UUID()
        let stored = id.uuidString
        try FileManager.default.copyItem(at: folder, to: paths.media.appendingPathComponent(stored, isDirectory: true))
        var wallpaper = Wallpaper(id: id, name: name, kind: .webFolder, dateAdded: Date())
        wallpaper.storedName = stored
        wallpaper.entryFile = entry
        if let preview {
            _ = try? MediaTools.imageInfo(preview, thumbnail: paths.thumbnail(for: id), maxPixel: 960)
        }
        return wallpaper
    }

    // MARK: Websites and downloads

    static func website(_ url: URL, name: String? = nil) -> Wallpaper {
        var wallpaper = Wallpaper(id: UUID(), name: name ?? url.displayHost ?? "Website", kind: .website, dateAdded: Date())
        wallpaper.remoteURL = url
        wallpaper.sourceURL = url.absoluteString
        return wallpaper
    }

    /// Downloads a direct link to a video or GIF into a temporary folder.
    static func download(_ remote: URL) async throws -> URL {
        let (temporary, response) = try await URLSession.shared.download(from: remote)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MediaError.unreadable("The server answered with error \(http.statusCode).")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = remote.lastPathComponent.isEmpty ? "wallpaper.mp4" : remote.lastPathComponent
        let destination = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    // MARK: Names

    /// "cyberpunk-city-rain_4k-moewalls.com" → "Cyberpunk City Rain 4K"
    static func prettyName(_ raw: String) -> String {
        var name = raw
        for site in ["moewalls.com", "motionbgs.com", "desktophut.com", "mylivewallpapers.com", "wallpaperwaifu.com"] {
            name = name.replacingOccurrences(of: site, with: "", options: .caseInsensitive)
        }
        name = name.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        let words = name.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return raw }
        let isAllLowercase = name == name.lowercased()
        let formatted = words.map { word -> String in
            let lower = word.lowercased()
            if ["4k", "8k", "5k", "2k", "hd", "uhd", "fhd"].contains(lower) { return word.uppercased() }
            guard isAllLowercase else { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return formatted.joined(separator: " ")
    }
}

// MARK: - Downloads folder

struct DownloadCandidate: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let size: Int64
    let modified: Date
    var id: URL { url }
}

enum DownloadsScanner {
    struct NoAccess: Error {}

    /// Recent wallpaper-like files in ~/Downloads that aren't in the library yet.
    static func scan(excluding signatures: Set<String>, maxAgeDays: Int = 60, limit: Int = 30) throws -> [DownloadCandidate] {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return [] }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(at: downloads,
                                                                   includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])
        } catch {
            throw NoAccess()
        }
        let cutoff = Date().addingTimeInterval(-Double(maxAgeDays) * 86_400)
        var results: [DownloadCandidate] = []
        for url in contents {
            guard Importer.downloadableExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            guard modified >= cutoff else { continue }
            let size = Int64(values.fileSize ?? 0)
            if signatures.contains("\(url.lastPathComponent)|\(size)") { continue }
            results.append(DownloadCandidate(url: url,
                                             name: Importer.prettyName(url.deletingPathExtension().lastPathComponent),
                                             size: size,
                                             modified: modified))
        }
        return Array(results.sorted { $0.modified > $1.modified }.prefix(limit))
    }
}
