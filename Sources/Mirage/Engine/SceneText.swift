import AppKit
import CoreText

/// A snapshot of a scene's declarative text settings. Scripts are never evaluated.
struct SceneTextLayer: Sendable {
    enum Kind: Sendable { case literal, clock, date }
    let kind: Kind
    let visible: Bool
    let use24Hour: Bool
    let showSeconds: Bool
    let origin: CGPoint
    let lineHeight: CGFloat
    let fontData: Data?
    fileprivate let color: (CGFloat, CGFloat, CGFloat, CGFloat)
    private let literal: String
    private let delimiter: String
    private let datePattern: String
    private let language: String
    private let weekday: String

    init?(object: [String: Any], properties: [String: Any], fontData: Data?) {
        func resolve(_ value: Any?) -> Any? {
            guard let field = value as? [String: Any] else { return value }
            if let key = field["user"] as? String,
               let setting = properties[key] as? [String: Any], let override = setting["value"] {
                return override
            }
            return field["value"]
        }
        func numbers(_ value: Any?) -> [CGFloat] {
            let raw = resolve(value)
            if let n = raw as? NSNumber, n.doubleValue.isFinite { return [CGFloat(n.doubleValue)] }
            guard let text = raw as? String, text.utf8.count <= 128 else { return [] }
            var values: [CGFloat] = []
            for part in text.split(whereSeparator: \.isWhitespace) {
                guard let value = Double(part), value.isFinite else { return [] }
                values.append(CGFloat(value))
            }
            return values
        }
        func unit(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
        guard let text = object["text"] else { return nil }
        let value = resolve(text) as? String ?? ""
        let settings = (text as? [String: Any])?["scriptproperties"] as? [String: Any] ?? [:]
        let format = resolve(settings["format"]) as? String ?? ""
        if !format.isEmpty, format.utf8.count <= 128,
           ["yy", "MM", "dd", "hh", "mm", "ss", "W"].contains(where: { format.contains($0) }) {
            kind = .date
        } else if settings["use24hFormat"] != nil || settings["showSeconds"] != nil {
            kind = .clock
        } else {
            guard !value.isEmpty, value.utf8.count <= 2048 else { return nil }
            kind = .literal
        }
        literal = kind == .literal ? value : ""
        datePattern = kind == .date ? format : ""
        language = ["ja-JP", "zh-TW"].first { $0 == resolve(settings["language"]) as? String } ?? "en_US_POSIX"
        weekday = resolve(settings["week"]) as? String ?? "long"
        delimiter = String((resolve(settings["delimiter"]) as? String ?? ":").prefix(4))
        let twelve = resolve(settings["twelve"]) as? Bool ?? false
        use24Hour = resolve(settings["use24hFormat"]) as? Bool ?? !twelve
        showSeconds = resolve(settings["showSeconds"]) as? Bool ?? datePattern.contains("s")
        visible = resolve(object["visible"]) as? Bool ?? true

        let coords = numbers(object["origin"])
        guard coords.count >= 2 else { return nil }
        let prefix = kind == .clock ? "clock" : (kind == .date ? "date" : "")
        func position(_ axis: String, value: CGFloat) -> CGFloat {
            guard !prefix.isEmpty else { return value }
            return numbers(properties[prefix + "position" + axis]).first ?? value
        }
        origin = CGPoint(x: position("x", value: coords[0]), y: position("y", value: coords[1]))
        guard abs(origin.x) <= 1_000_000, abs(origin.y) <= 1_000_000 else { return nil }
        let scale = numbers(object["scale"])
        let factor = scale.count > 1 ? scale[1] : (scale.first ?? 1)
        let size = numbers(object["size"])
        let padding = numbers(object["padding"]).first ?? 0
        let pointSize = numbers(object["pointsize"]).first ?? 32
        // The exported line box includes two margins of transparent padding.
        let inner = size.count >= 2 ? size[1] - padding * 2 : 0
        let height = inner > 0 && inner <= pointSize * 3 ? inner : pointSize * 4 / 3
        guard height > 0, factor > 0 else { return nil }
        lineHeight = min(2048, height * factor)
        let rgb = numbers(object["color"])
        let opacity = unit(numbers(object["alpha"]).first ?? 1)
        color = rgb.count >= 3 ? (unit(rgb[0]), unit(rgb[1]), unit(rgb[2]), opacity) : (1, 1, 1, opacity)
        self.fontData = fontData.flatMap { (12...8_388_608).contains($0.count) ? $0 : nil }
    }

    private func flag(_ id: String, _ initial: Bool, _ toggles: [ProjectToggle]) -> Bool {
        toggles.first { $0.id == id }?.enabled ?? initial
    }

    func isVisible(_ toggles: [ProjectToggle]) -> Bool {
        guard color.3 > 0 else { return false }
        switch kind {
        case .literal: return visible
        case .clock: return flag("scene.clock", visible, toggles)
        case .date: return flag("scene.date", visible, toggles)
        }
    }

    /// One-shot updates on wall-clock boundaries. Date-only labels sleep until midnight.
    func nextUpdate(after date: Date, toggles: [ProjectToggle]) -> Date? {
        guard kind != .literal, isVisible(toggles) else { return nil }
        if kind == .date && !datePattern.contains(where: { "hms".contains($0) }) {
            return Calendar.autoupdatingCurrent.dateInterval(of: .day, for: date)?.end
        }
        let seconds = flag("scene.seconds", showSeconds, toggles) && (kind == .clock || showSeconds)
        let interval: TimeInterval = seconds ? 1 : 60
        return Date(timeIntervalSince1970: (floor(date.timeIntervalSince1970 / interval) + 1) * interval)
    }

    func string(at date: Date, toggles: [ProjectToggle], timeZone: TimeZone = .autoupdatingCurrent) -> String {
        if kind == .literal { return literal }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour24 = time.hour ?? 0
        let use24 = flag("scene.24h", use24Hour, toggles)
        let hour = use24 ? hour24 : (hour24 + 11) % 12 + 1
        let minute = time.minute ?? 0, second = time.second ?? 0
        let seconds = flag("scene.seconds", showSeconds, toggles)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        if kind == .clock {
            return two(hour) + delimiter + two(minute) + (seconds ? delimiter + two(second) : "")
        }

        calendar.locale = Locale(identifier: language)
        let day = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let names = weekday == "narrow" ? calendar.veryShortWeekdaySymbols :
            (weekday == "short" ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols)
        let year = day.year ?? 0, month = day.month ?? 1, number = day.day ?? 1
        let values: [String: String] = [
            "yyyy": "\(year)", "yy": two(year % 100), "M": "\(month)", "MM": two(month),
            "d": "\(number)", "dd": two(number), "W": names[(day.weekday ?? 1) - 1],
            "h": "\(hour)", "hh": two(hour), "m": "\(minute)", "mm": two(minute),
            "s": seconds ? "\(second)" : "", "ss": seconds ? two(second) : "",
            "a": use24 ? "" : (hour24 < 12 ? calendar.amSymbol : calendar.pmSymbol)
        ]
        var rest = datePattern[...], result = ""
        while let symbol = rest.popFirst() {
            if symbol == "\\", let escaped = rest.popFirst() {
                result.append(escaped)
                continue
            }
            var token = String(symbol)
            while rest.first == symbol { token.append(rest.removeFirst()) }
            if !seconds && (token == "ss" || token == "s") && result.last == ":" { result.removeLast() }
            result += values[token] ?? token
        }
        return result
    }
}

/// A small separate backing surface for each line avoids refreshing a full desktop every second.
@MainActor
private final class SceneTextLabel: NSView {
    let model: SceneTextLayer
    private let font: CGFont?
    private var line: CTLine?
    private var ink = CGRect.zero
    private var digitBounds = CGRect.zero
    private var rendered = ""
    private var lastHeight: CGFloat = 0
    private var lastWidth: CGFloat = 0
    var text = ""
    var nextUpdate: Date?

