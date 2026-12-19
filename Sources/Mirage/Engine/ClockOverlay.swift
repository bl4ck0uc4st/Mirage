import AppKit

/// An optional desktop overlay. AppKit only needs to update the two text labels each minute.
final class ClockOverlay: NSView {
    private let time = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var settings = ClockSettings()
    private var running = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for label in [time, date] {
            label.textColor = .white
            label.alignment = .center
            label.maximumNumberOfLines = 1
            label.wantsLayer = true
            label.layer?.shadowColor = NSColor.black.cgColor
            label.layer?.shadowRadius = 4
            label.layer?.shadowOpacity = 0.65
            label.layer?.shadowOffset = CGSize(width: 0, height: -1)
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { timer?.invalidate() }

    func configure(_ value: ClockSettings, running: Bool) {
        guard settings != value || self.running != running else { return }
        settings = value
        self.running = running
        isHidden = value.face == .off
        time.isHidden = value.face == .date
        date.isHidden = value.face == .time
        update()
    }

    func setRunning(_ value: Bool) {
        configure(settings, running: value)
    }

    private func update() {
        timer?.invalidate()
        timer = nil
        guard !isHidden else { return }
        let now = Date()
        if settings.use24Hour {
            let parts = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: now)
            time.stringValue = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        } else {
            time.stringValue = now.formatted(date: .omitted, time: .shortened)
        }
        date.stringValue = now.formatted(.dateTime.weekday(.wide).month(.wide).day())
        needsLayout = true
        guard running else { return }
        let next = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / 60) + 1) * 60)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.25
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        let size = min(bounds.height * 0.094, bounds.width * 0.115)
        time.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
        date.font = .systemFont(ofSize: max(8, size * (time.isHidden ? 0.48 : 0.32)), weight: .medium)
        let width = min(bounds.width * 0.9, max(time.isHidden ? 0 : time.intrinsicContentSize.width,
                                               date.isHidden ? 0 : date.intrinsicContentSize.width) + 6)
        let timeHeight = time.isHidden ? 0 : time.intrinsicContentSize.height
        let dateHeight = date.isHidden ? 0 : date.intrinsicContentSize.height
        let height = timeHeight + dateHeight
        var x = bounds.midX - width / 2
        var y = bounds.midY - height / 2
        switch settings.position {
        case .topLeft, .bottomLeft: x = bounds.width * 0.055
        case .topRight, .bottomRight: x = bounds.width * 0.945 - width
        default: break
        }
        switch settings.position {
        case .topLeft, .topCenter, .topRight: y = bounds.height * 0.90 - height
        case .bottomLeft, .bottomCenter, .bottomRight: y = bounds.height * 0.13
        case .center: break
        }
        time.frame = NSRect(x: x, y: y + dateHeight, width: width, height: timeHeight).integral
        date.frame = NSRect(x: x, y: y, width: width, height: dateHeight).integral
    }
}
