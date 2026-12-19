import AppKit
import SwiftUI

struct WorkshopPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @LocalState private var projects: [WorkshopProject] = []
    @LocalState private var launcher: SteamCMD? = nil
    @LocalState private var steamApp: URL? = nil
    @LocalState private var scanning = true
    @LocalState private var refresh = 0
    @LocalState private var limit = 4
    @LocalState private var includeScenes = true

    private var item: WorkshopItem? { WorkshopItem(model.workshopDraft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Theme.brand, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text("Steam Workshop")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                Menu("Browse Workshop") {
                    Link("Video Wallpapers", destination: WallpaperSource.workshopVideos)
                    Link("Web Wallpapers", destination: WallpaperSource.workshopWeb)
                    Link("Scene Wallpapers", destination: WallpaperSource.workshopScenes)
                    Link("Web Clocks", destination: WallpaperSource.workshopClocks)
                }
                .fixedSize()
            }

            Text("Paste a Wallpaper Engine link to download it with Steam. If you type an ID, press Return.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField("Workshop link or item ID", text: Binding(
                    get: { model.workshopDraft }, set: { model.editWorkshopDraft($0) }
                ))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.downloadWorkshopItem() }
                if !model.workshopDraft.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { model.workshopDraft = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .help("Clear the Workshop link")
                }
                Button("Choose Folder…", systemImage: "folder") { chooseFolder() }
                    .help("Import a downloaded Wallpaper Engine project or 431960 folder")
                Button("Refresh", systemImage: "arrow.clockwise") { refresh += 1 }
                    .labelStyle(.iconOnly)
                    .disabled(scanning)
                    .help("Check for SteamCMD and downloaded projects")
            }
            .controlSize(.large)

            if scanning && refresh == 0 {
                ProgressView("Checking Steam folders…")
                    .controlSize(.small)
            } else if let item {
                Divider()
                if let existing = existingWallpaper(for: item) {
                    HStack {
                        Label(existing.name, systemImage: "checkmark.circle.fill").lineLimit(1)
                        Spacer()
                        showInLibrary(existing)
                    }
                } else if model.workshopStatus.isBusy {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 3) {
                            switch model.workshopStatus {
                            case .checking: Text("Checking this Mac…")
                            case .downloading: Text("Downloading with Steam…")
                            default: Text("Waiting for Steam…")
                            }
                            if case .waiting = model.workshopStatus {
                                Text("Sign in to Steam if prompted. Mirage will show Add when the download is ready.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Link("View on Steam ↗", destination: item.url)
                    }
                    .accessibilityElement(children: .contain)
                } else if let project = model.workshopStatus.project ?? projects.first(where: { $0.item == item }) {
                    if project.kind == .unsupported {
                        Label("This project needs Wallpaper Engine. Choose Video or Web in Browse Workshop.", systemImage: "info.circle")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        projectRow(project)
                    }
                } else {
                    WorkshopDownload(item: item, steamApp: steamApp, launcher: launcher)
                }
            } else if !model.workshopDraft.isEmpty {
                Label("Use a Steam Workshop item link or a numeric item ID.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if projects.contains(where: { $0.kind != .unsupported }) {
                localProjects
            } else if refresh > 0 && !scanning {
                Text("No compatible projects found. Choose a folder if you keep downloads elsewhere.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .miragePanel()
        .task(id: refresh) { @MainActor in
            scanning = true
            let results = await WorkshopProject.scan()
            guard !Task.isCancelled else { return }
            projects = results
            launcher = SteamCMD.installed()
            steamApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam")
            scanning = false
        }
        // When the user comes back from Steam, check again without a polling timer.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if item != nil && !scanning { refresh += 1 }
        }
    }

    private var localProjects: some View {
        let available = projects.filter { $0.kind != .unsupported && (includeScenes || $0.kind != .scene) }
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                SectionHeader("On this Mac · \(available.count)")
                Spacer()
                if projects.contains(where: { $0.kind == .scene }) {
                    Toggle("Include scenes", isOn: $includeScenes)
                        .onChange(of: includeScenes) { limit = 4 }
                }
            }
            if available.isEmpty {
                Text("Turn on Include scenes to see downloaded scene wallpapers.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(available.prefix(limit)) { project in
                projectRow(project)
            }
            if available.count > limit {
                Button("Show More") { limit += 10 }.buttonStyle(.link)
            }
        }
    }

    private func projectRow(_ project: WorkshopProject) -> some View {
        HStack(spacing: 10) {
            Image(systemName: project.kind == .video ? "film" : project.kind == .web ? "globe" : "cube")
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).lineLimit(1)
                if project.kind == .scene {
                    Text("Scene · Supports 2D layers and selected effects")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Link("\(project.kind.rawValue.capitalized) · \(project.id) ↗", destination: project.item.url)
                        .font(.caption)
                }
            }
            Spacer()
            if model.workshopStatus.project?.id == project.id {
                Label("Downloaded", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let wallpaper = existingWallpaper(for: project.item) {
                showInLibrary(wallpaper)
            } else {
                Button("Add") {
                    model.importFiles([project.folder])
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.importProgress != nil)
            }
        }
    }

    private func existingWallpaper(for item: WorkshopItem) -> Wallpaper? {
        library.wallpapers.first { $0.workshopID == item.id }
    }

    private func showInLibrary(_ wallpaper: Wallpaper) -> some View {
        Button("Show in Library") {
            model.searchText = ""
            model.sidebar = .all
            model.selectedID = wallpaper.id
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Add Wallpaper Engine Projects"
        panel.message = "Choose a folder with project.json, or the 431960 folder to add all its projects."
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.importFiles(panel.urls) }
    }
}