    init(_ model: SceneTextLayer) {
        self.model = model
        font = model.fontData.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGFont($0) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.8
        layer?.shadowRadius = 2
        layer?.shadowOffset = CGSize(width: 0, height: -1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func measure(height: CGFloat, maxWidth: CGFloat) -> CGSize {
        if rendered == text, lastHeight == height, lastWidth == maxWidth, line != nil { return frame.size }
        if lastHeight != height { digitBounds = .zero }
        rendered = text
        lastHeight = height
        lastWidth = maxWidth
        let (r, g, b, a) = model.color
        let color = CGColor(srgbRed: r, green: g, blue: b, alpha: a)
        func makeLine(_ content: String, size: CGFloat) -> CTLine {
            let typeface = font.map { CTFontCreateWithGraphicsFont($0, size, nil, nil) }
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let string = NSAttributedString(string: content, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): typeface,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ])
            return CTLineCreateWithAttributedString(string)
        }
        let initial = makeLine(text, size: height)
        let width = CTLineGetBoundsWithOptions(initial, .useGlyphPathBounds).width
        let actual = width > maxWidth ? makeLine(text, size: height * maxWidth / width) : initial
        ink = CTLineGetBoundsWithOptions(actual, .useGlyphPathBounds)
        line = actual
        needsDisplay = true
        guard !ink.isEmpty else { return .zero }
        // Some scene fonts give each digit a different height. Use a fixed baseline so
        // the date and clock stay still when a new digit would otherwise move them.
        if model.kind == .clock, width <= maxWidth {
            if digitBounds.isEmpty {
                let digits = makeLine("0123456789" + text, size: height)
                digitBounds = CTLineGetBoundsWithOptions(digits, .useGlyphPathBounds)
            }
            ink.origin.y = digitBounds.origin.y
            ink.size.height = digitBounds.height
        }
        let padding = min(6, ceil(height * 0.15))
        return CGSize(width: ceil(ink.width) + padding, height: ceil(ink.height) + padding)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let line, let context = NSGraphicsContext.current?.cgContext, !ink.isEmpty else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: bounds.midX - ink.midX, y: bounds.midY - ink.midY)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

@MainActor
final class SceneTextView: NSView {
    private let labels: [SceneTextLabel]
    private let canvas: CGSize
    private var scaling = Scaling.fill
    private var toggles: [ProjectToggle] = []
    private var timer: Timer?
    private var playing = false

