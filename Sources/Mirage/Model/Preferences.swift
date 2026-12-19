import Foundation
import ServiceManagement

/// UserDefaults keys. Views bind to these with @AppStorage; the engine reads them directly.
enum Pref {
    static let pauseOnBattery = "pauseOnBattery"
    static let pauseInLowPower = "pauseInLowPower"
    static let pauseWhenCovered = "pauseWhenCovered"
    static let pauseWhenHot = "pauseWhenHot"
    static let syncSystemWallpaper = "syncSystemWallpaper"
    static let hideDesktopIcons = "hideDesktopIcons"
    static let muteAll = "muteAll"
    static let rotationMinutes = "rotationMinutes"
    static let rotationFavoritesOnly = "rotationFavoritesOnly"
    static let hasOnboarded = "hasOnboarded"
    static let hasScannedDownloads = "hasScannedDownloads"
    static let librarySort = "librarySort"
    static let assignments = "displayAssignments"
    static let userPaused = "userPaused"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            pauseOnBattery: false,
            pauseInLowPower: true,
            pauseWhenCovered: true,
            pauseWhenHot: true,
            syncSystemWallpaper: true,
            hideDesktopIcons: false,
            muteAll: false,
            rotationMinutes: 0,
            rotationFavoritesOnly: true,
            hasOnboarded: false,
            hasScannedDownloads: false,
            userPaused: false,
        ])
    }

    /// Only used inside Mirage Engine: the newest values the app sent with `prefsChanged`,
    /// which can arrive a moment before preferences sync between the two apps.
    static var overrides: [String: Int] = [:]

    static func bool(_ key: String) -> Bool {
        if let value = overrides[key] { return value != 0 }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func int(_ key: String) -> Int {
        overrides[key] ?? UserDefaults.standard.integer(forKey: key)
    }

    static func set(_ value: Any?, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}

/// Starts Mirage Engine (the background player) at login, through ServiceManagement (macOS 13+).
/// The Mirage window doesn't open at login; the engine plays the wallpaper on its own.
enum LoginItem {
    private static var engine: SMAppService {
        SMAppService.loginItem(identifier: EngineLink.engineBundleID)
    }

    static var isEnabled: Bool {
        let status = engine.status
        return status == .enabled || status == .requiresApproval
    }

    static var needsApproval: Bool { engine.status == .requiresApproval }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if engine.status != .enabled { try engine.register() }
            } else {
                if engine.status != .notRegistered { try engine.unregister() }
            }
            return true
        } catch {
            NSLog("Mirage: couldn't change the login item: \(error.localizedDescription)")
            return false
        }
    }

    /// Mirage 1.0 opened the whole app at login. Hand that over to the engine.
    /// If the engine can't be registered, the old item stays and still works: the app
    /// starts the engine and quits straight away.
    static func moveToEngine() {
        guard SMAppService.mainApp.status == .enabled else { return }
        if set(true) {
            try? SMAppService.mainApp.unregister()
        }
    }
}
