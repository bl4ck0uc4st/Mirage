import AppKit
import ImageIO
import QuickLookThumbnailing
import SwiftUI

// MARK: - View state without the @State macro

/// In the macOS 26 SDK `@State` is a macro whose plugin ships only with the full Xcode app,
/// so it fails to build with just the Command Line Tools. This wrapper keeps the same SwiftUI
/// `State` storage without going through the macro.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    private let storage: State<Value>

    init(wrappedValue: Value) {
        storage = State(initialValue: wrappedValue)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> {
        storage.projectedValue
    }
}

// MARK: - Theme

enum Theme {
    static let cardRadius: CGFloat = 12

    static let palettes: [[Color]] = [
        [Color(red: 0.36, green: 0.27, blue: 0.85), Color(red: 0.93, green: 0.36, blue: 0.55)],
        [Color(red: 0.10, green: 0.52, blue: 0.86), Color(red: 0.22, green: 0.82, blue: 0.74)],
        [Color(red: 0.98, green: 0.56, blue: 0.25), Color(red: 0.89, green: 0.24, blue: 0.45)],
        [Color(red: 0.14, green: 0.18, blue: 0.42), Color(red: 0.45, green: 0.30, blue: 0.76)],
        [Color(red: 0.18, green: 0.62, blue: 0.42), Color(red: 0.10, green: 0.34, blue: 0.56)],
        [Color(red: 0.74, green: 0.34, blue: 0.86), Color(red: 0.34, green: 0.44, blue: 0.96)],
    ]

    static func palette(for id: UUID) -> [Color] {
        palettes[Int(id.uuid.0) % palettes.count]
    }

    static let brand = LinearGradient(
        colors: [Color(red: 0.42, green: 0.30, blue: 0.96), Color(red: 0.93, green: 0.36, blue: 0.58), Color(red: 1.0, green: 0.63, blue: 0.33)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension View {
    /// Adapts to the window appearance and the user's Increase Contrast setting.
    func miragePanel(hovering: Bool = false) -> some View {
        modifier(MiragePanel(hovering: hovering))
    }
}

private struct MiragePanel: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let hovering: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        let outline = contrast == .increased ? 0.4 : (hovering ? 0.16 : 0.09)
        content
            .background(shape.fill(Color.primary.opacity(hovering ? 0.075 : 0.04)))
            .overlay(shape.strokeBorder(Color.primary.opacity(outline)).allowsHitTesting(false))
    }
}

extension PlaybackStatus {
    var tint: Color {
        switch self {
        case .idle: return Color.secondary
        case .playing: return Color.green
        case .paused(let reason): return reason == .user ? Color.orange : Color.yellow
        }
    }
}

// MARK: - Small pieces

struct Pill: View {
    let text: String
    var dot: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(Color.white)
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    }
}

struct TagChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(Color.primary)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

struct StatusChip: View {
    let status: PlaybackStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(status.tint).frame(width: 7, height: 7)
            Text(status.shortLabel).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .help(status.label)
        .accessibilityLabel(status.label)
    }
}

struct SectionHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Color.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CapsuleButtonStyle: ButtonStyle {
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(Capsule().fill(prominent ? Color.white : Color.black.opacity(0.72)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Artwork

/// Shown while a thumbnail loads, or for wallpapers that don't have one yet.
struct PlaceholderArt: View {
    let kind: WallpaperKind
    let seed: UUID

    var body: some View {
        ZStack {
            LinearGradient(colors: Theme.palette(for: seed), startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: kind.symbol)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Color.white.opacity(0.8))
        }
    }
}

/// Decode just the library JPEGs, one at a time off the main actor. Scrolling past a
/// queued request cancels it before ImageIO does work. Full playback is independent.
private actor ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()

    private init() {
        cache.countLimit = 64
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func image(at url: URL, revision: Int, maxPixel: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(url.path)#\(revision)#\(maxPixel)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct ThumbnailView: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.displayScale) private var displayScale
    @LocalState private var image: CGImage? = nil

    var body: some View {
        let revision = library.thumbnailRevisions[wallpaper.id] ?? 0
        let url = library.paths.thumbnail(for: wallpaper.id)
        GeometryReader { proxy in
            let pixels = pixelLimit(for: proxy.size)
            Group {
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFill()
                } else {
                    PlaceholderArt(kind: wallpaper.kind, seed: wallpaper.id)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .task(id: "\(wallpaper.id)#\(revision)#\(pixels)") { @MainActor in
                let loaded = await ThumbnailCache.shared.image(at: url, revision: revision, maxPixel: pixels)
                guard !Task.isCancelled else { return }
                image = loaded
            }
        }
        // Lazy grids can retain offscreen cell state. Only the bounded cache should hold it.
        .onDisappear { image = nil }
        .accessibilityHidden(true)
    }

    private func pixelLimit(for size: CGSize) -> Int {
        // Aspect fill needs a bigger long edge for portrait and ultrawide images.
        var edge = max(size.width, size.height)
        if let w = wallpaper.pixelWidth, let h = wallpaper.pixelHeight, w > 0, h > 0 {
            let scale = max(size.width / CGFloat(w), size.height / CGFloat(h))
            edge = CGFloat(max(w, h)) * scale
        }
        // Reuse a few useful sizes when the window is resized. Library JPEGs top out at 960.
        return [224, 448, 640, 768].first { CGFloat($0) >= edge * displayScale } ?? 960
    }
}

/// Hosts a desktop renderer inside SwiftUI for previews.
struct RendererPreview: NSViewRepresentable {
    let source: MediaSource
    let options: PlaybackOptions
    var playing = true
    var configure: (@MainActor (RendererView) -> Void)? = nil

    func makeNSView(context: Context) -> RendererView {
        let view = RendererView.make(for: source, options: options)
        configure?(view)
        view.setPlaying(playing)
        return view
    }

    func updateNSView(_ nsView: RendererView, context: Context) {
        nsView.apply(options)
        nsView.setPlaying(playing)
    }

    static func dismantleNSView(_ nsView: RendererView, coordinator: ()) {
        nsView.tearDown()
    }
}

/// Quick Look thumbnails for files that aren't imported yet (Downloads).
enum QuickThumbnail {
    static func image(for url: URL, size: CGSize) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        do {
            return try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        } catch {
            return nil
        }
    }
}

// MARK: - Overlays

struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.symbol)
                .foregroundStyle(toast.isError ? Color.orange : Color.accentColor)
            Text(toast.message)
                .lineLimit(2)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
    }
}

struct ImportProgressView: View {
    let progress: ImportProgress

    var body: some View {
        HStack(spacing: 10) {
            if progress.total > 1 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                    .frame(width: 86)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(progress.message).font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
    }
}

struct DropOverlay: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
            VStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to add to Mirage")
                    .font(.title2.weight(.semibold))
                Text("Videos, images, folders or Steam Workshop links")
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(14)
        .allowsHitTesting(false)
    }
}
