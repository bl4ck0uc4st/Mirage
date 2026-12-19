import AppKit

/// Mirage Engine: the small background app that plays the wallpaper. It keeps going after the
/// Mirage window quits, starts at login, and has no SwiftUI or library window, so it stays light.
@MainActor
final class EngineDelegate: NSObject, NSApplicationDelegate {
    private static var shared: EngineDelegate?

    private var player: WallpaperPlayer?
    private var statusItem: StatusItemController?
    private var idleExit: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    static func run() {
        // Read the settings the Mirage window saves (Pref.registerDefaults already ran).
        UserDefaults.standard.addSuite(named: EngineLink.appBundleID)
        let app = NSApplication.shared
        let delegate = EngineDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: EngineLink.engineBundleID)
            .filter { $0.processIdentifier != me }
        guard others.isEmpty else {
            NSApp.terminate(nil)
            return
        }

        let library = LibraryStore(readOnly: true)
        let player = WallpaperPlayer(library: library)
        self.player = player

        let statusItem = StatusItemController(player: player, library: library)
        self.statusItem = statusItem
        player.onChange = { [weak statusItem] in statusItem?.refresh() }
        player.onEmpty = { [weak self] in self?.scheduleIdleExit() }

        listen(to: .stateChanged) { player, _ in player.reloadState() }
        listen(to: .libraryChanged) { player, _ in player.reloadLibrary() }
        listen(to: .prefsChanged) { player, note in player.preferencesChanged(note.userInfo ?? [:]) }
        listen(to: .optionsChanged) { player, note in player.applyOptions(note.userInfo ?? [:]) }
        listen(to: .statusRequest) { player, _ in player.postStatus() }

        player.start()
        // Catch an assignment made between reading state.json and subscribing.
        player.reloadState()
        player.postStatus()
    }

    /// A quick Off → Set can race the process exiting. Recheck persisted state
    /// while still listening, so the new wallpaper always has an engine.
    private func scheduleIdleExit() {
        idleExit?.cancel()
        idleExit = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let player = self?.player else { return }
            player.reloadState()
            if player.assignments.isEmpty { NSApp.terminate(nil) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard player != nil else { return }
        EngineLink.post(.status, ["status": PlaybackStatus.idle.code, "running": false])
    }

    private func listen(to message: EngineLink.Message,
                        _ handler: @escaping @Sendable @MainActor (WallpaperPlayer, Notification) -> Void) {
        let token = DistributedNotificationCenter.default().addObserver(forName: message.name,
                                                                       object: nil,
                                                                       queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let player = self?.player else { return }
                handler(player, note)
            }
        }
        observers.append(token)
    }
}