private struct WorkshopDownload: View {
    @EnvironmentObject private var model: AppModel
    let item: WorkshopItem
    let steamApp: URL?
    let launcher: SteamCMD?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .failed(let message) = model.workshopStatus {
                Label(message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Link("View item \(item.id) on Steam ↗", destination: item.url)
                Spacer()
                if steamApp != nil {
                    Button("Download", systemImage: "arrow.down.circle") { model.downloadWorkshopItem() }
                        .buttonStyle(.borderedProminent)
                }
            }
            if let steamApp {
                Text("Sign in to Steam with the account that owns Wallpaper Engine.")
                    .foregroundStyle(.secondary)
                DisclosureGroup("Manual download options") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("In Steam’s Console tab, press ⌘V and then Return. Return to Mirage when the download finishes.")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Text(item.downloadCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button("Copy & Open Steam") { openSteam(steamApp) }
                        }
                        DisclosureGroup("Use SteamCMD instead") { steamCMD.padding(.top, 6) }
                    }.padding(.top, 6)
                }
            } else {
                steamCMD
            }
        }
        .font(.callout)
    }

    private func openSteam(_ application: URL) {
        guard copy(item.downloadCommand), let url = URL(string: "steam://open/console") else { return }
        // Open only the Console tab. The user controls what gets pasted and run in Steam.
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: .init()) { _, error in
            if error != nil {
                Task { @MainActor in
                    model.showToast("Couldn’t open Steam. Try SteamCMD or choose a downloaded folder.",
                                    symbol: "exclamationmark.triangle", isError: true)
                }
            }
        }
    }

    private var steamCMD: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let launcher {
                Text("Paste the command in Terminal and press Return. Complete sign-in there, then return to Mirage when the download finishes.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Copy & Open Terminal", systemImage: "terminal") {
                    let command = launcher.terminalCommand(for: item)
                    guard copy(command) else { return }
                    if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                        NSWorkspace.shared.openApplication(at: terminal, configuration: .init())
                    } else {
                        model.showToast("Command copied. Open Terminal to paste it.")
                    }
                }
                .buttonStyle(.borderedProminent)
                .help(launcher.terminalCommand(for: item))
            } else {
                Text("Extract Valve’s SteamCMD for Mac into ~/Steam so that ~/Steam/steamcmd.sh is present. Then click Refresh above.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Link("Get SteamCMD for Mac ↗", destination: WallpaperSource.steamCMDArchive)
                    Link("Setup guide ↗", destination: WallpaperSource.steamCMDGuide)
                }
            }
            DisclosureGroup("Already signed in to SteamCMD?") {
                HStack(spacing: 10) {
                    Text(item.downloadCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        if copy(item.downloadCommand) { model.showToast("Paste in SteamCMD at the Steam> prompt") }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func copy(_ command: String) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(command, forType: .string) else {
            model.showToast("Couldn’t copy the command", symbol: "exclamationmark.triangle", isError: true)
            return false
        }
        return true
    }
}
