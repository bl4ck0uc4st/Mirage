import Darwin
import Foundation

/// A review of specific local files. Neither a selection nor library metadata
/// can supply a path to the removal step.
struct UninstallPlan: Sendable {
    struct Entry: Identifiable, Sendable {
        enum Kind: String, Sendable { case mirage, workshop, download }
        let kind: Kind
        var id: String { url.path }
        let url: URL
        let bytes: Int64
    }

    let entries: [Entry]
    let warnings: [String]
    private let snapshots: [String: [File]]
    private let downloads: URL

    static func scan(wallpapers: [Wallpaper], home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> UninstallPlan {
        guard home.isFileURL, ["", "localhost"].contains(home.host?.lowercased() ?? ""),
              home.path != "/", !home.path.contains("\0"), !home.pathComponents.contains("..")
        else { throw Failure.unsafe }
        let base = URL(fileURLWithPath: localPath(home.path), isDirectory: true)
        _ = try openFile(base, directory: true)
        let library = base.appendingPathComponent("Library/Application Support/Mirage", isDirectory: true)
        let downloads = base.appendingPathComponent("Downloads", isDirectory: true)
        var entries = [Entry]()
        var warnings = [String]()
        var snapshots = [String: [File]]()
        var included = Set<File.Identity>()

        func inspect(_ url: URL, _ work: () throws -> Void) throws {
            try Task.checkCancellation()
            do { try work() }
            catch let error as POSIXError where error.code == .ENOENT { return }
            catch is CancellationError { throw CancellationError() }
            catch { warnings.append("Skipped \(url.path). \(error.localizedDescription)") }
        }

        func include(_ url: URL, _ kind: Entry.Kind, directory: Bool, matching original: File? = nil) throws {
            guard snapshots[url.path] == nil else { return }
            let root = try File.read(url)
            guard root.directory == directory,
                  original == nil || original == root else { throw Failure.unsafe }
            var files = [File]()
            do { try root.collect(into: &files) }
            catch let error as POSIXError where error.code == .ENOENT { throw Failure.changed }
            // Multiple Steam library paths must never claim the same subtree.
            guard !files.contains(where: { included.contains($0.identity) }) else { throw Failure.unsafe }
            included.formUnion(files.lazy.map(\.identity))
            let bytes = files.reduce(Int64(0)) { $0 + min(Int64.max - $0, $1.bytes) }
            entries.append(Entry(kind: kind, url: url, bytes: bytes))
            snapshots[url.path] = files
        }

        try inspect(library) { try include(library, .mirage, directory: true) }
        for id in [EngineLink.appBundleID, EngineLink.engineBundleID] {
            let paths = ["Caches/\(id)", "WebKit/\(id)", "HTTPStorages/\(id)",
                         "Saved Application State/\(id).savedState", "Application Support/\(id)",
                         "Preferences/\(id).plist", "Cookies/\(id).binarycookies", "HTTPStorages/\(id).binarycookies"]
            for path in paths {
                let directory = !path.hasSuffix(".plist") && !path.hasSuffix(".binarycookies")
                let url = base.appendingPathComponent("Library/" + path, isDirectory: directory)
                try inspect(url) { try include(url, .mirage, directory: directory) }
            }
        }

        let steam = "Library/Application Support/Steam"
        var roots = [steam, "Steam", "Steam/ws", "steamcmd", "steamcmd/ws",
                     "Library/Application Support/SteamCMD", "Library/Application Support/SteamCMD/ws"]
            .map { base.appendingPathComponent($0, isDirectory: true) }
        for path in ["steamapps/libraryfolders.vdf", "config/libraryfolders.vdf"] {
            let vdf = roots[0].appendingPathComponent(path, isDirectory: false)
            try inspect(vdf) {
                roots += try steamLibraries(vdf, home: base)
            }
        }
        var seen = Set<String>()
        for root in roots where seen.insert(root.path.lowercased()).inserted {
            // Never include a Steam manifest, subscription, game install, or the shared parent.
            for area in ["content", "downloads", "temp"] {
                let folder = root.appendingPathComponent("steamapps/workshop/\(area)/431960", isDirectory: true)
                try inspect(folder) {
                    for name in try names(in: folder) {
                        guard let number = UInt64(name), number > 0, String(number) == name else { continue }
                        let item = folder.appendingPathComponent(name, isDirectory: true)
                        try inspect(item) { try include(item, .workshop, directory: true) }
                    }
                }
            }
        }

        let imported = Dictionary(grouping: wallpapers.filter {
            $0.workshopID == nil && $0.convertedFrom == nil && ($0.kind.isVideo || $0.kind == .image)
        }, by: { $0.originalFileName ?? "" })
        try inspect(downloads) {
            for name in try names(in: downloads) where !name.hasPrefix(".") {
                let url = downloads.appendingPathComponent(name, isDirectory: false)
                let ext = url.pathExtension.lowercased()
                guard Importer.linkDownloadExtensions.contains(ext) else { continue }
                try inspect(url) {
                    let original = try File.read(url)
                    guard !original.directory, original.bytes > 0 else { return }
                    let source = try openFile(url)
                    var match = fromWallpaperSite(source)
                    for item in imported[name] ?? [] where !match && item.fileSize == original.bytes {
                        let filename = item.id.uuidString + "." + ext
                        guard item.storedName == filename else { continue }
                        let copy = library.appendingPathComponent("Wallpapers/" + filename, isDirectory: false)
                        guard let media = try? File.read(copy), !media.directory, media.bytes == original.bytes else { continue }
                        match = try identical(source, openFile(copy), count: original.bytes)
                    }
                    if match { try include(url, .download, directory: false, matching: original) }
                }
            }
        }
        return UninstallPlan(entries: entries, warnings: warnings, snapshots: snapshots, downloads: downloads)
    }

    /// A browser may have stripped the source metadata or the user may already
    /// have cleared their library. Allow individual originals from Downloads
    /// chosen in the file picker. Never accept an entire folder.
    func addingDownloads(_ urls: [URL]) throws -> UninstallPlan {
        var entries = entries
        var snapshots = snapshots
        var identities = Set(snapshots.values.flatMap { $0.map(\.identity) })
        for url in urls {
            guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
                  !url.path.contains("\0"), !url.pathComponents.contains(".."),
                  Importer.linkDownloadExtensions.contains(url.pathExtension.lowercased()) ||
                    url.lastPathComponent == "scene.pkg" else { throw Failure.download }
            let path = Self.localPath(url.path)
            guard path.hasPrefix(downloads.path + "/"),
                  !path.dropFirst(downloads.path.count).split(separator: "/").contains(where: {
                      $0.hasPrefix(".") || $0.lowercased() == "steamapps" || $0.lowercased().hasSuffix(".app")
                  }) else { throw Failure.download }
            if snapshots[path] != nil { continue }
            let file = try File.read(URL(fileURLWithPath: path, isDirectory: false))
            guard !file.directory, identities.insert(file.identity).inserted else { throw Failure.unsafe }
            entries.append(Entry(kind: .download, url: file.url, bytes: file.bytes))
            snapshots[path] = [file]
        }
        return UninstallPlan(entries: entries, warnings: warnings, snapshots: snapshots, downloads: downloads)
    }

    func downloadIDs(for urls: [URL]) -> Set<String> {
        let chosen = Set(urls.map { Self.localPath($0.path) })
        return Set(entries.filter { $0.kind == .download && chosen.contains($0.id) }.map(\.id))
    }

    func validate(selected: Set<String>) throws {
        guard selected.isSubset(of: snapshots.keys) else { throw Failure.changed }
        let reviewed = entries.filter { selected.contains($0.id) }
        // Preflight the entire selection before removing anything. During removal
        // verify each child again against its open parent. Never rediscover children.
        for entry in reviewed {
            for file in snapshots[entry.id] ?? [] {
                guard try File.read(file.url) == file else { throw Failure.changed }
            }
        }
    }

    func remove(selected: Set<String>) throws {
        try validate(selected: selected)
        for entry in entries where selected.contains(entry.id) {
            for file in snapshots[entry.id] ?? [] { try file.unlink() }
        }
    }

    // macOS exposes temporary homes through these system aliases. Leave all
    // other components untouched so O_NOFOLLOW_ANY can reject symlinks.
    private static func localPath(_ path: String) -> String {
        path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
    }

    private static func steamLibraries(_ vdf: URL, home: URL) throws -> [URL] {
        let file = try File.read(vdf)
        guard !file.directory, file.bytes <= 1_048_576 else { throw Failure.unsafe }
        let data = try openFile(vdf).read(upToCount: 1_048_576) ?? Data()
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\"", omittingEmptySubsequences: false)
            guard fields.count == 5, fields[1] == "path",
                  [fields[0], fields[2], fields[4]].allSatisfy({ $0.allSatisfy(\.isWhitespace) }) else { return nil }
            let path = localPath(String(fields[3]))
            guard path.hasPrefix(home.path + "/") || path.hasPrefix("/Volumes/"),
                  !path.contains("\0"), !path.contains("\\"), !path.contains("//") else { return nil }
            let parts = path.lowercased().split(separator: "/")
            guard !parts.contains(where: { [".", "..", "steamapps", "downloads", "library"].contains($0) }) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    private static func fromWallpaperSite(_ file: FileHandle) -> Bool {
        let key = "com.apple.metadata:kMDItemWhereFroms"
        let length = fgetxattr(file.fileDescriptor, key, nil, 0, 0, 0)
        guard (1...65_536).contains(length) else { return false }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes {
            fgetxattr(file.fileDescriptor, key, $0.baseAddress, length, 0, 0)
        }
        guard read == length, let urls = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String] else { return false }
        let sites = ["motionbgs.com", "moewalls.com", "wallsflow.com", "desktophut.com",
                     "mylivewallpapers.com", "wallpaperwaifu.com"]
        return urls.prefix(2).contains { text in
            guard let url = URLComponents(string: text), let host = url.host?.lowercased(),
                  ["http", "https"].contains(url.scheme?.lowercased()), url.user == nil else { return false }
            return sites.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    private static func identical(_ source: FileHandle, _ copy: FileHandle, count: Int64) throws -> Bool {
        try source.seek(toOffset: 0)
        var remaining = count
        while remaining > 0 {
            try Task.checkCancellation()
            let length = Int(min(remaining, 1_048_576))
            guard let bytes = try source.read(upToCount: length), bytes.count == length,
                  try copy.read(upToCount: length) == bytes else { return false }
            remaining -= Int64(length)
        }
        return true
    }

    private enum Failure: LocalizedError {
        case unsafe, changed, download
        var errorDescription: String? {
            switch self {
            case .unsafe: return "The path contains a link or an unexpected file."
            case .download: return "Choose individual wallpaper images, videos or scene.pkg files in Downloads."
            case .changed: return "The reviewed files changed. Scan again before uninstalling."
            }
        }
    }

    private static func ioError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private static func openFile(_ url: URL, directory: Bool = false) throws -> FileHandle {
        let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY | (directory ? O_DIRECTORY : 0)
        let fd = open(url.path, flags)
        guard fd >= 0 else { throw ioError() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if !directory {
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsafe }
        }
        return handle
    }

    private static func names(in url: URL) throws -> [String] {
        let folder = try openFile(url, directory: true)
        let fd = dup(folder.fileDescriptor)
        guard fd >= 0 else { throw ioError() }
        guard let stream = fdopendir(fd) else {
            let error = ioError()
            close(fd)
            throw error
        }
        defer { closedir(stream) }
        var names = [String]()
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw ioError() }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            guard let name = withUnsafePointer(to: &entry.pointee.d_name, { bytes in
                String(bytes: UnsafeRawBufferPointer(start: bytes, count: length), encoding: .utf8)
            }), !name.isEmpty, !name.contains("/") else { throw Failure.unsafe }
            if name != "." && name != ".." { names.append(name) }
        }
        return names.sorted()
    }

