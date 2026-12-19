import AppKit
import IOKit.ps

/// Watches everything that should pause wallpapers: sleep, lock, screen saver,
/// power source, Low Power Mode, heat, and windows covering the desktop.
@MainActor
final class SystemMonitor {
    var onChange: (@MainActor () -> Void)?

    private(set) var onBattery = false
    private(set) var lowPowerMode = false
    private(set) var thermalPressure = false

    private var screensAsleep = false
    private var systemSleeping = false
    private var sessionInactive = false
    private var screenLocked = false
    private var screensaverRunning = false

    var systemIdle: Bool {
        screensAsleep || systemSleeping || sessionInactive || screenLocked || screensaverRunning
    }

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?

    func start() {
        refreshPower()
        refreshThermal()
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.systemSleeping = true }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.systemSleeping = false }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
        observe(distributed, Notification.Name("com.apple.screensaver.didstart")) { $0.screensaverRunning = true }
        observe(distributed, Notification.Name("com.apple.screensaver.didstop")) { $0.screensaverRunning = false }

        let center = NotificationCenter.default
        observe(center, Notification.Name.NSProcessInfoPowerStateDidChange) { monitor in
            monitor.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        observe(center, ProcessInfo.thermalStateDidChangeNotification) { $0.refreshThermal() }

        installPowerSourceCallback()
    }

    private func observe(_ center: NotificationCenter,
                         _ name: Notification.Name,
                         _ update: @escaping @Sendable @MainActor (SystemMonitor) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self)
                self.onChange?()
            }
        }
        observers.append((center, token))
    }

    // MARK: Power

    private func refreshThermal() {
        let state = ProcessInfo.processInfo.thermalState
        thermalPressure = state == .serious || state == .critical
    }

    private func refreshPower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
            onBattery = false
            return
        }
        onBattery = (type as String) == "Battery Power"
    }

    private func installPowerSourceCallback() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<SystemMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                monitor.refreshPower()
                monitor.onChange?()
            }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
    }

    // MARK: Desktop coverage

    /// Keys of displays whose usable area is almost entirely hidden by other apps' windows
    /// (a full-screen app, a maximised window, or several windows tiled edge to edge).
    /// Window bounds are readable without Screen Recording permission.
    func coveredDisplayKeys(_ screens: [(key: String, visibleFrame: CGRect)], threshold: Double = 0.94) -> Set<String> {
        guard !screens.isEmpty, let primaryHeight = NSScreen.screens.first?.frame.height,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }

        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        var rects: [CGRect] = []
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let pid = info[kCGWindowOwnerPID as String] as? Int, pid == ownPID { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha < 0.9 { continue }
            guard let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= 120, bounds.height >= 120 else { continue }
            rects.append(bounds)
        }
        guard !rects.isEmpty else { return [] }

        var covered = Set<String>()
        for screen in screens {
            let area = Coverage.quartzRect(fromAppKit: screen.visibleFrame, primaryHeight: primaryHeight)
            if Coverage.fraction(of: area, coveredBy: rects) >= threshold {
                covered.insert(screen.key)
            }
        }
        return covered
    }
}
