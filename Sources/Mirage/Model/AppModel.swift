import AppKit
import Combine
import UniformTypeIdentifiers

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, name, duration

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recent: return "Recently Added"
        case .name: return "Name"
        case .duration: return "Length"
        }
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let symbol: String
    var isError = false
}

struct ImportProgress: Equatable {
    var done: Int
    var total: Int
    var message: String
}

enum DownloadsScanState: Equatable {
    case idle, scanning, denied, done
}

/// UI state and the actions the interface and menus call.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let library: LibraryStore
    let desktop: DesktopController

    @Published var sidebar: SidebarItem? = .all
    @Published var selectedID: UUID?
    @Published var searchText = ""
    @Published var sort: LibrarySort {
        didSet { Pref.set(sort.rawValue, Pref.librarySort) }
    }
    @Published var showInspector = true
    @Published var libraryVisible = false
    @Published var toast: Toast?
    @Published var importProgress: ImportProgress?
    @Published var showAddWebsite = false
    @Published var websiteDraft = ""
    @Published var workshopDraft = "" {
        didSet {
            if WorkshopItem(oldValue) != WorkshopItem(workshopDraft) {
                workshopTask?.cancel()
                workshopTask = nil
                workshopStatus = .idle
            }
        }
    }
    @Published private(set) var workshopStatus: WorkshopStatus = .idle
    private var workshopTask: Task<Void, Never>?
    @Published var showOnboarding = false
    @Published var pendingDeletion: Wallpaper?
    @Published var confirmingDeletion = false
    @Published var downloads: [DownloadCandidate] = []
    @Published var downloadsState: DownloadsScanState = .idle

    private var toastTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var activeImports = 0
    private var pendingDrops: [URL] = []
    private var dropFlushScheduled = false

    private init() {
        let library = LibraryStore()
        self.library = library
        self.desktop = DesktopController(library: library)
        self.sort = LibrarySort(rawValue: UserDefaults.standard.string(forKey: Pref.librarySort) ?? "") ?? .recent
    }

    func start() {
        desktop.start()
        if !Pref.bool(Pref.hasOnboarded) { showOnboarding = true }
    }

    // MARK: Library views

    var selectedWallpaper: Wallpaper? { library.wallpaper(selectedID) }

    var sidebarTitle: String {
        switch sidebar ?? .all {
        case .all: return "All Wallpapers"
        case .favorites: return "Favorites"
        case .videos: return "Videos"
        case .web: return "Web & HTML"
        case .images: return "Still Images"
        case .scenes: return "Scenes"
        case .discover: return "Discover"
        case .settings: return "Settings"
        }
    }

    var visibleWallpapers: [Wallpaper] {
        var items = library.wallpapers
        switch sidebar ?? .all {
        case .favorites: items = items.filter { $0.isFavorite }
        case .videos: items = items.filter { $0.kind.isVideo }
        case .web: items = items.filter { $0.kind.isWeb }
        case .images: items = items.filter { $0.kind == .image }
        case .scenes: items = items.filter { $0.kind == .scene }
        default: break
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            items = items.filter {
                $0.name.localizedCaseInsensitiveContains(query)
                    || ($0.sourceHost?.localizedCaseInsensitiveContains(query) ?? false)
                    || $0.formatLabel.localizedCaseInsensitiveContains(query)
                    || ($0.qualityBadge?.localizedCaseInsensitiveContains(query) ?? false)
                    || ($0.workshopID.map { "Steam Workshop \($0)".localizedCaseInsensitiveContains(query) } ?? false)
                    || (($0.hasAudio == true || $0.soundtrackName != nil) && "Audio".localizedCaseInsensitiveContains(query))
            }
        }
        switch sort {
        case .recent: items.sort { $0.dateAdded > $1.dateAdded }
        case .name: items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .duration: items.sort { ($0.duration ?? 0) > ($1.duration ?? 0) }
        }
        return items
    }

    // MARK: Wallpaper actions

    func apply(_ wallpaper: Wallpaper, displayKey: String? = nil) {
        desktop.setWallpaper(wallpaper.id, on: displayKey)
        let target: String
        if let displayKey, let display = desktop.displays.first(where: { $0.id == displayKey }) {
            target = display.name
        } else {
            target = desktop.displays.count > 1 ? "all displays" : "your desktop"
        }
        showToast("“\(wallpaper.name)” is on \(target)", symbol: "sparkles")
    }

    func togglePause() {
        desktop.togglePause()
    }

    func shuffle() {
        guard library.wallpapers.count > 1 else {
            showToast("Add another wallpaper to shuffle", symbol: "shuffle")
            return
        }
        desktop.shuffle()
        if let current = library.wallpaper(desktop.primaryWallpaperID) {
            showToast("Shuffled to “\(current.name)”", symbol: "shuffle")
        }
    }

    func turnOff() {
        desktop.clearAll()
        showToast("Live wallpaper turned off", symbol: "moon.zzz.fill")
    }

    func toggleFavorite(_ id: UUID) {
        library.update(id) { $0.isFavorite.toggle() }
    }

    func rename(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, library.wallpaper(id)?.name != trimmed else { return }
        library.update(id) { $0.name = trimmed }
    }

    func setScaling(_ scaling: Scaling, for id: UUID) {
        library.update(id) { $0.scaling = scaling }
        desktop.wallpaperOptionsChanged(id)
    }

    /// Slider updates skip saving to disk until the drag ends.
    func setSpeed(_ speed: Double, for id: UUID, persist: Bool) {
        library.update(id, persist: persist) { $0.speed = speed }
        desktop.wallpaperOptionsChanged(id)
    }

    func setVolume(_ volume: Double, for id: UUID, persist: Bool) {
        library.update(id, persist: persist) { $0.volume = volume }
        desktop.wallpaperOptionsChanged(id)
    }

    /// Coalesces the saves from slider drags.
    func scheduleLibrarySave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.flushPendingSave()
        }
    }

    func flushPendingSave() {
        guard let task = saveTask else { return }
        task.cancel()
        saveTask = nil
        library.save()
    }

    func requestDelete(_ wallpaper: Wallpaper) {
        pendingDeletion = wallpaper
        confirmingDeletion = true
    }

    func confirmDelete() {
        confirmingDeletion = false
        guard let wallpaper = pendingDeletion else { return }
        pendingDeletion = nil
        if selectedID == wallpaper.id { selectedID = nil }
        desktop.wallpaperRemoved(wallpaper.id)
        library.remove(wallpaper.id)
        showToast("Removed “\(wallpaper.name)”", symbol: "trash")
    }

    func reveal(_ wallpaper: Wallpaper) {
        if let url = library.mediaURL(for: wallpaper) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if let remote = wallpaper.remoteURL {
            NSWorkspace.shared.open(remote)
        }
    }

    func openSource(_ wallpaper: Wallpaper) {
        guard let source = wallpaper.sourceURL, let url = URL(string: source) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Importing

    func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Wallpapers"
        panel.message = "Choose media, a Wallpaper Engine folder, or a scene.pkg file."
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        var types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .gif, .image, .html, .folder]
        if let webm = UTType(filenameExtension: "webm") { types.append(webm) }
        if let package = UTType(filenameExtension: "pkg") { types.append(package) }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK {
            importFiles(panel.urls)
        }
    }

    func importFiles(_ urls: [URL]) {
        importFiles(urls, download: nil)
    }

    private func importFiles(_ urls: [URL], download: URL?) {
        guard !urls.isEmpty else { return }
        activeImports += 1
        importProgress = ImportProgress(done: 0, total: urls.count, message: "Adding wallpapers…")
        let paths = library.paths
        let existing = library.importSignatures
        Task { @MainActor in
            let outcome = await Importer.run(urls, paths: paths, existing: existing, sourceURL: download?.absoluteString) { done, total in
                Task { @MainActor in
                    AppModel.shared.reportProgress(done: done, total: total)
                }
            }
            // Importer.download creates one private scratch directory per direct download.
            if download != nil, let local = urls.first {
                let folder = local.deletingLastPathComponent().resolvingSymlinksInPath()
                if UUID(uuidString: folder.lastPathComponent) != nil,
                   folder.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
            self.activeImports -= 1
            if self.activeImports == 0 { self.importProgress = nil }
            self.finishImport(outcome)
        }
    }

    private func reportProgress(done: Int, total: Int) {
        guard activeImports > 0 else { return }
        let message = total > 1 ? "Adding \(min(done + 1, total)) of \(total)…" : "Adding wallpaper…"
        importProgress = ImportProgress(done: done, total: total, message: message)
    }

    private func finishImport(_ outcome: ImportOutcome) {
        if !outcome.added.isEmpty {
            library.add(outcome.added)
            if let item = WorkshopItem(workshopDraft), outcome.added.contains(where: { $0.workshopID == item.id }) {
                workshopDraft = ""
            }
            for wallpaper in outcome.added { library.bumpThumbnail(wallpaper.id) }
            selectedID = outcome.added.last?.id
            searchText = ""
            if sidebar == .settings || sidebar == .discover || !visibleWallpapers.contains(where: { $0.id == selectedID }) {
                sidebar = .all
            }
            downloads.removeAll { candidate in
                outcome.added.contains { $0.originalFileName == candidate.url.lastPathComponent }
            }
        }

        if desktop.assignments.isEmpty, let first = outcome.added.first, !first.isSceneMedia {
            // First wallpaper ever: show it right away.
            apply(first)
        } else if outcome.added.count == 1, outcome.added.first?.isSceneMedia == true {
            showToast("Added the scene’s background media. Review it before setting it.", symbol: "photo.on.rectangle")
        } else if outcome.added.count == 1, let only = outcome.added.first {
            showToast("Added “\(only.name)” to your library", symbol: "plus.circle.fill")
        } else if outcome.added.count > 1 {
            showToast("Added \(outcome.added.count) wallpapers", symbol: "plus.circle.fill")
        } else if outcome.duplicates > 0 && outcome.failures.isEmpty {
            showToast(outcome.duplicates == 1 ? "That one's already in your library" : "Those are already in your library",
                      symbol: "checkmark.circle.fill")
        }

        if !outcome.failures.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = outcome.failures.count == 1
                ? "Couldn't add “\(outcome.failures[0].name)”"
                : "Couldn't add \(outcome.failures.count) items"
            alert.informativeText = outcome.failures.prefix(6)
                .map { outcome.failures.count == 1 ? $0.reason : "• \($0.name): \($0.reason)" }
                .joined(separator: "\n")
            alert.runModal()
        }
    }

    /// Files and links dropped on the window arrive one provider at a time; batch them.
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in AppModel.shared.enqueueDrop(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in AppModel.shared.handleLink(url) }
                }
            }
        }
        return accepted
    }

    func enqueueDrop(_ url: URL) {
        pendingDrops.append(url)
        guard !dropFlushScheduled else { return }
        dropFlushScheduled = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            let urls = self.pendingDrops
            self.pendingDrops = []
            self.dropFlushScheduled = false
            self.importFiles(urls)
        }
    }

    /// Only direct edits in the Workshop field and explicit Paste actions can
    /// automatically start a download. Opening a URL from another app cannot.
    func editWorkshopDraft(_ value: String) {
        let paste = WorkshopStatus.isBulkEntry(from: workshopDraft, to: value)
        workshopDraft = value
        if paste { downloadWorkshopItem() }
    }

    func downloadWorkshopItem() {
        guard let item = WorkshopItem(workshopDraft), !workshopStatus.isBusy,
              !library.wallpapers.contains(where: { $0.workshopID == item.id }) else { return }
        workshopTask?.cancel()
        workshopStatus = .checking
        workshopTask = Task { @MainActor [weak self] in
            // Coalesce successive text-field updates. A replacement paste cancels
            // the old lookup before it can dispatch or publish a stale result.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            let local = await WorkshopProject.scan()
            guard let self, !Task.isCancelled else { return }
            if let existing = local.first(where: { $0.item == item }) {
                self.workshopStatus = .ready(existing)
                return
            }
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") else {
                self.workshopStatus = .failed("Install Steam or use one of the options below.")
                return
            }
            self.workshopStatus = .waiting
            do {
                let ticket = try await SteamWorkshopClient.start(item, application: app)
                let clock = ContinuousClock()
                let start = clock.now
                var acknowledged = false
                while !Task.isCancelled {
                    let status = await SteamWorkshopClient.status(ticket)
                    guard !Task.isCancelled else { return }
                    switch status {
                    case .ready(let project):
                        self.workshopStatus = .ready(project)
                        return
                    case .failed(let message):
                        self.workshopStatus = .failed(message)
                        return
                    case .downloading:
                        if !acknowledged { self.workshopStatus = .downloading }
                        acknowledged = true
                    case .waiting:
                        break
                    }
                    let elapsed = start.duration(to: clock.now)
                    if elapsed > .seconds(acknowledged ? 1800 : 90) {
                        self.workshopStatus = .failed("Still waiting for the project. Check Steam, then click Refresh or choose the downloaded folder.")
                        return
                    }
                    try await Task.sleep(for: .seconds(elapsed > .seconds(30) ? 3 : 1))
                }
            } catch let error as SteamWorkshopClient.ClientError {
                guard !Task.isCancelled else { return }
                self.workshopStatus = .failed(error.localizedDescription)
            } catch {
                guard !Task.isCancelled else { return }
                self.workshopStatus = .failed("Mirage couldn’t start the download. Open Steam and sign in, then try again.")
            }
        }
    }

    /// A Workshop page is an item to import, never the wallpaper itself.
    private func openWorkshop(_ text: String, pasted: Bool = false) -> Bool {
        guard let item = WorkshopItem(text) else { return false }
        workshopDraft = item.url.absoluteString
        sidebar = .discover
        AppDelegate.shared?.showLibrary()
        if pasted { downloadWorkshopItem() }
        return true
    }

    func handleLink(_ url: URL) {
        if url.isFileURL {
            enqueueDrop(url)
            return
        }
        guard !openWorkshop(url.absoluteString) else { return }
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            showToast("Use a file, web address or Steam Workshop link.", isError: true)
            return
        }
        if Importer.linkDownloadExtensions.contains(url.pathExtension.lowercased()) {
            downloadAndImport(url)
        } else {
            websiteDraft = url.absoluteString
            AppDelegate.shared?.showLibrary()
            showAddWebsite = true
        }
    }

    private func downloadAndImport(_ url: URL) {
        activeImports += 1
        importProgress = ImportProgress(done: 0, total: 1, message: "Downloading \(url.lastPathComponent)…")
        Task { @MainActor in
            do {
                let local = try await Importer.download(url)
                self.activeImports -= 1
                self.importFiles([local], download: url)
            } catch {
                self.activeImports -= 1
                if self.activeImports == 0 { self.importProgress = nil }
                self.showToast("Download failed: \(error.localizedDescription)",
                               symbol: "exclamationmark.triangle.fill",
                               isError: true)
            }
        }
    }

    /// ⌘V with a file or link on the clipboard.
    func importFromPasteboard(_ pasteboard: NSPasteboard) {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            let files = urls.filter { $0.isFileURL }
            if !files.isEmpty {
                importFiles(files)
            } else if let link = urls.first, !openWorkshop(link.absoluteString, pasted: true) {
                handleLink(link)
            }
            return
        }
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !openWorkshop(text, pasted: true) else { return }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            handleLink(url)
        }
    }

    // MARK: Websites

    @discardableResult
    func addWebsite(_ raw: String) -> Bool {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if openWorkshop(text) { return true }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.displayHost != nil else {
            showToast("That doesn't look like a web address", symbol: "exclamationmark.triangle.fill", isError: true)
            return false
        }
        let wallpaper = Importer.website(url)
        library.add([wallpaper])
        selectedID = wallpaper.id
        if sidebar == .discover || sidebar == .settings || sidebar == .images || sidebar == .scenes || sidebar == .videos { sidebar = .all }
        if desktop.assignments.isEmpty {
            apply(wallpaper)
        } else {
            showToast("Added \(wallpaper.name)", symbol: "globe")
        }
        return true
    }

    // MARK: Downloads folder

    func scanDownloads() {
        downloadsState = .scanning
        let signatures = library.importSignatures
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[DownloadCandidate], Error> in
                do {
                    return .success(try DownloadsScanner.scan(excluding: signatures))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let items):
                self.downloads = items
                self.downloadsState = .done
                Pref.set(true, Pref.hasScannedDownloads)
            case .failure:
                self.downloads = []
                self.downloadsState = .denied
            }
        }
    }

    func openFilesAndFoldersPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Toasts

    func showToast(_ message: String, symbol: String = "checkmark.circle.fill", isError: Bool = false) {
        toast = Toast(message: message, symbol: symbol, isError: isError)
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}
