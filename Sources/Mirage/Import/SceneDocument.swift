import CoreGraphics
import Foundation

/// Only data is read from a scene. The engine supplies fixed native effects.
/// In particular the archive cannot supply executable code, shader source or file URLs.
struct SceneDocument: Sendable {
    struct Movement: Sendable {
        let mask: CGImage?
        let speed, amount, smoothness, phase: Float
        let scale: SIMD2<Float>
        let enabled: Bool
    }

    struct Light: Sendable {
        let center: SIMD2<Float>
        let color: SIMD3<Float>
        let threshold, intensity, length, noise, scale, smoothness, speed: Float
        let enabled: Bool
    }

    let canvas: CGSize
    let artwork: CGImage
    let movement: Movement?
    let light: Light?
    let text: [SceneTextLayer]
    let lightning: [SceneLightning]
    let partial: Bool

    var notes: String? {
        var notices = [String]()
        if light != nil || !lightning.isEmpty {
            notices.append("Mirage recreates " + (light == nil ? "lightning" : lightning.isEmpty ? "light rays" : "light rays and lightning") + " with native effects. Their appearance can vary.")
        }
        if partial { notices.append("Some layers or effects need Wallpaper Engine and are skipped.") }
        return notices.isEmpty ? nil : notices.joined(separator: " ")
    }

    var toggles: [ProjectToggle] {
        var fields = [ProjectToggle]()
        func add(_ key: String, _ title: String, _ value: Bool) {
            fields.append(ProjectToggle(id: "scene." + key, label: title, enabled: value))
        }
        let clock = text.first { $0.kind == .clock }
        if let clock { add("clock", "Clock", clock.visible) }
        if let date = text.first(where: { $0.kind == .date }) { add("date", "Date", date.visible) }
        if let clock {
            add("24h", "24-hour time", clock.use24Hour)
            add("seconds", "Seconds", clock.showSeconds)
        }
        if let movement { add("motion", "Character motion", movement.enabled) }
        if let light { add("rays", "Light rays", light.enabled) }
        if !lightning.isEmpty { add("lightning", "Lightning", lightningVisible) }
        return fields
    }

    private let lightningVisible: Bool

