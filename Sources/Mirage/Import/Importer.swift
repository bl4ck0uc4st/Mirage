import AVFoundation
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
        let package = folder.appendingPathComponent("scene.pkg")
        if fileManager.fileExists(atPath: package.path) { return .file(package) }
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
            if url.pathExtension.lowercased() == "pkg" {
                guard url.lastPathComponent == "scene.pkg" else {
                    throw MediaError.unsupported("Choose a Wallpaper Engine scene.pkg file or its project folder.")
                }
                let folder = url.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.json").path) {
                    guard try WallpaperProject(folder: folder).type == "scene" else {
                        throw MediaError.unsupported("This manifest doesn't describe a scene.")
                    }
                    return try await importWallpaperEngine(folder, paths: paths, signatures: &signatures)
                }
                return try importScene(folder: folder, project: nil, paths: paths, signatures: &signatures)
            }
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
                                   preferredName: String? = nil,
                                   workshopID: String? = nil) async throws -> Wallpaper? {
        let fileManager = FileManager.default
        let ext = url.pathExtension.lowercased()
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        let signature = workshopID.map { "workshop:\($0)" } ?? "\(url.lastPathComponent)|\(size)"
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
                wallpaper.hasAudio = info.hasAudio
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
                    wallpaper.hasAudio = false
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
        let project = try WallpaperProject(folder: folder)
        let key = project.item.map { "workshop:\($0.id)" }
        if let key, signatures.contains(key) { return nil }
        var wallpaper: Wallpaper
        let videos = videoExtensions.union(webVideoExtensions)
        switch project.type {
        case "web":
            let preview = project.preview.flatMap { try? WallpaperProject.file(in: folder, named: $0) }
            wallpaper = try importWebFolder(folder, entry: project.entry ?? "index.html",
                                             name: project.title, paths: paths, preview: preview)
            wallpaper.projectToggles = project.toggles
        case "video", "scene":
            let source: URL
            if project.type == "scene" {
                let loose = project.standaloneFile(extensions: videos, subfolders: ["videos", "video"])
                    ?? project.standaloneFile(extensions: ["jpg", "jpeg", "png", "heic", "webp"], subfolders: ["images"])
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("scene.pkg").path) {
                    do {
                        return try importScene(folder: folder, project: project, paths: paths, signatures: &signatures)
                    } catch let error as MediaError where loose != nil {
                        if case .unsupported = error { /* Fall back to a separate image or movie. */ }
                        else { throw error }
                    }
                }
                guard let loose else {
                    throw MediaError.unsupported("“\(project.title)” has no scene.pkg or separate playable background. Check the download in Steam.")
                }
                source = loose
            } else {
                guard let entry = project.entry, videos.contains((entry as NSString).pathExtension.lowercased()) else {
                    throw MediaError.unsupported("“\(project.title)” needs an MP4, MOV, M4V or WebM video.")
                }
                source = try WallpaperProject.file(in: folder, named: entry)
            }
            guard let media = try await importFile(source, paths: paths, signatures: &signatures,
                                                   sourceURL: nil, preferredName: project.title,
                                                   workshopID: project.item?.id) else { return nil }
            wallpaper = media
            wallpaper.workshopID = project.item?.id
            wallpaper.isSceneMedia = project.type == "scene"
            wallpaper.clock = project.suggestedClock
            if wallpaper.hasAudio != true,
               let audio = project.standaloneFile(extensions: ["mp3", "m4a", "wav", "aac", "aif", "aiff", "flac", "ogg", "opus"],
                                                  subfolders: ["music", "audio", "sounds"]),
               let tracks = try? await AVURLAsset(url: audio).loadTracks(withMediaType: .audio), !tracks.isEmpty {
                let name = "\(wallpaper.id.uuidString).soundtrack.\(audio.pathExtension.lowercased())"
                let destination = paths.media.appendingPathComponent(name)
                do {
                    try FileManager.default.copyItem(at: audio, to: destination)
                    wallpaper.soundtrackName = name
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    // Roll back the private copy if the soundtrack could not be imported.
                    for file in [wallpaper.storedName, wallpaper.entryFile].compactMap({ $0 }) {
                        try? FileManager.default.removeItem(at: paths.media.appendingPathComponent(file))
                    }
                    try? FileManager.default.removeItem(at: paths.thumbnail(for: wallpaper.id))
                    signatures.remove(wallpaper.importSignature ?? "")
                    throw error
                }
            }
        default:
            throw MediaError.unsupported("Choose a Wallpaper Engine Video, Web or 2D Scene project. Executable wallpapers can't run in Mirage.")
        }
        if let item = project.item {
            wallpaper.workshopID = item.id
            wallpaper.sourceURL = item.url.absoluteString
        }
        if let key { signatures.insert(key) }
        if wallpaper.kind.isWeb || wallpaper.kind == .webVideo || wallpaper.hasAudio == true || wallpaper.soundtrackName != nil {
            wallpaper.volume = 0.25
        }
        return wallpaper
    }

    /// Keep only the package and optional settings. Never unpack paths from the archive onto disk.
    private static func importScene(folder: URL, project: WallpaperProject?, paths: LibraryPaths,
                                    signatures: inout Set<String>) throws -> Wallpaper? {
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw MediaError.unsupported("Choose a scene folder without symbolic links.")
        }
        let package = try WallpaperProject.file(in: folder, named: "scene.pkg")
        let info = try package.resourceValues(forKeys: [.fileSizeKey])
        guard let size = info.fileSize, (16...536_870_912).contains(size) else {
            throw MediaError.unsupported("Choose a complete scene.pkg up to 512 MiB.")
        }
        let title = project?.title ?? prettyName(folder.lastPathComponent)
        var wallpaper = Wallpaper(id: UUID(), name: title, kind: .scene, dateAdded: Date())
        wallpaper.workshopID = project?.item?.id
        wallpaper.sourceURL = project?.item?.url.absoluteString
        wallpaper.originalFileName = folder.lastPathComponent + "/scene.pkg"
        wallpaper.fileSize = Int64(size)
        if let signature = wallpaper.importSignature, signatures.contains(signature) { return nil }
        let stored = wallpaper.id.uuidString + ".scene"
        let destination = paths.media.appendingPathComponent(stored, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: destination, withIntermediateDirectories: false)
        var finished = false
        defer {
            if !finished {
                try? files.removeItem(at: destination)
                try? files.removeItem(at: paths.thumbnail(for: wallpaper.id))
            }
        }
        try files.copyItem(at: package, to: destination.appendingPathComponent("scene.pkg"))
        if project != nil {
            try files.copyItem(at: WallpaperProject.file(in: folder, named: "project.json"),
                               to: destination.appendingPathComponent("project.json"))
        }
        let scene: SceneDocument
        do {
            scene = try SceneDocument(folder: destination)
        } catch is CancellationError { throw CancellationError() }
        catch let problem as MediaError { throw problem }
        catch {
            throw MediaError.unsupported("“\(title)” is incomplete or uses a scene format Mirage can't read yet.")
        }
        wallpaper.storedName = stored
        wallpaper.pixelWidth = scene.artwork.width
        wallpaper.pixelHeight = scene.artwork.height
        wallpaper.hasAudio = false
        wallpaper.projectToggles = scene.toggles
        wallpaper.sceneNotes = scene.notes
        try MediaTools.writeJPEG(scene.artwork, to: paths.thumbnail(for: wallpaper.id), quality: 0.86, maxPixel: 960)
        if let signature = wallpaper.importSignature { signatures.insert(signature) }
        finished = true
        return wallpaper
    }

    private static func importWebFolder(_ folder: URL,
                                        entry: String,
                                        name: String,
                                        paths: LibraryPaths,
                                        preview: URL?) throws -> Wallpaper {
        let id = UUID()
        let stored = id.uuidString
        guard htmlExtensions.contains((entry as NSString).pathExtension.lowercased()) else {
            throw MediaError.unsupported("Choose a Web project with an HTML entry page.")
        }
        _ = try WallpaperProject.file(in: folder, named: entry)
        let destination = paths.media.appendingPathComponent(stored, isDirectory: true)
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard !destination.resolvingSymlinksInPath().path.hasPrefix(root + "/") else {
            throw MediaError.unsupported("Choose just the folder containing your web wallpaper.")
        }
        try WallpaperProject.checkWebFolder(folder)
        do {
            try FileManager.default.copyItem(at: folder, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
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
        let name = remote.lastPathComponent.isEmpty ? "wallpaper.mp4" : remote.lastPathComponent
        guard ![".", ".."].contains(name), !name.contains("/"), !name.contains("\0") else {
            throw MediaError.unreadable("The link has an invalid file name.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let destination = folder.appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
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
