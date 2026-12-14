import AppKit
import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        if let wallpaper = model.selectedWallpaper {
            WallpaperInspector(wallpaper: wallpaper)
                .id(wallpaper.id)
        } else {
            InspectorPlaceholder()
        }
    }
}

private struct InspectorPlaceholder: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.dashed")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color.secondary.opacity(0.7))
            Text("No Selection")
                .font(.headline)
            Text("Click a wallpaper to see its details.\nDouble-click to put it on your desktop.")
                .font(.callout)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            if !library.wallpapers.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .padding(.top, 6)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let count = library.wallpapers.count
        let live = desktop.activeDisplayCount
        let wallpapers = count == 1 ? "1 wallpaper" : "\(count) wallpapers"
        let displays = live == 1 ? "1 display live" : "\(live) displays live"
        return "\(wallpapers) · \(displays)"
    }
}

private let allDisplaysTarget = "__all__"

struct WallpaperInspector: View {
    let wallpaper: Wallpaper

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var desktop: DesktopController
    @LocalState private var name = ""
    @LocalState private var target = allDisplaysTarget
    @LocalState private var scaling = Scaling.fill
    @LocalState private var speed = 1.0
    @LocalState private var volume = 0.0
    @LocalState private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                preview
                titleSection
                applySection
                playbackSection
                detailsSection
                actionsSection
            }
            .padding(16)
        }
        .onAppear {
            name = wallpaper.name
            scaling = wallpaper.scaling
            speed = wallpaper.speed
            volume = wallpaper.volume
            loaded = true
        }
        .onDisappear {
            model.rename(wallpaper.id, to: name)
            library.save()
        }
        .onChange(of: scaling) { _, newValue in
            guard loaded, newValue != wallpaper.scaling else { return }
            model.setScaling(newValue, for: wallpaper.id)
        }
        .onChange(of: speed) { _, newValue in
            guard loaded, newValue != wallpaper.speed else { return }
            model.setSpeed(newValue, for: wallpaper.id, persist: false)
            model.scheduleLibrarySave()
        }
        .onChange(of: volume) { _, newValue in
            guard loaded, newValue != wallpaper.volume else { return }
            model.setVolume(newValue, for: wallpaper.id, persist: false)
            model.scheduleLibrarySave()
        }
    }

    // MARK: Preview

    private var preview: some View {
        Color.black
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay { ThumbnailView(wallpaper: wallpaper) }
            .overlay { livePreview }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 3)
    }

    @ViewBuilder
    private var livePreview: some View {
        if wallpaper.kind != .image, let source = library.mediaSource(for: wallpaper) {
            RendererPreview(source: source,
                            options: PlaybackOptions(scaling: wallpaper.scaling, speed: wallpaper.speed, volume: 0),
                            playing: model.libraryVisible,
                            configure: snapshotHook)
                .allowsHitTesting(false)
        }
    }

    /// Web wallpapers get their thumbnail from the first preview, and WebM files their size and length.
    private var snapshotHook: @MainActor (RendererView) -> Void {
        let store = library
        let id = wallpaper.id
        return { view in
            view.onSnapshot = { image in store.storeSnapshot(image, for: id) }
            if let web = view as? WebRendererView {
                web.onVideoMetadata = { width, height, duration in
                    store.updateVideoMetadata(id, width: width, height: height, duration: duration)
                }
            }
        }
    }

    // MARK: Title

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .semibold))
                .onSubmit { model.rename(wallpaper.id, to: name) }
            HStack(spacing: 6) {
                TagChip(text: wallpaper.formatLabel)
                if let quality = wallpaper.qualityBadge { TagChip(text: quality) }
                if let duration = wallpaper.durationLabel { TagChip(text: duration) }
                if wallpaper.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.pink)
                }
            }
            if let host = wallpaper.sourceHost, wallpaper.kind != .website {
                Button {
                    model.openSource(wallpaper)
                } label: {
                    Label("From \(host)", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12))
                }
                .buttonStyle(.link)
                .help("Open the page this was downloaded from")
            }
        }
    }

    // MARK: Apply

    private var applySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if desktop.displays.count > 1 {
                Picker("Show on", selection: $target) {
                    Text("All Displays").tag(allDisplaysTarget)
                    ForEach(desktop.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
            }
            Button {
                model.apply(wallpaper, displayKey: targetKey)
            } label: {
                Label(isShowingOnTarget ? "On Your Desktop" : "Set as Wallpaper",
                      systemImage: isShowingOnTarget ? "checkmark.circle.fill" : "play.rectangle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var targetKey: String? {
        target == allDisplaysTarget ? nil : target
    }

    private var isShowingOnTarget: Bool {
        desktop.isShowing(wallpaper.id, on: targetKey)
    }

    // MARK: Playback

    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Playback")
            LabeledContent("Scaling") {
                Picker("Scaling", selection: $scaling) {
                    ForEach(Scaling.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 190)
            }
            if wallpaper.kind.isVideo {
                LabeledContent("Speed") {
                    HStack(spacing: 8) {
                        Slider(value: $speed, in: 0.25...2.0, step: 0.25)
                        Text(speedLabel)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .frame(maxWidth: 190)
                }
                LabeledContent("Sound") {
                    HStack(spacing: 8) {
                        Image(systemName: volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 16)
                        Slider(value: $volume, in: 0.0...1.0)
                    }
                    .frame(maxWidth: 190)
                }
                Text("Sound plays on one display at a time. Most live wallpapers are silent.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    private var speedLabel: String {
        speed == speed.rounded() ? String(format: "%.0f×", speed) : String(format: "%.2g×", speed)
    }

    // MARK: Details

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Details")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(wallpaper.detailRows) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(Color.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(row.value)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
            .font(.system(size: 12))
        }
    }

    // MARK: Actions

    private var actionsSection: some View {
        HStack(spacing: 8) {
            Button {
                model.toggleFavorite(wallpaper.id)
            } label: {
                Label(wallpaper.isFavorite ? "Favorited" : "Favorite",
                      systemImage: wallpaper.isFavorite ? "heart.fill" : "heart")
            }
            Button {
                model.reveal(wallpaper)
            } label: {
                Label(wallpaper.kind == .website ? "Open Page" : "Show in Finder",
                      systemImage: wallpaper.kind == .website ? "safari" : "folder")
            }
            Spacer(minLength: 0)
            Button(role: .destructive) {
                model.requestDelete(wallpaper)
            } label: {
                Image(systemName: "trash")
            }
            .help("Remove from Library")
        }
        .labelStyle(.titleAndIcon)
    }
}
