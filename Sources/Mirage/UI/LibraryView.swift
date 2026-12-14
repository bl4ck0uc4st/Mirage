import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore

    private let columns = [GridItem(.adaptive(minimum: 232, maximum: 420), spacing: 20, alignment: .top)]

    var body: some View {
        let items = model.visibleWallpapers
        content(items)
            .navigationTitle(model.sidebarTitle)
            .navigationSubtitle(subtitle(items.count))
            .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search wallpapers")
            .toolbar { toolbarContent }
            .inspector(isPresented: $model.showInspector) {
                InspectorView()
                    .inspectorColumnWidth(min: 280, ideal: 312, max: 400)
            }
    }

    @ViewBuilder
    private func content(_ items: [Wallpaper]) -> some View {
        if library.wallpapers.isEmpty {
            EmptyLibraryView()
        } else if items.isEmpty {
            if model.searchText.isEmpty && model.sidebar == .favorites {
                ContentUnavailableView("No favorites yet",
                                       systemImage: "heart",
                                       description: Text("Click the heart on a wallpaper to keep it here and in the menu bar."))
            } else if model.searchText.isEmpty {
                ContentUnavailableView("Nothing here yet",
                                       systemImage: "square.grid.2x2",
                                       description: Text("Wallpapers of this kind will show up here."))
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 26) {
                    ForEach(items) { wallpaper in
                        WallpaperCard(wallpaper: wallpaper)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.selectedID = nil }
                )
            }
        }
    }

    private func subtitle(_ count: Int) -> String {
        count == 1 ? "1 wallpaper" : "\(count) wallpapers"
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Sort By", selection: $model.sort) {
                    ForEach(LibrarySort.allCases) { sort in
                        Text(sort.label).tag(sort)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .help("Sort wallpapers")

            Menu {
                Button {
                    model.presentImportPanel()
                } label: {
                    Label("Import Files…", systemImage: "square.and.arrow.down")
                }
                Button {
                    model.showAddWebsite = true
                } label: {
                    Label("Add Website…", systemImage: "globe")
                }
                Divider()
                Button {
                    model.sidebar = .discover
                    model.scanDownloads()
                } label: {
                    Label("Find in Downloads", systemImage: "arrow.down.circle")
                }
            } label: {
                Label("Add", systemImage: "plus")
            } primaryAction: {
                model.presentImportPanel()
            }
            .help("Add wallpapers (click), more options (hold)")

            Button {
                model.showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help(model.showInspector ? "Hide inspector" : "Show inspector")
        }
    }
}

// MARK: - Empty state

