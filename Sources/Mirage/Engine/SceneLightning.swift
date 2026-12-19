import AppKit
import QuartzCore

/// Parameters for a procedural cloud discharge when a scene references
/// Wallpaper Engine's built-in lightning sprites.
struct SceneLightning: Sendable {
    struct Burst: Sendable {
        let frequency: Double
        let radius: CGFloat
        let length: ClosedRange<CGFloat>
        let lifetime: ClosedRange<Double>
        let crest: Double
    }

    let origin: CGPoint
    let color: SIMD3<Double>
    let opacity: Double
    let visible: Bool
    let bursts: [Burst]

    init?(object: [String: Any], properties: [String: Any], presets: [[String: Any]]) {
        func resolve(_ value: Any?) -> Any? {
            guard let field = value as? [String: Any] else { return value }
            if let key = field["user"] as? String, let property = properties[key] as? [String: Any],
               let configured = property["value"] { return configured }
            return field["value"]
        }
        func number(_ value: Any?, _ fallback: Double, upTo limit: Double) -> Double {
            let raw = resolve(value)
            let value = (raw as? NSNumber)?.doubleValue ?? Double(raw as? String ?? "")
            guard let value, value.isFinite else { return fallback }
            return min(limit, max(0, value))
        }
        func vector(_ value: Any?) -> [Double] {
            guard let text = resolve(value) as? String, text.utf8.count <= 256 else { return [] }
            let parts = text.split(whereSeparator: \.isWhitespace)
            let values = parts.compactMap { Double($0) }
            guard parts.count == values.count, values.allSatisfy(\.isFinite) else { return [] }
            return values
        }
        let point = vector(object["origin"])
        guard point.count >= 2, abs(point[0]) <= 65_536, abs(point[1]) <= 65_536 else { return nil }
        origin = CGPoint(x: point[0], y: point[1])
        visible = resolve(object["visible"]) as? Bool ?? true
        let settings = object["instanceoverride"] as? [String: Any] ?? [:]
        let rgb = vector(settings["colorn"]).map { min(1, max(0, $0)) }
        color = rgb.count >= 3 ? SIMD3(rgb[0], rgb[1], rgb[2]) : SIMD3(0.60, 0.82, 1)
        opacity = number(settings["alpha"], 1, upTo: 1)
        let rate = number(settings["rate"], 1, upTo: 5) * number(settings["count"], 1, upTo: 4)
        let scale = number(settings["size"], 1, upTo: 5)
        let duration = number(settings["lifetime"], 1, upTo: 5)
        let speed = number(settings["speed"], 1, upTo: 5)
        guard opacity > 0, rate > 0, scale > 0, duration > 0 else { return nil }
        bursts = presets.prefix(4).compactMap { preset -> Burst? in
            guard let emitter = (preset["emitter"] as? [[String: Any]])?.first else { return nil }
            let frequency = rate * number(emitter["rate"], 1, upTo: 20)
            guard frequency > 0 else { return nil }
            let initializers = preset["initializer"] as? [[String: Any]] ?? []
            func range(_ name: String, fallback: Double, multiplier: Double) -> ClosedRange<Double> {
                let field = initializers.first { $0["name"] as? String == name }
                let low = number(field?["min"], fallback, upTo: 8192)
                let high = number(field?["max"], low, upTo: 8192)
                return (min(low, high) * multiplier)...(max(low, high) * multiplier)
            }
            let fade = (preset["operator"] as? [[String: Any]])?.first { $0["name"] as? String == "alphafade" }
            let attack = number(fade?["fadeintime"], 0.3, upTo: 1) / max(1, speed)
            // The bolt occupies the bright central portion of the particle's square.
            let length = range("sizerandom", fallback: 800, multiplier: scale * 0.26)
            return Burst(frequency: frequency,
                         radius: number(emitter["distancemax"], 0, upTo: 8192),
                         length: CGFloat(length.lowerBound)...CGFloat(length.upperBound),
                         lifetime: range("lifetimerandom", fallback: 0.3, multiplier: duration),
                         crest: min(0.5, max(0.09, attack)))
        }
        guard !bursts.isEmpty else { return nil }
    }
}

/// A single timer schedules occasional discharges. Core Animation handles the
/// fade, so there is no display link or full-screen drawing pass.
@MainActor
final class SceneLightningView: NSView {
    private let emitters: [SceneLightning]
    private let canvas: CGSize
    private let stage = CALayer()
    private var scaling = Scaling.fill
    private var enabled: Bool?
    private var playing = false
    private var timer: Timer?

