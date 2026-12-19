import AppKit
import Testing
@testable import Mirage

struct CoveredDuplicateTests {
    @Test func requiresAnotherPlayingDisplayOfTheSameWallpaper() {
        let id = UUID()
        let displays = ["main": id, "mirror": id, "other": UUID()]
        func duplicates(_ covered: Set<String>) -> Set<String> {
            PlaybackPolicy.coveredDuplicates(PolicyInputs(), displays: displays, covered: covered)
        }
        #expect(duplicates([]).isEmpty)
        #expect(duplicates(["other"]).isEmpty)
        #expect(duplicates(["main", "mirror"]).isEmpty)
        #expect(duplicates(["other", "main", "disconnected"]) == ["main"])
        #expect(duplicates(["mirror"]) == ["mirror"])
    }

    @Test func globalPausesAndDisabledCoverageNeverRetirePages() {
        let id = UUID()
        var inputs = PolicyInputs()
        func duplicates() -> Set<String> {
            PlaybackPolicy.coveredDuplicates(inputs, displays: ["main": id, "mirror": id],
                                             covered: ["mirror"])
        }
        inputs.userPaused = true
        #expect(duplicates().isEmpty)
        inputs.userPaused = false
        inputs.systemIdle = true
        #expect(duplicates().isEmpty)
        inputs.systemIdle = false
        inputs.pauseWhenCovered = false
        #expect(duplicates().isEmpty)
        inputs.pauseWhenCovered = true
        #expect(duplicates() == ["mirror"])
    }

    @MainActor
    @Test func reusesOriginalPauseImageAndPreservesNativeClock() throws {
        let frame = NSRect(x: 0, y: 0, width: 1800, height: 1169)
        let original = NSImage(size: frame.size)
        var options = PlaybackOptions(scaling: .fill, speed: 1, volume: 0)
        options.clock.face = .timeAndDate
        let still = FrozenPageView(image: original, frame: frame, options: options)
        let image = try #require(still.subviews.compactMap { $0 as? NSImageView }.first)
        #expect(image.image === original)
        #expect(image.frame == still.bounds)
        #expect(still.subviews.last is ClockOverlay)
        still.frame.size = NSSize(width: 3440, height: 1440)
        #expect(image.frame == still.bounds)
        still.tearDown()
        #expect(!still.subviews.contains { $0 is ClockOverlay })
    }
}
