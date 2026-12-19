import AppKit
import AVFoundation
import ImageIO
import WebKit

extension Scaling {
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit: return .resizeAspect
        case .stretch: return .resize
        }
    }

    var contentsGravity: CALayerContentsGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit: return .resizeAspect
        case .stretch: return .resize
        }
    }
}

/// Base class for everything that can draw a wallpaper: desktop windows and in-app previews use the same views.
class RendererView: NSView {
    /// Called once with a snapshot of the content (used to make thumbnails for web wallpapers).
    var onSnapshot: (@MainActor (NSImage) -> Void)?

    private var clock: ClockOverlay?
    private var isRunning = false
    private var soundtrack: AVAudioPlayer?
    private var soundtrackURL: URL?

    func setPlaying(_ playing: Bool) {
        guard playing != isRunning else { return }
        isRunning = playing
        updateSoundtrack()
        clock?.setRunning(playing)
    }

    private func updateSoundtrack() {
        guard let soundtrack else { return }
        if isRunning && soundtrack.volume >= 0.01 {
            if !soundtrack.isPlaying { soundtrack.play() }
        } else if soundtrack.isPlaying {
            soundtrack.pause()
        }
    }

    func apply(_ options: PlaybackOptions) {
        if options.soundtrack != soundtrackURL {
            soundtrack?.stop()
            soundtrack = nil
            soundtrackURL = options.soundtrack
        }
        if let url = soundtrackURL, options.volume >= 0.01, soundtrack == nil {
            soundtrack = try? AVAudioPlayer(contentsOf: url)
            soundtrack?.numberOfLoops = -1
        }
        soundtrack?.volume = Float(min(max(options.volume, 0), 1))
        updateSoundtrack()
        guard options.clock.face != .off else {
            removeClock()
            return
        }
        if clock == nil {
            let overlay = ClockOverlay(frame: bounds)
            overlay.autoresizingMask = [.width, .height]
            addSubview(overlay)
            clock = overlay
        }
        clock?.configure(options.clock, running: isRunning)
    }

    private func removeClock() {
        clock?.setRunning(false)
        clock?.removeFromSuperview()
        clock = nil
    }

    func tearDown() {
        removeClock()
        soundtrack?.stop()
        soundtrack = nil
        soundtrackURL = nil
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static func make(for source: MediaSource, options: PlaybackOptions) -> RendererView {
        switch source {
        case .video(let url):
            return VideoRendererView(url: url, options: options)
        case .image(let url):
            return ImageRendererView(url: url, options: options)
        case .webVideo(let page, let root):
            return WebRendererView(mode: .video(page: page, readAccess: root), options: options)
        case .localWeb(let page, let root):
            return WebRendererView(mode: .page(page: page, readAccess: root), options: options)
        case .website(let url):
            return WebRendererView(mode: .remote(url), options: options)
        }
    }
}

// MARK: - Video (AVFoundation, hardware decoded, gapless looping)

final class VideoRendererView: RendererView {
    private let playerLayer = AVPlayerLayer()
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var preparation: Task<Void, Never>?
    private var rate: Float = 1
    private var playing = false

