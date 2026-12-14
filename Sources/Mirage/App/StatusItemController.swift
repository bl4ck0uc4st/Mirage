import AppKit

/// Mirage Engine's menu bar icon. A plain menu rather than a SwiftUI panel,
/// so the background app stays small.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let player: WallpaperPlayer
    private let library: LibraryStore
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    init(player: WallpaperPlayer, library: LibraryStore) {
        self.player = player
        self.library = library
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.setAccessibilityLabel("Mirage")
        refresh()
    }

    func refresh() {
        let status = player.status
        statusItem.button?.image = StatusIcon.image(paused: status.isPaused)
        statusItem.button?.toolTip = "Mirage: \(status.label)"
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let current = library.wallpaper(player.primaryWallpaperID)
        menu.addItem(NSMenuItem.sectionHeader(title: current?.name ?? "Mirage"))
        let statusLine = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let pause = action(player.userPaused ? "Resume" : "Pause", #selector(togglePause))
        pause.isEnabled = !player.assignments.isEmpty
        menu.addItem(pause)
        let next = action("Next Wallpaper", #selector(nextWallpaper))
        next.isEnabled = library.wallpapers.count > 1
        menu.addItem(next)
        if let picks = quickPicks() {
            menu.addItem(picks)
        }

        menu.addItem(.separator())
        menu.addItem(action("Open Mirage…", #selector(openMirage)))
        menu.addItem(.separator())
        menu.addItem(action("Turn Off Live Wallpaper", #selector(turnOff)))
    }

    private var statusText: String {
        if case .playing = player.status, player.activeDisplayCount > 1 {
            return "Playing on \(player.activeDisplayCount) displays"
        }
        return player.status.label
    }

    /// Favorites, or the newest wallpapers when there are no favorites yet.
    private func quickPicks() -> NSMenuItem? {
        let favorites = library.wallpapers.filter { $0.isFavorite }
        let title: String
        let picks: [Wallpaper]
        if favorites.isEmpty {
            title = "Recent"
            picks = Array(library.wallpapers.sorted(by: { $0.dateAdded > $1.dateAdded }).prefix(8))
        } else {
            title = "Favorites"
            picks = Array(favorites.prefix(15))
        }
        guard !picks.isEmpty else { return nil }

        let submenu = NSMenu()
        let showing = player.activeWallpaperIDs
        for wallpaper in picks {
            let item = NSMenuItem(title: wallpaper.name, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = wallpaper.id.uuidString
            item.state = showing.contains(wallpaper.id) ? .on : .off
            submenu.addItem(item)
        }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = submenu
        return holder
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func togglePause() { player.togglePause() }
    @objc private func nextWallpaper() { player.shuffle() }
    @objc private func openMirage() { EngineLink.openApp() }
    @objc private func turnOff() { player.turnOff() }

    @objc private func pick(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        player.setWallpaper(id, on: nil)
    }
}

// MARK: - Menu bar icon

/// A little screen with a wave and a sun; the sun turns into pause bars when paused.
enum StatusIcon {
    static func image(paused: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let screen = NSBezierPath(roundedRect: NSRect(x: 1.6, y: 3.2, width: 14.8, height: 11.6), xRadius: 2.6, yRadius: 2.6)
            screen.lineWidth = 1.4
            screen.stroke()

            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: 3.6, y: 6.4))
            wave.curve(to: NSPoint(x: 9.0, y: 6.6), controlPoint1: NSPoint(x: 5.4, y: 8.9), controlPoint2: NSPoint(x: 7.2, y: 4.2))
            wave.curve(to: NSPoint(x: 14.4, y: 6.8), controlPoint1: NSPoint(x: 10.8, y: 9.0), controlPoint2: NSPoint(x: 12.6, y: 4.4))
            wave.lineWidth = 1.3
            wave.lineCapStyle = .round
            wave.stroke()

            if paused {
                NSBezierPath(roundedRect: NSRect(x: 10.6, y: 9.0, width: 1.5, height: 3.6), xRadius: 0.6, yRadius: 0.6).fill()
                NSBezierPath(roundedRect: NSRect(x: 13.0, y: 9.0, width: 1.5, height: 3.6), xRadius: 0.6, yRadius: 0.6).fill()
            } else {
                NSBezierPath(ovalIn: NSRect(x: 11.0, y: 9.2, width: 3.4, height: 3.4)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mirage"
        return image
    }
}
