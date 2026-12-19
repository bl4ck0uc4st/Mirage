import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController
    @AppStorage("libraryListLayout") private var listLayout = false

    var body: some View {
        let items = model.visibleWallpapers
        let selectionHidden = model.selectedID.map { id in !items.contains { $0.id == id } } ?? false
        Group {
            if library.wallpapers.isEmpty {
                EmptyLibraryView()
            } else {
                VStack(spacing: 0) {
                    layoutBar
                    if items.isEmpty {
                        noMatches
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        collection(items)
                    }
                }
            }
        }
        .navigationTitle(model.sidebarTitle)
        .navigationSubtitle(items.count == 1 ? "1 wallpaper" : "\(items.count) wallpapers")
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search wallpapers")
        .toolbar { toolbarContent }
        .inspector(isPresented: inspectorVisibility) {
            InspectorView()
                .inspectorColumnWidth(min: 280, ideal: 312, max: 400)
        }
        .onAppear {
            if model.selectedID == nil, let active = desktop.primaryWallpaperID,
               items.contains(where: { $0.id == active }) {
                model.selectedID = active
            }
        }
        .onChange(of: selectionHidden, initial: true) { _, hidden in
            // Keyboard actions should never affect an item hidden by a filter.
            if hidden { model.selectedID = nil }
        }
    }

    private var inspectorVisibility: Binding<Bool> {
        Binding(get: { model.showInspector && !library.wallpapers.isEmpty },
                set: { if !library.wallpapers.isEmpty { model.showInspector = $0 } })
    }

    private var layoutBar: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Sort by", selection: $model.sort) {
                    ForEach(LibrarySort.allCases) { sort in
                        Text(sort.label).tag(sort)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.sort.label, systemImage: "arrow.up.arrow.down")
                    .font(.callout.weight(.medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sort wallpapers")
            .accessibilityLabel("Sort by \(model.sort.label)")
            Spacer(minLength: 0)
            Picker("Library layout", selection: $listLayout) {
                Label("Grid", systemImage: "square.grid.2x2").tag(false)
                Label("List", systemImage: "list.bullet").tag(true)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .labelsHidden()
            .frame(width: 76)
            .help("Switch between grid and list")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private func collection(_ items: [Wallpaper]) -> some View {
        let sizing: GridItem.Size = listLayout ? .flexible() : .adaptive(minimum: 208, maximum: 430)
        let columns = [GridItem(sizing, spacing: 18, alignment: .top)]
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: listLayout ? 4 : 22) {
                    ForEach(items) { wallpaper in
                        WallpaperCard(wallpaper: wallpaper, listLayout: listLayout)
                    }
                }
                .padding(.horizontal, listLayout ? 14 : 24)
                .padding(.top, 8)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.selectedID = nil })
            }
            .onChange(of: model.selectedID, initial: true) { _, selection in
                if let selection { proxy.scrollTo(selection) }
            }
        }
    }

    @ViewBuilder
    private var noMatches: some View {
        if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView {
                Label("No matching wallpapers", systemImage: "magnifyingglass")
            } description: {
                Text("Try a name, format, resolution or Steam Workshop ID.")
            } actions: {
                Button("Clear Search") { model.searchText = "" }
            }
        } else if model.sidebar == .favorites {
            ContentUnavailableView {
                Label("No favorites yet", systemImage: "heart")
            } description: {
                Text("Click the heart on a wallpaper to keep it here and in the menu bar.")
            } actions: {
                Button("View All Wallpapers") { model.sidebar = .all }
            }
        } else {
            ContentUnavailableView {
                Label("Nothing here yet", systemImage: "square.grid.2x2")
            } actions: {
                Button("Import Files…") { model.presentImportPanel() }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button {
                    model.presentImportPanel()
                } label: {
                    Label("Import Files or Folders…", systemImage: "folder.badge.plus")
                }
                Button {
                    model.showAddWebsite = true
                } label: {
                    Label("Add Website…", systemImage: "globe")
                }
                Divider()
                Button {
                    model.sidebar = .discover
                } label: {
                    Label("Steam Workshop", systemImage: "gamecontroller")
                }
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
            .labelStyle(.titleAndIcon)
            .help("Import wallpapers or open the menu for Steam Workshop and websites")

            Button {
                model.showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .disabled(library.wallpapers.isEmpty)
            .help(model.showInspector ? "Hide inspector" : "Show inspector")
        }
    }
}

// MARK: - Empty state

