import AppKit

/// Runs inside Mirage Engine. Owns the desktop windows: which wallpaper plays on which display,
/// and when it plays. Reads what to show from state.json and the library, and never edits the library.
@MainActor
final class WallpaperPlayer {
    private(set) var displays: [DisplayInfo] = []
    private(set) var assignments = DisplayAssignments()
    private(set) var userPaused = false
    private(set) var status: PlaybackStatus = .idle

    /// Status, pause or the wallpaper changed (the menu bar icon listens).
    var onChange: (@MainActor () -> Void)?
    /// Nothing is assigned any more, so the engine can quit.
    var onEmpty: (@MainActor () -> Void)?

    private let library: LibraryStore
    private let monitor = SystemMonitor()
    private var surfaces: [String: DisplaySurface] = [:]
    private var screenOrder: [String] = []
    private var coveredDisplays: Set<String> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var coverageTimer: Timer?
    private var rotationTimer: Timer?
    private var rotationMinutes = 0
    private var reevaluatePending = false
    private var syncedStills: [String: UUID] = [:]
    private var started = false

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
        monitor.onChange = { [weak self] in self?.scheduleReevaluate() }
        monitor.start()

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.reconcile() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.checkCoverageSoon() }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.checkCoverageSoon() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.reconcile() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.reconcile() }
        reconcile()
    }

    private func observe(_ center: NotificationCenter,
                         _ name: Notification.Name,
                         _ handler: @escaping @Sendable @MainActor (WallpaperPlayer) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    // MARK: State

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

    // MARK: Actions from the menu bar menu

    func setWallpaper(_ id: UUID, on displayKey: String?) {
        assignments.set(id, displayKey: displayKey)
        userPaused = false
        saveState()
        reconcile()
    }

    func togglePause() {
        userPaused.toggle()
        saveState()
        refreshCoverage()
        applyPlayback()
        onChange?()
    }

    func shuffle() {
        guard let pick = WallpaperPicker.next(from: library.wallpapers, current: primaryWallpaperID) else { return }
        setWallpaper(pick.id, on: nil)
    }

    /// Clears every display. The engine quits right after.
    func turnOff() {
        assignments = DisplayAssignments()
        saveState()
        reconcile()
    }

    // MARK: Messages from the Mirage app

    /// state.json changed: a new wallpaper, pause, or everything turned off.
    func reloadState() {
        let state = EngineState.load(paths: library.paths)
        let assignmentsChanged = state.assignments != assignments
        guard assignmentsChanged || state.userPaused != userPaused else { return }
        userPaused = state.userPaused
        if assignmentsChanged {
            assignments = state.assignments
            // A wallpaper the app added a moment ago may not be in our copy of the library yet.
            if assignments.allIDs.contains(where: { library.wallpaper($0) == nil }) {
                library.reload()
            }
            reconcile()
        } else {
            refreshCoverage()
            applyPlayback()
            onChange?()
        }
    }

    /// The app saved library.json: a rename, favorite, new options, or a wallpaper was removed.
    func reloadLibrary() {
        library.reload()
        reconcile()
    }

    /// Live slider changes from the inspector, sent before the library is saved.
    func applyOptions(_ info: [AnyHashable: Any]) {
        guard let raw = info["id"] as? String, let id = UUID(uuidString: raw) else { return }
        library.update(id, persist: false) { wallpaper in
            if let name = info["scaling"] as? String, let scaling = Scaling(rawValue: name) {
                wallpaper.scaling = scaling
            }
            if let speed = info["speed"] as? Double { wallpaper.speed = speed }
            if let volume = info["volume"] as? Double { wallpaper.volume = volume }
        }
        guard let wallpaper = library.wallpaper(id) else { return }
        let owners = audioOwners()
        for (key, surface) in surfaces where surface.wallpaperID == id {
            surface.apply(playbackOptions(for: wallpaper, key: key, owners: owners))
        }
    }

    /// A setting changed in the app. The values come with the message, so there's
    /// no wait for preferences to sync between the two apps.
    func preferencesChanged(_ info: [AnyHashable: Any]) {
        for (rawKey, value) in info {
            guard let name = rawKey as? String, let number = value as? Int else { continue }
            Pref.overrides[name] = number
        }
        scheduleReevaluate()
    }

    func postStatus() {
        EngineLink.post(.status, ["status": status.code])
    }

    // MARK: Reconciling windows with screens and assignments

    func reconcile() {
        let keyed = NSScreen.keyed()
        screenOrder = keyed.map { $0.key }
        let infos = DisplayInfo.current()
        if infos != displays { displays = infos }

        let present = Set(screenOrder)
        for (key, surface) in surfaces where !present.contains(key) {
            surface.close()
            surfaces[key] = nil
        }

        refreshCoverage()
        let inputs = currentInputs()
        let owners = audioOwners()
        let aboveIcons = Pref.bool(Pref.hideDesktopIcons)

        for entry in keyed {
            let key = entry.key
            guard let id = assignments.wallpaperID(for: key),
                  let wallpaper = library.wallpaper(id),
                  let source = library.mediaSource(for: wallpaper) else {
                if let surface = surfaces.removeValue(forKey: key) { surface.close() }
                continue
            }
            let surface = surfaces[key] ?? DisplaySurface(screen: entry.screen, key: key)
            surfaces[key] = surface
            surface.place(on: entry.screen, aboveIcons: aboveIcons)
            let play = PlaybackPolicy.shouldPlay(inputs, covered: coveredDisplays.contains(key))
            surface.show(id: id,
                         source: source,
                         options: playbackOptions(for: wallpaper, key: key, owners: owners),
                         playing: play) { [weak self] renderer in
                self?.attachHooks(renderer, wallpaperID: id)
            }
        }

        applyPlayback()
        syncSystemWallpaper()
        updateRotationTimer()
        onChange?()
        if assignments.isEmpty { onEmpty?() }
    }

    private func attachHooks(_ renderer: RendererView, wallpaperID id: UUID) {
        // Websites and WebM get their thumbnail from the desktop the first time they play.
        let store = library
        renderer.onSnapshot = { [weak store] image in
            store?.storeSnapshot(image, for: id)
        }
    }

    /// Only one display plays a wallpaper's sound, so the same video on two screens doesn't echo.
    private func audioOwners() -> Set<String> {
        var claimed = Set<UUID>()
        var owners = Set<String>()
        for key in screenOrder {
            guard let id = assignments.wallpaperID(for: key), !claimed.contains(id) else { continue }
            claimed.insert(id)
            owners.insert(key)
        }
        return owners
    }

    private func playbackOptions(for wallpaper: Wallpaper, key: String, owners: Set<String>) -> PlaybackOptions {
        let audible = owners.contains(key) && !Pref.bool(Pref.muteAll)
        return PlaybackOptions(scaling: wallpaper.scaling,
                               speed: wallpaper.speed,
                               volume: audible ? wallpaper.volume : 0)
    }

    // MARK: Playback policy

    private func currentInputs() -> PolicyInputs {
        var inputs = PolicyInputs()
        inputs.userPaused = userPaused
        inputs.systemIdle = monitor.systemIdle
        inputs.onBattery = monitor.onBattery
        inputs.lowPowerMode = monitor.lowPowerMode
        inputs.thermalPressure = monitor.thermalPressure
        inputs.pauseOnBattery = Pref.bool(Pref.pauseOnBattery)
        inputs.pauseInLowPower = Pref.bool(Pref.pauseInLowPower)
        inputs.pauseWhenHot = Pref.bool(Pref.pauseWhenHot)
        inputs.pauseWhenCovered = Pref.bool(Pref.pauseWhenCovered)
        return inputs
    }

    private func applyPlayback() {
        let inputs = currentInputs()
        var anyPlaying = false
        for (key, surface) in surfaces {
            let play = PlaybackPolicy.shouldPlay(inputs, covered: coveredDisplays.contains(key))
            surface.setPlaying(play)
            if play { anyPlaying = true }
        }

        let next: PlaybackStatus
        if surfaces.isEmpty {
            next = .idle
        } else if let reason = PlaybackPolicy.globalPauseReason(inputs) {
            next = .paused(reason)
        } else if anyPlaying {
            next = .playing
        } else {
            next = .paused(.covered)
        }
        if next != status {
            status = next
            postStatus()
            onChange?()
        }

        let watchCoverage = inputs.pauseWhenCovered
            && !surfaces.isEmpty
            && PlaybackPolicy.globalPauseReason(inputs) == nil
        setCoverageTimer(running: watchCoverage)
    }

    private func scheduleReevaluate() {
        guard !reevaluatePending else { return }
        reevaluatePending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reevaluatePending = false
            self.reevaluate()
        }
    }

    /// Settings or system state changed: re-apply without rebuilding windows.
    private func reevaluate() {
        let aboveIcons = Pref.bool(Pref.hideDesktopIcons)
        let owners = audioOwners()
        for (key, surface) in surfaces {
            surface.setAboveIcons(aboveIcons)
            if let id = surface.wallpaperID, let wallpaper = library.wallpaper(id) {
                surface.apply(playbackOptions(for: wallpaper, key: key, owners: owners))
            }
        }
        refreshCoverage()
        applyPlayback()
        syncSystemWallpaper()
        updateRotationTimer()
    }

    // MARK: Coverage

    private func refreshCoverage() {
        guard Pref.bool(Pref.pauseWhenCovered) else {
            coveredDisplays = []
            return
        }
        let screens = NSScreen.keyed().map { (key: $0.key, visibleFrame: $0.screen.visibleFrame) }
        coveredDisplays = monitor.coveredDisplayKeys(screens)
    }

    private func coverageTick() {
        let before = coveredDisplays
        refreshCoverage()
        if before != coveredDisplays { applyPlayback() }
    }

    /// Space switches and app activations animate, so look twice.
    private func checkCoverageSoon() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self?.coverageTick()
            try? await Task.sleep(nanoseconds: 700_000_000)
            self?.coverageTick()
        }
    }

    private func setCoverageTimer(running: Bool) {
        if running {
            guard coverageTimer == nil else { return }
            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.coverageTick()
                }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            coverageTimer = timer
        } else if let timer = coverageTimer {
            timer.invalidate()
            coverageTimer = nil
        }
    }

    // MARK: Shuffle timer

    private func updateRotationTimer() {
        let minutes = Pref.int(Pref.rotationMinutes)
        if minutes == rotationMinutes, (minutes == 0) == (rotationTimer == nil) { return }
        rotationTimer?.invalidate()
        rotationTimer = nil
        rotationMinutes = minutes
        guard minutes > 0 else { return }
        let timer = Timer(timeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rotate()
            }
        }
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    private func rotate() {
        guard !userPaused, !monitor.systemIdle, library.wallpapers.count > 1 else { return }
        shuffle()
    }

    // MARK: Regular macOS wallpaper

    private func syncSystemWallpaper() {
        guard Pref.bool(Pref.syncSystemWallpaper) else { return }
        for entry in NSScreen.keyed() {
            let key = entry.key
            guard let id = assignments.wallpaperID(for: key),
                  syncedStills[key] != id,
                  let wallpaper = library.wallpaper(id) else { continue }
            syncedStills[key] = id
            let source = library.mediaSource(for: wallpaper)
            let paths = library.paths
            Task { @MainActor [weak self] in
                guard let still = await StillMaker.still(for: id, source: source, paths: paths) else {
                    self?.syncedStills[key] = nil
                    return
                }
                guard let self, self.assignments.wallpaperID(for: key) == id,
                      let target = NSScreen.keyed().first(where: { $0.key == key })?.screen else { return }
                SystemWallpaper.set(still, on: target)
            }
        }
    }

    // MARK: Saving

    /// Changes made from the engine's own menu (or the shuffle timer) are written for the app to see.
    private func saveState() {
        EngineState(assignments: assignments, userPaused: userPaused).save(paths: library.paths)
        EngineLink.post(.stateChanged)
    }
}
