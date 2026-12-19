import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Mirage

struct SceneArchiveTests {
    private func words(_ values: Int...) -> Data {
        values.map { UInt32($0).littleEndian }.withUnsafeBytes { Data($0) }
    }

    private func string(_ value: String) -> Data {
        words(value.utf8.count) + Data(value.utf8)
    }

    private func package(_ entries: [(String, Data)]) -> Data {
        var header = string("PKGV0016") + words(entries.count)
        var payload = Data()
        for (name, bytes) in entries {
            header += string(name) + words(payload.count, bytes.count)
            payload += bytes
        }
        return header + payload
    }

    private func texture(_ bytes: Data, format: Int = 9, encoding: Int = 0xffff_ffff,
                         width: Int = 2, decoded: Int? = nil, levels: Int = 1) -> Data {
        var tex = Data("TEXV0005\0TEXI0001\0".utf8)
        tex += words(format, 2, width, 2, width, 2, 0)
        tex += Data("TEXB0003\0".utf8)
        tex += words(1, encoding, levels)
        tex += words(width, 2, decoded == nil ? 0 : 1, decoded ?? 0, bytes.count)
        return tex + bytes
    }

    private func image(_ texture: Data) throws -> CGImage {
        let name = "materials/test.tex"
        return try SceneArchive(data: package([(name, texture)])).image(named: name)
    }

