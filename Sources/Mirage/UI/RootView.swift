import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 300)
        } detail: {
            DetailView()
        }
        .frame(minWidth: 860, minHeight: 560)
        .overlay {
            if dropTargeted {
                DropOverlay().transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            BottomOverlay()
                .padding(.bottom, 22)
        }
        .onDrop(of: [UTType.fileURL, UTType.url], isTargeted: $dropTargeted) { providers in
            model.handleDrop(providers)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: dropTargeted)
        .sheet(isPresented: $model.showAddWebsite) {
            AddWebsiteSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingView()
                .environmentObject(model)
        }
        .confirmationDialog(deletionTitle, isPresented: $model.confirmingDeletion, titleVisibility: .visible) {
            Button("Remove from Mirage", role: .destructive) { model.confirmDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Mirage deletes its own copy. Your original download isn't touched.")
        }
    }

    private var deletionTitle: String {
        "Remove “\(model.pendingDeletion?.name ?? "this wallpaper")”?"
    }
}

/// Toasts and import progress, floating above the content.
private struct BottomOverlay: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            if let progress = model.importProgress {
                ImportProgressView(progress: progress)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let toast = model.toast {
                ToastView(toast: toast)
                    .id(toast.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.toast)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.importProgress != nil)
        .allowsHitTesting(false)
    }
}

struct DetailView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        switch model.sidebar ?? .all {
        case .discover:
            DiscoverView()
        case .settings:
            SettingsView()
        default:
            LibraryView()
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let counts = LibraryCounts(library.wallpapers)
        List(selection: $model.sidebar) {
            Section("Library") {
                row(.all, "All Wallpapers", "square.grid.2x2", .accentColor, count: library.wallpapers.count)
                row(.favorites, "Favorites", "heart", .pink, count: counts.favorites)
            }
            if !library.wallpapers.isEmpty {
                Section("Media") {
                    row(.videos, "Videos", "film", .purple, count: counts.videos)
                    row(.images, "Still Images", "photo", .teal, count: counts.images)
                    if counts.scenes > 0 {
                        row(.scenes, "Scenes", "square.3.layers.3d", .orange, count: counts.scenes)
                    }
                    row(.web, "Web & HTML", "globe", .blue, count: counts.web)
                }
            }
            Section("Mirage") {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Discover")
                        Text("Steam Workshop & more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 3)
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(Theme.brand)
                }
                .tag(SidebarItem.discover)
                row(.settings, "Settings", "gearshape", .secondary, count: 0)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NowPlayingCard()
                .padding(12)
        }
    }

    private func row(_ item: SidebarItem, _ title: String, _ symbol: String, _ tint: Color, count: Int) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundStyle(model.sidebar == item ? Color.primary : tint)
        }
        .badge(count)
        .tag(item)
    }
}

private struct LibraryCounts {
    var favorites = 0
    var videos = 0
    var images = 0
    var scenes = 0
    var web = 0

    init(_ wallpapers: [Wallpaper]) {
        for item in wallpapers {
            if item.isFavorite { favorites += 1 }
            switch item.kind {
            case .video, .webVideo: videos += 1
            case .image: images += 1
            case .scene: scenes += 1
            case .website, .webFolder: web += 1
            }
        }
    }
}

/// A still thumbnail and controls for the separate desktop player.
private struct NowPlayingCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController
    @AppStorage(Pref.muteAll) private var muteAll = false

    private var current: Wallpaper? {
        if let primary = library.wallpaper(desktop.primaryWallpaperID) { return primary }
        // A secondary display may be the only one with a wallpaper.
        for display in desktop.displays {
            if let item = library.wallpaper(desktop.wallpaperID(onDisplay: display.id)) { return item }
        }
        return nil
    }

    var body: some View {
        if let current {
            VStack(spacing: 0) {
                Button {
                    model.searchText = ""
                    model.sidebar = .all
                    model.selectedID = current.id
                    model.showInspector = true
                } label: {
                    artwork(current)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show \(current.name) in library. \(desktop.status.label)")
                .help("Show \(current.name) in the library")
                controls
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .miragePanel()
        } else if !library.wallpapers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Wallpaper is off", systemImage: "moon.zzz")
                    .font(.headline)
                Text("Double-click a wallpaper to put it on your desktop.")
                    .font(.callout)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if library.wallpapers.count > 1 {
                    Button {
                        model.shuffle()
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .miragePanel()
        }
    }

    private func artwork(_ wallpaper: Wallpaper) -> some View {
        ZStack(alignment: .bottomLeading) {
            ThumbnailView(wallpaper: wallpaper)
                .id(wallpaper.id)
            LinearGradient(colors: [.clear, .black.opacity(0.7), .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(wallpaper.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(desktop.status.tint).frame(width: 7, height: 7)
                    Text(desktop.status.shortLabel)
                    if desktop.activeDisplayCount > 1 {
                        Text("· \(desktop.activeDisplayCount) displays")
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(12)
        }
        .frame(height: 96)
        .contentShape(Rectangle())
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button {
                muteAll.toggle()
            } label: {
                controlIcon(muteAll ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .help(muteAll ? "Restore wallpaper sound levels" : "Mute all wallpapers")
            .accessibilityLabel(muteAll ? "Restore wallpaper sound levels" : "Mute all wallpapers")

            Button {
                model.togglePause()
            } label: {
                controlIcon(desktop.userPaused ? "play.fill" : "pause.fill")
            }
            .help(desktop.userPaused ? "Resume wallpapers" : "Pause wallpapers")
            .accessibilityLabel(desktop.userPaused ? "Resume wallpapers" : "Pause wallpapers")
            .disabled(desktop.activeDisplayCount == 0)

            Button {
                model.shuffle()
            } label: {
                controlIcon("shuffle")
            }
            .help("Shuffle to another wallpaper")
            .accessibilityLabel("Shuffle wallpapers")
            .disabled(library.wallpapers.count < 2)
        }
        .buttonStyle(.plain)
        .padding(5)
    }

    private func controlIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
    }
}
