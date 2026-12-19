import Foundation
import Testing
@testable import Mirage

struct WorkshopTests {
    @Test func acceptsWorkshopLinksAndIDs() throws {
        let canonical = "https://steamcommunity.com/sharedfiles/filedetails/?id=1234567890"
        for input in [
            "  1234567890\n", "01234567890", canonical,
            "steamcommunity.com/workshop/filedetails?id=1234567890",
            "http://www.STEAMCOMMUNITY.com/sharedfiles/filedetails/?l=english&id=1234567890&appid=431960#comments"
        ] {
            let item = try #require(WorkshopItem(input))
            #expect(item.id == "1234567890")
            #expect(item.url.absoluteString == canonical)
            #expect(item.downloadCommand == "workshop_download_item 431960 1234567890")
        }
    }

    @Test func rejectsNonItemsAndAmbiguousIDs() {
        let prefix = "https://steamcommunity.com/sharedfiles/filedetails/?id="
        for input in [
            "", "0", "-1", "+42", "１２３", "18446744073709551616", "12;echo hi",
            "https://shop.steamcommunity.com/sharedfiles/filedetails/?id=1",
            "https://steamcommunity.com.bad.example/sharedfiles/filedetails/?id=1",
            "https://other.example@steamcommunity.com/sharedfiles/filedetails/?id=1",
            "file://steamcommunity.com/sharedfiles/filedetails/?id=1",
            "https://steamcommunity.com/workshop/browse/?id=1",
            prefix, prefix + "1&id=2", prefix + "1&appid=900", prefix + "1%0Aquit",
            prefix + "1+quit", prefix + "%24%28whoami%29"
        ] {
            #expect(WorkshopItem(input) == nil, "Unexpectedly accepted \(input)")
        }
    }

    @Test func terminalHandoffUsesOnlyTheItemNumber() throws {
        let item = try #require(WorkshopItem("https://steamcommunity.com/workshop/filedetails/?id=87&tag=untrusted"))
        for tool in SteamCMD.allCases {
            let command = tool.terminalCommand(for: item)
            #expect(!command.contains("untrusted"))
            #expect(!command.contains("\n"))
            #expect(command.contains(#"+login "$account" +workshop_download_item 431960 87 +quit"#))
            #expect(command.contains(#"+force_install_dir "$HOME/Steam/ws""#))
        }
    }

    @Test func listsLocalProjectsOnceAndSkipsUntrustedManifests() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let files = "steamapps/workshop/content/431960"
        let steam = home.appendingPathComponent("Library/Application Support/Steam/\(files)")
        let cmd = home.appendingPathComponent("Steam/ws/\(files)")

        func write(_ root: URL, _ id: String, _ text: String) throws {
            let directory = root.appendingPathComponent(id)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: directory.appendingPathComponent("project.json"))
        }
        try write(steam, "101", #"{"type":"Video","title":"  Autumn  "}"#)
        try write(cmd, "101", #"{"type":"video","title":"Duplicate"}"#)
        try write(cmd, "102", #"{"type":"WEB","title":"Clock"}"#)
        try write(cmd, "103", #"{"type":"scene"}"#)
        try write(cmd, "104", #"{"type":"application"}"#)
        try write(cmd, "105", #"{"type":"web"}"# + String(repeating: " ", count: 2_100_000))
        try write(cmd, "106", "not valid json")
        try write(cmd, "invalid", #"{"type":"video"}"#)
        try fm.createSymbolicLink(at: cmd.appendingPathComponent("107"), withDestinationURL: steam.appendingPathComponent("101"))
        try fm.createDirectory(at: cmd.appendingPathComponent("108"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: cmd.appendingPathComponent("108/project.json"),
                                  withDestinationURL: steam.appendingPathComponent("101/project.json"))

        let projects = await WorkshopProject.scan(home: home)
        #expect(projects.map(\.id) == ["101", "102", "103", "104"])
        #expect(projects.map(\.title) == ["Autumn", "Clock", "Workshop item 103", "Workshop item 104"])
        #expect(projects.map(\.kind) == [.video, .web, .scene, .unsupported])
    }
}
