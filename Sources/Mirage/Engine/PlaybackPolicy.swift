import CoreGraphics
import Foundation

/// Why playback is paused. Order matters: the first matching reason is the one shown.
enum PauseReason: String, Sendable {
    case user, systemIdle, lowPower, battery, thermal, covered

    var label: String {
        switch self {
        case .user: return "Paused"
        case .systemIdle: return "Paused while your Mac sleeps"
        case .lowPower: return "Paused in Low Power Mode"
        case .battery: return "Paused on battery"
        case .thermal: return "Paused while your Mac cools down"
        case .covered: return "Waiting, windows cover the desktop"
        }
    }

    var shortLabel: String {
        switch self {
        case .user: return "Paused"
        case .systemIdle: return "Asleep"
        case .lowPower: return "Low Power"
        case .battery: return "On Battery"
        case .thermal: return "Cooling"
        case .covered: return "Covered"
        }
    }
}

struct PolicyInputs: Equatable, Sendable {
    var userPaused = false
    var systemIdle = false
    var onBattery = false
    var lowPowerMode = false
    var thermalPressure = false
    var pauseOnBattery = false
    var pauseInLowPower = true
    var pauseWhenHot = true
    var pauseWhenCovered = true
}

enum PlaybackPolicy {
    /// A reason that pauses every display at once, or nil.
    static func globalPauseReason(_ inputs: PolicyInputs) -> PauseReason? {
        if inputs.userPaused { return .user }
        if inputs.systemIdle { return .systemIdle }
        if inputs.pauseInLowPower && inputs.lowPowerMode { return .lowPower }
        if inputs.pauseOnBattery && inputs.onBattery { return .battery }
        if inputs.pauseWhenHot && inputs.thermalPressure { return .thermal }
        return nil
    }

    static func shouldPlay(_ inputs: PolicyInputs, covered: Bool) -> Bool {
        if globalPauseReason(inputs) != nil { return false }
        if inputs.pauseWhenCovered && covered { return false }
        return true
    }

    /// Give each wallpaper's soundtrack to its first *playing* screen. A covered
    /// primary display must not silence the same wallpaper on a visible display.
    static func audioOwners(_ inputs: PolicyInputs, screenOrder: [String],
                            assignments: DisplayAssignments, covered: Set<String>) -> Set<String> {
        guard globalPauseReason(inputs) == nil else { return [] }
        var claimed = Set<UUID>()
        var owners = Set<String>()
        for key in screenOrder {
            guard !inputs.pauseWhenCovered || !covered.contains(key),
                  let id = assignments.wallpaperID(for: key), claimed.insert(id).inserted else { continue }
            owners.insert(key)
        }
        return owners
    }
}

enum Coverage {
    /// Fraction (0...1) of `area` hidden under the union of `windows`, estimated on a sample grid.
    static func fraction(of area: CGRect, coveredBy windows: [CGRect], columns: Int = 32, rows: Int = 18) -> Double {
        guard area.width > 0, area.height > 0, columns > 0, rows > 0 else { return 0 }
        let relevant = windows.filter { $0.intersects(area) }
        guard !relevant.isEmpty else { return 0 }
        if relevant.contains(where: { $0.contains(area) }) { return 1 }
        var hits = 0
        for row in 0..<rows {
            let y = area.minY + (CGFloat(row) + 0.5) * area.height / CGFloat(rows)
            for column in 0..<columns {
                let x = area.minX + (CGFloat(column) + 0.5) * area.width / CGFloat(columns)
                let point = CGPoint(x: x, y: y)
                if relevant.contains(where: { $0.contains(point) }) { hits += 1 }
            }
        }
        return Double(hits) / Double(rows * columns)
    }

    /// Converts an AppKit screen rect (origin at the bottom-left of the primary display)
    /// to Quartz window coordinates (origin at the top-left).
    static func quartzRect(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
