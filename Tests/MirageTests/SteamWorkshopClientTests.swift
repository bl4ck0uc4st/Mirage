import Foundation
import Testing
@testable import Mirage

struct SteamWorkshopClientTests {
    private typealias Client = SteamWorkshopClient

    private struct Fixture {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let item = WorkshopItem("123")!
        let prefix = "[2026-12-19 13:00:00] [AppID 431960] Download item 123 "
        var steam: URL { home.appendingPathComponent("Library/Application Support/Steam") }
        var log: URL { steam.appendingPathComponent("logs/workshop_log.txt") }
        var folder: URL { steam.appendingPathComponent("steamapps/workshop/content/431960/123") }
        var manifest: URL { folder.appendingPathComponent("project.json") }
        var ticket: Client.Ticket { Client.Ticket(item: item, home: home) }

        func write(_ text: String, to file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: home) }
    }

    @Test func passesOnlyCanonicalArgumentsAndRejectsUnsignedClients() throws {
        let f = Fixture()
        defer { f.cleanUp() }
        let item = try #require(WorkshopItem("https://steamcommunity.com/workshop/filedetails/?id=00123&tag=ignored"))
        #expect(Client.arguments(for: item) == ["-console", "+workshop_download_item", "431960", "123"])
        let fake = f.home.appendingPathComponent("Steam.app")
        let binary = fake.appendingPathComponent("Contents/MacOS/steam_osx")
        try f.write("unsigned", to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        #expect(throws: Client.ClientError.self) { try Client.validatedExecutable(in: fake) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIRAGE_TEST_STEAM_APP"] != nil))
    func verifiesInstalledClientWithoutLaunchingIt() throws {
        let path = try #require(ProcessInfo.processInfo.environment["MIRAGE_TEST_STEAM_APP"])
        let app = URL(fileURLWithPath: path)
        let executable = try Client.validatedExecutable(in: app)
        #expect(executable.path == app.appendingPathComponent("Contents/MacOS/steam_osx").path)
    }

    @Test func onlyNewCompleteEventsForThisItemChangeState() async throws {
        let f = Fixture()
        defer { f.cleanUp() }
        let old = f.prefix + "result : Fail\r\n"
        try f.write(old, to: f.log)
        let ticket = f.ticket
        #expect(ticket.id == "123" && ticket.logOffset == UInt64(old.utf8.count))
        let unrelated = old + "[AppID 431960] Download item 1234 result : Fail\r\n"
            + "[AppID 100] Download item 123 result : OK\r\n"
        try f.write(unrelated, to: f.log)
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Accepted unrelated event")
            return
        }
        let request = unrelated + f.prefix + "requested by app\r\n"
        try f.write(request + f.prefix + "result : O", to: f.log)
        guard case .downloading = await Client.status(ticket) else {
            Issue.record("Accepted a partial result")
            return
        }
        try f.write(request + f.prefix + "result : OK\r\n", to: f.log)
        guard case .downloading = await Client.status(ticket) else {
            Issue.record("Missing project reported ready")
            return
        }
        try f.write(#"{"type":"web","title":"Sunny"}"#, to: f.manifest)
        guard case .ready(let project) = await Client.status(ticket) else {
            Issue.record("Project missing")
            return
        }
        #expect(project.id == "123" && project.kind == .web && project.title == "Sunny")
    }

    @Test func boundedTailRecognizesFailureAndIgnoresOldManifest() async throws {
        let f = Fixture()
        defer { f.cleanUp() }
        try f.write(#"{"type":"video"}"#, to: f.manifest)
        let ticket = f.ticket
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Accepted old manifest")
            return
        }
        let noise = String(repeating: "unrelated\n", count: 8000)
        try f.write(f.prefix + "result : OK\n" + noise, to: f.log)
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Read beyond bounded tail")
            return
        }
        try f.write(noise + f.prefix + "result : Access Denied\r\n", to: f.log)
        guard case .failed = await Client.status(ticket) else {
            Issue.record("Missed failure")
            return
        }
    }

    @Test func fallbackRequiresANewValidProjectAndRejectsLinkedPaths() async throws {
        let f = Fixture()
        defer { f.cleanUp() }
        let ticket = f.ticket
        let other = f.home.appendingPathComponent("elsewhere")
        try f.write(#"{"type":"video"}"#, to: other.appendingPathComponent("project.json"))
        let fm = FileManager.default
        try fm.createDirectory(at: f.folder, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: f.manifest, withDestinationURL: other.appendingPathComponent("project.json"))
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Followed linked manifest")
            return
        }
        try fm.removeItem(at: f.folder)
        try fm.createSymbolicLink(at: f.folder, withDestinationURL: other)
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Followed linked project")
            return
        }
        try fm.removeItem(at: f.folder)
        try f.write("invalid", to: f.manifest)
        guard case .waiting = await Client.status(ticket) else {
            Issue.record("Accepted invalid manifest")
            return
        }
        try f.write(#"{"type":"scene"}"#, to: f.manifest)
        guard case .ready(let project) = await Client.status(ticket) else {
            Issue.record("No fallback")
            return
        }
        #expect(project.kind == .scene)
    }
}
