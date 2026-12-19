import Foundation
import Testing
@testable import Mirage

@MainActor
struct MirageRemovalTests {
    @Test func permitsOnlyTheInstalledWindowApp() throws {
        let app = URL(fileURLWithPath: "/Applications/Mirage.app", isDirectory: true)
        let executable = app.appendingPathComponent("Contents/MacOS/Mirage")
        try MirageRemoval.validateLocation(bundle: app, identifier: EngineLink.appBundleID, executable: executable)
        for path in ["/Applications/Steam.app", "/Applications/Mirage Copy.app", "/tmp/Mirage.app",
                     "/Applications/Mirage.app/Contents/Library/LoginItems/Mirage Engine.app"] {
            let other = URL(fileURLWithPath: path, isDirectory: true)
            #expect(throws: MirageRemoval.Failure.location) {
                try MirageRemoval.validateLocation(bundle: other, identifier: EngineLink.appBundleID,
                                                   executable: other.appendingPathComponent("Contents/MacOS/Mirage"))
            }
        }
        #expect(throws: MirageRemoval.Failure.location) {
            try MirageRemoval.validateLocation(bundle: app, identifier: EngineLink.engineBundleID,
                                               executable: executable)
        }
        #expect(throws: MirageRemoval.Failure.location) {
            try MirageRemoval.validateLocation(bundle: app, identifier: EngineLink.appBundleID,
                                               executable: app.appendingPathComponent("Contents/MacOS/Other"))
        }
    }

    @Test func unsignedLookalikeIsLeftIntact() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let app = root.appendingPathComponent("Mirage.app")
        let binary = app.appendingPathComponent("Contents/MacOS/Mirage")
        let original = Data("unsigned".utf8)
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: binary)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let plist = ["CFBundleIdentifier": EngineLink.appBundleID, "CFBundleExecutable": "Mirage",
                     "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(plist).write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(throws: MirageRemoval.Failure.signature) { try MirageRemoval.validateBundle(at: app) }
        #expect(try Data(contentsOf: binary) == original)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIRAGE_TEST_SIGNED_APP"] != nil))
    func acceptsSignedFixtureOnlyAtItsRealPath() throws {
        let path = try #require(ProcessInfo.processInfo.environment["MIRAGE_TEST_SIGNED_APP"])
        let app = URL(fileURLWithPath: path, isDirectory: true)
        try MirageRemoval.validateBundle(at: app)
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let link = root.appendingPathComponent("Mirage.app")
        try files.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(throws: MirageRemoval.Failure.signature) { try MirageRemoval.validateBundle(at: link) }
        try MirageRemoval.validateBundle(at: app)
    }
}
