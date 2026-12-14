import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController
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
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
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
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.toast)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.importProgress)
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
        List(selection: $model.sidebar) {
            Section("Library") {
                row(.all, "All Wallpapers", "square.grid.2x2", count: library.wallpapers.count)
                row(.favorites, "Favorites", "heart", count: library.wallpapers.filter { $0.isFavorite }.count)
                if library.wallpapers.contains(where: { $0.kind.isVideo }) {
                    row(.videos, "Videos", "film", count: library.wallpapers.filter { $0.kind.isVideo }.count)
                }
                if library.wallpapers.contains(where: { $0.kind.isWeb }) {
                    row(.web, "Web & HTML", "globe", count: library.wallpapers.filter { $0.kind.isWeb }.count)
                }
                if library.wallpapers.contains(where: { $0.kind == .image }) {
                    row(.images, "Still Images", "photo", count: library.wallpapers.filter { $0.kind == .image }.count)
                }
            }
            Section("Get More") {
                Label("Discover", systemImage: "sparkles")
                    .tag(SidebarItem.discover)
            }
            Section {
                Label("Settings", systemImage: "gearshape")
                    .tag(SidebarItem.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NowPlayingCard()
                .padding(10)
        }
    }

    private func row(_ item: SidebarItem, _ title: String, _ symbol: String, count: Int) -> some View {
        Label(title, systemImage: symbol)
            .badge(count)
            .tag(item)
    }
}

/// Mini player at the bottom of the sidebar.
struct NowPlayingCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController

    var body: some View {
        let current = library.wallpaper(desktop.primaryWallpaperID)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                artwork(current)
                    .frame(width: 64, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(current?.name ?? "Nothing playing")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(desktop.status.tint).frame(width: 6, height: 6)
                        Text(statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button {
                    model.togglePause()
                } label: {
                    Image(systemName: desktop.userPaused ? "play.fill" : "pause.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity)
                }
                .help(desktop.userPaused ? "Resume wallpapers" : "Pause wallpapers")
                .disabled(desktop.activeDisplayCount == 0)

                Button {
                    model.shuffle()
                } label: {
                    Image(systemName: "shuffle").frame(maxWidth: .infinity)
                }
                .help("Shuffle to another wallpaper")
                .disabled(library.wallpapers.count < 2)
            }
            .controlSize(.regular)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    @ViewBuilder
    private func artwork(_ wallpaper: Wallpaper?) -> some View {
        if let wallpaper {
            ThumbnailView(wallpaper: wallpaper)
        } else {
            ZStack {
                Color.primary.opacity(0.08)
                Image(systemName: "moon.zzz").foregroundStyle(Color.secondary)
            }
        }
    }

    private var statusText: String {
        if case .playing = desktop.status, desktop.activeDisplayCount > 1 {
            return "Playing on \(desktop.activeDisplayCount) displays"
        }
        return desktop.status.label
    }
}
