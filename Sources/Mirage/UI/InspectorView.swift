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
                .foregroundStyle(Theme.brand)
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
    @LocalState private var previewing = false
    @AppStorage(Pref.muteAll) private var muteAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                preview
                titleSection
                applySection
                if wallpaper.isSceneMedia {
                    Label("Playing the project’s separate media. Scene effects need Wallpaper Engine.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let notes = wallpaper.sceneNotes {
                    Label(notes, systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let settings = wallpaper.cyberDeckSettings {
                    CyberDeckControls(wallpaper: wallpaper, settings: settings)
                    MusicControls(wallpaper: wallpaper)
                } else if !wallpaper.projectToggles.isEmpty {
                    projectSection
                }
                playbackSection
                if wallpaper.kind != .scene || !wallpaper.projectToggles.contains(where: { $0.id == "scene.clock" }) {
                    clockSection
                }
                DisclosureGroup("File details") { detailsSection.padding(.top, 8) }
                    .font(.callout.weight(.medium))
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
            previewing = false
            model.rename(wallpaper.id, to: name)
            model.flushPendingSave()
        }
        .onChange(of: model.libraryVisible) { _, visible in
            if !visible { previewing = false }
        }
        .onChange(of: desktop.assignments) { _, _ in previewing = false }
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
            .overlay {
                if previewing, model.libraryVisible, let source = library.mediaSource(for: wallpaper) {
                    RendererPreview(source: source,
                                    options: PlaybackOptions(scaling: scaling, speed: speed, volume: 0,
                                                             projectToggles: wallpaper.projectToggles,
                                                             cyberDeck: wallpaper.cyberDeckSettings),
                                    configure: snapshotHook)
                        .allowsHitTesting(false)
                }
                if wallpaper.clock.face != .off {
                    ClockPreview(clock: wallpaper.clock, running: model.libraryVisible)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if wallpaper.kind != .image {
                    Button { previewing.toggle() } label: {
                        Label(previewing ? "Stop preview" : "Preview",
                              systemImage: previewing ? "stop.fill" : "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.65), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Preview without sound")
                    .padding(10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1)))
    }

    /// Web wallpapers get their thumbnail from the first preview, and WebM files their size and length.
    private var snapshotHook: @MainActor (RendererView) -> Void {
        let store = library
        let id = wallpaper.id
        return { view in
            if !FileManager.default.fileExists(atPath: store.paths.thumbnail(for: id).path) {
                view.onSnapshot = { image in store.storeSnapshot(image, for: id) }
            }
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
                .font(.system(size: 18, weight: .semibold))
                .help("Edit the wallpaper name")
                .onSubmit { model.rename(wallpaper.id, to: name) }
            HStack(spacing: 6) {
                TagChip(text: wallpaper.formatLabel)
                if let quality = wallpaper.qualityBadge { TagChip(text: quality) }
                if let duration = wallpaper.durationLabel { TagChip(text: duration) }
                if wallpaper.hasAudio == true || wallpaper.soundtrackName != nil {
                    Image(systemName: "waveform").foregroundStyle(.secondary).help("Includes audio")
                }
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
                    Label(wallpaper.workshopID == nil ? "From \(host)" : "Open in Steam Workshop", systemImage: "arrow.up.right.square")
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
            let active = isShowingOnTarget && desktop.engineRunning
            Button {
                previewing = false
                if active { model.togglePause() }
                else { model.apply(wallpaper, displayKey: targetKey) }
            } label: {
                if active {
                    Label(desktop.userPaused ? "Resume Wallpaper" : "Pause Wallpaper",
                          systemImage: desktop.userPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Set as Wallpaper", systemImage: "desktopcomputer")
                        .frame(maxWidth: .infinity)
                }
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

    private var projectSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            SectionHeader(wallpaper.kind == .scene ? "Scene controls" : "Workshop controls")
            ForEach(wallpaper.projectToggles) { field in
                Toggle(field.label, isOn: Binding(get: { field.enabled }, set: { value in
                    library.update(wallpaper.id) { item in
                        guard let index = item.projectToggles.firstIndex(where: { $0.id == field.id }) else { return }
                        item.projectToggles[index].enabled = value
                    }
                }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(field.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .miragePanel()
    }

    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(wallpaper.kind.isWeb ? "Wallpaper audio" : "Playback")
            if !wallpaper.kind.isWeb {
                Picker("Scaling", selection: $scaling) {
                    ForEach(Scaling.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if wallpaper.kind.isVideo {
                HStack(spacing: 8) {
                    Text("Speed")
                    Slider(value: $speed, in: 0.25...2.0, step: 0.25)
                        .accessibilityLabel("Playback speed")
                        .controlSize(.small)
                    Text(speed.formatted(.number.precision(.fractionLength(0...2))) + "×")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
            if wallpaper.soundtrackName != nil || (wallpaper.kind != .image && wallpaper.hasAudio != false) {
                HStack(spacing: 8) {
                    Button {
                        volume = volume < 0.01 ? 0.25 : 0
                    } label: {
                        Image(systemName: volume < 0.01 || muteAll ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 18)
                    }
                    .accessibilityLabel(volume < 0.01 ? "Enable sound" : "Mute this wallpaper")
                    .buttonStyle(.plain)
                    Slider(value: $volume, in: 0...1)
                        .accessibilityLabel("Wallpaper volume")
                    Text(volume.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
                if muteAll {
                    Button("All wallpapers muted • Open Settings") { model.sidebar = .settings }
                        .buttonStyle(.link).font(.caption)
                } else {
                    Text(wallpaper.soundtrackName != nil ? "Project soundtrack · Silent preview" : "Sound plays on the desktop. Previews are silent.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else if wallpaper.kind == .video {
                Label("No audio track", systemImage: "speaker.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .miragePanel()
    }

    private func clockBinding<Value>(_ path: WritableKeyPath<ClockSettings, Value>) -> Binding<Value> {
        Binding(get: { wallpaper.clock[keyPath: path] }, set: { value in
            library.update(wallpaper.id) { $0.clock[keyPath: path] = value }
        })
    }

    private var clockSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Desktop overlay")
            Picker("Clock", selection: clockBinding(\.face)) {
                ForEach(ClockSettings.Face.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if wallpaper.clock.face != .off {
                Picker("Position", selection: clockBinding(\.position)) {
                    ForEach(ClockSettings.Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if wallpaper.clock.face != .date {
                    Toggle("Use 24-hour time", isOn: clockBinding(\.use24Hour))
                        .toggleStyle(.switch).controlSize(.small)
                }
            }
            if wallpaper.kind == .webFolder || wallpaper.kind == .scene {
                Text("Adds a separate clock over the project’s own design.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .miragePanel()
    }

    // MARK: Details

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            .labelStyle(.iconOnly)
            .help(wallpaper.isFavorite ? "Remove from Favorites" : "Add to Favorites")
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
            .accessibilityLabel("Remove from Library")
            .help("Remove from Library")
        }
        .labelStyle(.titleAndIcon)
    }
}

private struct ClockPreview: NSViewRepresentable {
    let clock: ClockSettings
    let running: Bool

    func makeNSView(context: Context) -> ClockOverlay { ClockOverlay(frame: .zero) }
    func updateNSView(_ view: ClockOverlay, context: Context) { view.configure(clock, running: running) }
    static func dismantleNSView(_ view: ClockOverlay, coordinator: ()) { view.setRunning(false) }
}
