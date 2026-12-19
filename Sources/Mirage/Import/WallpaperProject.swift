import Foundation

/// Read only project metadata and ordinary media files. A scene package, an executable,
/// or an external path in a manifest is never opened as wallpaper content.
struct WallpaperProject {
    let folder: URL
    let type: String
    let title: String
    let entry: String?
    let preview: String?
    let item: WorkshopItem?
    let properties: [String: [String: Any]]

    init(folder: URL) throws {
        let manifest = try Self.file(in: folder, named: "project.json")
        guard let size = try manifest.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...2_097_152).contains(size),
              let data = try? Data(contentsOf: manifest),
              let project = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MediaError.unreadable("The project.json file is missing, too large or unreadable.")
        }
        self.folder = folder
        type = (project["type"] as? String)?.lowercased() ?? ""
        let name = (project["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = name.isEmpty ? Importer.prettyName(folder.lastPathComponent) : String(name.prefix(256))
        entry = (project["file"] as? String)?.replacingOccurrences(of: "\\", with: "/")
        preview = (project["preview"] as? String)?.replacingOccurrences(of: "\\", with: "/")
        let workshop = project["workshopid"] as? String ?? (project["workshopid"] as? NSNumber)?.stringValue
        item = WorkshopItem(folder.lastPathComponent) ?? workshop.flatMap(WorkshopItem.init)
        let general = project["general"] as? [String: Any]
        let raw = general?["properties"] as? [String: Any] ?? [:]
        properties = raw.compactMapValues { $0 as? [String: Any] }
    }

    static func file(in root: URL, named path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, !path.contains("\0"), !path.contains(":"),
              !parts.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }) else {
            throw MediaError.unreadable("The project refers to a file outside its folder.")
        }
        var url = root
        for part in parts {
            url.appendPathComponent(String(part))
            guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
                  values.isSymbolicLink == false else {
                throw MediaError.unreadable("“\(path)” is missing or is a symbolic link.")
            }
        }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MediaError.unreadable("The project needs a regular file at “\(path)”.")
        }
        return url
    }

    /// A web page may load any of its other local assets. Keep that whole tree self-contained.
    static func checkWebFolder(_ folder: URL) throws {
        var failed = false
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let contents = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                           errorHandler: { _, _ in failed = true; return false }) else {
            throw MediaError.unreadable("Mirage can't read this web folder.")
        }
        for case let file as URL in contents {
            let values = try file.resourceValues(forKeys: Set(keys))
            guard values.isSymbolicLink == false, values.isDirectory == true || values.isRegularFile == true else {
                throw MediaError.unsupported("Use a self-contained HTML folder without links or special files.")
            }
        }
        if failed { throw MediaError.unreadable("Mirage can't read every file in this web folder.") }
    }

    /// Preserve the exact key used by the author's JavaScript, including case.
    var toggles: [ProjectToggle] {
        let names = [
            "clock": "Clock", "time": "Time", "date": "Date", "seconds": "Seconds",
            "24hour": "24-hour time", "24hours": "24-hour time", "24h": "24-hour time",
            "sound": "Sound", "audio": "Audio", "music": "Music", "bgm": "Background music",
            "backgroundmusic": "Background music", "dayofweek": "Day of the week", "weekday": "Weekday"
        ]
        return properties.keys.sorted().compactMap { key in
            guard let field = properties[key], field["type"] as? String == "bool",
                  let enabled = field["value"] as? Bool else { return nil }
            var token = key.lowercased().filter { $0.isLetter || $0.isNumber }
            for prefix in ["show", "enable", "display", "use", "play"] where token.hasPrefix(prefix) {
                token = String(token.dropFirst(prefix.count))
                break
            }
            guard let label = names[token] else { return nil }
            return ProjectToggle(id: key, label: label, enabled: enabled)
        }
    }

    var suggestedClock: ClockSettings {
        let enabled = Set(toggles.filter(\.enabled).map(\.label))
        let time = enabled.contains("Time") || enabled.contains("Clock")
        let date = enabled.contains("Date")
        return ClockSettings(face: time ? (date ? .timeAndDate : .time) : (date ? .date : .off),
                             use24Hour: enabled.contains("24-hour time"))
    }

    /// Only accept a single unambiguous loose asset. Never substitute a Workshop thumbnail.
    func standaloneFile(extensions: Set<String>, subfolders: [String]) -> URL? {
        var result: URL?
        for directory in [""] + subfolders {
            let root = directory.isEmpty ? folder : folder.appendingPathComponent(directory)
            guard let info = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink == false,
                  let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                              options: [.skipsHiddenFiles]) else { continue }
            for file in children where extensions.contains(file.pathExtension.lowercased()) {
                let name = file.deletingPathExtension().lastPathComponent.lowercased()
                let relative = directory.isEmpty ? file.lastPathComponent : directory + "/" + file.lastPathComponent
                guard !(name.hasPrefix("preview") || name.hasPrefix("thumb") || name == "poster"),
                      relative.lowercased() != preview?.lowercased(),
                      let safe = try? Self.file(in: folder, named: relative) else { continue }
                guard result == nil else { return nil }
                result = safe
            }
        }
        return result
    }
}
