import AppKit
import ServiceManagement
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
    @LocalState private var needsApproval = LoginItem.needsApproval
    @LocalState private var librarySize = "Calculating…"
    @LocalState private var showUninstall = false

    var body: some View {
        Form {
            backgroundPlayback

            Section("Desktop") {
                Toggle(isOn: $syncSystemWallpaper) {
                    SettingLabel("Match the macOS wallpaper",
                                 "Use a still frame in Mission Control and on the lock screen.")
                }
                Toggle(isOn: $hideDesktopIcons) {
                    SettingLabel("Hide desktop icons", "The wallpaper covers your files. They stay available in Finder.")
                }
                Toggle(isOn: $muteAll) {
                    SettingLabel("Mute all wallpapers", "Keep the sound levels you set for each wallpaper.")
                }
            }

            Section {
                Toggle(isOn: $pauseWhenCovered) {
                    SettingLabel("Pause when windows cover the desktop",
                                 "Each display resumes as soon as you can see its wallpaper.")
                }
                Toggle("Pause in Low Power Mode", isOn: $pauseInLowPower)
                Toggle("Pause on battery power", isOn: $pauseOnBattery)
                Toggle("Pause when your Mac is running hot", isOn: $pauseWhenHot)
            } header: {
                Text("Battery & Performance")
            } footer: {
                Text("Mirage plays the original video file. These settings save energy by pausing playback.")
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
                    SettingLabel("Shuffle favorites only", "Uses your whole library if you have fewer than two favorites.")
                }
            }

            Section("Library") {
                LabeledContent("Wallpapers", value: "\(library.wallpapers.count)")
                LabeledContent("Space used", value: librarySize)
                Button("Show Library in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([library.paths.root])
                }
            }

            Section("About") {
                LabeledContent("Mirage", value: appVersion)
                Text("Imported files are copied into your library. You can move or delete the originals.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }

            Section {
                LabeledContent {
                    Button("Uninstall Mirage…", role: .destructive) {
                        model.flushPendingSave()
                        showUninstall = true
                    }
                    .disabled(model.importProgress != nil || model.workshopStatus.isBusy)
                } label: {
                    SettingLabel("Remove Mirage", "Review the app, library, permissions and optional wallpaper downloads before removing anything.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .sheet(isPresented: $showUninstall) { UninstallView() }
        .onAppear { refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
        .task(id: library.wallpapers.count) { @MainActor in
            let size = await LibrarySize.formatted(library.paths.root)
            if !Task.isCancelled { librarySize = size }
        }
    }

    private var backgroundPlayback: some View {
        Section("Background Playback") {
            LabeledContent {
                if desktop.engineRunning {
                    StatusChip(status: desktop.status)
                } else {
                    Text("Not running").foregroundStyle(.secondary)
                }
            } label: {
                SettingLabel("Mirage Engine", "Your wallpaper keeps playing when you close or quit Mirage. Use the menu bar to control it.")
            }
            if !desktop.assignments.isEmpty {
                HStack {
                    Text(playbackDetail)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    if !desktop.engineRunning {
                        Button("Start Player") { EngineLink.launchEngine() }
                    }
                    Button("Turn Off Live Wallpaper") { model.turnOff() }
                }
            }
            Toggle(isOn: Binding(get: { launchAtLogin }, set: updateLogin)) {
                SettingLabel("Start live wallpaper at login", "Start the player with the library window closed.")
            }
            if needsApproval {
                HStack {
                    Label("Allow Mirage to run in the background in System Settings.", systemImage: "info.circle")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
    }

    private var playbackDetail: String {
        if case .paused(let reason) = desktop.status, reason != .user { return reason.label }
        if let item = library.wallpaper(desktop.primaryWallpaperID) { return item.name }
        let count = desktop.activeDisplayCount
        return count == 1 ? "1 display" : "\(count) displays"
    }

    private func updateLogin(_ enabled: Bool) {
        if !LoginItem.set(enabled) {
            model.showToast("Couldn’t update Login Items. Check System Settings.", symbol: "exclamationmark.triangle", isError: true)
        }
        refreshStatus()
    }

    private func refreshStatus() {
        desktop.refreshEngineRunning()
        launchAtLogin = LoginItem.isEnabled
        needsApproval = LoginItem.needsApproval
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
        let worker = Task.detached(priority: .utility) { measure(folder) }
        let bytes = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func measure(_ folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        let requested = Set(keys)
        var total: Int64 = 0
        while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: requested), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
