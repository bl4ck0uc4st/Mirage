import AVFoundation
import Metal

/// Renders once in the scene's original coordinates. The resulting pixel buffer
/// can be presented directly on several screens without CPU readback.
final class SceneEffects: @unchecked Sendable {
    enum Failure: Error { case unavailable, resource, rendering, busy }

    private let queue: MTLCommandQueue
    private let programs: [String: MTLComputePipelineState]
    private let source: MTLTexture
    private let mask: MTLTexture
    private let clouds: MTLTexture
    private let lightA: MTLTexture?
    private let lightB: MTLTexture?
    private let pool: CVPixelBufferPool
    private let cache: CVMetalTextureCache
    private let movement: SceneDocument.Movement?
    private let light: SceneDocument.Light?
    private let limit = [kCVPixelBufferPoolAllocationThresholdKey: 5] as CFDictionary

    init(_ scene: SceneDocument) throws {
        guard scene.movement != nil || scene.light != nil,
              let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
        else { throw Failure.unavailable }
        self.queue = queue
        let library = try device.makeLibrary(source: Self.shader, options: nil)
        var states = [String: MTLComputePipelineState]()
        for name in ["isolate", "radiate", "soften", "composite"] {
            guard let function = library.makeFunction(name: name) else { throw Failure.resource }
            states[name] = try device.makeComputePipelineState(function: function)
        }
        programs = states
        movement = scene.movement
        light = scene.light
        let w = scene.artwork.width, h = scene.artwork.height
        var pool: CVPixelBufferPool?
        let options: [CFString: Any] = [kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                                        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]]
        var cache: CVMetalTextureCache?
        guard CVPixelBufferPoolCreate(nil, nil, options as CFDictionary, &pool) == kCVReturnSuccess, let pool,
              CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw Failure.resource
        }
        self.pool = pool
        self.cache = cache
        source = try Self.upload(scene.artwork, to: device, gray: false)
        if let image = scene.movement?.mask {
            mask = try Self.upload(image, to: device, gray: true)
        } else {
            mask = try Self.bytes([255], side: 1, device: device)
        }
        if scene.light != nil {
            // The scene's standard cloud lookup is a Wallpaper Engine built-in.
            // Generate one small seamless noise map and reuse it for every frame.
            clouds = try Self.bytes(Self.noiseMap(), side: 256, device: device)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: (w+1)/2,
                                                                 height: (h+1)/2, mipmapped: false)
            desc.storageMode = .private
            desc.usage = [.shaderRead, .shaderWrite]
            guard let a = device.makeTexture(descriptor: desc), let b = device.makeTexture(descriptor: desc)
            else { throw Failure.resource }
            lightA = a
            lightB = b
        } else {
            clouds = mask
            lightA = nil
            lightB = nil
        }
    }

    private static func upload(_ image: CGImage, to device: MTLDevice, gray: Bool) throws -> MTLTexture {
        let w = image.width, h = image.height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: gray ? .r8Unorm : .rgba8Unorm,
                                                          width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        let color = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmap: CGImageAlphaInfo = gray ? .none : .premultipliedLast
        guard let texture = device.makeTexture(descriptor: d),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: color, bitmapInfo: bitmap.rawValue),
              let data = context.data else { throw Failure.resource }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data,
                        bytesPerRow: context.bytesPerRow)
        return texture
    }

    private static func bytes(_ bytes: [UInt8], side: Int, device: MTLDevice) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: side, height: side, mipmapped: false)
        d.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: d) else { throw Failure.resource }
        bytes.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: side)
        }
        return texture
    }

    private static func noiseMap() -> [UInt8] {
        var seed: UInt32 = 47
        var field = [Float](repeating: 0, count: 256 * 256)
        for (step, strength) in [(32, Float(0.55)), (16, 0.26), (8, 0.13), (4, 0.06)] {
            let side = 256 / step
            let grid: [Float] = (0..<(side * side)).map { _ in
                seed = seed &* 1664525 &+ 1013904223
                return Float(seed >> 8) / Float(0xffffff)
            }
            func curve(_ i: Int) -> Float {
                let t = Float(i % step) / Float(step)
                return t*t*(3 - 2*t)
            }
            for y in 0..<256 {
                let row = (y/step)*side, next = (row + side) % grid.count, v = curve(y)
                for x in 0..<256 {
                    let a = x/step, b = (a+1) % side, u = curve(x)
                    let lo = grid[row+a]*(1-u) + grid[row+b]*u
                    let hi = grid[next+a]*(1-u) + grid[next+b]*u
                    field[y*256+x] += strength * (lo*(1-v) + hi*v)
                }
            }
        }
        return field.map { UInt8(clamping: Int(($0 - 0.5) * 370 + 128)) }
    }

    struct Frame: @unchecked Sendable {
        let pixels: CVPixelBuffer
        let binding: CVMetalTexture
        func sample() -> CMSampleBuffer? {
            var description: CMVideoFormatDescription?
            var result: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                            decodeTimeStamp: .invalid)
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels,
                                                               formatDescriptionOut: &description) == noErr, let description,
                  CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: description,
                                                            sampleTiming: &timing, sampleBufferOut: &result) == noErr, let result,
                  let flags = CMSampleBufferGetSampleAttachmentsArray(result, createIfNecessary: true) as? [NSMutableDictionary],
                  let first = flags.first else { return nil }
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
            return result
        }
    }

    /// The main actor schedules at most one command buffer at a time per scene.
    func draw(time: Float, animate: Bool, illuminate: Bool, completion: @escaping @Sendable (Frame?) -> Void) throws {
        var raw: CVPixelBuffer?
        let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &raw)
        if result == kCVReturnWouldExceedAllocationThreshold { throw Failure.busy }
        guard result == kCVReturnSuccess, let pixels = raw else { throw Failure.resource }
        var backing: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixels,
                  [kCVMetalTextureUsage: MTLTextureUsage.shaderWrite.rawValue] as CFDictionary, .bgra8Unorm,
                  source.width, source.height, 0, &backing) == kCVReturnSuccess,
              let backing, let output = CVMetalTextureGetTexture(backing), let buffer = queue.makeCommandBuffer()
        else { throw Failure.rendering }

        // Four aligned vectors keep the constant layout identical in Swift and Metal.
        var values = [SIMD4<Float>](repeating: .zero, count: 4)
        if animate, let move = movement {
            let t = move.speed * time + move.phase
            let f = floor(t)
            let q = (1 - cos((t-f) * .pi)) * 0.5
            let k = max(0, min(1, 1 + (q-1)/move.smoothness))
            let weight = k*k*(3-2*k)
            func jitter(_ n: Float) -> SIMD2<Float> {
                let s = sin(n*1.9)
                return SIMD2(s + sin(n*2.5+1), s + sin(n*2.5+2))
            }
            let wander = jitter(f) * (1-weight) + jitter(f+1) * weight
            let delta = (wander + SIMD2(sin(t),cos(t)) * move.amount) * move.scale * 0.001
            values[0].x = delta.x
            values[0].y = delta.y
        }
        func encode(_ name: String, _ inputs: [MTLTexture], _ target: MTLTexture) throws {
            guard let pipeline = programs[name], let encoder = buffer.makeComputeCommandEncoder()
            else { throw Failure.rendering }
            encoder.setComputePipelineState(pipeline)
            for (index, texture) in inputs.enumerated() { encoder.setTexture(texture, index: index) }
            encoder.setTexture(target, index: inputs.count)
            values.withUnsafeBytes { data in encoder.setBytes(data.baseAddress!, length: data.count, index: 0) }
            let tx = pipeline.threadExecutionWidth
            let ty = min(8, pipeline.maxTotalThreadsPerThreadgroup / tx)
            encoder.dispatchThreadgroups(MTLSize(width: (target.width+tx-1)/tx, height: (target.height+ty-1)/ty, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: tx, height: ty, depth: 1))
            encoder.endEncoding()
        }
        if illuminate, let rays = light, let a = lightA, let b = lightB {
            values[0].z = time * rays.speed
            values[0].w = 1
            values[1] = SIMD4(rays.threshold, rays.noise, rays.scale, rays.smoothness)
            values[2] = SIMD4(rays.center.x, rays.center.y, rays.intensity, rays.length)
            values[3] = SIMD4(rays.color, 0)
            try encode("isolate", [source, mask, clouds], a)
            try encode("radiate", [a], b)
            try encode("soften", [b], a)
            values[3].w = 1
            try encode("soften", [a], b)
        }
        try encode("composite", [source, mask, lightB ?? mask], output)
        let frame = Frame(pixels: pixels, binding: backing)
        buffer.addCompletedHandler { completed in completion(completed.status == .completed ? frame : nil) }
        buffer.commit()
    }
}

