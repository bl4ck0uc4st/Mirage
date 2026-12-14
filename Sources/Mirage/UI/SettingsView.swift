import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController

    @AppStorage(Pref.pauseOnBattery) private var pauseOnBattery = false
    @AppStorage(Pref.pauseInLowPower) private var pauseInLowPower = true
    @AppStorage(Pref.pauseWhenCovered) private var pauseWhenCovered = true
    @AppStorage(Pref.pauseWhenHot) private var pauseWhenHot = true
    @AppStorage(Pref.syncSystemWallpaper) private var syncSystemWallpaper = true
    @AppStorage(Pref.hideDesktopIcons) private var hideDesktopIcons = false
    @AppStorage(Pref.muteAll) private var muteAll = false
    @AppStorage(Pref.rotationMinutes) private var rotationMinutes = 0
    @AppStorage(Pref.rotationFavoritesOnly) private var rotationFavoritesOnly = true

    @LocalState private var launchAtLogin = LoginItem.isEnabled
    @LocalState private var librarySize = "Calculating…"

    var body: some View {
        Form {
            Section("General") {
                Toggle(isOn: $launchAtLogin) {
                    SettingLabel("Start live wallpaper at login",
                                 "Starts the background player only. This window stays closed.")
                }
                LabeledContent {
                    Text(desktop.engineRunning ? "Running" : "Not running")
                        .foregroundStyle(Color.secondary)
                } label: {
                    SettingLabel("Background player",
                                 "Mirage Engine plays your wallpaper, so it keeps going after you quit Mirage. To stop it, use Turn Off Live Wallpaper or the menu bar icon.")
                }
                Toggle(isOn: $syncSystemWallpaper) {
                    SettingLabel("Match the macOS wallpaper",
                                 "Sets a still from your live wallpaper as the regular wallpaper, so Mission Control, Space switches and the lock screen match.")
                }
                Toggle(isOn: $hideDesktopIcons) {
                    SettingLabel("Hide desktop icons", "Draws the wallpaper above your desktop files for a clean look.")
                }
            }

            Section("Battery & Performance") {
                Toggle(isOn: $pauseWhenCovered) {
                    SettingLabel("Pause when windows cover the desktop",
                                 "Full-screen apps and maximised windows hide the wallpaper anyway.")
                }
                Toggle(isOn: $pauseInLowPower) {
                    SettingLabel("Pause in Low Power Mode", nil)
                }
                Toggle(isOn: $pauseOnBattery) {
                    SettingLabel("Pause on battery power", "Plays again as soon as you plug in.")
                }
                Toggle(isOn: $pauseWhenHot) {
                    SettingLabel("Pause when your Mac is running hot", nil)
                }
                LabeledContent("Right now") {
                    HStack(spacing: 6) {
                        Circle().fill(desktop.status.tint).frame(width: 7, height: 7)
                        Text(desktop.status.label).foregroundStyle(Color.secondary)
                    }
                }
            }

            Section("Sound") {
                Toggle(isOn: $muteAll) {
                    SettingLabel("Mute all wallpapers", "Overrides the sound level set on each wallpaper.")
                }
            }

            Section("Shuffle") {
                Picker("Change wallpaper", selection: $rotationMinutes) {
                    Text("Never").tag(0)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Text("Every 3 hours").tag(180)
                    Text("Every day").tag(1440)
                }
                Toggle(isOn: $rotationFavoritesOnly) {
                    SettingLabel("Shuffle favorites only", "Falls back to your whole library if you have fewer than two favorites.")
                }
            }

            Section("Library") {
                LabeledContent("Wallpapers", value: "\(library.wallpapers.count)")
                LabeledContent("Space used", value: librarySize)
                HStack {
                    Button("Show Library in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([library.paths.root])
                    }
                    Spacer()
                    Button("Turn Off Live Wallpaper") {
                        model.turnOff()
                    }
                    .disabled(desktop.assignments.isEmpty)
                }
            }

            Section("About") {
                LabeledContent("Version", value: appVersion)
                Text("Wallpapers are copied into Mirage's library, so they keep playing even if you delete the downloads.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onChange(of: launchAtLogin) { _, newValue in
            LoginItem.set(newValue)
            let actual = LoginItem.isEnabled
            if actual != newValue { launchAtLogin = actual }
        }
        .onAppear {
            desktop.refreshEngineRunning()
        }
        .task { @MainActor in
            librarySize = await LibrarySize.formatted(library.paths.root)
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }
}

private struct SettingLabel: View {
    let title: String
    let detail: String?

    init(_ title: String, _ detail: String?) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

enum LibrarySize {
    static func formatted(_ folder: URL) async -> String {
        let bytes = await Task.detached(priority: .utility) { () -> Int64 in
            measure(folder)
        }.value
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func measure(_ folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
