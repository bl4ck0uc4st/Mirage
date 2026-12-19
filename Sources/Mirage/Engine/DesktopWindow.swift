import AppKit

/// A borderless, click-through window that sits just above the system wallpaper
/// and below the desktop icons, on every Space.
final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func make(for screen: NSScreen) -> DesktopWindow {
        let window = DesktopWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.hasShadow = false
        window.backgroundColor = .black
        window.canHide = false
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true
        window.applyLevel(aboveIcons: false)

        let content = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.cgColor
        content.autoresizingMask = [.width, .height]
        window.contentView = content
        window.setFrame(screen.frame, display: false)
        return window
    }

    func applyLevel(aboveIcons: Bool) {
        let key: CGWindowLevelKey = aboveIcons ? .desktopIconWindow : .desktopWindow
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(key)) + 1)
    }
}

/// Reuses the exact WebKit pause image, including its backing scale. A native
/// clock, if enabled, is rendered separately as on the live page.
final class FrozenPageView: RendererView {
    init(image: NSImage, frame: NSRect, options: PlaybackOptions) {
        super.init(frame: frame)
        let still = NSImageView(frame: bounds)
        still.image = image
        still.imageScaling = .scaleAxesIndependently
        still.autoresizingMask = [.width, .height]
        addSubview(still)
        apply(options)
    }

    override func apply(_ options: PlaybackOptions) {
        // A volume update can arrive before setPlaying restores the actual page.
        var visual = options
        visual.soundtrack = nil
        super.apply(visual)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// One display's desktop window plus the renderer currently shown in it.
@MainActor
final class DisplaySurface {
    let key: String
    let window: DesktopWindow
    private let videoSessions: DesktopVideoSessions
    private(set) var wallpaperID: UUID?
    private var source: MediaSource?
    private var renderer: RendererView?
    private var fadingOut: RendererView?
    private var options: PlaybackOptions?
    private var playing = false
    private var aboveIcons = false
    private var retireTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private var configureRenderer: ((RendererView) -> Void)?

    init(screen: NSScreen, key: String, videoSessions: DesktopVideoSessions) {
        self.key = key
        self.videoSessions = videoSessions
        self.window = DesktopWindow.make(for: screen)
    }

    func place(on screen: NSScreen, aboveIcons: Bool) {
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: true)
        }
        setAboveIcons(aboveIcons)
    }

    func setAboveIcons(_ value: Bool) {
        guard value != aboveIcons else { return }
        aboveIcons = value
        window.applyLevel(aboveIcons: value)
    }

    /// Shows a wallpaper, cross-fading from the previous one.
    func show(id: UUID,
              source: MediaSource,
              options: PlaybackOptions,
              playing: Bool,
              configure: @escaping (RendererView) -> Void) {
        configureRenderer = configure
        if wallpaperID == id, self.source == source, renderer != nil {
            apply(options)
            setPlaying(playing)
            ensureVisible()
            return
        }
        guard let container = window.contentView else { return }

        // Rapid switching must never leave a stack of active video queues or web views.
        cancelRetirement()
        finishTransition()
        renderer?.setPlaying(false)
        renderer?.onSnapshot = nil
        if !playing || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            renderer?.tearDown()
            renderer?.removeFromSuperview()
            renderer = nil
        }

        let next = videoSessions.makeRenderer(for: source, id: id, options: options)
        configure(next)
        next.frame = container.bounds
        next.autoresizingMask = [.width, .height]
        fadingOut = renderer
        next.alphaValue = fadingOut == nil ? 1 : 0
        container.addSubview(next)

        renderer = next
        wallpaperID = id
        self.source = source
        self.options = options
        self.playing = playing
        next.setPlaying(playing)
        ensureVisible()

