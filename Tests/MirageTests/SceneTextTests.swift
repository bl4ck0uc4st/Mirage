import AppKit
import Foundation
import Testing
@testable import Mirage

struct SceneTextTests {
    private let properties: [String: Any] = [
        "clock24h": ["value": true], "clockseconds": ["value": true], "clocksize": ["value": 1.5],
        "clockpositionx": ["value": 345.0], "clockpositiony": ["value": 902.0],
        "dateformat": ["value": "W, dd.MM.yyyy"]
    ]
    private let clockObject: [String: Any] = [
        "origin": ["value": "120 150 0"], "pointsize": 32, "padding": 32, "size": "184 138",
        "scale": ["user": "clocksize", "value": "1 1 1"],
        "text": ["value": "12:34", "scriptproperties": [
            "use24hFormat": ["user": "clock24h", "value": false],
            "showSeconds": ["user": "clockseconds", "value": false],
            "delimiter": ":"
        ]]
    ]
    private let dateObject: [String: Any] = [
        "origin": "345 819 0", "pointsize": 32, "padding": 32, "size": "711 142", "scale": "0.3 0.3 0.3",
        "text": ["value": "Placeholder", "scriptproperties": [
            "format": ["user": "dateformat", "value": "yyyy/MM/dd hh:mm:ss"], "week": "long", "language": "en-US"
        ]]
    ]

    private func option(_ id: String, _ enabled: Bool) -> ProjectToggle {
        ProjectToggle(id: "scene." + id, label: id, enabled: enabled)
    }

    @Test func sceneClockHonorsPropertiesAndLiveOverrides() throws {
        let clock = try #require(SceneTextLayer(object: clockObject, properties: properties, fontData: nil))
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-19T14:03:02Z"))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        #expect(clock.kind == .clock)
        #expect(clock.origin == CGPoint(x: 345, y: 902))
        #expect(clock.lineHeight == 111)
        #expect(clock.string(at: now, toggles: [], timeZone: utc) == "14:03:02")
        let switches = [option("24h", false), option("seconds", false)]
        #expect(clock.string(at: now, toggles: switches, timeZone: utc) == "02:03")
        #expect(clock.string(at: Date(timeIntervalSince1970: 0), toggles: switches, timeZone: utc) == "12:00")
        #expect(clock.nextUpdate(after: now, toggles: []) == now.addingTimeInterval(1))
        #expect(clock.nextUpdate(after: now, toggles: switches) == now.addingTimeInterval(58))
        #expect(clock.nextUpdate(after: now, toggles: [option("clock", false)]) == nil)
        #expect(clock.isVisible([option("date", false)]))
    }

    @Test func sceneDateUsesWeekdayAndSleepsUntilTomorrow() throws {
        let date = try #require(SceneTextLayer(object: dateObject, properties: properties, fontData: nil))
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-19T23:30:00Z"))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let nextZone = try #require(TimeZone(secondsFromGMT: 3600))
        #expect(date.kind == .date)
        #expect(date.string(at: now, toggles: [], timeZone: utc) == "Saturday, 19.12.2026")
        #expect(date.string(at: now, toggles: [], timeZone: nextZone) == "Sunday, 20.12.2026")
        #expect(date.nextUpdate(after: now, toggles: []) == Calendar.current.dateInterval(of: .day, for: now)?.end)
        #expect(!date.isVisible([option("date", false)]))
    }

    @Test func staticLayersIgnoreScriptsAndRejectInvalidPlacement() throws {
        let object: [String: Any] = ["text": ["value": "Hello", "script": "throw new Error()"], "origin": "10 20 0"]
        let label = try #require(SceneTextLayer(object: object, properties: [:], fontData: Data()))
        #expect(label.kind == .literal)
        #expect(label.fontData == nil)
        #expect(label.string(at: Date(), toggles: []) == "Hello")
        #expect(label.nextUpdate(after: Date(), toggles: []) == nil)
        #expect(SceneTextLayer(object: ["text": "A", "origin": "NaN 0"], properties: [:], fontData: nil) == nil)
    }

    @MainActor
    @Test func fillKeepsTheClockAndDateTogetherBelowTheTopEdge() throws {
        let clock = try #require(SceneTextLayer(object: clockObject, properties: properties, fontData: nil))
        let date = try #require(SceneTextLayer(object: dateObject, properties: properties, fontData: nil))
        let view = SceneTextView(layers: [clock, date], canvas: CGSize(width: 1920, height: 1080))
        for (width, height) in [(1800, 1169), (3440, 1440), (5120, 1440), (280, 155)] {
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            view.layout()
            let upper = view.subviews[0].frame, lower = view.subviews[1].frame
            #expect(view.bounds.contains(upper) && view.bounds.contains(lower))
            #expect(upper.minY > lower.maxY)
            #expect(abs(upper.midX - lower.midX) < 1)
            if width >= 3440 { #expect(upper.maxY <= view.bounds.maxY - 40) }
        }
        view.apply(scaling: .fit, toggles: [option("date", false)])
        #expect(view.subviews[1].isHidden)
        #expect(!view.subviews[0].isHidden)
    }
}
