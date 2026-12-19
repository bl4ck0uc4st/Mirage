import AppKit
import QuartzCore
import Testing
@testable import Mirage

struct SceneLightningTests {
    private func emitter(alpha: Double = 0.7) -> SceneLightning? {
        let object: [String: Any] = [
            "origin": "440 320 0",
            "visible": ["user": "show", "value": true],
            "instanceoverride": [
                "alpha": ["user": "opacity", "value": 1],
                "colorn": ["user": "tint", "value": "1 0 0"],
                "lifetime": ["value": 2],
                "rate": ["value": 0.25],
                "count": ["value": 2]
            ]
        ]
        let properties: [String: Any] = [
            "show": ["value": false], "opacity": ["value": alpha], "tint": ["value": "0.2 0.8 0.3"]
        ]
        let main: [String: Any] = [
            "emitter": [["rate": 2, "distancemax": 100]],
            "initializer": [["name": "lifetimerandom", "min": 0.2, "max": 0.3]]
        ]
        let child: [String: Any] = [
            "emitter": [["rate": 1]],
            "initializer": [["name": "lifetimerandom", "min": 0.4, "max": 0.5]]
        ]
        return SceneLightning(object: object, properties: properties, presets: [main, child])
    }

    @Test func resolvesPropertiesAndPreservesChildTiming() throws {
        let item = try #require(emitter())
        #expect(item.origin == CGPoint(x: 440, y: 320))
        #expect(!item.visible)
        #expect(item.opacity == 0.7)
        #expect(item.color == SIMD3(0.2, 0.8, 0.3))
        #expect(item.bursts.map(\.frequency) == [1.0, 0.5])
        #expect(item.bursts.map(\.lifetime) == [0.4...0.6, 0.8...1.0])
        #expect(emitter(alpha: 0) == nil)
        #expect(SceneLightning(object: ["origin": "nan 0 0"], properties: [:],
                               presets: [["emitter": [["rate": 2]]]]) == nil)
    }

    @MainActor
    @Test func cropsToCanvasAndStopsEveryStrike() throws {
        let view = SceneLightningView(emitters: [try #require(emitter())],
                                      canvas: CGSize(width: 800, height: 600))
        defer { view.setPlaying(false) }
        view.frame = CGRect(x: 0, y: 0, width: 1600, height: 600)
        let stage = try #require(view.layer?.sublayers?.first)
        #expect(stage.masksToBounds)
        #expect(!view.isFlipped)
        view.setPlaying(true)
        view.apply(scaling: .fit, toggles: [])
        #expect(stage.frame == CGRect(x: 400, y: 0, width: 800, height: 600))
        #expect(stage.sublayers?.isEmpty != false)
        let on = ProjectToggle(id: "scene.lightning", label: "Lightning", enabled: true)
        view.apply(scaling: .fill, toggles: [on])
        #expect(stage.frame == CGRect(x: 0, y: -300, width: 1600, height: 1200))
        let strike = try #require(stage.sublayers?.first)
        let fade = try #require(strike.animation(forKey: "discharge") as? CAKeyframeAnimation)
        #expect(fade.keyPath == "opacity")
        #expect((0.4...1.0).contains(fade.duration))
        #expect(strike.sublayers?.allSatisfy { ($0 as? CAShapeLayer)?.path != nil } == true)
        view.apply(scaling: .stretch, toggles: [on])
        #expect(stage.frame == view.bounds)
        #expect(stage.sublayers?.first === strike)
        view.setPlaying(false)
        #expect(stage.sublayers?.isEmpty != false)
        #expect(strike.animationKeys()?.isEmpty != false)
        view.setPlaying(true)
        #expect(stage.sublayers?.count == 1)
        view.apply(scaling: .stretch, toggles: [])
        #expect(stage.sublayers?.isEmpty != false)
    }
}
