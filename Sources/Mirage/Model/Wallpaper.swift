import Foundation

// MARK: - Kinds of wallpaper

enum WallpaperKind: String, Codable, CaseIterable, Sendable {
    /// MP4 / MOV / M4V, plus GIFs that were converted to MP4 on import.
    case video
    /// WebM, which AVFoundation can't decode, so it plays through WebKit.
    case webVideo
    /// A still image.
    case image
    /// A live web page.
    case website
    /// A local HTML wallpaper (a folder with index.html, or a Wallpaper Engine web project).
    case webFolder
    /// A local 2D Wallpaper Engine package, interpreted by Mirage.
    case scene

    var label: String {
        switch self {
        case .video: return "Video"
        case .webVideo: return "WebM Video"
        case .image: return "Still Image"
        case .website: return "Website"
        case .webFolder: return "HTML Wallpaper"
        case .scene: return "Scene"
        }
    }

    var symbol: String {
        switch self {
        case .video, .webVideo: return "film"
        case .image: return "photo"
        case .website: return "globe"
        case .webFolder: return "chevron.left.forwardslash.chevron.right"
        case .scene: return "square.3.layers.3d"
        }
    }

    var isVideo: Bool { self == .video || self == .webVideo }
    var isWeb: Bool { self == .website || self == .webFolder }
}

enum Scaling: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill, fit, stretch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fill: return "Fill"
        case .fit: return "Fit"
        case .stretch: return "Stretch"
        }
    }

    var cssObjectFit: String {
        switch self {
        case .fill: return "cover"
        case .fit: return "contain"
        case .stretch: return "fill"
        }
    }
}

// MARK: - Wallpaper

struct Wallpaper: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var kind: WallpaperKind
    var dateAdded: Date
    /// File (or folder, for web wallpapers) inside the library's media folder.
    var storedName: String? = nil
    /// HTML page to load: the player page for WebM, or the entry page inside a web folder.
    var entryFile: String? = nil
    /// Page address for `.website`.
    var remoteURL: URL? = nil
    var duration: Double? = nil
    var pixelWidth: Int? = nil
    var pixelHeight: Int? = nil
    var fileSize: Int64? = nil
    var originalFileName: String? = nil
    /// Page the file was downloaded from, when macOS recorded it.
    var sourceURL: String? = nil
    /// Original format when the file was converted on import (e.g. "GIF").
    var convertedFrom: String? = nil
    var isFavorite: Bool = false
    var scaling: Scaling = .fill
    var speed: Double = 1.0
    var volume: Double = 0.0
    /// nil for legacy imports, WebM, and projects where audio is dynamic.
    var hasAudio: Bool? = nil
    var clock = ClockSettings()
    var workshopID: String? = nil
    var projectToggles: [ProjectToggle] = []
    var cyberDeck: CyberDeckSettings? = nil
    var soundtrackName: String? = nil
    var isSceneMedia = false
    var sceneNotes: String? = nil
}

