import Darwin
import Foundation
import Testing
@testable import Mirage

struct UninstallPlanTests {
    private let mirage = "Library/Application Support/Mirage"
    private let steam = "Library/Application Support/Steam/steamapps"

    private final class Home {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        init() throws {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }

        deinit { try? FileManager.default.removeItem(at: url) }

        func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }

        @discardableResult func write(_ relative: String, _ text: String = "abc") throws -> URL {
            let file = path(relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            return file
        }

        func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: path(relative).path) }

        func scan(_ items: [Wallpaper] = []) throws -> UninstallPlan {
            try UninstallPlan.scan(wallpapers: items, home: url)
        }
    }

    @Test func onlyExactMirageLocationsAndReviewedIDsAreRemoved() throws {
        let home = try Home()
        let ours = ["\(mirage)/Wallpapers/folder/index.html", "\(mirage)/state.json",
                    "Library/Preferences/\(EngineLink.appBundleID).plist",
                    "Library/Caches/\(EngineLink.engineBundleID)/data",
                    "Library/WebKit/\(EngineLink.appBundleID)/storage",
                    "Library/Saved Application State/\(EngineLink.appBundleID).savedState/state"]
        let unrelated = ["\(mirage) Backup/keep", "Library/Caches/\(EngineLink.engineBundleID).other/keep",
                         "Library/Preferences/\(EngineLink.appBundleID).test.plist", "Downloads/keep.mp4"]
        for file in ours + unrelated { try home.write(file) }
        let plan = try home.scan()
        #expect(plan.warnings.isEmpty)
        #expect(plan.entries.count == 5)
        #expect(plan.entries.allSatisfy { $0.kind == .mirage })
        #expect(plan.entries.map(\.bytes).reduce(0, +) == 18)
        var ids = Set(plan.entries.map(\.id))
        ids.insert(home.path(unrelated[0]).path)
        #expect(throws: Error.self) { try plan.remove(selected: ids) }
        try plan.remove(selected: [])
        #expect(ours.allSatisfy(home.exists))
        try plan.remove(selected: Set(plan.entries.map(\.id)))
        #expect(!ours.contains(where: home.exists))
        #expect(unrelated.allSatisfy(home.exists))
    }

    @Test func manuallyChosenDownloadsArePinnedEvenWithAnEmptyLibrary() throws {
        let home = try Home()
        let movie = try home.write("Downloads/Other Site/snow.mov")
        let scene = try home.write("Downloads/pack/scene.pkg")
        let untouched = try home.write("Downloads/family.jpg")
        let link = home.path("Downloads/link.mov")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: untouched)
        let original = try home.scan()
        #expect(original.entries.isEmpty)
        let plan = try original.addingDownloads([movie, movie, scene])
        #expect(plan.entries.count == 2)
        #expect(plan.entries.allSatisfy { $0.kind == .download })
        let invalid = try [home.write("Pictures/snow.mov"), home.write("Downloads/installer.pkg"),
                           home.write("Downloads/steamapps/common/other/cover.png"), link,
                           home.write("Downloads/Example.app/Contents/cover.png"), movie.deletingLastPathComponent()]
        for path in invalid {
            #expect(throws: Error.self) { try plan.addingDownloads([path]) }
        }
        let chosen = plan.downloadIDs(for: [movie, untouched])
        #expect(chosen.count == 1)
        try plan.remove(selected: chosen)
        #expect(!home.exists("Downloads/Other Site/snow.mov"))
        #expect(home.exists("Downloads/family.jpg") && home.exists("Downloads/pack/scene.pkg"))
    }

    @Test func workshopScopeExcludesOtherGamesInstallsAndManifests() throws {
        let home = try Home()
        let folder = "\(steam)/workshop"
        let targets = ["\(folder)/content/431960/123/a", "\(folder)/downloads/431960/456/b",
                       "\(folder)/temp/431960/789/c", "Steam/ws/steamapps/workshop/content/431960/100/d",
                       "External/steamapps/workshop/content/431960/222/e"]
        let keep = ["\(folder)/content/431960/03/a", "\(folder)/content/431960/not-an-id/a",
                    "\(folder)/content/123/456/a", "\(folder)/appworkshop_431960.acf",
                    "\(steam)/common/wallpaper_engine/projects/backup/123/a", "\(steam)/appmanifest_431960.acf",
                    "Downloads/steamapps/workshop/content/431960/123/a"]
        for file in targets + keep { try home.write(file) }
        let list = "\(steam)/libraryfolders.vdf"
        try home.write(list, """
            "libraryfolders" {
              "path"  "\(home.path("External").path)"
              "path"  "\(home.path("Downloads").path)"
            }
            """)
        let plan = try home.scan()
        #expect(plan.entries.count == targets.count)
        #expect(plan.entries.allSatisfy { $0.kind == .workshop })
        try plan.remove(selected: Set(plan.entries.map(\.id)))
        #expect(!targets.contains(where: home.exists))
        #expect((keep + [list]).allSatisfy(home.exists))
    }

    @Test func downloadsRequireDirectMatchingCopiesOrDedicatedWebsiteMetadata() throws {
        let home = try Home()
        let id = UUID()
        let stored = id.uuidString + ".mp4"
        try home.write("\(mirage)/Wallpapers/\(stored)")
        var wallpapers = [Wallpaper]()
        for name in ["same.mp4", "different.mp4", "converted.mp4", "inner/movie.mp4", "wrongName.mp4"] {
            try home.write("Downloads/" + name, name == "different.mp4" ? "def" : "abc")
            var item = Wallpaper(id: id, name: name, kind: .video, dateAdded: Date())
            item.fileSize = 3
            item.storedName = name == "wrongName.mp4" ? "../../Downloads/wrongName.mp4" : stored
            item.originalFileName = name
            if name == "converted.mp4" { item.convertedFrom = "GIF" }
            wallpapers.append(item)
        }
        for (name, origin) in [("found.webm", "media.moewalls.com"), ("lookalike.webm", "moewalls.com.example.org"),
                               ("stock.mp4", "pexels.com"), ("unrelated.pdf", "motionbgs.com")] {
            let url = try home.write("Downloads/" + name)
            let data = try PropertyListSerialization.data(fromPropertyList: ["https://\(origin)/download"],
                                                           format: .binary, options: 0)
            let code = data.withUnsafeBytes {
                setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, data.count, 0, 0)
            }
            try #require(code == 0)
        }
        let plan = try home.scan(wallpapers)
        let originals = plan.entries.filter { $0.kind == .download }
        #expect(Set(originals.map(\.url.lastPathComponent)) == ["same.mp4", "found.webm"])
        let one = try #require(originals.first { $0.url.lastPathComponent == "same.mp4" })
        try plan.remove(selected: [one.id])
        #expect(!home.exists("Downloads/same.mp4"))
        #expect(home.exists("Downloads/found.webm"))
        #expect(home.exists("\(mirage)/Wallpapers/\(stored)"))
    }

    @Test func refusesLinksAtAndBelowCandidateRoots() throws {
        let home = try Home()
        let target = try home.write("keep/123/a")
        let links = ["\(mirage)/Wallpapers/link", "\(steam)/workshop/content/431960", "Downloads/link.mp4"]
        for link in links {
            let url = home.path(link)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: link.hasSuffix("mp4") ? target : home.path("keep"))
        }
        let plan = try home.scan()
        #expect(plan.entries.isEmpty)
        #expect(!plan.warnings.isEmpty)
        #expect(home.exists("keep/123/a"))
    }

    @Test func rejectsSameSizeSubstitutionsAndSwappedParentLinks() throws {
        let home = try Home()
        let prefs = "Library/Preferences/\(EngineLink.appBundleID).plist"
        let url = try home.write(prefs)
        let first = try home.scan()
        try FileManager.default.moveItem(at: url, to: home.path("old"))
        try home.write(prefs, "xyz")
        #expect(throws: Error.self) { try first.remove(selected: Set(first.entries.map(\.id))) }
        #expect(try Data(contentsOf: url) == Data("xyz".utf8))

        let second = try home.scan()
        let parent = url.deletingLastPathComponent()
        try FileManager.default.moveItem(at: parent, to: home.path("moved"))
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: home.path("moved"))
        #expect(throws: Error.self) { try second.remove(selected: Set(second.entries.map(\.id))) }
        #expect(home.exists("moved/\(url.lastPathComponent)"))
    }

    @Test func preflightBlocksReplacementOrUnreviewedChildrenBeforeDeletingOtherTargets() throws {
        let home = try Home()
        let first = "\(mirage)/state.json"
        let folder = "\(steam)/workshop/content/431960/123"
        try home.write(first)
        try home.write("\(folder)/a")
        let plan = try home.scan()
        try home.write("\(folder)/new")
        #expect(throws: Error.self) { try plan.remove(selected: Set(plan.entries.map(\.id))) }
        #expect(home.exists(first))
        #expect(home.exists("\(folder)/new"))
        let again = try home.scan()
        try FileManager.default.moveItem(at: home.path(folder), to: home.path("moved"))
        try FileManager.default.createSymbolicLink(at: home.path(folder), withDestinationURL: home.path("moved"))
        #expect(throws: Error.self) { try again.remove(selected: Set(again.entries.map(\.id))) }
        #expect(home.exists(first))
        #expect(home.exists("moved/a"))
    }
}
