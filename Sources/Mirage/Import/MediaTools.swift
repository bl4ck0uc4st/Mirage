import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MediaError: LocalizedError {
    case unsupported(String)
    case unreadable(String)
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let message), .unreadable(let message), .conversionFailed(let message):
            return message
        }
    }
}

struct VideoInfo: Sendable {
    var duration: Double
    var width: Int
    var height: Int
    var hasAudio = false
}

/// File work that runs off the main thread: probing, thumbnails, GIF conversion.
enum MediaTools {
    // MARK: Video

    static func videoInfo(_ url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let (playable, length, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
        guard playable else {
            throw MediaError.unsupported("macOS can't play this video's codec. Try the MP4 (H.264 or HEVC) version.")
        }
        guard length.seconds.isFinite, length.seconds > 0 else {
            throw MediaError.unreadable("The video has no playable duration.")
        }
        guard let track = tracks.first(where: { $0.mediaType == .video }) else {
            throw MediaError.unreadable("This file has no video in it.")
        }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        return VideoInfo(duration: length.seconds,
                         width: Int(abs(rect.width).rounded()),
                         height: Int(abs(rect.height).rounded()),
                         hasAudio: tracks.contains(where: { $0.mediaType == .audio }))
    }

    /// Writes one frame as JPEG. `maxPixel` limits the longest side; nil keeps full resolution.
    static func writeVideoFrame(_ url: URL, to destination: URL, at seconds: Double, maxPixel: CGFloat?) async throws {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxPixel {
            generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        }
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        try Task.checkCancellation()
        let (image, _) = try await generator.image(at: time)
        try Task.checkCancellation()
        try writeJPEG(image, to: destination, quality: maxPixel == nil ? 0.92 : 0.82, maxPixel: nil)
    }

    // MARK: Images

    static func frameCount(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }

    /// Reads an image's size and writes a JPEG thumbnail of its first frame.
    static func imageInfo(_ url: URL, thumbnail destination: URL, maxPixel: Int) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw MediaError.unreadable("Mirage couldn't read this image.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        var width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        var height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        if let orientation = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue, orientation >= 5 {
            swap(&width, &height)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaError.unreadable("Mirage couldn't read this image.")
        }
        try writeJPEG(thumbnail, to: destination, quality: 0.82, maxPixel: nil)
        return (width, height)
    }

    static func writeJPEG(_ image: CGImage, to destination: URL, quality: Double, maxPixel: Int?) throws {
        var output = image
        if let maxPixel, max(image.width, image.height) > maxPixel {
            output = scaled(image, maxPixel: maxPixel) ?? image
        }
        guard let target = CGImageDestinationCreateWithURL(destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw MediaError.conversionFailed("Couldn't create \(destination.lastPathComponent).")
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(target, output, properties as CFDictionary)
        guard CGImageDestinationFinalize(target) else {
            throw MediaError.conversionFailed("Couldn't save \(destination.lastPathComponent).")
        }
    }

    static func scaled(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let factor = Double(maxPixel) / Double(max(image.width, image.height))
        let width = max(1, Int(Double(image.width) * factor))
        let height = max(1, Int(Double(image.height) * factor))
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: Animated GIF / APNG / WebP → H.264 MP4

    /// GIFs are decoded by the CPU every frame and can use gigabytes of memory at desktop size.
    /// Converting once to H.264 lets the video decoder do the work instead.
    static func convertAnimatedImageToVideo(_ url: URL, to destination: URL) async throws -> VideoInfo {
        let decoding = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, decoding) else {
            throw MediaError.unreadable("Mirage couldn't read this animation.")
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1, let first = CGImageSourceCreateImageAtIndex(source, 0, decoding) else {
            throw MediaError.unreadable("This file has only one frame.")
        }

        var width = first.width
        var height = first.height
        let longest = max(width, height)
        if longest > 3840 {
            let factor = 3840.0 / Double(longest)
            width = Int(Double(width) * factor)
            height = Int(Double(height) * factor)
        }
        width = max(2, width - width % 2)
        height = max(2, height - height % 2)

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(2_000_000, width * height * 5),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let bufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: bufferAttributes)
        guard writer.canAdd(input) else {
            throw MediaError.conversionFailed("Couldn't set up the video converter.")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw MediaError.conversionFailed(writer.error?.localizedDescription ?? "Couldn't start converting.")
        }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        var time = CMTime.zero

        for index in 0..<count {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else {
                    throw MediaError.conversionFailed(writer.error?.localizedDescription ?? "The video converter stopped.")
                }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, decoding) else { continue }
            let delay = frameDelay(source, index)
            guard let pool = adaptor.pixelBufferPool else {
                throw MediaError.conversionFailed("The video converter ran out of memory.")
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            guard let pixelBuffer = buffer else {
                throw MediaError.conversionFailed("The video converter ran out of memory.")
            }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                       width: width,
                                       height: height,
                                       bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                       space: colorSpace,
                                       bitmapInfo: bitmapInfo) {
                context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                context.fill(canvas)
                context.interpolationQuality = .high
                context.draw(frame, in: canvas)
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
                throw MediaError.conversionFailed(writer.error?.localizedDescription ?? "Converting a frame failed.")
            }
            time = CMTimeAdd(time, CMTime(seconds: delay, preferredTimescale: 600))
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: time)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            throw MediaError.conversionFailed(writer.error?.localizedDescription ?? "Converting the animation failed.")
        }
        return VideoInfo(duration: time.seconds, width: width, height: height)
    }

    /// Frame delay in seconds, with the same 0.1 s floor browsers use for "as fast as possible" GIFs.
    static func frameDelay(_ source: CGImageSource, _ index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] else { return 0.1 }
        let containers: [(String, String, String)] = [
            (kCGImagePropertyGIFDictionary as String, kCGImagePropertyGIFUnclampedDelayTime as String, kCGImagePropertyGIFDelayTime as String),
            (kCGImagePropertyPNGDictionary as String, kCGImagePropertyAPNGUnclampedDelayTime as String, kCGImagePropertyAPNGDelayTime as String),
            (kCGImagePropertyWebPDictionary as String, kCGImagePropertyWebPUnclampedDelayTime as String, kCGImagePropertyWebPDelayTime as String),
        ]
        for (container, unclamped, clamped) in containers {
            guard let values = properties[container] as? [String: Any] else { continue }
            let delay = (values[unclamped] as? NSNumber)?.doubleValue ?? (values[clamped] as? NSNumber)?.doubleValue ?? 0
            return delay < 0.011 ? 0.1 : delay
        }
        return 0.1
    }

    // MARK: Where a download came from

    /// macOS records the download page in the file's "where from" metadata.
    static func downloadSource(of url: URL) -> String? {
        let attribute = "com.apple.metadata:kMDItemWhereFroms"
        let length = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { buffer in
            getxattr(url.path, attribute, buffer.baseAddress, length, 0, 0)
        }
        guard read > 0,
              let list = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String]
        else { return nil }
        let webAddresses = list.filter { $0.hasPrefix("http") }
        // [0] is the file itself, [1] (when present) is the page it was downloaded from.
        return webAddresses.count > 1 ? webAddresses[1] : webAddresses.first
    }
}