    init(folder: URL) throws {
        let archive = try SceneArchive(url: WallpaperProject.file(in: folder, named: "scene.pkg"))
        let project = try? WallpaperProject(folder: folder)
        let properties = project?.properties ?? [:]
        let scene = try archive.json(named: project?.entry ?? "scene.json")
        guard let general = scene["general"] as? Map,
              let projection = general["orthogonalprojection"] as? Map,
              let width = projection["width"] as? Int, let height = projection["height"] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 36_000_000,
              let objects = scene["objects"] as? [Map], (1...512).contains(objects.count) else {
            throw MediaError.unsupported("This scene needs a supported 2D canvas.")
        }
        let size = CGSize(width: width, height: height)
        canvas = size
        let fields = SceneFields(values: properties)
        let clear = fields.vector(general["clearcolor"], or: [0, 0, 0])
        var drawing: CGContext?
        var background: CGImage?
        var movement: Movement?
        var light: Light?
        var captions = [SceneTextLayer]()
        var bolts = [SceneLightning]()
        var showBolts = true
        var partial = false
        var textureBudget = 72_000_000
        var fontBudget = 12 * 1024 * 1024
        let images = objects.filter { $0["image"] != nil && fields.bool($0["visible"]) }
        guard images.count <= 64 else { throw MediaError.unsupported("This scene has too many image layers.") }
        for object in objects {
            try Task.checkCancellation()
            let visible = fields.bool(object["visible"])
            if let modelPath = object["image"] as? String, visible {
                guard let model = try? archive.json(named: modelPath),
                      let path = model["material"] as? String,
                      let material = try? archive.json(named: path),
                      let pass = (material["passes"] as? [Map])?.first,
                      let name = (pass["textures"] as? [Any])?.first as? String,
                      let source = try? archive.image(named: "materials/" + name + ".tex")
                else { partial = true; continue }
                textureBudget -= source.width * source.height
                guard textureBudget >= 0 else { throw MediaError.unsupported("This scene has too much texture data.") }
                let origin = fields.vector(object["origin"], or: [Float(width)/2, Float(height)/2, 0])
                let scale = fields.vector(object["scale"], or: [1, 1, 1])
                let extent = fields.vector(object["size"], or: [Float(source.width), Float(source.height)])
                let angle = fields.vector(object["angles"], or: [0, 0, 0])[2]
                let alpha = fields.number(object["alpha"], 1, 0...1)
                let w = CGFloat(extent[0] * scale[0]), h = CGFloat(extent[1] * scale[1])
                let x = CGFloat(origin[0]), y = CGFloat(origin[1])
                let full = w == size.width && h == size.height && x == w/2 && y == h/2 && angle == 0
                if images.count == 1 && full && source.width == width && source.height == height && alpha == 1 {
                    background = source
                } else {
                    if drawing == nil {
                        drawing = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                        drawing?.setFillColor(red: CGFloat(clear[0]), green: CGFloat(clear[1]), blue: CGFloat(clear[2]), alpha: 1)
                        drawing?.fill(CGRect(origin: .zero, size: size))
                    }
                    guard let drawing else { throw MediaError.unreadable("Couldn't allocate a scene canvas.") }
                    drawing.saveGState()
                    drawing.setAlpha(CGFloat(alpha))
                    drawing.translateBy(x: x, y: y)
                    drawing.rotate(by: CGFloat(angle))
                    drawing.scaleBy(x: w < 0 ? -1 : 1, y: h < 0 ? -1 : 1)
                    drawing.draw(source, in: CGRect(x: -abs(w)/2, y: -abs(h)/2, width: abs(w), height: abs(h)))
                    drawing.restoreGState()
                }
                for effect in object["effects"] as? [Map] ?? [] {
                    guard full && images.count == 1, let path = effect["file"] as? String,
                          let passes = effect["passes"] as? [Map] else { partial = true; continue }
                    let enabled = fields.bool(effect["visible"])
                    let first = passes.first?["constantshadervalues"] as? Map ?? [:]
                    switch path {
                    case "effects/iris/effect.json" where movement == nil:
                        var mask: CGImage?
                        if let textures = passes.first?["textures"] as? [Any], textures.count > 1,
                           let path = textures[1] as? String {
                            mask = try? archive.image(named: "materials/" + path + ".tex")
                            guard mask != nil else { partial = true; continue }
                        }
                        let scale = fields.vector(first["scale"], or: [1,1])
                        movement = Movement(mask: mask, speed: fields.number(first["speed"], 1, 0...10),
                                            amount: fields.number(first["noiseamount"], 0.5, 0...5),
                                            smoothness: fields.number(first["rough"], 0.2, 0.01...1),
                                            phase: fields.number(first["phase"], 0, -10...10),
                                            scale: SIMD2(scale[0],scale[1]), enabled: enabled)
                    case "effects/godrays/effect.json" where light == nil:
                        let rays = passes.dropFirst().first?["constantshadervalues"] as? Map ?? [:]
                        let center = fields.vector(rays["center"], or: [0.5,0.5])
                        let rgb = fields.vector(rays["color"], or: [1,1,1])
                        light = Light(center: SIMD2(center[0],center[1]), color: SIMD3(rgb[0],rgb[1],rgb[2]),
                                      threshold: fields.number(first["raythreshold"], 0.5, 0...1),
                                      intensity: fields.number(rays["rayintensity"], 1, 0...2),
                                      length: fields.number(rays["raylength"], 0.5, 0...1),
                                      noise: fields.number(first["noiseamount"], 0.4, 0...1),
                                      scale: fields.number(first["noisescale"], 3, 0...10),
                                      smoothness: fields.number(first["noisesmoothness"], 0.2, 0.01...0.5),
                                      speed: fields.number(first["noisespeed"], 0.15, 0...2), enabled: enabled)
                    default: partial = true
                    }
                }
            } else if object["text"] != nil && captions.count < 24 {
                var font: Data?
                if let name = object["font"] as? String, name.hasPrefix("fonts/"),
                   fontBudget > 0, let data = try? archive.data(named: name), data.count <= fontBudget {
                    font = data
                    fontBudget -= data.count
                }
                if let layer = SceneTextLayer(object: object, properties: properties, fontData: font) {
                    captions.append(layer)
                } else { partial = true }
                if let effects = object["effects"] as? [Map], !effects.isEmpty { partial = true }
            } else if let preset = object["particle"] as? String, bolts.count < 4,
                      preset.hasPrefix("particles/presets/lightning"), let main = try? archive.json(named: preset) {
                let children = (main["children"] as? [Map] ?? []).prefix(4).compactMap { child -> Map? in
                    guard let name = child["name"] as? String else { return nil }
                    return try? archive.json(named: name)
                }
                if let bolt = SceneLightning(object: object, properties: properties, presets: [main] + children) {
                    if bolts.isEmpty { showBolts = visible }
                    bolts.append(bolt)
                } else { partial = true }
            } else if visible { partial = true }
        }
        guard let image = background ?? drawing?.makeImage() else {
            throw MediaError.unsupported("Mirage couldn't find a supported image layer in this scene.")
        }
        artwork = image
        self.light = light
        self.movement = movement
        lightning = bolts
        lightningVisible = showBolts
        text = captions
        self.partial = partial
    }

    private typealias Map = [String: Any]
}

private struct SceneFields {
    let values: [String: [String: Any]]

    private func resolve(_ field: Any?) -> Any? {
        guard let field = field as? [String: Any] else { return field }
        if let key = field["user"] as? String, let value = values[key]?["value"] { return value }
        return field["value"]
    }

    func bool(_ field: Any?) -> Bool { resolve(field) as? Bool ?? true }

    func number(_ field: Any?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let value = (resolve(field) as? NSNumber)?.floatValue, value.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    func vector(_ field: Any?, or fallback: [Float]) -> [Float] {
        guard let value = resolve(field) as? String, value.utf8.count < 256 else { return fallback }
        let parts = value.split(whereSeparator: { $0.isWhitespace }).compactMap { Float($0) }
        guard parts.count >= fallback.count, parts.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return fallback }
        return parts
    }
}
