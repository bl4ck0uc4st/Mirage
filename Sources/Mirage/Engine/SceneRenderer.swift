import AppKit
import AVFoundation

/// Active displays showing the same project share one upload, one render loop
/// and one set of output buffers. Each keeps a native, full-scale text overlay.
@MainActor
final class SceneSession {
    private static let sessions = NSMapTable<NSURL, SceneSession>.strongToWeakObjects()
    static func get(_ folder: URL) -> SceneSession {
        let key = folder as NSURL
        if let session = sessions.object(forKey: key) { return session }
        let session = SceneSession(folder: folder)
        sessions.setObject(session, forKey: key)
        return session
    }

    private let views = NSHashTable<SceneRendererView>.weakObjects()
    private var document: SceneDocument?
    private var effects: SceneEffects?
    private var failed = false
    private var busy = false
    private var timer: Timer?
    private var loading: Task<Void, Never>?
    private var start: TimeInterval?
    private var elapsed: TimeInterval = 0
    private(set) var frames = 0

    private init(folder: URL) {
        loading = Task { @MainActor [weak self] in
            let load = Task.detached(priority: .userInitiated) { () throws -> (SceneDocument, SceneEffects?) in
                let document = try SceneDocument(folder: folder)
                try Task.checkCancellation()
                return (document, try? SceneEffects(document))
            }
            let result = await withTaskCancellationHandler { await load.result } onCancel: { load.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.loading = nil
            switch result {
            case .success(let pair):
                self.document = pair.0
                self.effects = pair.1
                for view in self.views.allObjects { view.configure(pair.0) }
                self.update()
            case .failure:
                self.failed = true
                for view in self.views.allObjects { view.unavailable() }
            }
        }
    }

    deinit {
        timer?.invalidate()
        loading?.cancel()
    }

    func attach(_ view: SceneRendererView) {
        views.add(view)
        if let document { view.configure(document) }
        else if failed { view.unavailable() }
    }

    func detach(_ view: SceneRendererView) {
        views.remove(view)
        update()
    }

    func update() {
        let active = views.allObjects.contains { $0.running && ($0.motion || $0.rays) }
        if active, effects != nil {
            if timer != nil { return }
            start = CACurrentMediaTime()
            let pulse = Timer(timeInterval: 1.0/30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
            timer = pulse
            RunLoop.main.add(pulse, forMode: .common)
            render()
        } else {
            if let start { elapsed += CACurrentMediaTime() - start }
            start = nil
            timer?.invalidate()
            timer = nil
        }
    }

    private func render() {
        guard !busy, let effects, let start,
              let view = views.allObjects.first(where: { $0.running && ($0.motion || $0.rays) })
        else { return }
        busy = true
        let time = Float(elapsed + CACurrentMediaTime() - start)
        do {
            try effects.draw(time: time, animate: view.motion, illuminate: view.rays) { [weak self] frame in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.busy = false
                    guard self.timer != nil else { return }
                    guard let frame, let sample = frame.sample() else { self.stopEffects(); return }
                    self.frames += 1
                    for output in self.views.allObjects where output.running && (output.motion || output.rays) {
                        output.display(sample)
                    }
                }
            }
        } catch SceneEffects.Failure.busy {
            // A display still holds a frame. Retry next tick without growing the pool.
            busy = false
        } catch {
            busy = false
            stopEffects()
        }
    }

    private func stopEffects() {
        effects = nil
        for view in views.allObjects { view.showBase() }
        update()
    }
}

@MainActor
final class SceneRendererView: RendererView {
    private let image = CALayer()
    private let video = AVSampleBufferDisplayLayer()
    private let content = NSView()
    private var captions: SceneTextView?
    private var bolts: SceneLightningView?
    private var options: PlaybackOptions
    private(set) var session: SceneSession?
    private(set) var running = false
    private(set) var motion = false
    private(set) var rays = false
    private var hasMotion = false
    private var hasRays = false

    init(folder: URL, options: PlaybackOptions) {
        self.options = options
        super.init(frame: .zero)
        content.wantsLayer = true
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        content.layer?.addSublayer(image)
        content.layer?.addSublayer(video)
        video.isHidden = true
        let session = SceneSession.get(folder)
        self.session = session
        session.attach(self)
        apply(options)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    fileprivate func configure(_ document: SceneDocument) {
        image.contents = document.artwork
        hasMotion = document.movement != nil
        hasRays = document.light != nil
        let text = SceneTextView(layers: document.text, canvas: document.canvas)
        let lightning = SceneLightningView(emitters: document.lightning, canvas: document.canvas)
        captions = text
        bolts = lightning
        for view in [lightning as NSView, text as NSView] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        apply(options)
        text.setPlaying(running)
        lightning.setPlaying(running)
        needsLayout = true
    }

    fileprivate func unavailable() {
        let label = NSTextField(labelWithString: "Scene unavailable. Import the complete project again.")
        label.textColor = .white
        label.alignment = .center
        label.frame = CGRect(x: 0, y: bounds.midY - 12, width: bounds.width, height: 24)
        label.autoresizingMask = [.width,.minYMargin,.maxYMargin]
        content.addSubview(label)
    }

    fileprivate func display(_ buffer: CMSampleBuffer) {
        let renderer = video.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else { return }
        renderer.enqueue(buffer)
        if video.isHidden { video.isHidden = false }
    }

    fileprivate func showBase() {
        video.isHidden = true
        video.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    override func apply(_ options: PlaybackOptions) {
        super.apply(options)
        self.options = options
        let fields = options.projectToggles
        func enabled(_ id: String) -> Bool { fields.first { $0.id == id }?.enabled ?? true }
        motion = hasMotion && enabled("scene.motion")
        rays = hasRays && enabled("scene.rays")
        image.contentsGravity = options.scaling.contentsGravity
        video.videoGravity = options.scaling.videoGravity
        captions?.apply(scaling: options.scaling, toggles: fields)
        bolts?.apply(scaling: options.scaling, toggles: fields)
        if !motion && !rays && !video.isHidden { showBase() }
        session?.update()
    }

    override func setPlaying(_ playing: Bool) {
        super.setPlaying(playing)
        guard playing != running else { return }
        running = playing
        captions?.setPlaying(playing)
        bolts?.setPlaying(playing)
        session?.update()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = bounds
        image.frame = content.bounds
        video.frame = content.bounds
        CATransaction.commit()
    }

    override func tearDown() {
        setPlaying(false)
        session?.detach(self)
        session = nil
        showBase()
        image.contents = nil
        super.tearDown()
    }
}
