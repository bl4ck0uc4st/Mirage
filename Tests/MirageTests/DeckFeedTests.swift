import Foundation
import Testing
@testable import Mirage

struct DeckFeedTests {
    @Test func onlyExactFeedsCanUseTheReader() throws {
        for feed in DeckFeed.allCases {
            #expect(DeckFeed(rawValue: feed.rawValue) == feed)
            #expect(DeckFeed(rawValue: feed.rawValue + "?extra=1") == nil)
        }
        #expect(DeckFeed(rawValue: "file:///tmp/feed.xml") == nil)
        let xml = "<rss version=\"2.0\"><channel/></rss>"
        #expect(try DeckFeed.technology.read(Data(xml.utf8), now: Date()) == xml)
        #expect(throws: URLError.self) {
            try DeckFeed.guardian.read(Data("<html>Try again</html>".utf8), now: Date())
        }
        #expect(throws: URLError.self) {
            try DeckFeed.economist.read(Data(count: DeckFeed.economist.limit + 1), now: Date())
        }
    }

    private struct Fires: Decodable {
        let total: Int
        let pts: [[Double]]
    }

    @Test func mapKeepsRecentConfidentDetectionsAndLimitsTheDrawList() throws {
        let now = try Date("2026-12-19T12:00:00Z", strategy: .iso8601)
        var lines = [
            "latitude,longitude,frp,confidence,acq_date,acq_time",
            "33,-45,5000,h,2026-12-18,1159",
            "33,-45,5000,h,2026-12-19,1201",
            "33,-45,5000,l,2026-12-19,0900",
            "33,-45,5000,29,2026-12-19,0900",
            "91,-45,5000,h,2026-12-19,0900",
            "33,-45,5000,h,2026-12-19,1062",
            "33,-45,4000,h,2026-12-19,5"
        ]
        for i in 1...1500 { lines.append("10,20,\(i),n,2026-12-19,1100") }
        let csv = Data(lines.joined(separator: "\r\n").utf8)
        let payload = try DeckFeed.nasa.read(csv, now: now)
        let result = try JSONDecoder().decode(Fires.self, from: Data(payload.utf8))
        #expect(result.total == 1501)
        #expect(result.pts.count == 1500)
        #expect(result.pts.first == [-45, 33, 4000])
        #expect(result.pts.last == [20, 10, 2])
        #expect(throws: URLError.self) {
            try DeckFeed.nasa.read(csv, now: now.addingTimeInterval(86400 * 2))
        }
    }
}
