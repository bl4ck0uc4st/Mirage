import Compression
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A read-only index of a local Wallpaper Engine package. Names refer only to
/// byte ranges in this package. Nothing is unpacked onto disk or executed.
struct SceneArchive: Sendable {
    private enum Failure: LocalizedError {
        case corrupt, unsupported, missing, tooLarge

        var errorDescription: String? {
            switch self {
            case .corrupt: return "The scene package or one of its textures is damaged."
            case .unsupported: return "This scene uses an unsupported package or texture format."
            case .missing: return "The scene is missing a required asset."
            case .tooLarge: return "A scene asset exceeds Mirage’s size limit."
            }
        }
    }

    private static let maxDirectory = 4 * 1024 * 1024
    private static let maxAsset = 256 * 1024 * 1024
    private static let maxPixels = 8192 * 8192
    private let source: Source
    private let files: [String: Range<Int>]

    // File-backed imports read a bounded prefix and requested entries.
    // pread keeps simultaneous reads independent of the file position.
    private enum Source: Sendable {
        case memory(Data)
        case file(FileHandle)

        func read(_ range: Range<Int>) throws -> Data {
            switch self {
            case let .memory(data):
                return data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
            case let .file(file):
                var bytes = Data(count: range.count)
                try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    guard let start = buffer.baseAddress else { return }
                    var offset = 0
                    while offset < range.count {
                        let n = pread(file.fileDescriptor, start + offset, range.count - offset,
                                      off_t(range.lowerBound + offset))
                        guard n > 0 else { throw Failure.corrupt }
                        offset += n
                    }
                }
                return bytes
            }
        }
    }

    init(url: URL) throws {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              !url.path.contains("\0") else { throw Failure.unsupported }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.missing }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.corrupt }
        try self.init(source: .file(file), size: Int(info.st_size))
    }

    init(data: Data) throws {
        try self.init(source: .memory(data), size: data.count)
    }

    private init(source: Source, size: Int) throws {
        guard size > 0, size <= 512 * 1024 * 1024 else { throw Failure.tooLarge }
        var directory = Reader(data: try source.read(0..<min(size, Self.maxDirectory)))
        guard try directory.string() == "PKGV0016" else { throw Failure.unsupported }
        let count = try directory.uint()
        guard (1...16_384).contains(count) else { throw Failure.corrupt }
        var ranges: [String: Range<Int>] = [:]
        for _ in 0..<count {
            let name = try directory.string()
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.contains("\0"), !name.contains(":"), !name.contains("\\"),
                  !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  ranges[name] == nil else { throw Failure.corrupt }
            let offset = try directory.uint(), length = try directory.uint()
            ranges[name] = offset..<(offset + length)
        }
        // Offsets are relative to the end of the entire directory.
        let base = directory.offset
        var end = 0
        for range in ranges.values.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard range.upperBound <= size - base else { throw Failure.corrupt }
            if range.isEmpty { continue }
            guard range.lowerBound >= end else { throw Failure.corrupt }
            end = range.upperBound
        }
        self.source = source
        files = ranges.mapValues { (base + $0.lowerBound)..<(base + $0.upperBound) }
    }

    func data(named path: String) throws -> Data {
        guard let range = files[path] else { throw Failure.missing }
        let limit = path.hasPrefix("fonts/") ? 12 * 1024 * 1024 : Self.maxAsset
        guard range.count <= limit else { throw Failure.tooLarge }
        return try source.read(range)
    }

    func json(named path: String) throws -> [String: Any] {
        guard path.lowercased().hasSuffix(".json") else { throw Failure.unsupported }
        guard (files[path]?.count ?? 0) <= 2 * 1024 * 1024 else { throw Failure.tooLarge }
        guard let object = try JSONSerialization.jsonObject(with: data(named: path)) as? [String: Any]
        else { throw Failure.corrupt }
        return object
    }

    func image(named path: String) throws -> CGImage {
        var reader = Reader(data: try data(named: path))
        try reader.signature("TEXV0005\0TEXI0001\0")
        let format = try reader.uint()
        _ = try reader.uint() // sampler flags
        let storage = try reader.dimensions()
        let logical = try reader.dimensions()
        guard logical.w <= storage.w, logical.h <= storage.h else { throw Failure.corrupt }
        _ = try reader.uint() // representative color
        try reader.signature("TEXB0003\0")
        guard try reader.uint() == 1 else { throw Failure.unsupported } // static textures only
        let encoding = try reader.uint()
        let raw = encoding == Int(UInt32.max)
        guard raw ? (format == 9 || format == 0) : (encoding == 2 || encoding == 13)
        else { throw Failure.unsupported }
        let levels = try reader.uint()
        guard (1...15).contains(levels) else { throw Failure.corrupt }
        var first: (size: Size, bytes: Data, unpacked: Int)?
        var previous: Size?
        for _ in 0..<levels {
            let size = try reader.dimensions()
            if let prior = previous {
                guard (prior.w > 1 || prior.h > 1), size.w == max(1, prior.w / 2),
                      size.h == max(1, prior.h / 2) else { throw Failure.corrupt }
            } else if size != logical && size != storage {
                throw Failure.corrupt
            }
            previous = size
            let compressed = try reader.uint(), unpacked = try reader.uint(), length = try reader.uint()
            guard compressed <= 1, length > 0, unpacked <= Self.maxAsset,
                  compressed == 1 ? unpacked > 0 : (unpacked == 0 || unpacked == length)
            else { throw Failure.corrupt }
            if raw {
                let count = size.w * size.h * (format == 9 ? 1 : 4)
                guard (compressed == 1 ? unpacked : length) == count else { throw Failure.corrupt }
            }
            let bytes = try reader.take(length)
            if first == nil { first = (size, bytes, compressed == 1 ? unpacked : 0) }
        }
        guard reader.offset == reader.data.count, let first else { throw Failure.corrupt }
        let bytes = first.unpacked > 0 ? try Self.inflate(first.bytes, count: first.unpacked) : first.bytes
        let image = raw ? try Self.pixels(bytes, first.size, gray: format == 9)
                        : try Self.decode(bytes, first.size, jpeg: encoding == 2)
        if first.size == logical { return image }
        guard let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: logical.w, height: logical.h))
        else { throw Failure.corrupt }
        return cropped
    }

    private static func inflate(_ input: Data, count: Int) throws -> Data {
        // One extra byte distinguishes an exact decode from a truncated output.
        var output = Data(count: count + 1)
        let n = output.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, count + 1,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard n == count else { throw Failure.corrupt }
        output.removeLast()
        return output
    }

    private static func pixels(_ bytes: Data, _ size: Size, gray: Bool) throws -> CGImage {
        let color = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo = gray ? .none : .last
        let stride = gray ? 1 : 4
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: size.w, height: size.h, bitsPerComponent: 8,
                                  bitsPerPixel: stride * 8, bytesPerRow: size.w * stride,
                                  space: color, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { throw Failure.corrupt }
        return image
    }

    private static func decode(_ bytes: Data, _ size: Size, jpeg: Bool) throws -> CGImage {
        let type = jpeg ? UTType.jpeg : UTType.png
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let signature: [UInt8] = jpeg ? [0xff, 0xd8, 0xff] : [137, 80, 78, 71, 13, 10, 26, 10]
        guard bytes.starts(with: signature),
              let decoder = CGImageSourceCreateWithData(bytes as CFData, options),
              CGImageSourceGetType(decoder) as String? == type.identifier,
              CGImageSourceGetCount(decoder) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(decoder, 0, options) as? [CFString: Any],
              props[kCGImagePropertyPixelWidth] as? Int == size.w,
              props[kCGImagePropertyPixelHeight] as? Int == size.h,
              let image = CGImageSourceCreateImageAtIndex(decoder, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(decoder, 0) == .statusComplete else { throw Failure.corrupt }
        return image
    }

    private typealias Size = (w: Int, h: Int)

    private struct Reader {
        let data: Data
        var offset = 0

        mutating func take(_ count: Int) throws -> Data {
            guard count <= data.count - offset else { throw Failure.corrupt }
            let start = data.startIndex + offset
            offset += count
            return data[start..<(start + count)]
        }

        mutating func uint() throws -> Int {
            let value = try take(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            return Int(UInt32(littleEndian: value))
        }

        mutating func string() throws -> String {
            let length = try uint()
            guard (1...1024).contains(length),
                  let text = String(data: try take(length), encoding: .utf8) else { throw Failure.corrupt }
            return text
        }

        mutating func signature(_ text: String) throws {
            guard try take(text.utf8.count).elementsEqual(text.utf8) else { throw Failure.unsupported }
        }

        mutating func dimensions() throws -> Size {
            let w = try uint(), h = try uint()
            guard (1...16_384).contains(w), (1...16_384).contains(h), w * h <= maxPixels
            else { throw Failure.tooLarge }
            return (w, h)
        }
    }
}