    init(layers: [SceneTextLayer], canvas: CGSize) {
        labels = layers.prefix(64).map(SceneTextLabel.init)
        self.canvas = canvas
        super.init(frame: .zero)
        for label in labels { addSubview(label) }
        refresh(force: true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { timer?.invalidate() }

    func apply(scaling: Scaling, toggles: [ProjectToggle]) {
        guard self.scaling != scaling || self.toggles != toggles else { return }
        self.scaling = scaling
        self.toggles = toggles
        refresh(force: true)
    }

    func setPlaying(_ playing: Bool) {
        guard self.playing != playing else { return }
        self.playing = playing
        if playing { refresh(force: true) }
        else { timer?.invalidate(); timer = nil }
    }

    private func refresh(force: Bool) {
        timer?.invalidate()
        timer = nil
        let now = Date()
        var next: Date?
        for label in labels {
            let model = label.model
            label.isHidden = !model.isVisible(toggles)
            guard !label.isHidden else { continue }
            if force || (label.nextUpdate.map { $0 <= now } ?? false) {
                label.text = model.string(at: now, toggles: toggles)
                label.nextUpdate = model.nextUpdate(after: now, toggles: toggles)
            }
            if let tick = label.nextUpdate { next = min(next ?? tick, tick) }
        }
        needsLayout = true
        guard playing, let next else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(force: false) }
        }
        timer.tolerance = 0.03
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func layout() {
        super.layout()
        guard canvas.width >= 1, canvas.height >= 1, canvas.width.isFinite, canvas.height.isFinite,
              bounds.width > 12, bounds.height > 12 else { return }
        let sx = bounds.width / canvas.width, sy = bounds.height / canvas.height
        let scale = scaling == .fill ? max(sx, sy) : min(sx, sy)
        let xScale = scaling == .stretch ? sx : scale, yScale = scaling == .stretch ? sy : scale
        let edge = min(bounds.width, bounds.height) * 0.04
        let safe = bounds.insetBy(dx: edge, dy: edge)
        var frames: [(SceneTextLabel, CGRect)] = []
        var group = CGRect.null
        for label in labels where !label.isHidden {
            let model = label.model
            let height = min(safe.height * 0.35, max(min(18, edge), model.lineHeight * scale))
            let size = label.measure(height: height, maxWidth: safe.width - 6)
            let center = CGPoint(x: bounds.midX + (model.origin.x - canvas.width / 2) * xScale,
                                 y: bounds.midY + (model.origin.y - canvas.height / 2) * yScale)
            let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                               width: size.width, height: size.height)
            frames.append((label, frame))
            if model.kind != .literal { group = group.union(frame) }
        }
        // Shift the clock and date together when an aspect-fill crop would cut off either one.
        func shift(_ frame: CGRect) -> CGPoint {
            CGPoint(x: max(safe.minX - frame.minX, min(0, safe.maxX - frame.maxX)),
                    y: max(safe.minY - frame.minY, min(0, safe.maxY - frame.maxY)))
        }
        for (label, frame) in frames {
            let together = label.model.kind != .literal && group.width <= safe.width && group.height <= safe.height
            let offset = shift(together ? group : frame)
            label.frame = frame.offsetBy(dx: offset.x, dy: offset.y)
        }
    }
}