private extension SceneEffects {
    /// Mirage's own Metal program. No downloaded shader or script is compiled.
    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    using Input = texture2d<half, access::sample>;
    using Output = texture2d<half, access::write>;
    struct Params { float4 animation, cutoff, geometry, tint; };
    constexpr sampler linearEdge(coord::normalized, address::clamp_to_edge, filter::linear);
    constexpr sampler tile(coord::normalized, address::repeat, filter::linear);
    inline float2 dimensions(Output image) {
        return float2(image.get_width(), image.get_height());
    }
    inline bool outside(uint2 p, Output image) {
        return p.x >= image.get_width() || p.y >= image.get_height();
    }
    inline half4 scenePixel(Input art, Input mask, float2 coord, float2 offset) {
        float coverage = float(mask.sample(linearEdge, coord).r);
        return art.sample(linearEdge, coord + coverage * offset);
    }
    kernel void isolate(Input art [[texture(0)]], Input mask [[texture(1)]],
                        Input noise [[texture(2)]], Output out [[texture(3)]],
                        constant Params &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        if (outside(id,out)) return;
        float2 uv = (float2(id) + 0.5) / dimensions(out);
        half4 base = scenePixel(art, mask, uv, p.animation.xy);
        float brightness = dot(float3(base.rgb), float3(0.11,0.59,0.30));
        if (brightness < p.cutoff.x) { out.write(half4(0), id); return; }
        float drift = p.animation.z;
        float2 q = float2(-uv.x,uv.y) * 0.633 + float2(0.5,-0.5) * drift;
        half level = noise.sample(tile,(uv+drift)*p.cutoff.z).r * noise.sample(tile,q*p.cutoff.z).r;
        float strength = mix(1.0, float(level), p.cutoff.y);
        out.write(half4(base.rgb, half(smoothstep(0.5-p.cutoff.w,0.5+p.cutoff.w,strength))),id);
    }
    kernel void radiate(Input source [[texture(0)]], Output out [[texture(1)]],
                         constant Params &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        if (outside(id,out)) return;
        float2 uv = (float2(id) + 0.5) / dimensions(out);
        float2 reach = (p.geometry.xy - uv) * p.geometry.w;
        half4 sum = 0;
        for (uint j=0; j<30; ++j) {
            float weight = float(j) / 29.0;
            sum += source.sample(linearEdge, uv + reach * (1-weight)) * half(weight);
        }
        out.write(sum * half4(half3(p.tint.rgb),1) * half(p.geometry.z*0.1),id);
    }
    kernel void soften(Input source [[texture(0)]], Output out [[texture(1)]],
                       constant Params &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        if (outside(id,out)) return;
        float2 size = dimensions(out);
        float2 uv = (float2(id) + 0.5) / size;
        float2 stepUV = float2(1-p.tint.w,p.tint.w) / size;
        half4 result = source.sample(linearEdge, uv)*0.3125h;
        result += (source.sample(linearEdge,uv+stepUV*1.2857143) +
                   source.sample(linearEdge,uv-stepUV*1.2857143)) * 0.328125h;
        result += (source.sample(linearEdge,uv+stepUV*3) +
                   source.sample(linearEdge,uv-stepUV*3)) * 0.015625h;
        out.write(result,id);
    }
    kernel void composite(Input art [[texture(0)]], Input mask [[texture(1)]],
                          Input glow [[texture(2)]], Output out [[texture(3)]],
                          constant Params &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        if (outside(id,out)) return;
        float2 uv = (float2(id) + 0.5) / dimensions(out);
        half4 color = scenePixel(art,mask,uv,p.animation.xy);
        if (p.animation.w > 0) {
            half4 beams = glow.sample(linearEdge,uv);
            color.rgb += beams.rgb * beams.a * (1.0h - color.rgb);
        }
        out.write(half4(color.rgb,1),id);
    }
    """
}