extension Wallpaper {
    /// Lenient decoding so older or hand-edited library files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(WallpaperKind.self, forKey: .kind)
        dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
        storedName = try c.decodeIfPresent(String.self, forKey: .storedName)
        entryFile = try c.decodeIfPresent(String.self, forKey: .entryFile)
        remoteURL = try c.decodeIfPresent(URL.self, forKey: .remoteURL)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        pixelWidth = try c.decodeIfPresent(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decodeIfPresent(Int.self, forKey: .pixelHeight)
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize)
        originalFileName = try c.decodeIfPresent(String.self, forKey: .originalFileName)
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL)
        convertedFrom = try c.decodeIfPresent(String.self, forKey: .convertedFrom)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        scaling = try c.decodeIfPresent(Scaling.self, forKey: .scaling) ?? .fill
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.0
        hasAudio = try c.decodeIfPresent(Bool.self, forKey: .hasAudio)
        clock = (try? c.decode(ClockSettings.self, forKey: .clock)) ?? ClockSettings()
        workshopID = try c.decodeIfPresent(String.self, forKey: .workshopID)
        projectToggles = (try? c.decode([ProjectToggle].self, forKey: .projectToggles)) ?? []
        cyberDeck = try? c.decode(CyberDeckSettings.self, forKey: .cyberDeck)
        soundtrackName = try c.decodeIfPresent(String.self, forKey: .soundtrackName)
        sceneNotes = try c.decodeIfPresent(String.self, forKey: .sceneNotes)
        isSceneMedia = try c.decodeIfPresent(Bool.self, forKey: .isSceneMedia) ?? false
    }

    /// Used to skip files that are already in the library.
    var importSignature: String? {
        if let workshopID { return "workshop:\(workshopID)" }
        guard let originalFileName, let fileSize else { return nil }
        return "\(originalFileName)|\(fileSize)"
    }

    var qualityBadge: String? {
        guard let width = pixelWidth, let height = pixelHeight, width > 0, height > 0 else { return nil }
        let longEdge = max(width, height)
        if longEdge >= 7000 { return "8K" }
        if longEdge >= 5000 { return "5K" }
        if longEdge >= 3800 { return "4K" }
        if longEdge >= 2500 { return "2K" }
        if longEdge >= 1900 { return "HD" }
        return nil
    }

    var durationLabel: String? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        let total = max(1, Int(duration.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var sizeLabel: String? {
        guard let fileSize, fileSize > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var sourceHost: String? {
        guard let sourceURL else { return nil }
        return URL(string: sourceURL)?.displayHost
    }

    var formatLabel: String {
        switch kind {
        case .website: return "Website"
        case .webFolder: return "HTML"
        case .scene: return "Scene · PKG"
        case .webVideo: return "WebM"
        case .video, .image:
            if let convertedFrom { return convertedFrom }
            let ext = storedName.map { URL(fileURLWithPath: $0).pathExtension.uppercased() } ?? ""
            return ext.isEmpty ? kind.label : ext
        }
    }

    var metadataLine: String {
        var parts: [String] = [formatLabel]
        if let quality = qualityBadge { parts.append(quality) }
        if let duration = durationLabel { parts.append(duration) }
        if kind == .website, let host = remoteURL?.displayHost {
            parts.append(host)
        } else if let size = sizeLabel {
            parts.append(size)
        }
        return parts.joined(separator: " · ")
    }

    var detailRows: [DetailRow] {
        var rows = [DetailRow(label: "Type", value: kind.label), DetailRow(label: "Format", value: formatLabel)]
        if let width = pixelWidth, let height = pixelHeight, width > 0, height > 0 {
            rows.append(DetailRow(label: "Resolution", value: "\(width) × \(height)"))
        }
        if let duration = durationLabel { rows.append(DetailRow(label: "Length", value: duration)) }
        if let size = sizeLabel { rows.append(DetailRow(label: "Size", value: size)) }
        rows.append(DetailRow(label: "Added", value: dateAdded.formatted(date: .abbreviated, time: .omitted)))
        if let host = sourceHost { rows.append(DetailRow(label: "Source", value: host)) }
        if let remoteURL { rows.append(DetailRow(label: "Address", value: remoteURL.absoluteString)) }
        return rows
    }
}

struct DetailRow: Identifiable, Sendable {
    let label: String
    let value: String
    var id: String { label }
}

extension URL {
    /// Host without a leading "www.", for display.
    var displayHost: String? {
        guard let host = URLComponents(url: self, resolvingAgainstBaseURL: false)?.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - Playback

struct PlaybackOptions: Equatable, Sendable {
    var scaling: Scaling
    var speed: Double
    /// 0...1, already resolved for "mute all" and which display carries audio.
    var volume: Double
    var clock = ClockSettings()
    var projectToggles: [ProjectToggle] = []
    var cyberDeck: CyberDeckSettings? = nil
    var soundtrack: URL? = nil
}

struct ProjectToggle: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let label: String
    var enabled: Bool
}

struct ClockSettings: Codable, Equatable, Hashable, Sendable {
    enum Face: String, CaseIterable, Codable, Sendable {
        case off = "Off", time = "Time", timeAndDate = "Time & Date", date = "Date"
    }

    enum Position: String, CaseIterable, Codable, Sendable {
        case topLeft = "Top Left", topCenter = "Top Center", topRight = "Top Right"
        case center = "Center"
        case bottomLeft = "Bottom Left", bottomCenter = "Bottom Center", bottomRight = "Bottom Right"
    }

    var face: Face = .off
    var position: Position = .topCenter
    var use24Hour = false
}

/// What each screen should be showing.
enum MediaSource: Equatable, Sendable {
    case video(URL)
    case image(URL)
    case scene(URL)
    case webVideo(page: URL, readAccess: URL)
    case localWeb(page: URL, readAccess: URL)
    case website(URL)
}

struct DisplayAssignments: Codable, Equatable, Sendable {
    /// Wallpaper used on every display that doesn't have its own.
    var allDisplays: UUID?
    var perDisplay: [String: UUID] = [:]

    func wallpaperID(for displayKey: String) -> UUID? {
        perDisplay[displayKey] ?? allDisplays
    }

    var isEmpty: Bool { allDisplays == nil && perDisplay.isEmpty }

    mutating func set(_ id: UUID?, displayKey: String?) {
        if let displayKey {
            perDisplay[displayKey] = id
        } else {
            allDisplays = id
            perDisplay.removeAll()
        }
    }

    mutating func remove(_ id: UUID) {
        if allDisplays == id { allDisplays = nil }
        perDisplay = perDisplay.filter { $0.value != id }
    }
}

struct DisplayInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isPrimary: Bool
    let pixelWidth: Int
    let pixelHeight: Int
}

enum PlaybackStatus: Equatable, Sendable {
    case idle
    case playing
    case paused(PauseReason)

    var label: String {
        switch self {
        case .idle: return "No live wallpaper set"
        case .playing: return "Playing"
        case .paused(let reason): return reason.label
        }
    }

    var shortLabel: String {
        switch self {
        case .idle: return "Off"
        case .playing: return "Playing"
        case .paused(let reason): return reason.shortLabel
        }
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}

enum SidebarItem: Hashable, Sendable {
    case all, favorites, videos, web, images, scenes, discover, settings
}