    init(url: URL, options: PlaybackOptions) {
        super.init(frame: .zero)
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.isMuted = true
        playerLayer.player = player
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
        apply(options)

        // Preload duration asynchronously. Creating a looper on an unprobed asset can
        // block the menu and creates a whole queue even for a preview already dismissed.
        preparation = Task { @MainActor [weak self] in
            let asset = AVURLAsset(url: url)
            guard !Task.isCancelled,
                  let duration = try? await asset.load(.duration), duration.seconds.isFinite,
                  duration.seconds > 0, !Task.isCancelled, let self else { return }
            let item = AVPlayerItem(asset: asset)
            self.looper = AVPlayerLooper(player: self.player, templateItem: item)
            if self.playing { self.player.rate = self.rate }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        playerLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func apply(_ options: PlaybackOptions) {
        super.apply(options)
        playerLayer.videoGravity = options.scaling.videoGravity
        let newRate = Float(min(max(options.speed, 0.25), 2.0))
        player.volume = Float(min(max(options.volume, 0), 1))
        player.isMuted = options.volume < 0.01
        guard newRate != rate else { return }
        rate = newRate
        if playing, looper != nil { player.rate = rate }
    }

    override func setPlaying(_ playing: Bool) {
        super.setPlaying(playing)
        guard self.playing != playing else { return }
        self.playing = playing
        guard looper != nil else { return }
        if playing {
            player.rate = rate
        } else {
            player.pause()
        }
    }

    override func tearDown() {
        super.tearDown()
        preparation?.cancel()
        preparation = nil
        playing = false
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        playerLayer.player = nil
    }
}

// MARK: - Still image

final class ImageRendererView: RendererView {
    private let imageLayer = CALayer()

    init(url: URL, options: PlaybackOptions) {
        super.init(frame: .zero)
        imageLayer.contents = ImageRendererView.loadImage(url)
        imageLayer.contentsGravity = options.scaling.contentsGravity
        imageLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(imageLayer)
        apply(options)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    override func apply(_ options: PlaybackOptions) {
        super.apply(options)
        imageLayer.contentsGravity = options.scaling.contentsGravity
    }

    /// Decodes with EXIF orientation applied, capped at 8K.
    static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 7680,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// MARK: - Web (websites, HTML wallpapers, and WebM through WebKit)

final class WebRendererView: RendererView, WKNavigationDelegate, WKScriptMessageHandler {
    enum Mode {
        case remote(URL)
        case page(page: URL, readAccess: URL)
        case video(page: URL, readAccess: URL)
    }

    /// Reports a WebM video's size and length once WebKit has read it.
    var onVideoMetadata: (@MainActor (Int, Int, Double) -> Void)?

    private let mode: Mode
    let webView: WKWebView
    private var options: PlaybackOptions
    private var playing = false
    private var loaded = false
    private var snapshotScheduled = false
    private var freezeView: NSImageView?
    private var freezeTask: Task<Void, Never>?
    private var projectTask: Task<Void, Never>?
    private var mediaSuspended = false
    private var lastRecovery = Date.distantPast

    init(mode: Mode, options: PlaybackOptions) {
        self.mode = mode
        self.options = options
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let contentController = WKUserContentController()
        configuration.userContentController = contentController
        configuration.websiteDataStore = .nonPersistent()
        switch mode {
        case .remote: break
        case .page, .video:
            contentController.addUserScript(WKUserScript(source: WebProjectBridge.webMLoopScript,
                                                         injectionTime: .atDocumentStart, forMainFrameOnly: false,
                                                         in: .defaultClient))
        }
        switch mode {
        case .page, .remote:
            contentController.addUserScript(WKUserScript(source: WebProjectBridge.audioScript,
                                                         injectionTime: .atDocumentStart, forMainFrameOnly: false))
            if case .page = mode {
                contentController.addUserScript(WKUserScript(source: WebProjectBridge.projectScript,
                                                             injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        case .video: break
        }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        if isVideo { contentController.add(WeakScriptHandler(self), name: "mirage") }
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = .black
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
        super.apply(options)
        load()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var isVideo: Bool {
        if case .video = mode { return true }
        return false
    }

    private func load() {
        switch mode {
        case .remote(let url):
            webView.load(URLRequest(url: url))
        case .page(let page, let root), .video(let page, let root):
            webView.loadFileURL(page, allowingReadAccessTo: root)
        }
    }

    private func runScript(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    override func apply(_ options: PlaybackOptions) {
        super.apply(options)
        let previous = self.options
        self.options = options
        guard loaded, previous != options else { return }
        updateMedia()
        if previous.projectToggles != options.projectToggles, case .page = mode {
            webView.callAsyncJavaScript("window.__mirageProject?.change(overrides)",
                                        arguments: ["overrides": WebProjectBridge.overrides(options.projectToggles)],
                                        in: nil, in: .page, completionHandler: nil)
        }
    }

    private func updateMedia() {
        let volume = min(max(options.volume, 0), 1)
        if isVideo {
            runScript("window.mirage && mirage.configure('\(options.scaling.cssObjectFit)', \(options.speed), \(volume));")
        } else {
            runScript("window.__mirageSetVolume?.(\(playing ? volume : 0));")
        }
    }

    override func setPlaying(_ playing: Bool) {
        super.setPlaying(playing)
        guard self.playing != playing else { return }
        self.playing = playing
        guard loaded else { return }
        updatePlayback()
    }

    private func updatePlayback() {
        updateMedia()
        if isVideo {
            runScript(playing ? "window.mirage && mirage.play();" : "window.mirage && mirage.pause();")
            if playing { scheduleSnapshot() }
        } else {
            if case .page = mode {
                runScript("window.__mirageProject?.pause(\(!playing));")
            }
            if mediaSuspended != !playing {
                mediaSuspended = !playing
                webView.setAllMediaPlaybackSuspended(mediaSuspended, completionHandler: nil)
            }
            if playing {
                unfreeze()
                scheduleSnapshot()
            } else {
                freeze()
            }
        }
    }

    /// Web pages can't be paused, so a paused page is swapped for a snapshot and the
    /// live view is hidden, which lets WebKit throttle it.
    private func freeze() {
        guard loaded, freezeView == nil, freezeTask == nil else { return }
        // Avoid full-screen snapshots for a renderer that is only fading out.
        freezeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            defer { if !Task.isCancelled { self.freezeTask = nil } }
            guard let image = try? await self.webView.takeSnapshot(configuration: nil),
                  !Task.isCancelled, !self.playing, self.freezeView == nil else { return }
            let still = NSImageView(frame: self.bounds)
            still.image = image
            still.imageScaling = .scaleAxesIndependently
            still.autoresizingMask = [.width, .height]
            self.addSubview(still, positioned: .above, relativeTo: self.webView)
            self.freezeView = still
            self.webView.isHidden = true
        }
    }

    private func unfreeze() {
        freezeTask?.cancel()
        freezeTask = nil
        webView.isHidden = false
        freezeView?.removeFromSuperview()
        freezeView = nil
    }

    private func scheduleSnapshot() {
        guard loaded, playing, onSnapshot != nil, !snapshotScheduled else { return }
        snapshotScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self, self.loaded, self.onSnapshot != nil else { return }
            guard self.playing, !self.webView.isHidden else {
                self.snapshotScheduled = false
                return
            }
            let config = WKSnapshotConfiguration()
            let scale = self.window?.backingScaleFactor ?? 2
            config.snapshotWidth = NSNumber(value: min(960 / scale, max(1, self.bounds.width)))
            self.webView.takeSnapshot(with: config) { [weak self] image, _ in
                MainActor.assumeIsolated {
                    guard let self, let image else { return }
                    self.onSnapshot?(image)
                }
            }
        }
    }

    override func tearDown() {
        super.tearDown()
        loaded = false
        projectTask?.cancel()
        freezeTask?.cancel()
        onSnapshot = nil
        playing = false
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "mirage")
        webView.loadHTMLString("", baseURL: nil)
        webView.removeFromSuperview()
        freezeView?.removeFromSuperview()
        freezeView = nil
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        projectTask?.cancel()
        if case .page(_, let root) = mode, webView.url?.isFileURL == true {
            projectTask = Task { @MainActor [weak self] in
                guard let json = await WebProjectBridge.properties(at: root), !Task.isCancelled,
                      let self, self.loaded else { return }
                let args: [String: Any] = [
                    "json": json, "fps": self.window?.screen?.maximumFramesPerSecond ?? 60,
                    "overrides": WebProjectBridge.overrides(self.options.projectToggles)
                ]
                self.webView.callAsyncJavaScript("window.__mirageProject?.configure(json, overrides, fps)",
                                                 arguments: args, in: nil, in: .page, completionHandler: nil)
            }
        }
        updatePlayback()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        projectTask?.cancel()
        snapshotScheduled = false
        // A faulty wallpaper must not continuously restart WebKit.
        guard Date().timeIntervalSince(lastRecovery) >= 60 else { return }
        lastRecovery = Date()
        unfreeze()
        load()
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let width = (body["w"] as? NSNumber)?.intValue ?? 0
        let height = (body["h"] as? NSNumber)?.intValue ?? 0
        let duration = (body["d"] as? NSNumber)?.doubleValue ?? 0
        onVideoMetadata?(width, height, duration)
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - WebM player page

enum WebVideoPage {
    /// A tiny page that plays a local WebM file and lets Mirage control it.
    static func html(videoFileName: String) -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
        video { position: fixed; inset: 0; width: 100vw; height: 100vh; object-fit: cover; background: #000; }
        </style>
        </head>
        <body>
        <video id="v" src="\(videoFileName)" autoplay muted loop playsinline></video>
        <script>
        const v = document.getElementById('v');
        window.mirage = {
          play() { const p = v.play(); if (p) { p.catch(() => {}); } },
          pause() { v.pause(); },
          configure(fit, rate, volume) {
            v.style.objectFit = fit;
            v.playbackRate = rate;
            v.volume = Math.max(0, Math.min(1, volume));
            v.muted = volume < 0.01;
          }
        };
        v.addEventListener('loadedmetadata', () => {
          try {
            window.webkit.messageHandlers.mirage.postMessage({ w: v.videoWidth, h: v.videoHeight, d: v.duration });
          } catch (e) {}
        });
        </script>
        </body>
        </html>
        """
    }
}