struct EmptyLibraryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Theme.brand)
                    .frame(width: 104, height: 104)
                    .shadow(color: Color(red: 0.6, green: 0.3, blue: 0.9).opacity(0.35), radius: 24, x: 0, y: 12)
                Image(systemName: "sparkles")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(Color.white)
            }
            VStack(spacing: 8) {
                Text("Make your desktop come alive")
                    .font(.system(size: 26, weight: .bold))
                Text("Drag in a video, GIF or folder from anywhere, or pick up free wallpapers from the sites in Discover.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
            HStack(spacing: 10) {
                Button {
                    model.presentImportPanel()
                } label: {
                    Label("Import Files…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    model.sidebar = .discover
                } label: {
                    Label("Discover Wallpapers", systemImage: "sparkles")
                }
                .controlSize(.large)
            }
            Text("MP4 · MOV · WebM · GIF · Images · Websites · Wallpaper Engine folders")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary.opacity(0.8))
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Card

struct WallpaperCard: View {
    let wallpaper: Wallpaper

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController
    @LocalState private var hovering = false
    @LocalState private var previewing = false
    @LocalState private var hoverTask: Task<Void, Never>? = nil

    private var isSelected: Bool { model.selectedID == wallpaper.id }
    private var isActive: Bool { desktop.activeWallpaperIDs.contains(wallpaper.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            artwork
            caption
        }
        .contentShape(Rectangle())
        .onHover { inside in hoverChanged(inside) }
        .gesture(TapGesture(count: 2).onEnded { model.apply(wallpaper) })
        .simultaneousGesture(TapGesture().onEnded { model.selectedID = wallpaper.id })
        .contextMenu { WallpaperMenuItems(wallpaper: wallpaper) }
        .onDisappear {
            hoverTask?.cancel()
            previewing = false
        }
        .help("Double-click to set as wallpaper")
    }

    private var artwork: some View {
        Color.black
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay { ThumbnailView(wallpaper: wallpaper) }
            .overlay { previewLayer }
            .overlay(alignment: .bottom) { hoverBar }
            .overlay(alignment: .topLeading) { badges }
            .overlay(alignment: .topTrailing) { favoriteButton }
            .overlay(alignment: .bottomTrailing) { durationBadge }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.1),
                                  lineWidth: isSelected ? 3 : 1)
            }
            .shadow(color: Color.black.opacity(hovering ? 0.28 : 0.12),
                    radius: hovering ? 14 : 5,
                    x: 0,
                    y: hovering ? 7 : 2)
            .scaleEffect(hovering ? 1.018 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: hovering)
            .animation(.easeOut(duration: 0.15), value: isSelected)
    }

    @ViewBuilder
    private var previewLayer: some View {
        if previewing, wallpaper.kind == .video, let source = library.mediaSource(for: wallpaper) {
            RendererPreview(source: source,
                            options: PlaybackOptions(scaling: .fill, speed: wallpaper.speed, volume: 0),
                            playing: true)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var hoverBar: some View {
        if hovering {
            HStack(spacing: 8) {
                Button {
                    model.apply(wallpaper)
                } label: {
                    Label(isActive ? "Playing" : "Set Wallpaper", systemImage: isActive ? "checkmark" : "play.fill")
                }
                .buttonStyle(CapsuleButtonStyle(prominent: !isActive))

                Spacer(minLength: 0)

                if desktop.displays.count > 1 {
                    Menu {
                        ForEach(desktop.displays) { display in
                            Button("Show on \(display.name)") { model.apply(wallpaper, displayKey: display.id) }
                        }
                    } label: {
                        Image(systemName: "display.2")
                    }
                    .menuStyle(.button)
                    .buttonStyle(CapsuleButtonStyle(prominent: false))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Choose a display")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [Color.clear, Color.black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            )
            .transition(.opacity)
        }
    }

    private var badges: some View {
        HStack(spacing: 5) {
            if isActive {
                Pill(text: "On Desktop", dot: Color.green)
            }
            if let quality = wallpaper.qualityBadge {
                Pill(text: quality)
            }
        }
        .padding(8)
    }

    private var favoriteButton: some View {
        Button {
            model.toggleFavorite(wallpaper.id)
        } label: {
            Image(systemName: wallpaper.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(wallpaper.isFavorite ? Color.pink : Color.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.black.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .padding(7)
        .opacity(wallpaper.isFavorite || hovering ? 1 : 0)
        .help(wallpaper.isFavorite ? "Remove from Favorites" : "Add to Favorites")
    }

    @ViewBuilder
    private var durationBadge: some View {
        if !hovering, let duration = wallpaper.durationLabel {
            Pill(text: duration).padding(8)
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(wallpaper.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(wallpaper.metadataLine)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 2)
    }

    private func hoverChanged(_ inside: Bool) {
        hovering = inside
        hoverTask?.cancel()
        if inside {
            hoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.25)) { previewing = true }
            }
        } else {
            withAnimation(.easeOut(duration: 0.15)) { previewing = false }
        }
    }
}

/// Shared by the card's context menu and the inspector.
struct WallpaperMenuItems: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var desktop: DesktopController

    var body: some View {
        Button("Set as Wallpaper") { model.apply(wallpaper) }
        if desktop.displays.count > 1 {
            Menu("Show On") {
                ForEach(desktop.displays) { display in
                    Button(display.name) { model.apply(wallpaper, displayKey: display.id) }
                }
            }
        }
        Divider()
        Button(wallpaper.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            model.toggleFavorite(wallpaper.id)
        }
        Button(wallpaper.kind == .website ? "Open Page in Browser" : "Show in Finder") {
            model.reveal(wallpaper)
        }
        if wallpaper.sourceURL != nil && wallpaper.kind != .website {
            Button("Open Download Page") { model.openSource(wallpaper) }
        }
        Divider()
        Button("Remove from Library…", role: .destructive) {
            model.requestDelete(wallpaper)
        }
    }
}
