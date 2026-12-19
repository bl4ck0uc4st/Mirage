import AppKit

/// Mirage runs as two apps built from the same code:
///
/// - **Mirage**: the window (library, Discover, Settings). Quitting it doesn't stop the wallpaper.
/// - **Mirage Engine**: a small background app inside Mirage.app that plays the wallpaper,
///   owns the menu bar icon, and starts at login.
///
/// What should play lives in state.json. Whoever changes it writes the file and posts
/// `stateChanged`; the other side reads it again. The engine reports how playback is going
/// with `status`.
enum EngineLink {
    static let appBundleID = "io.github.bl4ck0uc4st.Mirage"
    static let engineBundleID = "io.github.bl4ck0uc4st.Mirage.Engine"

    /// True inside Mirage Engine. Both bundles hold the same program; the bundle decides its role.
    static var isEngineProcess: Bool {
        Bundle.main.bundleIdentifier == engineBundleID
    }

    enum Message: String {
        /// state.json changed.
        case stateChanged
        /// library.json was saved.
        case libraryChanged
        /// The player generated the missing artwork of a web wallpaper.
        case thumbnailChanged
        /// A setting the engine uses changed. userInfo holds the current values.
        case prefsChanged
        /// Live fill/fit, speed or sound change from the inspector. userInfo: id, scaling, speed, volume.
        case optionsChanged
        /// From the engine. userInfo: status (see `PlaybackStatus.code`).
        case status
        /// Asks the engine to post its status.
        case statusRequest
        case musicRequest, musicStatus

        var name: Notification.Name {
            Notification.Name("io.github.bl4ck0uc4st.Mirage.\(rawValue)")
        }
    }

    static func post(_ message: Message, _ info: [AnyHashable: Any]? = nil) {
        DistributedNotificationCenter.default().postNotificationName(message.name,
                                                                    object: nil,
                                                                    userInfo: info,
                                                                    deliverImmediately: true)
    }

    // MARK: Finding each other

    /// Mirage.app/Contents/Library/LoginItems/Mirage Engine.app
    static var engineURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/Mirage Engine.app", isDirectory: true)
    }

    /// From inside the engine: the Mirage.app it ships in.
    static var appURL: URL? {
        let outer = Bundle.main.bundleURL
            .deletingLastPathComponent() // LoginItems
            .deletingLastPathComponent() // Library
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // Mirage.app
        if outer.pathExtension == "app" { return outer }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID)
    }

    static var isEngineRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: engineBundleID).isEmpty
    }

    /// Only the window app opens the engine. Keep its handoff alive if the user
    /// immediately closes the window after setting the first wallpaper.
    @MainActor private(set) static var launchPending = false
    @MainActor static var launchDidFinish: (@MainActor () -> Void)?

    /// Starts Mirage Engine in the background unless it's already running.
    @MainActor
    static func launchEngine() {
        guard !MirageUninstaller.inProgress, !launchPending, !isEngineRunning else { return }
        let url = engineURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSLog("Mirage: the background player is missing from the app (\(url.path)). Build with build.sh.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        launchPending = true
        // Submit immediately. If Quit follows Set in the same event, AppKit can
        // enter a nested modal run loop before queued main-actor tasks get a turn.
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                NSLog("Mirage: couldn't start the background player: \(error.localizedDescription)")
            } else {
                post(.stateChanged)
                post(.statusRequest)
            }
            RunLoop.main.perform(inModes: [.default, .modalPanel]) {
                MainActor.assumeIsolated {
                    launchPending = false
                    launchDidFinish?()
                }
            }
        }
    }

    /// Opens the Mirage window (used by the engine's menu).
    @MainActor
    static func openApp() {
        guard let url = appURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                NSLog("Mirage: couldn't open Mirage: \(error.localizedDescription)")
            }
        }
    }
}

/// What should be on the desktop, shared by both apps through state.json.
struct EngineState: Codable, Equatable {
    var assignments = DisplayAssignments()
    var userPaused = false

    static func fileURL(_ paths: LibraryPaths) -> URL {
        paths.root.appendingPathComponent("state.json")
    }

    static func fileExists(_ paths: LibraryPaths) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(paths).path)
    }

    static func load(paths: LibraryPaths) -> EngineState {
        if let data = try? Data(contentsOf: fileURL(paths)),
           let state = try? JSONDecoder().decode(EngineState.self, from: data) {
            return state
        }
        // Mirage 1.0 kept this in its preferences.
        var state = EngineState()
        if let data = UserDefaults.standard.data(forKey: Pref.assignments),
           let saved = try? JSONDecoder().decode(DisplayAssignments.self, from: data) {
            state.assignments = saved
        }
        state.userPaused = Pref.bool(Pref.userPaused)
        return state
    }

    func save(paths: LibraryPaths) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: EngineState.fileURL(paths), options: .atomic)
    }
}

extension DisplayAssignments {
    /// Every wallpaper assigned anywhere.
    var allIDs: Set<UUID> {
        var ids = Set(perDisplay.values)
        if let allDisplays { ids.insert(allDisplays) }
        return ids
    }
}

extension PlaybackStatus {
    /// Compact form sent from the engine to the app.
    var code: String {
        switch self {
        case .idle: return "idle"
        case .playing: return "playing"
        case .paused(let reason): return "paused." + reason.rawValue
        }
    }

    init(code: String) {
        let prefix = "paused."
        if code == "playing" {
            self = .playing
        } else if code.hasPrefix(prefix), let reason = PauseReason(rawValue: String(code.dropFirst(prefix.count))) {
            self = .paused(reason)
        } else {
            self = .idle
        }
    }
}

enum WallpaperPicker {
    /// The next wallpaper for Shuffle: from favorites when there are at least two
    /// (and the setting is on), and never the one already showing.
    static func next(from wallpapers: [Wallpaper], current: UUID?) -> Wallpaper? {
        var pool = wallpapers
        if Pref.bool(Pref.rotationFavoritesOnly) {
            let favorites = wallpapers.filter { $0.isFavorite }
            if favorites.count >= 2 { pool = favorites }
        }
        let choices = pool.filter { $0.id != current }
        return choices.randomElement() ?? pool.randomElement()
    }
}