    private struct File: Equatable, Sendable {
        struct Identity: Hashable, Sendable {
            let device: dev_t
            let inode: ino_t
        }
        let url: URL
        let parent: ino_t
        let identity: Identity
        let directory: Bool
        let bytes: Int64
        let modified: Int
        let nanoseconds: Int

        static func read(_ url: URL) throws -> File {
            try read(url, in: openFile(url.deletingLastPathComponent(), directory: true))
        }

        private static func read(_ url: URL, in folder: FileHandle) throws -> File {
            var parent = stat(), item = stat()
            guard fstat(folder.fileDescriptor, &parent) == 0,
                  fstatat(folder.fileDescriptor, url.lastPathComponent, &item, AT_SYMLINK_NOFOLLOW) == 0
            else { throw ioError() }
            let directory = item.st_mode & S_IFMT == S_IFDIR
            guard item.st_dev == parent.st_dev,
                  directory || (item.st_mode & S_IFMT == S_IFREG && item.st_nlink == 1) else { throw Failure.unsafe }
            return File(url: url, parent: parent.st_ino, identity: Identity(device: item.st_dev, inode: item.st_ino),
                        directory: directory, bytes: directory ? 0 : item.st_size,
                        modified: item.st_ctimespec.tv_sec, nanoseconds: item.st_ctimespec.tv_nsec)
        }

        func collect(into files: inout [File], depth: Int = 0) throws {
            try Task.checkCancellation()
            guard depth < 64 else { throw Failure.unsafe }
            if directory {
                for name in try names(in: url) {
                    let child = try Self.read(url.appendingPathComponent(name, isDirectory: false))
                    guard child.parent == identity.inode, child.identity.device == identity.device else { throw Failure.changed }
                    try child.collect(into: &files, depth: depth + 1)
                }
            }
            files.append(self)
        }

        func unlink() throws {
            let folder = try openFile(url.deletingLastPathComponent(), directory: true)
            let current = try Self.read(url, in: folder)
            // Removing reviewed children changes their directory's ctime. Its
            // identity must still match, and unlinkat only removes empty directories.
            guard directory ? current.directory && current.parent == parent && current.identity == identity
                            : current == self else { throw Failure.changed }
            guard unlinkat(folder.fileDescriptor, url.lastPathComponent, directory ? AT_REMOVEDIR : 0) == 0
            else { throw ioError() }
        }
    }
}
