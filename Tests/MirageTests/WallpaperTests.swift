import Foundation
import Testing
@testable import Mirage

@Test func reportsUltraHDInEitherOrientation() {
    var wallpaper = Wallpaper(id: UUID(), name: "Test", kind: .video, dateAdded: Date())
    wallpaper.pixelWidth = 7680
    wallpaper.pixelHeight = 4320
    #expect(wallpaper.qualityBadge == "8K")
    wallpaper.pixelWidth = 2160
    wallpaper.pixelHeight = 3840
    #expect(wallpaper.qualityBadge == "4K")
}
