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

    func setPlaying(_ playing: Bool) {}
    func apply(_ options: PlaybackOptions) {}
    func tearDown() {}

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
    private var rate: Float = 1
    private var playing = false

    init(url: URL, options: PlaybackOptions) {
        super.init(frame: .zero)
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        playerLayer.player = player
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
        apply(options)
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
        playerLayer.videoGravity = options.scaling.videoGravity
        rate = Float(min(max(options.speed, 0.25), 2.0))
        player.volume = Float(min(max(options.volume, 0), 1))
        player.isMuted = options.volume < 0.01
        if playing { player.rate = rate }
    }

    override func setPlaying(_ playing: Bool) {
        self.playing = playing
        if playing {
            player.rate = rate
        } else {
            player.pause()
        }
    }

    override func tearDown() {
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
    private let webView: WKWebView
    private var options: PlaybackOptions
    private var playing = false
    private var loaded = false
    private var snapshotScheduled = false
    private var freezeView: NSImageView?

    init(mode: Mode, options: PlaybackOptions) {
        self.mode = mode
        self.options = options
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let contentController = WKUserContentController()
        configuration.userContentController = contentController
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        contentController.add(WeakScriptHandler(self), name: "mirage")
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = .black
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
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
        self.options = options
        guard isVideo, loaded else { return }
        let volume = min(max(options.volume, 0), 1)
        runScript("window.mirage && mirage.configure('\(options.scaling.cssObjectFit)', \(options.speed), \(volume));")
    }

    override func setPlaying(_ playing: Bool) {
        self.playing = playing
        if isVideo {
            guard loaded else { return }
            runScript(playing ? "window.mirage && mirage.play();" : "window.mirage && mirage.pause();")
        } else if playing {
            unfreeze()
        } else {
            freeze()
        }
    }

    /// Web pages can't be paused, so a paused page is swapped for a snapshot and the
    /// live view is hidden, which lets WebKit throttle it.
    private func freeze() {
        guard loaded, freezeView == nil else { return }
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            MainActor.assumeIsolated {
                guard let self, !self.playing, self.freezeView == nil else { return }
                let still = NSImageView(frame: self.bounds)
                still.image = image
                still.imageScaling = .scaleAxesIndependently
                still.autoresizingMask = [.width, .height]
                self.addSubview(still)
                self.freezeView = still
                self.webView.isHidden = true
            }
        }
    }

    private func unfreeze() {
        webView.isHidden = false
        freezeView?.removeFromSuperview()
        freezeView = nil
    }

    private func scheduleSnapshot() {
        guard onSnapshot != nil, !snapshotScheduled else { return }
        snapshotScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self, !self.webView.isHidden else { return }
            self.webView.takeSnapshot(with: nil) { [weak self] image, _ in
                MainActor.assumeIsolated {
                    guard let self, let image else { return }
                    self.onSnapshot?(image)
                }
            }
        }
    }

    override func tearDown() {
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
        if isVideo {
            apply(options)
            setPlaying(playing)
        } else if !playing {
            freeze()
        }
        scheduleSnapshot()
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