struct EmptyLibraryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Add your first wallpaper")
                    .font(.system(size: 26, weight: .bold))
                Text("Drop a video, image or Wallpaper Engine folder here. Your first wallpaper goes straight to the desktop.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: 375)
            }
            HStack(spacing: 12) {
                Button {
                    model.presentImportPanel()
                } label: {
                    Label("Import Files…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.sidebar = .discover
                } label: {
                    Label("Steam Workshop", systemImage: "gamecontroller")
                }
            }
            .controlSize(.large)
            Button("Add a website instead") { model.showAddWebsite = true }
                .buttonStyle(.link)
            if let sample = Bundle.main.url(forResource: "Blue Hour", withExtension: nil) {
                Divider().frame(maxWidth: 340)
                HStack(spacing: 12) {
                    Image(systemName: "moon.stars.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.brand)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Blue Hour").font(.headline)
                        Text("Live clock, date and optional music")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Set Wallpaper") { model.importFiles([sample]) }
                        .disabled(model.importProgress != nil)
                        .help("Add the included web wallpaper to your library and desktop")
                }
                .frame(maxWidth: 360)
                .multilineTextAlignment(.leading)
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Library items

/// Browsing always uses still artwork. Only the inspector can start a live preview.
private struct WallpaperCard: View {
    let wallpaper: Wallpaper
    let listLayout: Bool

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var desktop: DesktopController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var hovering = false

    private var isSelected: Bool { model.selectedID == wallpaper.id }
    private var isActive: Bool { desktop.activeWallpaperIDs.contains(wallpaper.id) }
    private var onAllDisplays: Bool { desktop.isShowing(wallpaper.id, on: nil) }

    var body: some View {
        Group {
            if listLayout {
                row
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    artwork
                    HStack(spacing: 6) {
                        caption
                        favoriteButton
                        moreButton
                    }
                    .padding(.leading, 2)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onDisappear { hovering = false }
        .onTapGesture(count: 2) { model.apply(wallpaper) }
        .simultaneousGesture(TapGesture().onEnded { model.selectedID = wallpaper.id })
        .contextMenu { WallpaperMenuItems(wallpaper: wallpaper) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(wallpaper.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { inspect() }
        .accessibilityAction(named: "Set as Wallpaper") { model.apply(wallpaper) }
    }

    private var row: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return HStack(spacing: 10) {
            ThumbnailView(wallpaper: wallpaper)
                .frame(width: 80, height: 45)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if isActive {
                        Image(systemName: "display")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(4)
                            .background(.black.opacity(0.7), in: Circle())
                            .padding(3)
                            .help(desktop.status.label)
                            .accessibilityLabel("On desktop")
                    }
                }
            caption
            favoriteButton
            moreButton
        }
        .padding(9)
        .background(shape.fill(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(hovering ? 0.06 : 0)))
        .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5))
    }

    private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return Color.black
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay { ThumbnailView(wallpaper: wallpaper) }
            .overlay(alignment: .topLeading) {
                if isActive {
                    Pill(text: "On desktop", dot: desktop.status.tint)
                        .padding(9)
                        .help(desktop.status.label)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let quality = wallpaper.qualityBadge { Pill(text: quality).padding(9) }
            }
            .overlay(alignment: .bottom) {
                if hovering { hoverBar }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.75))
            .overlay {
                if isSelected {
                    shape.inset(by: -3).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .help("Double-click to set as wallpaper")
    }

    private var hoverBar: some View {
        HStack(spacing: 6) {
            Button {
                if onAllDisplays {
                    inspect()
                } else {
                    model.apply(wallpaper)
                }
            } label: {
                Label(onAllDisplays ? "Details" : "Set Wallpaper",
                      systemImage: onAllDisplays ? "slider.horizontal.3" : "display")
            }
            .buttonStyle(CapsuleButtonStyle())

            Spacer(minLength: 0)

            if desktop.displays.count > 1 {
                Menu {
                    ForEach(desktop.displays) { display in
                        Button("Show on \(display.name)") { model.apply(wallpaper, displayKey: display.id) }
                    }
                } label: {
                    Label("Choose a display", systemImage: "display.2")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.button)
                .buttonStyle(CapsuleButtonStyle(prominent: false))
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Choose a display")
            }
        }
        .padding(10)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.58)], startPoint: .top, endPoint: .bottom))
        .transition(.opacity)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(wallpaper.name)
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 5) {
                if wallpaper.hasAudio == true || wallpaper.soundtrackName != nil {
                    Image(systemName: "music.note")
                        .accessibilityLabel("Includes audio")
                        .help("Includes audio")
                }
                if wallpaper.clock.face != .off {
                    Image(systemName: "clock")
                        .accessibilityLabel(wallpaper.clock.face.rawValue)
                        .help(wallpaper.clock.face.rawValue)
                }
                ViewThatFits(in: .horizontal) {
                    Text(wallpaper.metadataLine).fixedSize()
                    Text([wallpaper.formatLabel, wallpaper.qualityBadge, wallpaper.durationLabel]
                        .compactMap { $0 }.joined(separator: " · ")).fixedSize()
                    Text([wallpaper.formatLabel, wallpaper.qualityBadge].compactMap { $0 }.joined(separator: " · "))
                }
                .monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Color.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(wallpaper.name + "\n" + wallpaper.metadataLine)
    }

    private var favoriteButton: some View {
        let title = wallpaper.isFavorite ? "Remove from Favorites" : "Add to Favorites"
        return Button {
            model.toggleFavorite(wallpaper.id)
        } label: {
            Image(systemName: wallpaper.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(wallpaper.isFavorite ? Color.pink : Color.secondary)
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private var moreButton: some View {
        Menu {
            WallpaperMenuItems(wallpaper: wallpaper)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 24, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions for \(wallpaper.name)")
        .help("More actions")
    }

    private func inspect() {
        model.selectedID = wallpaper.id
        model.showInspector = true
    }
}

/// Shared by the card's context menu and the inspector.
struct WallpaperMenuItems: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var desktop: DesktopController

    var body: some View {
        Button("Show Details") {
            model.selectedID = wallpaper.id
            model.showInspector = true
        }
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
