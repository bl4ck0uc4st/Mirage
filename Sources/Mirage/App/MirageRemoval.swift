import AppKit
import Security

/// The window app moves its own bundle to Trash as its last operation before
/// quitting. No paths from the library, Steam or the user enter the move.
@MainActor
enum MirageRemoval {
    enum Failure: LocalizedError, Equatable {
        case location, signature, permission, otherWindow, playerRunning

        var errorDescription: String? {
            switch self {
            case .location: return "To uninstall Mirage, open the copy in /Applications/Mirage.app."
            case .signature: return "Mirage couldn’t verify the installed app and its background player. The app has been left in place."
            case .permission: return "This account can’t move Mirage to Trash. Use an administrator account to uninstall it."
            case .otherWindow: return "Quit the other running copy of Mirage, then try again."
            case .playerRunning: return "Mirage Engine is still running. Wait for the player to quit, then try again."
            }
        }
    }

    private static let installation = URL(fileURLWithPath: "/Applications/Mirage.app", isDirectory: true)

    /// Safe to call before asking the player to shut down or removing any data.
    static func validateInstallation() throws {
        try validateLocation(bundle: Bundle.main.bundleURL, identifier: Bundle.main.bundleIdentifier,
                             executable: Bundle.main.executableURL)
        try validateBundle(at: installation)
        var running: SecCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, [], nil) == errSecSuccess else { throw Failure.signature }
        guard FileManager.default.isDeletableFile(atPath: installation.path) else { throw Failure.permission }
        let pid = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: EngineLink.appBundleID)
            .contains(where: { !$0.isTerminated && $0.processIdentifier != pid }) {
            throw Failure.otherWindow
        }
    }

    /// Recheck after confirmation and engine shutdown. If Trash is unavailable,
    /// let the caller present the native error.
    static func removeApplication() throws {
        let before = try identity()
        try validateInstallation()
        guard !EngineLink.launchPending, !EngineLink.isEngineRunning else { throw Failure.playerRunning }
        guard try identity() == before else { throw Failure.signature }
        try FileManager.default.trashItem(at: installation, resultingItemURL: nil)
    }

    private static func identity() throws -> (device: UInt64, inode: UInt64) {
        let attributes = try FileManager.default.attributesOfItem(atPath: installation.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw Failure.signature }
        return (device.uint64Value, inode.uint64Value)
    }

    static func validateLocation(bundle: URL, identifier: String?, executable: URL?) throws {
        guard bundle.isFileURL, bundle.path == installation.path,
              identifier == EngineLink.appBundleID, let executable, executable.isFileURL,
              executable.path == installation.appendingPathComponent("Contents/MacOS/Mirage").path
        else { throw Failure.location }
    }

    /// Read-only so fixtures can exercise validation without exposing a
    /// configurable destination on the actual removal operation.
    static func validateBundle(at app: URL) throws {
        guard app.isFileURL, app.lastPathComponent == "Mirage.app" else { throw Failure.location }
        try verify(app, identifier: EngineLink.appBundleID, executable: "Mirage")
        let player = app.appendingPathComponent("Contents/Library/LoginItems/Mirage Engine.app", isDirectory: true)
        try verify(player, identifier: EngineLink.engineBundleID, executable: "MirageEngine")
    }

    private static func verify(_ app: URL, identifier: String, executable: String) throws {
        let binary = app.appendingPathComponent("Contents/MacOS/\(executable)")
        let checks = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures
                               | kSecCSCheckNestedCode | kSecCSRestrictSymlinks)
        var code: SecStaticCode?
        var info: CFDictionary?
        guard app.resolvingSymlinksInPath().path == app.standardizedFileURL.path,
              binary.resolvingSymlinksInPath().path == binary.standardizedFileURL.path,
              FileManager.default.isExecutableFile(atPath: binary.path),
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, checks, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let signed = info as? [String: Any],
              signed[kSecCodeInfoIdentifier as String] as? String == identifier,
              let plist = signed[kSecCodeInfoPList as String] as? [String: Any],
              plist["CFBundleIdentifier"] as? String == identifier,
              plist["CFBundleExecutable"] as? String == executable,
              plist["CFBundlePackageType"] as? String == "APPL",
              let path = signed[kSecCodeInfoMainExecutable as String] as? URL,
              path.standardizedFileURL.path == binary.standardizedFileURL.path
        else { throw Failure.signature }
    }
}
