import AppKit

extension PlaybackPolicy {
    /// Only an actual playing peer can take over for a covered copy. This also
    /// works when the user has muted all audio, so audio ownership is unrelated.
    static func coveredDuplicates(_ inputs: PolicyInputs, displays: [String: UUID],
                                  covered: Set<String>) -> Set<String> {
        guard inputs.pauseWhenCovered, globalPauseReason(inputs) == nil,
              !covered.isEmpty else { return [] }
        let active = Set(displays.compactMap { covered.contains($0.key) ? nil : $0.value })
        return covered.filter { key in
            guard let id = displays[key] else { return false }
            return active.contains(id)
        }
    }
}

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
    private let videoSessions = DesktopVideoSessions()
    private var surfaces: [String: DisplaySurface] = [:]
    private var screenOrder: [String] = []
    private var coveredDisplays: Set<String> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var coverageTimer: Timer?
    private var coverageCheck: Task<Void, Never>?
    private var rotationTimer: Timer?
    private var rotationMinutes = 0
    private var reevaluatePending = false
    private var syncedStills: [String: UUID] = [:]
    private var pendingStills: [String: UUID] = [:]
    private var stillTask: Task<Void, Never>?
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
        let oldSources = activeSources()
        library.reload()
        if activeSources() != oldSources {
            reconcile()
        } else {
            // A rename or volume edit never needs a window scan or another still.
            applyPlayback()
            onChange?()
        }
    }

    private func activeSources() -> [UUID: MediaSource] {
        var sources: [UUID: MediaSource] = [:]
        for id in assignments.allIDs {
            if let wallpaper = library.wallpaper(id) {
                sources[id] = library.mediaSource(for: wallpaper)
            }
        }
        return sources
    }

    /// Live slider changes from the inspector, sent before the library is saved.
    func applyOptions(_ info: [AnyHashable: Any]) {
        guard let raw = info["id"] as? String, let id = UUID(uuidString: raw) else { return }
        library.update(id, persist: false) { wallpaper in
            if let name = info["scaling"] as? String, let scaling = Scaling(rawValue: name) {
                wallpaper.scaling = scaling
            }
            if let speed = info["speed"] as? Double, speed.isFinite { wallpaper.speed = min(2, max(0.25, speed)) }
            if let volume = info["volume"] as? Double, volume.isFinite { wallpaper.volume = min(1, max(0, volume)) }
        }
        guard let wallpaper = library.wallpaper(id) else { return }
        let owners = audioOwners(currentInputs())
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
        let owners = audioOwners(inputs)
        let aboveIcons = Pref.bool(Pref.hideDesktopIcons)
        var thumbnailOwners = Set<UUID>()

        // A duplicate that will be released should not claim the only thumbnail hook.
        let visibleFirst = keyed.sorted { !coveredDisplays.contains($0.key) && coveredDisplays.contains($1.key) }
        for entry in visibleFirst {
            let key = entry.key
            guard let id = assignments.wallpaperID(for: key),
                  let wallpaper = library.wallpaper(id),
                  let source = library.mediaSource(for: wallpaper) else {
                if let surface = surfaces.removeValue(forKey: key) { surface.close() }
                continue
            }
            let surface = surfaces[key] ?? DisplaySurface(screen: entry.screen, key: key, videoSessions: videoSessions)
            surfaces[key] = surface
            surface.place(on: entry.screen, aboveIcons: aboveIcons)
            let play = PlaybackPolicy.shouldPlay(inputs, covered: coveredDisplays.contains(key))
            let needsHook = thumbnailOwners.insert(id).inserted
            surface.show(id: id,
                         source: source,
                         options: playbackOptions(for: wallpaper, key: key, owners: owners),
                         playing: play) { [weak self] renderer in
                // A web thumbnail only needs one display and one capture, even on 8K.
                if needsHook { self?.attachHooks(renderer, wallpaperID: id) }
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
        guard renderer is WebRendererView,
              !FileManager.default.fileExists(atPath: store.paths.thumbnail(for: id).path) else { return }
        renderer.onSnapshot = { [weak store] image in
            store?.storeSnapshot(image, for: id)
        }
    }

    /// Only one display plays a wallpaper's sound, so the same video on two screens doesn't echo.
    private func audioOwners(_ inputs: PolicyInputs) -> Set<String> {
        guard !Pref.bool(Pref.muteAll) else { return [] }
        return PlaybackPolicy.audioOwners(inputs, screenOrder: screenOrder,
                                          assignments: assignments, covered: coveredDisplays)
    }

    private func playbackOptions(for wallpaper: Wallpaper, key: String, owners: Set<String>) -> PlaybackOptions {
        return PlaybackOptions(scaling: wallpaper.scaling,
                               speed: wallpaper.speed,
                               volume: owners.contains(key) ? wallpaper.volume : 0,
                               clock: wallpaper.clock,
                               projectToggles: wallpaper.projectToggles,
                               cyberDeck: wallpaper.cyberDeckSettings,
                               soundtrack: library.soundtrackURL(for: wallpaper))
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
        let owners = audioOwners(inputs)
        let duplicates = PlaybackPolicy.coveredDuplicates(inputs,
                                                          displays: surfaces.compactMapValues(\.wallpaperID),
                                                          covered: coveredDisplays)
        var anyPlaying = false
        for (key, surface) in surfaces {
            let play = PlaybackPolicy.shouldPlay(inputs, covered: coveredDisplays.contains(key))
            if let wallpaper = library.wallpaper(surface.wallpaperID) {
                surface.apply(playbackOptions(for: wallpaper, key: key, owners: owners))
            }
            surface.setPlaying(play)
            surface.setCoveredDuplicate(duplicates.contains(key))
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
        for surface in surfaces.values {
            surface.setAboveIcons(aboveIcons)
        }
        refreshCoverage()
        applyPlayback()
        syncSystemWallpaper()
        updateRotationTimer()
    }

    // MARK: Coverage

    private func refreshCoverage() {
        let inputs = currentInputs()
        guard inputs.pauseWhenCovered, PlaybackPolicy.globalPauseReason(inputs) == nil,
              !assignments.isEmpty else {
            coveredDisplays = []
            return
        }
        let screens = NSScreen.keyed()
            .filter { assignments.wallpaperID(for: $0.key) != nil }
            .map { (key: $0.key, visibleFrame: $0.screen.visibleFrame) }
        coveredDisplays = monitor.coveredDisplayKeys(screens)
    }

    private func coverageTick() {
        let before = coveredDisplays
        refreshCoverage()
        if before != coveredDisplays { applyPlayback() }
    }

    /// Space switches and app activations animate, so look twice.
    private func checkCoverageSoon() {
        guard coverageTimer != nil else { return }
        coverageCheck?.cancel()
        coverageCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.coverageTick()
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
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
            coverageCheck?.cancel()
            coverageCheck = nil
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
        let targets = Pref.bool(Pref.syncSystemWallpaper) ? surfaces.compactMapValues(\.wallpaperID) : [:]
        syncedStills = syncedStills.filter { targets[$0.key] == $0.value }
        let pending = targets.filter { syncedStills[$0.key] != $0.value }
        guard pendingStills != pending else { return }
        stillTask?.cancel()
        pendingStills = pending
        guard !pending.isEmpty else { return }

        // Let rapid wallpaper changes settle, then extract full-size frames one at
        // a time. All displays showing the same file share a single JPEG and decode.
        stillTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }
            for id in Set(pending.values) {
                guard !Task.isCancelled else { return }
                defer {
                    if !Task.isCancelled { self.pendingStills = self.pendingStills.filter { $0.value != id } }
                }
                guard let wallpaper = self.library.wallpaper(id) else { continue }
                let source = self.library.mediaSource(for: wallpaper)
                let still = await StillMaker.still(for: id, source: source, paths: self.library.paths)
                guard !Task.isCancelled, Pref.bool(Pref.syncSystemWallpaper) else { return }
                guard let still else { continue }
                for (screen, key) in NSScreen.keyed() where pending[key] == id {
                    if self.assignments.wallpaperID(for: key) == id, SystemWallpaper.set(still, on: screen) {
                        self.syncedStills[key] = id
                    }
                }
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
