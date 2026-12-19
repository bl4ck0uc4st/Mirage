import AppKit
import ServiceManagement

/// These are the only clients the uninstaller can reset. The command is never
/// built from a file name, a Workshop project, user input or the active bundle.
enum MiragePrivacy {
    struct Failure: LocalizedError {
        let client: String
        var errorDescription: String? {
            "macOS couldn’t reset privacy permissions for \(client). The app is still installed. Some files may already have been removed. Retry or check System Settings → Privacy & Security."
        }
    }

    static func reset(using execute: (Process) throws -> Int32) throws {
        for client in [EngineLink.engineBundleID, EngineLink.appBundleID] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "All", client]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? execute(process)) == 0 else { throw Failure(client: client) }
        }
    }
}

@MainActor
enum MirageUninstaller {
    private(set) static var inProgress = false
    private(set) static var finished = false

    enum Failure: LocalizedError {
        case busy, missingLibrary, desktop, login
        var errorDescription: String? {
            switch self {
            case .busy: return "Wait for Mirage to finish importing, downloading or starting the player."
            case .missingLibrary: return "Mirage couldn’t safely review the entire library. Check the folder and its permissions before trying again."
            case .desktop: return "Couldn’t switch a desktop away from a file being removed. Choose a wallpaper in System Settings and retry."
            case .login: return "macOS couldn’t remove a Mirage login item. Check Login Items in System Settings and retry."
            }
        }
    }

    /// Invoked only by the final destructive button in UninstallView.
    static func run(plan: UninstallPlan, selected: Set<String>, model: AppModel) async throws {
        guard !inProgress, !EngineLink.launchPending, model.importProgress == nil,
              !model.workshopStatus.isBusy else { throw Failure.busy }
        try MirageRemoval.validateInstallation()
        let library = LibraryPaths.standard.root.path
        guard !FileManager.default.fileExists(atPath: library) ||
                plan.entries.contains(where: { $0.kind == .mirage && $0.id == library && selected.contains($0.id) })
        else { throw Failure.missingLibrary }

        inProgress = true
        defer { if !finished { inProgress = false } }
        try await Task.detached { try plan.validate(selected: selected) }.value
        try await stopPlayer()
        for service in [SMAppService.loginItem(identifier: EngineLink.engineBundleID), SMAppService.mainApp] {
            if service.status == .enabled || service.status == .requiresApproval {
                do { try await service.unregister() } catch { throw Failure.login }
            }
        }

        let paths = plan.entries.filter { selected.contains($0.id) }.map(\.url)
        for screen in NSScreen.screens {
            guard let picture = NSWorkspace.shared.desktopImageURL(for: screen),
                  dependsOnSelection(picture, paths: paths) else { continue }
            let fallback = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
            guard SystemWallpaper.set(fallback, on: screen) else { throw Failure.desktop }
        }

        // Keep access to Downloads until reviewed originals have been removed.
        // Keep both bundles installed until macOS finishes both privacy resets.
        guard !EngineLink.isEngineRunning else { throw MirageRemoval.Failure.playerRunning }
        try await Task.detached { try plan.remove(selected: selected) }.value
        NSDocumentController.shared.clearRecentDocuments(nil)
        let defaults = UserDefaults.standard
        for id in [EngineLink.engineBundleID, EngineLink.appBundleID] {
            defaults.removePersistentDomain(forName: id)
        }
        defaults.synchronize()
        try await Task.detached {
            try MiragePrivacy.reset { process in
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            }
        }.value
        try MirageRemoval.removeApplication()
        finished = true
        UninstallExit.finish()
    }

    static func dependsOnSelection(_ picture: URL, paths: [URL]) -> Bool {
        guard picture.isFileURL else { return false }
        let path = picture.resolvingSymlinksInPath().path
        return paths.contains { url in
            let candidate = url.standardizedFileURL.path
            return path == candidate || path.hasPrefix(candidate + "/")
        }
    }

    private static func stopPlayer() async throws {
        let players = NSRunningApplication.runningApplications(withBundleIdentifier: EngineLink.engineBundleID)
        guard players.allSatisfy({ $0.bundleURL?.path == EngineLink.engineURL.path }) else {
            throw MirageRemoval.Failure.playerRunning
        }
        for player in players where !player.isTerminated {
            _ = player.terminate()
        }
        for _ in 0..<60 {
            if !EngineLink.isEngineRunning { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw MirageRemoval.Failure.playerRunning
    }
}
