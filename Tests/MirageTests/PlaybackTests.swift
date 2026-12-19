import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import Mirage

struct PlaybackTests {
    @MainActor
    @Test func backgroundPlayerReadsSavedAssignmentsAndPauseWithoutWindow() {
        let paths = LibraryPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        paths.createDirectories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var state = EngineState()
        state.assignments.set(UUID(), displayKey: nil)
        state.assignments.set(UUID(), displayKey: "external")
        state.userPaused = true
        state.save(paths: paths)
        let player = WallpaperPlayer(library: LibraryStore(paths: paths, readOnly: true))
        #expect(player.assignments == state.assignments)
        #expect(player.userPaused)
        let cleared = EngineState()
        cleared.save(paths: paths)
        #expect(EngineState.load(paths: paths) == cleared)
    }

    @Test func onlyOneVisibleDisplayPlaysEachSoundtrack() {
        var assignments = DisplayAssignments(allDisplays: UUID())
        assignments.set(UUID(), displayKey: "other")
        var inputs = PolicyInputs()
        func owners(_ covered: Set<String>) -> Set<String> {
            PlaybackPolicy.audioOwners(inputs, screenOrder: ["main", "mirror", "other"],
                                       assignments: assignments, covered: covered)
        }
        #expect(owners([]) == ["main", "other"])
        #expect(owners(["main"]) == ["mirror", "other"])
        #expect(owners(["main", "mirror"]) == ["other"])
        inputs.pauseWhenCovered = false
        #expect(owners(["main"]) == ["main", "other"])
        inputs.userPaused = true
        #expect(owners([]).isEmpty)
        inputs.userPaused = false
        inputs.systemIdle = true
        #expect(owners([]).isEmpty)
    }

    @Test func coverageAndPausePolicy() {
        let frame = CGRect(x: -1440, y: 22, width: 1440, height: 900)
        let halves = frame.divided(atDistance: 720, from: .minXEdge)
        #expect(Coverage.fraction(of: frame, coveredBy: [frame]) == 1)
        #expect(Coverage.fraction(of: frame, coveredBy: [halves.slice, halves.remainder]) == 1)
        #expect(Coverage.fraction(of: frame, coveredBy: [halves.slice, halves.slice]) == 0.5)
        #expect(Coverage.fraction(of: frame, coveredBy: []) == 0)

        var inputs = PolicyInputs()
        #expect(PlaybackPolicy.shouldPlay(inputs, covered: false))
        #expect(!PlaybackPolicy.shouldPlay(inputs, covered: true))
        inputs.lowPowerMode = true
        #expect(PlaybackPolicy.globalPauseReason(inputs) == .lowPower)
        inputs.systemIdle = true
        #expect(PlaybackPolicy.globalPauseReason(inputs) == .systemIdle)
        inputs.userPaused = true
        #expect(PlaybackPolicy.globalPauseReason(inputs) == .user)
    }

