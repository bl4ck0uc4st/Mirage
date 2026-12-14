import AppKit

/// Mirage Engine: the small background app that plays the wallpaper. It keeps going after the
/// Mirage window quits, starts at login, and has no SwiftUI or library window, so it stays light.
@MainActor
final class EngineDelegate: NSObject, NSApplicationDelegate {
    private static var shared: EngineDelegate?

    private var player: WallpaperPlayer?
    private var statusItem: StatusItemController?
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
        guard !player.assignments.isEmpty else {
            // Nothing to show, for example at login after the wallpaper was turned off.
            NSApp.terminate(nil)
            return
        }
        self.player = player

        let statusItem = StatusItemController(player: player, library: library)
        self.statusItem = statusItem
        player.onChange = { [weak statusItem] in statusItem?.refresh() }
        player.onEmpty = { NSApp.terminate(nil) }

        listen(to: .stateChanged) { player, _ in player.reloadState() }
        listen(to: .libraryChanged) { player, _ in player.reloadLibrary() }
        listen(to: .prefsChanged) { player, note in player.preferencesChanged(note.userInfo ?? [:]) }
        listen(to: .optionsChanged) { player, note in player.applyOptions(note.userInfo ?? [:]) }
        listen(to: .statusRequest) { player, _ in player.postStatus() }

        player.start()
        player.postStatus()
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
