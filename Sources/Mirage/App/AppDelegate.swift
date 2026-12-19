import AppKit
import CoreServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) var shared: AppDelegate?

    private var libraryWindow: NSWindow?
    private var handoffTimeout: Timer?
    private var model: AppModel { AppModel.shared }

    static func main() {
        Pref.registerDefaults()
        // The same program runs as Mirage Engine when started from the engine's bundle.
        if EngineLink.isEngineProcess {
            EngineDelegate.run()
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.run()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchedAtLogin = Self.wasLaunchedAtLogin()
        NSApp.mainMenu = MainMenu.build(target: self)
        LoginItem.moveToEngine()
        model.start()
        if launchedAtLogin {
            // A legacy login entry opened the library. Quit once the engine handoff completes.
            Task { @MainActor in
                NSApp.terminate(nil)
            }
            return
        }
        showLibrary()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showLibrary()
        return true
    }

    /// Closing the window quits the app. The wallpaper keeps playing in Mirage Engine.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if MirageUninstaller.finished { return .terminateNow }
        if MirageUninstaller.inProgress { return .terminateCancel }
        model.flushPendingSave()
        guard !model.desktop.assignments.isEmpty, EngineLink.launchPending else {
            return .terminateNow
        }
        guard handoffTimeout == nil else { return .terminateLater }
        EngineLink.launchDidFinish = { [weak self] in self?.finishHandoff() }
        // Never hold Quit indefinitely if Launch Services stops responding.
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishHandoff() }
        }
        handoffTimeout = timer
        RunLoop.main.add(timer, forMode: .modalPanel)
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }

    private func finishHandoff() {
        guard let timer = handoffTimeout else { return }
        timer.invalidate()
        handoffTimeout = nil
        EngineLink.launchDidFinish = nil
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// Open With → Mirage, drops on the Dock icon, and `open -a Mirage file.mp4`.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !MirageUninstaller.inProgress else { return }
        showLibrary()
        let files = urls.filter { $0.isFileURL }
        if !files.isEmpty { model.importFiles(files) }
        for link in urls where !link.isFileURL {
            model.handleLink(link)
        }
    }

    /// True when macOS started the app as a login item (Mirage 1.0 registered the app itself).
    private static func wasLaunchedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        let isOpenApplication = UInt32(event.eventID) == UInt32(kAEOpenApplication)
        guard let property = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)) else { return false }
        return isOpenApplication && UInt32(property.enumCodeValue) == UInt32(keyAELaunchedAsLogInItem)
    }

    // MARK: Library window

    func showLibrary(section: SidebarItem? = nil) {
        if let section { model.sidebar = section }
        let window = libraryWindow ?? makeLibraryWindow()
        libraryWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.libraryVisible = true
    }

    private func makeLibraryWindow() -> NSWindow {
        let root = RootView()
            .environmentObject(model)
            .environmentObject(model.library)
            .environmentObject(model.desktop)
        let hosting = NSHostingView(rootView: root)
        hosting.sceneBridgingOptions = .all
        hosting.sizingOptions = [.minSize]

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.title = "Mirage"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 860, height: 560)
        window.delegate = self
        if !window.setFrameUsingName("MirageLibraryWindow") {
            window.center()
        }
        window.setFrameAutosaveName("MirageLibraryWindow")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === libraryWindow else { return }
        libraryWindow = nil
        model.libraryVisible = false
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === libraryWindow else { return }
        model.libraryVisible = window.occlusionState.contains(.visible)
    }

    // MARK: Menu actions

    @objc func menuShowSettings(_ sender: Any?) { showLibrary(section: .settings) }
    @objc func menuShowAll(_ sender: Any?) { showLibrary(section: .all) }
    @objc func menuShowFavorites(_ sender: Any?) { showLibrary(section: .favorites) }
    @objc func menuShowDiscover(_ sender: Any?) { showLibrary(section: .discover) }

    @objc func menuImport(_ sender: Any?) {
        showLibrary()
        model.presentImportPanel()
    }

    @objc func menuAddWebsite(_ sender: Any?) {
        showLibrary()
        model.showAddWebsite = true
    }

    @objc func menuApplySelected(_ sender: Any?) {
        if let wallpaper = model.selectedWallpaper { model.apply(wallpaper) }
    }

    @objc func menuToggleFavorite(_ sender: Any?) {
        if let id = model.selectedID { model.toggleFavorite(id) }
    }

    @objc func menuRevealSelected(_ sender: Any?) {
        if let wallpaper = model.selectedWallpaper { model.reveal(wallpaper) }
    }

    @objc func menuDeleteSelected(_ sender: Any?) {
        if let wallpaper = model.selectedWallpaper { model.requestDelete(wallpaper) }
    }

    @objc func menuTogglePause(_ sender: Any?) { model.togglePause() }
    @objc func menuShuffle(_ sender: Any?) { model.shuffle() }
    @objc func menuTurnOff(_ sender: Any?) { model.turnOff() }

    /// ⌥⌘Q: stop the wallpaper too, instead of leaving it playing in the background.
    @objc func menuQuitAndTurnOff(_ sender: Any?) {
        model.desktop.clearAll()
        NSApp.terminate(nil)
    }
    @objc func menuToggleInspector(_ sender: Any?) { model.showInspector.toggle() }

    /// ⌘V outside a text field adds a copied file or link.
    @objc func paste(_ sender: Any?) {
        showLibrary()
        model.importFromPasteboard(NSPasteboard.general)
    }

    private var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    /// AppKit asks this before showing or running a menu item.
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard !MirageUninstaller.inProgress else { return false }
        switch menuItem.action {
        case #selector(menuApplySelected(_:)), #selector(menuRevealSelected(_:)):
            return model.selectedID != nil
        case #selector(menuToggleFavorite(_:)):
            menuItem.title = (model.selectedWallpaper?.isFavorite ?? false) ? "Remove from Favorites" : "Add to Favorites"
            return model.selectedID != nil
        case #selector(menuDeleteSelected(_:)):
            return model.selectedID != nil && !isEditingText
        case #selector(menuTogglePause(_:)):
            menuItem.title = model.desktop.userPaused ? "Resume Wallpapers" : "Pause Wallpapers"
            return !model.desktop.assignments.isEmpty
        case #selector(menuShuffle(_:)):
            return model.library.wallpapers.count > 1
        case #selector(menuTurnOff(_:)):
            return !model.desktop.assignments.isEmpty
        case #selector(menuToggleInspector(_:)):
            menuItem.title = model.showInspector ? "Hide Inspector" : "Show Inspector"
            return libraryWindow != nil
        default:
            return true
        }
    }
}