        if let previous = fadingOut {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.35
                next.animator().alphaValue = 1
            } completionHandler: { [weak self, weak previous] in
                Task { @MainActor in
                    guard let self, let previous, self.fadingOut === previous else { return }
                    self.finishTransition()
                }
            }
        }
    }

    private func finishTransition() {
        revealTask?.cancel()
        revealTask = nil
        guard let previous = fadingOut else { return }
        fadingOut = nil
        previous.tearDown()
        previous.removeFromSuperview()
    }

    func apply(_ newOptions: PlaybackOptions) {
        guard newOptions != options else { return }
        options = newOptions
        renderer?.apply(newOptions)
    }

    func setPlaying(_ value: Bool) {
        guard value != playing else { return }
        playing = value
        if value {
            cancelRetirement()
            if let still = renderer as? FrozenPageView { restorePage(behind: still) }
        }
        renderer?.setPlaying(value)
    }

    private func cancelRetirement() {
        retireTask?.cancel()
        retireTask = nil
    }

    /// Keep short occlusions instant. Longer ones can discard an entire duplicate
    /// WebKit document, but only after its normal pause snapshot has succeeded.
    func setCoveredDuplicate(_ covered: Bool) {
        guard covered, !playing, case .localWeb = source,
              let page = renderer as? WebRendererView else {
            cancelRetirement()
            return
        }
        guard retireTask == nil else { return }
        retireTask = Task { @MainActor [weak self, weak page] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, let page, self.renderer === page, !self.playing else { return }
            self.retireTask = nil
            guard let image = page.frozenImage, let container = page.superview,
                  let options = self.options else { return }
            self.finishTransition()
            let still = FrozenPageView(image: image, frame: page.frame, options: options)
            still.autoresizingMask = [.width, .height]
            container.addSubview(still)
            self.renderer = still
            page.tearDown()
            page.removeFromSuperview()
        }
    }

    /// The page is re-created from the original URL with the latest options.
    /// Keep the full-size still over it through navigation and the first paint.
    private func restorePage(behind still: FrozenPageView) {
        guard let source, let options, let container = still.superview,
              let page = RendererView.make(for: source, options: options) as? WebRendererView else { return }
        configureRenderer?(page)
        page.frame = container.bounds
        page.autoresizingMask = [.width, .height]
        container.addSubview(page, positioned: .below, relativeTo: still)
        renderer = page
        fadingOut = still
        page.onPageReady = { [weak self, weak page] in
            guard let self, let page, self.renderer === page else { return }
            self.revealTask = Task { @MainActor [weak self, weak page] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard let self, let page, self.renderer === page else { return }
                self.finishTransition()
            }
        }
    }

    func close() {
        cancelRetirement()
        configureRenderer = nil
        finishTransition()
        renderer?.tearDown()
        renderer?.removeFromSuperview()
        renderer = nil
        wallpaperID = nil
        source = nil
        options = nil
        window.orderOut(nil)
        window.close()
    }

    private func ensureVisible() {
        guard !window.isVisible else { return }
        let window = self.window
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.orderFrontRegardless()
            return
        }
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            window.animator().alphaValue = 1
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }

    /// Built from the display's EDID (vendor, model, serial), so it survives reboots and reconnection.
    fileprivate var hardwareKey: String {
        guard let id = displayID else { return localizedName }
        return "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    /// Connected screens with a unique key each, primary display first.
    static func keyed() -> [(screen: NSScreen, key: String)] {
        var used: [String: Int] = [:]
        return screens.map { (screen: NSScreen) -> (screen: NSScreen, key: String) in
            let base = screen.hardwareKey
            let count = used[base, default: 0]
            used[base] = count + 1
            return (screen: screen, key: count == 0 ? base : "\(base)#\(count + 1)")
        }
    }
}

extension DisplayInfo {
    /// The connected displays, primary first.
    @MainActor
    static func current() -> [DisplayInfo] {
        var infos: [DisplayInfo] = []
        for (index, entry) in NSScreen.keyed().enumerated() {
            let scale = entry.screen.backingScaleFactor
            infos.append(DisplayInfo(id: entry.key,
                                     name: entry.screen.localizedName,
                                     isPrimary: index == 0,
                                     pixelWidth: Int(entry.screen.frame.width * scale),
                                     pixelHeight: Int(entry.screen.frame.height * scale)))
        }
        return infos
    }
}

/// Keeps the regular macOS wallpaper in step with the live one, so Mission Control,
/// Space switches and the lock screen show a matching still.
enum SystemWallpaper {
    @MainActor
    static func set(_ url: URL, on screen: NSScreen) -> Bool {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: NSNumber(value: true),
        ]
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            return true
        } catch {
            NSLog("Mirage: couldn't set the desktop picture: \(error.localizedDescription)")
            return false
        }
    }
}

enum StillMaker {
    /// A full-resolution still for `id`, made once and cached.
    static func still(for id: UUID, source: MediaSource?, paths: LibraryPaths) async -> URL? {
        let destination = paths.still(for: id)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        switch source {
        case .video?, .scene?:
            // Only publish a finished JPEG. The library thumbnail is too small
            // for Mission Control. A scene still excludes its live time and date.
            let temporary = paths.stills.appendingPathComponent(".\(UUID().uuidString).jpg")
            defer { try? FileManager.default.removeItem(at: temporary) }
            do {
                if case .video(let url)? = source {
                    try await MediaTools.writeVideoFrame(url, to: temporary, at: 0.5, maxPixel: nil)
                } else if case .scene(let folder)? = source {
                    try await Task.detached(priority: .utility) {
                        let image = try SceneDocument(folder: folder).artwork
                        try MediaTools.writeJPEG(image, to: temporary, quality: 0.94, maxPixel: nil)
                    }.value
                }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: temporary, to: destination)
                return destination
            } catch {
                return nil
            }
        case .image(let url)?:
            return url
        default:
            let thumbnail = paths.thumbnail(for: id)
            return FileManager.default.fileExists(atPath: thumbnail.path) ? thumbnail : nil
        }
    }
}