    /// Optional hardware integration check. Supply two one-second silent landscape HEVC
    /// clips named probe-4k-hevc.mov and probe-8k-hevc.mov in MIRAGE_MEDIA_FIXTURES.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIRAGE_MEDIA_FIXTURES"] != nil))
    func preservesNativeVideoAndFullResolutionStills() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["MIRAGE_MEDIA_FIXTURES"])
        let files = FileManager.default
        let paths = LibraryPaths(root: files.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        paths.createDirectories()
        defer { try? files.removeItem(at: paths.root) }
        for (label, width) in [("4k", 3840), ("8k", 7680)] {
            let source = URL(fileURLWithPath: folder).appendingPathComponent("probe-\(label)-hevc.mov")
            let imported = await Importer.run([source], paths: paths, existing: [], sourceURL: nil) { _, _ in }
            #expect(imported.failures.isEmpty)
            let wallpaper = try #require(imported.added.first)
            let name = try #require(wallpaper.storedName)
            let copy = paths.media.appendingPathComponent(name)
            #expect(files.contentsEqual(atPath: source.path, andPath: copy.path))
            #expect(wallpaper.kind == .video)
            #expect(wallpaper.pixelWidth == width)
            #expect(wallpaper.pixelHeight == width * 9 / 16)
            #expect(wallpaper.hasAudio == false)
            let still = await StillMaker.still(for: wallpaper.id, source: .video(copy), paths: paths)
            let stillURL = try #require(still)
            #expect(try imageWidth(at: stillURL) == width)
            #expect(try imageWidth(at: paths.thumbnail(for: wallpaper.id)) == 960)
            try await exerciseRenderer(url: copy, width: width)
            if width == 3840 { try await checkEmbeddedAudio(video: source, paths: paths) }
        }
    }

    /// Mux one second of silence into the existing video, leaving its pixels untouched.
    private func checkEmbeddedAudio(video: URL, paths: LibraryPaths) async throws {
        let audio = paths.root.appendingPathComponent("silence.wav")
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
            buffer.frameLength = buffer.frameCapacity
            let samples = try #require(buffer.floatChannelData)
            samples[0].update(repeating: 0, count: Int(buffer.frameLength))
            let file = try AVAudioFile(forWriting: audio, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            try file.write(from: buffer)
        }
        let mix = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        let sources = [(AVURLAsset(url: video), AVMediaType.video), (AVURLAsset(url: audio), .audio)]
        for (asset, type) in sources {
            let tracks = try await asset.loadTracks(withMediaType: type)
            let track = try #require(tracks.first)
            let destination = mix.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            try #require(destination).insertTimeRange(range, of: track, at: .zero)
        }
        let movie = paths.root.appendingPathComponent("with-audio.mov")
        let export = try #require(AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough))
        export.outputURL = movie
        export.outputFileType = .mov
        await export.export()
        withExtendedLifetime(sources) {}
        if let error = export.error { throw error }
        let imported = await Importer.run([movie], paths: paths, existing: [], sourceURL: nil) { _, _ in }
        #expect(imported.added.first?.hasAudio == true)
    }

    private func imageWidth(at url: URL) throws -> Int {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        return try #require(properties[kCGImagePropertyPixelWidth as String] as? Int)
    }

    @MainActor
    private func exerciseRenderer(url: URL, width: Int) async throws {
        let options = PlaybackOptions(scaling: .fit, speed: 1, volume: 0)
        let view = VideoRendererView(url: url, options: options)
        view.frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        view.layoutSubtreeIfNeeded()
        let layer = try #require(view.layer?.sublayers?.first { $0 is AVPlayerLayer } as? AVPlayerLayer)
        let player = try #require(layer.player as? AVQueuePlayer)
        defer {
            view.tearDown()
            #expect(layer.player == nil)
            #expect(player.items().isEmpty)
        }
        view.setPlaying(true)
        for _ in 0..<100 {
            if player.timeControlStatus == .playing, player.currentTime().seconds > 0 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let first = try #require(player.currentItem)
        #expect(player.timeControlStatus == .playing)
        #expect(player.isMuted)
        #expect((first.asset as? AVURLAsset)?.url == url)
        let start = player.currentTime().seconds
        try await Task.sleep(nanoseconds: 350_000_000)
        let elapsed = player.currentTime().seconds - start
        let size = first.presentationSize
        print("Video \(width) · AVPlayerLayer ready \(layer.isReadyForDisplay), presentation \(size), playhead advanced \(elapsed)s")
        #expect(layer.isReadyForDisplay)
        #expect(size.width == CGFloat(width))
        #expect(size.height == CGFloat(width * 9 / 16))
        #expect(elapsed > 0 || player.currentItem !== first)
        for _ in 0..<50 {
            if player.currentItem !== first { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(player.currentItem != nil)
        #expect(player.currentItem !== first)
        view.setPlaying(false)
        #expect(player.rate == 0)
        view.apply(PlaybackOptions(scaling: .fit, speed: 1, volume: 0.4))
        #expect(!player.isMuted)
        #expect(player.volume == 0.4)
        #expect(player.rate == 0)
    }
}
