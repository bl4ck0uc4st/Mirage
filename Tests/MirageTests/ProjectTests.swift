import AppKit
import AVFoundation
import Foundation
import Testing
import WebKit
@testable import Mirage

struct ProjectTests {
    private let files = FileManager.default
    private let manifest = #"""
    {"title":"Moonlight","type":"web","file":"pages\\index.html","general":{"properties":{
        "show_clock":{"type":"bool","value":true},
        "enableDate":{"type":"bool","value":true},
        "music":{"type":"bool","value":false},
        "color":{"type":"color","value":"0.1 0.2 0.3"},
        "subtitle":{"type":"text","value":"Don't change \"the time\"."}
    }}}
    """#
    private let page = #"""
    <!DOCTYPE html><audio id="music"></audio><div id="clock"></div><script>
    document.getElementById('music').volume = 0.8;
    window.wallpaperRegisterAudioListener(() => {});
    window.wallpaperPropertyListener = {
      applyGeneralProperties(p) { window.fps = p.fps; },
      applyUserProperties(p) {
        if (p.show_clock) {
          document.getElementById('clock').textContent = p.show_clock.value ? '12:34' : 'Off';
        }
        if (p.subtitle) window.subtitle = p.subtitle.value;
        if (p.enableDate) window.dateVisible = p.enableDate.value;
      },
      setPaused(p) { window.pagePaused = p; }
    };
    </script>
    """#

    private func fixture() throws -> (URL, URL, LibraryPaths) {
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("123456789")
        try files.createDirectory(at: folder.appendingPathComponent("pages"), withIntermediateDirectories: true)
        try manifest.write(to: folder.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
        try page.write(to: folder.appendingPathComponent("pages/index.html"), atomically: true, encoding: .utf8)
        let paths = LibraryPaths(root: root.appendingPathComponent("library"))
        paths.createDirectories()
        return (root, folder, paths)
    }

    @Test func importsNestedWebProjectOnceAndKeepsProperties() async throws {
        let (root, folder, paths) = try fixture()
        defer { try? files.removeItem(at: root) }
        let outcome = await Importer.run([folder, folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        let item = try #require(outcome.added.first)
        #expect(outcome.added.count == 1)
        #expect(outcome.duplicates == 1)
        #expect(item.workshopID == "123456789")
        #expect(item.importSignature == "workshop:123456789")
        #expect(item.sourceHost == "steamcommunity.com")
        #expect(item.entryFile == "pages/index.html")
        #expect(item.volume == 0.25)
        #expect(item.clock.face == .off)
        #expect(WebProjectBridge.overrides(item.projectToggles) == ["show_clock": true, "enableDate": true, "music": false])
        let stored = try #require(item.storedName)
        let url = paths.media.appendingPathComponent(stored)
        #expect(files.fileExists(atPath: url.appendingPathComponent("pages/index.html").path))
        let json = await WebProjectBridge.properties(at: url)
        #expect(json?.contains("0.1 0.2 0.3") == true)
    }

    @Test func preventsManifestTraversalAndSymlinkEscapes() async throws {
        let (root, folder, paths) = try fixture()
        defer { try? files.removeItem(at: root) }
        for name in ["../secret", "/tmp/media", "folder/../../secret", "C:/Windows", "./entry", "missing.html"] {
            #expect(throws: (any Error).self) { try WallpaperProject.file(in: folder, named: name) }
        }
        try files.createSymbolicLink(at: folder.appendingPathComponent("pages/assets"), withDestinationURL: root)
        let outcome = await Importer.run([folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        #expect(outcome.added.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(try files.contentsOfDirectory(atPath: paths.media.path).isEmpty)
    }

    @Test func sceneRejectsPreviewAndOnlyUsesStandaloneMedia() async throws {
        let (root, folder, paths) = try fixture()
        defer { try? files.removeItem(at: root) }
        let scene = manifest.replacingOccurrences(of: "\"type\":\"web\"", with: "\"type\":\"scene\",\"preview\":\"cover.jpg\"")
        try scene.write(to: folder.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
        try Data().write(to: folder.appendingPathComponent("cover.jpg"))
        try Data().write(to: folder.appendingPathComponent("preview.mp4"))
        let result = await Importer.run([folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        #expect(result.added.isEmpty)
        #expect(result.failures.first?.reason.contains("scene") == true)
        let png = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon-1024.png")
        try files.copyItem(at: png, to: folder.appendingPathComponent("background.png"))
        let outcome = await Importer.run([folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        let wallpaper = try #require(outcome.added.first)
        #expect(wallpaper.isSceneMedia)
        #expect(wallpaper.kind == .image)
        #expect(wallpaper.clock.face == .timeAndDate)
        #expect(wallpaper.pixelWidth == 1024)
    }

    @Test func legacyLibraryLoadsAndNewOptionsRoundTrip() throws {
        let data = Data(#"{"id":"A159D4A1-F7C8-408B-83E4-31652F768B54","name":"Dawn","kind":"video"}"#.utf8)
        var item = try JSONDecoder().decode(Wallpaper.self, from: data)
        #expect(item.clock.face == .off)
        #expect(item.projectToggles.isEmpty)
        #expect(item.volume == 0)
        item.clock = ClockSettings(face: .timeAndDate, position: .bottomLeft, use24Hour: true)
        item.projectToggles = [ProjectToggle(id: "clock", label: "Clock", enabled: false)]
        let saved = try JSONEncoder().encode(item)
        #expect(try JSONDecoder().decode(Wallpaper.self, from: saved) == item)
    }

    @Test func attachesOneUnambiguousLocalSoundtrack() async throws {
        let (root, folder, paths) = try fixture()
        defer { try? files.removeItem(at: root) }
        let scene = #"{"type":"scene","title":"Sky"}"#
        try scene.write(to: folder.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
        let image = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon-1024.png")
        try files.copyItem(at: image, to: folder.appendingPathComponent("sky.png"))
        let audio = folder.appendingPathComponent("music.wav")
        do {
            let sound = try AVAudioFile(forWriting: audio, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: 22_050))
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData?[0].update(repeating: 0, count: Int(buffer.frameLength))
            try sound.write(from: buffer)
        }
        let output = await Importer.run([folder], paths: paths, existing: [], sourceURL: nil) { _,_ in }
        let wallpaper = try #require(output.added.first)
        let audioName = try #require(wallpaper.soundtrackName)
        let copy = paths.media.appendingPathComponent(audioName)
        #expect(files.contentsEqual(atPath: audio.path, andPath: copy.path))
        #expect(wallpaper.volume == 0.25)
        let player = try AVAudioPlayer(contentsOf: copy)
        #expect(player.duration > 0)
        try files.copyItem(at: audio, to: folder.appendingPathComponent("effect.wav"))
        let project = try WallpaperProject(folder: folder)
        #expect(project.standaloneFile(extensions: ["wav"], subfolders: []) == nil)
    }

    @MainActor @Test func clockIsOnlyCreatedWhenEnabled() {
        let view = RendererView(frame: NSRect(x: 0, y: 0, width: 1800, height: 1100))
        var settings = PlaybackOptions(scaling: .fit, speed: 1, volume: 0)
        view.apply(settings)
        #expect(view.subviews.isEmpty)
        settings.clock = .init(face: .timeAndDate, position: .topCenter, use24Hour: true)
        view.apply(settings)
        view.setPlaying(true)
        view.layoutSubtreeIfNeeded()
        let labels = view.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }
        #expect(labels.count == 2)
        #expect(labels.first?.stringValue.count == 5)
        #expect(labels.last?.stringValue.isEmpty == false)
        #expect(labels.allSatisfy { view.bounds.contains($0.frame) })
        settings.clock.face = .off
        view.apply(settings)
        #expect(view.subviews.isEmpty)
        view.tearDown()
    }

    @MainActor @Test func bundledClockRespondsToProjectPreferences() async throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Blue Hour")
        let project = try WallpaperProject(folder: root)
        var options = PlaybackOptions(scaling: .fill, speed: 1, volume: 0, projectToggles: project.toggles)
        let view = WebRendererView(mode: .page(page: root.appendingPathComponent("index.html"), readAccess: root),
                                   options: options)
        defer { view.tearDown() }
        view.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        view.setPlaying(true)
        let web = view.webView
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!window.wallpaperPropertyListener") as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let initial = try await web.evaluateJavaScript("!!(clock.textContent && date.textContent && !audio)") as? Bool
        #expect(initial == true)
        let music = try #require(options.projectToggles.firstIndex { $0.id == "music" })
        let date = try #require(options.projectToggles.firstIndex { $0.id == "showdate" })
        options.projectToggles[music].enabled = true
        options.projectToggles[date].enabled = false
        view.apply(options)
        let configured = try await web.evaluateJavaScript("!!(date.hidden && audio && nextChord)") as? Bool
        #expect(configured == true)
        view.setPlaying(false)
        let paused = try await web.evaluateJavaScript("paused && !audio") as? Bool
        #expect(paused == true)
    }

    @MainActor @Test func onlyStalledLocalWebMLoopsRestart() async throws {
        _ = NSApplication.shared
        let (root, folder, _) = try fixture()
        defer { try? files.removeItem(at: root) }
        let view = WebRendererView(mode: .page(page: folder.appendingPathComponent("pages/index.html"),
                                               readAccess: folder),
                                   options: PlaybackOptions(scaling: .fill, speed: 1, volume: 0))
        defer { view.tearDown() }
        view.setPlaying(true)
        let web = view.webView
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!window.wallpaperPropertyListener") as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }

        // Reproduce WebKit's end-of-loop state without bundling a Workshop video.
        let script = #"""
          function fixture(src = 'file:///Background.webm', loop = true) {
            const v = document.body.appendChild(document.createElement('video'));
            v.loop = loop;
            Object.defineProperties(v, {
              currentSrc: { value: src }, duration: { value: 30.166 },
              currentTime: { value: 30.166, writable: true },
              paused: { value: false, writable: true }
            });
            v.dispatchEvent(new Event('timeupdate'));
            return v;
          }
          const stalled = fixture(), native = fixture(), paused = fixture();
          const once = fixture(undefined, false), remote = fixture('https://example.org/a.webm');
          const mp4 = fixture('file:///a.mp4'), removed = fixture();
          native.currentTime = 0.08;
          paused.paused = true;
          removed.remove();
          await new Promise(resolve => setTimeout(resolve, 300));
          return [stalled, native, paused, once, remote, mp4, removed].map(v => v.currentTime);
        """#
        let result: [Double]? = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient) { result in
                continuation.resume(with: result.map { $0 as? [Double] })
            }
        }
        let times = try #require(result)
        #expect(times == [0, 0.08, 30.166, 30.166, 30.166, 30.166, 30.166])
    }

    @MainActor @Test func webKitSendsDefaultsUpdatesPauseAndMasterVolume() async throws {
        let (root, folder, _) = try fixture()
        defer { try? files.removeItem(at: root) }
        _ = NSApplication.shared
        let project = try WallpaperProject(folder: folder)
        var options = PlaybackOptions(scaling: .fill, speed: 1, volume: 0.25, projectToggles: project.toggles)
        let view = WebRendererView(mode: .page(page: folder.appendingPathComponent("pages/index.html"),
                                               readAccess: folder), options: options)
        defer { view.tearDown() }
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 360)
        view.setPlaying(true)
        let web = view.webView
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("window.dateVisible") as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let text = "document.getElementById('clock').textContent"
        let audio = "document.getElementById('music').volume"
        let clock = try await web.evaluateJavaScript(text) as? String
        let subtitle = try await web.evaluateJavaScript("window.subtitle") as? String
        #expect(clock == "12:34")
        #expect(subtitle == "Don't change \"the time\".")
        // Query the media element from an isolated world to see its effective native volume.
        func effectiveVolume() async throws -> Double? {
            try await withCheckedThrowingContinuation { continuation in
                web.evaluateJavaScript(audio, in: nil, in: .defaultClient) { result in
                    continuation.resume(with: result.map { $0 as? Double })
                }
            }
        }
        let nativeLevel = try await effectiveVolume()
        #expect(abs((nativeLevel ?? -1) - 0.2) < 0.001)
        options.projectToggles = [.init(id: "show_clock", label: "Clock", enabled: false)]
        options.volume = 0
        view.apply(options)
        let hidden = try await web.evaluateJavaScript(text) as? String
        let muted = try await effectiveVolume()
        #expect(hidden == "Off")
        #expect(muted == 0)
        view.setPlaying(false)
        let paused = try await web.evaluateJavaScript("window.pagePaused") as? Bool
        #expect(paused == true)
        view.setPlaying(true)
        let resumed = try await web.evaluateJavaScript("window.pagePaused") as? Bool
        #expect(resumed == false)
    }
}