    init(emitters: [SceneLightning], canvas: CGSize) {
        self.emitters = Array(emitters.prefix(8))
        self.canvas = canvas
        super.init(frame: CGRect(origin: .zero, size: canvas))
        wantsLayer = true
        layer?.masksToBounds = true
        stage.masksToBounds = true
        layer?.addSublayer(stage)
        positionStage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { timer?.invalidate() }

    func apply(scaling: Scaling, toggles: [ProjectToggle]) {
        self.scaling = scaling
        positionStage()
        let value = toggles.first { $0.id == "scene.lightning" }?.enabled
        guard value != enabled else { return }
        enabled = value
        refresh()
    }

    func setPlaying(_ playing: Bool) {
        guard self.playing != playing else { return }
        self.playing = playing
        refresh()
    }

    override func layout() {
        super.layout()
        positionStage()
    }

    private func positionStage() {
        guard canvas.width > 0, canvas.height > 0, !bounds.isEmpty else { return }
        var x = bounds.width / canvas.width, y = bounds.height / canvas.height
        switch scaling {
        case .fill: x = max(x, y); y = x
        case .fit: x = min(x, y); y = x
        case .stretch: break
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.bounds = CGRect(origin: .zero, size: canvas)
        stage.position = CGPoint(x: bounds.midX, y: bounds.midY)
        stage.setAffineTransform(CGAffineTransform(scaleX: x, y: y))
        CATransaction.commit()
    }

    private func refresh() {
        timer?.invalidate()
        timer = nil
        for strike in stage.sublayers ?? [] {
            strike.removeAllAnimations()
            strike.removeFromSuperlayer()
        }
        if playing { discharge() }
    }

    private func discharge() {
        let candidates = emitters.filter { enabled ?? $0.visible }.flatMap { emitter in
            emitter.bursts.map { (emitter, $0) }
        }
        let rate = candidates.reduce(0) { $0 + $1.1.frequency }
        guard playing, rate > 0, canvas.width > 0, canvas.height > 0 else { return }
        var choice = Double.random(in: 0..<rate)
        for (emitter, burst) in candidates {
            choice -= burst.frequency
            if choice <= 0 {
                drawBolt(emitter, burst)
                break
            }
        }
        // Bound the combined cadence even with multiple child emitters.
        let delay = Double.random(in: 0.9...1.55) / min(1.65, max(0.001, rate))
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.discharge() }
        }
        next.tolerance = min(0.08, delay * 0.1)
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func drawBolt(_ emitter: SceneLightning, _ burst: SceneLightning.Burst) {
        let angle = CGFloat.random(in: 0..<(2 * .pi))
        let distance = min(burst.radius, canvas.width * 0.4) * CGFloat.random(in: 0.24...1)
        let center = CGPoint(x: emitter.origin.x + cos(angle) * distance,
                             y: emitter.origin.y + sin(angle) * distance * 0.56)
        let length = min(CGFloat.random(in: burst.length), canvas.width * 0.52)
        let heading = angle + CGFloat.random(in: -0.85...0.85)
        let dx = cos(heading) * length * 0.5, dy = sin(heading) * length * 0.5
        let trunk = CGMutablePath(), forks = CGMutablePath()
        let points = Self.trace(from: CGPoint(x: center.x - dx, y: center.y - dy),
                                to: CGPoint(x: center.x + dx, y: center.y + dy), depth: 6)
        trunk.addLines(between: points)
        for section in 1...5 {
            let start = points[section * 10 + Int.random(in: -4...4)]
            let direction = heading + (Bool.random() ? 1 : -1) * CGFloat.random(in: 0.5...1.45)
            let size = length * CGFloat.random(in: 0.09...0.32)
            let end = CGPoint(x: start.x + cos(direction) * size, y: start.y + sin(direction) * size)
            let branch = Self.trace(from: start, to: end, depth: 4)
            forks.move(to: start)
            forks.addLines(between: branch)
        }
        let all = CGMutablePath()
        all.addPath(trunk)
        all.addPath(forks)
        let box = all.boundingBoxOfPath.insetBy(dx: -12, dy: -12)
        let strike = CALayer()
        strike.frame = box
        strike.allowsGroupOpacity = false
        strike.opacity = 0
        let rgb = emitter.color
        func stroke(_ path: CGPath, width: CGFloat, alpha: CGFloat, white: Double = 0) {
            let shape = CAShapeLayer()
            shape.frame = strike.bounds
            shape.contentsScale = window?.backingScaleFactor ?? 1
            var offset = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            shape.path = path.copy(using: &offset)
            let c = rgb * (1 - white) + SIMD3(repeating: white)
            shape.strokeColor = CGColor(red: c.x, green: c.y, blue: c.z, alpha: alpha)
            shape.fillColor = nil
            shape.lineWidth = width
            shape.lineJoin = .round
            shape.lineCap = .round
            strike.addSublayer(shape)
        }
        // Layered strokes keep the glow local, with no per-frame blur filter.
        stroke(all, width: 13, alpha: 0.055)
        stroke(all, width: 6, alpha: 0.15)
        stroke(trunk, width: 2.8, alpha: 0.47)
        stroke(forks, width: 0.75, alpha: 0.63, white: 0.28)
        stroke(trunk, width: 1.15, alpha: 0.94, white: 0.58)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.keyTimes = [0, NSNumber(value: burst.crest), 1]
        fade.values = [0.0, emitter.opacity, 0.0]
        fade.duration = min(1.8, max(0.16, Double.random(in: burst.lifetime)))
        fade.timingFunctions = [.init(name: .easeIn), .init(name: .easeOut)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak strike] in strike?.removeFromSuperlayer() }
        stage.addSublayer(strike)
        strike.add(fade, forKey: "discharge")
        CATransaction.commit()
    }

    /// Subdivide each segment about an offset midpoint. The lateral deviation
    /// decreases with segment length so small forks keep fine, angular detail.
    private static func trace(from a: CGPoint, to b: CGPoint, depth: Int) -> [CGPoint] {
        var path = [a]
        func split(_ a: CGPoint, _ b: CGPoint, _ depth: Int) {
            guard depth > 0 else { path.append(b); return }
            let x = b.x - a.x, y = b.y - a.y
            let t = CGFloat.random(in: 0.38...0.62), noise = CGFloat.random(in: -0.22...0.22)
            let mid = CGPoint(x: a.x + x * t - y * noise, y: a.y + y * t + x * noise)
            split(a, mid, depth - 1)
            split(mid, b, depth - 1)
        }
        split(a, b, depth)
        return path
    }
}
