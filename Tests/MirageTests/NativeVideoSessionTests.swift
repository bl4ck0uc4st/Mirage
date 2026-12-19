import AVFoundation
import Foundation
import Testing
@testable import Mirage

@MainActor
struct NativeVideoSessionTests {
    private let audible = PlaybackOptions(scaling: .fit, speed: 1, volume: 0.4)
    private let silent = PlaybackOptions(scaling: .fill, speed: 1, volume: 0)

    private func layer(of renderer: RendererView) throws -> AVPlayerLayer {
        try #require(renderer.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
    }

    @Test func onlyMatchingDesktopCopiesShareAPlayer() throws {
        let pool = DesktopVideoSessions()
        let id = UUID()
        let source = MediaSource.video(URL(fileURLWithPath: "/test/movie.mov"))
        let other = MediaSource.video(URL(fileURLWithPath: "/test/replacement.mov"))
        let first = pool.makeRenderer(for: source, id: id, options: audible)
        let second = pool.makeRenderer(for: source, id: id, options: silent)
        let independent = [
            pool.makeRenderer(for: source, id: UUID(), options: audible),
            pool.makeRenderer(for: other, id: id, options: audible),
            DesktopVideoSessions().makeRenderer(for: source, id: id, options: audible),
            RendererView.make(for: source, options: audible)
        ]
        defer { for view in independent { view.tearDown() } }
        let a = try layer(of: first)
        let b = try layer(of: second)
        let player = try #require(a.player)
        #expect(a !== b)
        #expect(b.player === player)
        #expect(a.videoGravity == .resizeAspect)
        #expect(b.videoGravity == .resizeAspectFill)
        for view in independent {
            let isolated = try layer(of: view)
            #expect(isolated.player !== player)
        }

        first.setPlaying(true)
        second.setPlaying(true)
        #expect(!player.isMuted && player.volume == 0.4)
        first.setPlaying(false)
        #expect(player.isMuted)
        second.apply(audible)
        #expect(!player.isMuted && player.volume == 0.4)
        first.tearDown()
        #expect(a.player == nil && b.player === player)
        second.tearDown()
        #expect(b.player == nil)
        let replacement = pool.makeRenderer(for: source, id: id, options: silent)
        defer { replacement.tearDown() }
        let fresh = try layer(of: replacement)
        #expect(fresh.player !== player)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIRAGE_MEDIA_FIXTURES"] != nil))
    func sharedNativePlaybackSurvivesPausingAndRemovingOneDisplay() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["MIRAGE_MEDIA_FIXTURES"])
        for (label, width) in [("4k", 3840), ("8k", 7680)] {
            let source = MediaSource.video(URL(fileURLWithPath: folder).appendingPathComponent("probe-\(label)-hevc.mov"))
            let pool = DesktopVideoSessions()
            let id = UUID()
            let first = pool.makeRenderer(for: source, id: id, options: audible)
            let second = pool.makeRenderer(for: source, id: id, options: silent)
            defer { first.tearDown(); second.tearDown() }
            let a = try layer(of: first)
            let b = try layer(of: second)
            let player = try #require(a.player as? AVQueuePlayer)
            #expect(b.player === player)
            first.setPlaying(true)
            second.setPlaying(true)
            for _ in 0..<100 {
                if a.isReadyForDisplay && b.isReadyForDisplay && player.currentTime().seconds > 0 { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            let item = try #require(player.currentItem)
            #expect(a.isReadyForDisplay && b.isReadyForDisplay)
            #expect(item.presentationSize == CGSize(width: width, height: width * 9 / 16))
            second.setPlaying(false)
            #expect(player.rate == 1 && player.volume == 0.4)
            first.setPlaying(false)
            #expect(player.rate == 0)
            second.apply(audible)
            second.setPlaying(true)
            first.tearDown()
            #expect(a.player == nil && b.player === player)
            #expect(player.rate == 1 && !player.isMuted)
            let start = player.currentTime().seconds
            try await Task.sleep(for: .milliseconds(300))
            #expect(player.currentTime().seconds > start || player.currentItem !== item)
            second.tearDown()
            #expect(player.rate == 0 && player.items().isEmpty)
        }
    }
}
