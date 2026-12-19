import AppKit
import Combine

/// The Mirage window's handle on the desktop. Mirage Engine, a separate background app, does the
/// playing, so the wallpaper keeps going after this app quits. This class writes what should play
/// to state.json, nudges the engine, and shows the status the engine reports back.
@MainActor
final class DesktopController: ObservableObject {
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var assignments = DisplayAssignments()
    @Published private(set) var userPaused = false
    @Published private(set) var status: PlaybackStatus = .idle
    @Published private(set) var engineRunning = false

    private let library: LibraryStore
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var sentPreferences: [String: Int] = [:]
    private var started = false

    /// Settings the engine uses. When one changes here, the new values are sent along.
    private static let enginePreferenceKeys = [
        Pref.pauseOnBattery, Pref.pauseInLowPower, Pref.pauseWhenCovered, Pref.pauseWhenHot,
        Pref.syncSystemWallpaper, Pref.hideDesktopIcons, Pref.muteAll,
        Pref.rotationMinutes, Pref.rotationFavoritesOnly,
    ]

    init(library: LibraryStore) {
        self.library = library
        let state = EngineState.load(paths: library.paths)
        assignments = state.assignments
        userPaused = state.userPaused
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        displays = DisplayInfo.current()
        sentPreferences = Self.enginePreferences()
        engineRunning = EngineLink.isEngineRunning

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { controller, _ in
            controller.refreshDisplays()
        }
        observe(NotificationCenter.default, UserDefaults.didChangeNotification) { controller, _ in
            controller.passOnPreferences()
        }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, EngineLink.Message.stateChanged.name) { controller, _ in
            controller.reloadState()
        }
        observe(distributed, EngineLink.Message.status.name) { controller, note in
            controller.receiveStatus(note.userInfo)
        }
        observe(distributed, EngineLink.Message.thumbnailChanged.name) { controller, note in
            guard let raw = note.userInfo?["id"] as? String, let id = UUID(uuidString: raw),
                  controller.library.wallpaper(id) != nil else { return }
            controller.library.bumpThumbnail(id)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didLaunchApplicationNotification) { controller, note in
            if DesktopController.isEngine(note) { controller.engineRunning = true }
        }
        observe(workspace, NSWorkspace.didTerminateApplicationNotification) { controller, note in
            if DesktopController.isEngine(note) { controller.engineStopped() }
        }

        if !EngineState.fileExists(library.paths) {
            // First launch since the engine arrived: move what Mirage 1.0 saved into state.json.
            EngineState(assignments: assignments, userPaused: userPaused).save(paths: library.paths)
        }
        if !assignments.isEmpty {
            EngineLink.launchEngine()
        }
        EngineLink.post(.statusRequest)
    }

    private func observe(_ center: NotificationCenter,
                         _ name: Notification.Name,
                         _ handler: @escaping @Sendable @MainActor (DesktopController, Notification) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self, note)
            }
        }
        observers.append((center, token))
    }

    private static func isEngine(_ note: Notification) -> Bool {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == EngineLink.engineBundleID
    }

    // MARK: Public state

    var primaryWallpaperID: UUID? {
        if let primary = displays.first(where: { $0.isPrimary }) {
            return assignments.wallpaperID(for: primary.id)
        }
        return assignments.allDisplays
    }

    var activeWallpaperIDs: Set<UUID> {
        Set(displays.compactMap { assignments.wallpaperID(for: $0.id) })
    }

    var activeDisplayCount: Int {
        displays.filter { assignments.wallpaperID(for: $0.id) != nil }.count
    }

    func wallpaperID(onDisplay key: String) -> UUID? {
        assignments.wallpaperID(for: key)
    }

    /// True when `id` is showing on `displayKey`, or on every display when `displayKey` is nil.
    func isShowing(_ id: UUID, on displayKey: String?) -> Bool {
        if let displayKey { return assignments.wallpaperID(for: displayKey) == id }
        guard !displays.isEmpty else { return false }
        return displays.allSatisfy { assignments.wallpaperID(for: $0.id) == id }
    }

    // MARK: Actions

    func setWallpaper(_ id: UUID, on displayKey: String?) {
        assignments.set(id, displayKey: displayKey)
        userPaused = false
        saveState()
    }

    /// Turns live wallpaper off everywhere; the engine quits and the regular macOS wallpaper shows.
    func clearAll() {
        assignments = DisplayAssignments()
        saveState()
    }

    func togglePause() {
        userPaused.toggle()
        if userPaused { status = .paused(.user) }
        saveState()
    }

    func shuffle() {
        guard let pick = WallpaperPicker.next(from: library.wallpapers, current: primaryWallpaperID) else { return }
        setWallpaper(pick.id, on: nil)
    }

    func wallpaperRemoved(_ id: UUID) {
        guard assignments.allIDs.contains(id) else { return }
        assignments.remove(id)
        saveState()
    }

    /// Sends fill/fit, speed and sound straight to the engine, so the sliders feel live
    /// before the library is saved.
    func wallpaperOptionsChanged(_ id: UUID) {
        guard assignments.allIDs.contains(id), let wallpaper = library.wallpaper(id) else { return }
        EngineLink.post(.optionsChanged, [
            "id": id.uuidString,
            "scaling": wallpaper.scaling.rawValue,
            "speed": wallpaper.speed,
            "volume": wallpaper.volume,
        ])
    }

    // MARK: Talking to the engine

    private func saveState() {
        EngineState(assignments: assignments, userPaused: userPaused).save(paths: library.paths)
        EngineLink.post(.stateChanged)
        if assignments.isEmpty {
            status = .idle
        } else {
            EngineLink.launchEngine()
        }
    }

    /// The engine changed state.json (its menu, or the shuffle timer).
    private func reloadState() {
        let state = EngineState.load(paths: library.paths)
        if state.assignments != assignments { assignments = state.assignments }
        if state.userPaused != userPaused { userPaused = state.userPaused }
        if assignments.isEmpty, status != .idle { status = .idle }
    }

    /// userInfo: status, plus running = false when the engine is quitting.
    private func receiveStatus(_ info: [AnyHashable: Any]?) {
        guard let info, let code = info["status"] as? String else { return }
        let next = PlaybackStatus(code: code)
        if next != status { status = next }
        let running = (info["running"] as? Bool) ?? true
        if running != engineRunning { engineRunning = running }
    }

    /// Checked when Settings opens; macOS doesn't always announce background apps quitting.
    func refreshEngineRunning() {
        let running = EngineLink.isEngineRunning
        if running != engineRunning { engineRunning = running }
    }

    private func engineStopped() {
        engineRunning = false
        status = .idle
        reloadState()
    }

    private func refreshDisplays() {
        let infos = DisplayInfo.current()
        if infos != displays { displays = infos }
    }

    private func passOnPreferences() {
        let current = Self.enginePreferences()
        guard current != sentPreferences else { return }
        sentPreferences = current
        var info: [AnyHashable: Any] = [:]
        for (key, value) in current { info[key] = value }
        EngineLink.post(.prefsChanged, info)
    }

    private static func enginePreferences() -> [String: Int] {
        var values: [String: Int] = [:]
        for key in enginePreferenceKeys {
            values[key] = UserDefaults.standard.integer(forKey: key)
        }
        return values
    }
}