    @Test func offsetsAreRelativeToDirectoryEndAndNamesAreExact() throws {
        let bytes = package([("other", Data([4, 5])), ("scene.json", Data(#"{"version":42}"#.utf8))])
        let archive = try SceneArchive(data: (Data([0]) + bytes).dropFirst())
        #expect(try archive.json(named: "scene.json")["version"] as? Int == 42)
        #expect(try archive.data(named: "other") == Data([4, 5]))
        #expect(throws: Error.self) { try archive.data(named: "Scene.json") }
        #expect(throws: Error.self) { try archive.json(named: "other") }
    }

    @Test func rejectsDirectoryCorruptionAndAmbiguousPaths() {
        let byte = Data([0])
        for name in ["", ".", "..", "../scene.json", "a/../b", "/a", "a//b", "a\\b", "x:y", "a\0b"] {
            #expect(throws: Error.self) { try SceneArchive(data: package([(name, byte)])) }
        }
        let valid = package([("a", byte)])
        let header = string("PKGV0016")
        let overlapping = header + words(2) + string("a") + words(0, 2) + string("b") + words(1, 1)
        for bytes in [valid.dropLast(), header + words(0xffff_ffff), string("PKGV0001") + words(1),
                      header + words(1) + string("a") + words(0xffff_ffff, 2),
                      package([("a", byte), ("a", byte)]), overlapping + Data([0, 1])] {
            #expect(throws: Error.self) { try SceneArchive(data: bytes) }
        }
    }

    @Test func readsOnlyLocalFilesAndDetectsShortReads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try package([("a", Data([42]))]).write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try SceneArchive(url: url)
        #expect(try archive.data(named: "a") == Data([42]))
        let writer = try FileHandle(forWritingTo: url)
        try writer.truncate(atOffset: 0)
        try writer.close()
        #expect(throws: Error.self) { try archive.data(named: "a") }
        #expect(throws: Error.self) { try SceneArchive(url: URL(string: "https://example.org/a")!) }
    }

    @Test func readsFullResolutionRawPixelsAndLZ4MaskInRowOrder() throws {
        // One LZ4 literal run, followed by an independent 1x1 mip.
        let pixels = Data([0, 64, 128, 255])
        let main = texture(Data([0x40]) + pixels, decoded: 4, levels: 2)
        let mask = try image(main + words(1, 1, 0, 0, 1) + Data([100]))
        #expect(mask.width == 2 && mask.height == 2)
        #expect(mask.bitsPerPixel == 8 && mask.colorSpace?.model == .monochrome)
        let gray = try #require(mask.dataProvider?.data)
        #expect(gray as Data == pixels)
        let rgba = try image(texture(Data(0..<16), format: 0))
        #expect(rgba.bitsPerPixel == 32 && rgba.alphaInfo == .last)
        let colors = try #require(rgba.dataProvider?.data)
        #expect(colors as Data == Data(0..<16))
    }

    @Test func decodesEmbeddedImagesAndChecksTheirActualFormatAndSize() throws {
        let source = try image(texture(Data([10, 70, 160, 245])))
        for (type, code) in [(UTType.jpeg, 2), (.png, 13)] {
            let data = NSMutableData()
            let dest = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, source, nil)
            try #require(CGImageDestinationFinalize(dest))
            let decoded = try image(texture(data as Data, format: 0, encoding: code))
            #expect(decoded.width == 2 && decoded.height == 2)
            let otherFormat = code == 2 ? 13 : 2
            #expect(throws: Error.self) { try image(texture(data as Data, encoding: otherFormat)) }
            #expect(throws: Error.self) { try image(texture(data as Data, encoding: code, width: 3)) }
        }
    }

    @Test func rejectsMalformedTexturesBeforeUsingPixels() {
        let data = Data([0, 1, 2, 3])
        for tex in [texture(data).dropLast(), texture(data, format: 55), texture(data, width: 0xffff_ffff),
                    texture(data, levels: 2), texture(data, decoded: 0xffff_ffff),
                    texture(Data([0x30, 1, 2, 3]), decoded: 4),
                    texture(Data([0x50, 1, 2, 3, 4, 5]), decoded: 4)] {
            #expect(throws: Error.self) { try image(tex) }
        }
    }
}

extension SceneArchiveTests {
    @Test func importsBareSceneWithoutInstallingAPackageOrUnpackingScripts() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = LibraryPaths(root: root.appendingPathComponent("library"))
        paths.createDirectories()
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("scene")
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let archive = folder.appendingPathComponent("scene.pkg")
        let data = package([
            ("scene.json", Data(#"{"general":{"orthogonalprojection":{"width":2,"height":2}},"objects":[{"image":"img.json","effects":[{"file":"unknown","passes":[]}]}]}"#.utf8)),
            ("img.json", Data(#"{"material":"mat.json"}"#.utf8)),
            ("mat.json", Data(#"{"passes":[{"textures":["color"]}]}"#.utf8)),
            ("materials/color.tex", texture(Data(0..<16), format: 0)),
            ("untrusted.js", Data("throw 'do not run'".utf8))
        ])
        try data.write(to: archive)
        let outcome = await Importer.run([archive, folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        #expect(outcome.duplicates == 1 && outcome.failures.isEmpty)
        let wall = try #require(outcome.added.first)
        #expect(wall.kind == .scene && wall.pixelWidth == 2 && wall.sceneNotes != nil)
        let stored = paths.media.appendingPathComponent(try #require(wall.storedName))
        #expect(try files.contentsOfDirectory(atPath: stored.path) == ["scene.pkg"])
        #expect(try Data(contentsOf: stored.appendingPathComponent("scene.pkg")) == data)
    }

    @Test func rejectsUnusableScenesAndRemovesIncompleteLibraryCopies() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = LibraryPaths(root: root.appendingPathComponent("library"))
        paths.createDirectories()
        defer { try? files.removeItem(at: root) }
        let archive = root.appendingPathComponent("scene.pkg")
        let other = root.appendingPathComponent("installer.pkg")
        let data = package([("scene.json", Data(#"{"general":{"orthogonalprojection":{"width":8192,"height":8192}},"objects":[{"image":"missing"}]}"#.utf8))])
        try data.write(to: archive)
        try data.write(to: other)
        let outcome = await Importer.run([archive, other], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        #expect(outcome.failures.count == 2 && outcome.added.isEmpty)
        #expect(try files.contentsOfDirectory(atPath: paths.media.path).isEmpty)
        #expect(try files.contentsOfDirectory(atPath: paths.thumbnails.path).isEmpty)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIRAGE_SCENE_FIXTURE"] != nil))
    func workshopSceneRoundTripAndFullResolutionStill() async throws {
        // Optional local Workshop test. No project assets are included in this repo.
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MIRAGE_SCENE_FIXTURE"]))
        let paths = LibraryPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let library = LibraryStore(paths: paths)
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let pkg = folder.appendingPathComponent("scene.pkg")
        let result = await Importer.run([folder, pkg], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        #expect(result.added.count == 1 && result.duplicates == 1 && result.failures.isEmpty)
        let wall = try #require(result.added.first)
        #expect(wall.kind == .scene && wall.workshopID != nil)
        #expect(wall.pixelWidth == 1920 && wall.pixelHeight == 1080)
        #expect(wall.projectToggles.map(\.id) == ["scene.clock", "scene.date", "scene.24h", "scene.seconds",
                                                "scene.motion", "scene.rays", "scene.lightning"])
        library.add([wall])
        let player = LibraryStore(paths: paths, readOnly: true)
        let saved = try #require(player.wallpaper(wall.id))
        #expect(saved.projectToggles == wall.projectToggles)
        let source = player.mediaSource(for: saved)
        guard case .scene(let stored)? = source else {
            Issue.record("Expected a scene media source")
            return
        }
        let doc = try SceneDocument(folder: stored)
        #expect(doc.movement?.mask?.width == 960 && doc.movement?.mask?.height == 540)
        #expect(!doc.partial && doc.light != nil && doc.lightning.count == 1 && doc.text.count == 2)
        let still = await StillMaker.still(for: wall.id, source: source, paths: paths)
        let url = try #require(still)
        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let pixels = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(pixels.width == 1920 && pixels.height == 1080)
        library.remove(wall.id)
        #expect(!FileManager.default.fileExists(atPath: stored.path))
        #expect(FileManager.default.fileExists(atPath: pkg.path))
    }
}
