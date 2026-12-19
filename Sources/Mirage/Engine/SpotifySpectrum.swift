import Accelerate
import AppKit
import CoreMedia
import ScreenCaptureKit

/// Shared by the active desktop copies of Cyber Deck. Start only after the user
/// enables the bars and the Spotify bridge reports that playback has started.
@MainActor
final class SpotifySpectrum {
    private static let bundleID = "com.spotify.client"
    private static var requestedAccess = false
    private var preparation: Task<Void, Never>?
    private var stream: SCStream?
    private var output: SpotifyAudioOutput?

    func start(onLevels: @escaping ([Float]) -> Void, onFailure: @escaping (String) -> Void) {
        guard output == nil else { return }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
            .first(where: { !$0.isTerminated }) else {
            onFailure("Open Spotify on this Mac to use music bars.")
            return
        }
        guard Self.hasAccess() else {
            onFailure("Allow Mirage Engine in System Settings → Privacy & Security → Screen & System Audio Recording, then enable music bars again.")
            return
        }
        let output = SpotifyAudioOutput { [weak self] sender, levels in
            // An old stream can finish or deliver queued samples after a restart.
            guard let self, self.output === sender else { return }
            guard let levels else {
                self.stop()
                onFailure("Spotify audio stopped. Enable music bars again to retry.")
                return
            }
            onLevels(levels)
        }
        self.output = output
        preparation = Task { @MainActor [weak self] in
            do {
                let catalog = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard !Task.isCancelled, let self else { return }
                guard !app.isTerminated, let display = catalog.displays.first,
                      let spotify = catalog.applications.first(where: {
                          $0.processID == app.processIdentifier && $0.bundleIdentifier == Self.bundleID
                      }) else {
                    self.stop()
                    onFailure("Spotify audio is unavailable. Open Spotify and enable music bars again.")
                    return
                }
                // Always use the inclusion filter. There is no fallback to a display-wide mix.
                let filter = SCContentFilter(display: display, including: [spotify], exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48_000
                config.channelCount = 2
                config.width = 64
                config.height = 64
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                let capture = SCStream(filter: filter, configuration: config, delegate: output)
                try capture.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
                self.stream = capture
                try await capture.startCapture()
                if Task.isCancelled { try? await capture.stopCapture() }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                onFailure("Couldn’t start Spotify music bars. Check Mirage Engine’s recording permission.")
            }
        }
    }

    private static func hasAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        guard !requestedAccess else { return false }
        requestedAccess = true
        return CGRequestScreenCaptureAccess()
    }

    func stop() {
        output = nil
        preparation?.cancel()
        preparation = nil
        stream?.stopCapture(completionHandler: nil)
        stream = nil
    }

    deinit {
        preparation?.cancel()
        stream?.stopCapture(completionHandler: nil)
    }
}

private final class SpotifyAudioOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "Mirage.SpotifySpectrum", qos: .utility)
    private let analyzer = SpotifySpectrumAnalyzer() // Only touched on the serial audio queue.
    private let deliver: @MainActor (SpotifyAudioOutput, [Float]?) -> Void

    init(deliver: @escaping @MainActor (SpotifyAudioOutput, [Float]?) -> Void) {
        self.deliver = deliver
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in deliver(self, nil) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, let description = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { return }
        try? sample.withAudioBufferList { list, _ in
            if let levels = analyzer.consume(list, now: ProcessInfo.processInfo.systemUptime) {
                Task { @MainActor in deliver(self, levels) }
            }
        }
    }
}

/// A short rolling window accommodates variable-sized planar or interleaved
/// Float32 buffers. Only 64 band strengths per channel leave the audio queue.
final class SpotifySpectrumAnalyzer {
    private static let exponent: vDSP_Length = 11
    private static let size = 1 << exponent
    private static let bands = (0...64).map { i in
        // More resolution in the bass, ending at 18 kHz for 48 kHz audio.
        1 + max(i, Int(768 * pow(Double(i) / 64, 1.7)))
    }
    private let plan = vDSP_create_fftsetup(exponent, FFTRadix(kFFTRadix2))
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                     count: size, isHalfWindow: false)
    private var left = [Float](repeating: 0, count: size)
    private var right = [Float](repeating: 0, count: size)
    private var frame = [Float](repeating: 0, count: size)
    private var packed = [Float](repeating: 0, count: size)
    private var power = [Float](repeating: 0, count: size / 2)
    private var nextUpdate: TimeInterval = 0

    deinit {
        if let plan { vDSP_destroy_fftsetup(plan) }
    }

    func consume(_ buffers: UnsafeMutableAudioBufferListPointer, now: TimeInterval) -> [Float]? {
        guard buffers.count == 1 || buffers.count == 2 else { return nil }
        let a = buffers[0], b = buffers[buffers.count - 1]
        let stride = Int(a.mNumberChannels)
        guard stride == 1 || (stride == 2 && buffers.count == 1),
              b.mNumberChannels == a.mNumberChannels, a.mDataByteSize == b.mDataByteSize,
              let l = a.mData?.assumingMemoryBound(to: Float.self),
              let r = b.mData?.assumingMemoryBound(to: Float.self) else { return nil }
        let frames = Int(a.mDataByteSize) / MemoryLayout<Float>.stride / stride
        guard frames > 0 else { return nil }
        Self.append(l, frames: frames, stride: stride, to: &left)
        Self.append(r + (stride - 1), frames: frames, stride: stride, to: &right)
        guard now >= nextUpdate, let plan else { return nil }
        nextUpdate = now + 1.0 / 15
        var levels = [Float]()
        levels.reserveCapacity(128)
        analyze(left, plan: plan, into: &levels)
        analyze(right, plan: plan, into: &levels)
        return levels
    }

    private static func append(_ source: UnsafePointer<Float>, frames: Int, stride: Int, to samples: inout [Float]) {
        let count = min(frames, size)
        samples.withUnsafeMutableBufferPointer { buffer in
            let dest = buffer.baseAddress!
            memmove(dest, dest + count, (size - count) * MemoryLayout<Float>.stride)
            for i in 0..<count {
                dest[size - count + i] = source[(frames - count + i) * stride]
            }
        }
    }

    private func analyze(_ samples: [Float], plan: FFTSetup, into levels: inout [Float]) {
        let half = Self.size / 2
        vDSP.multiply(samples, window, result: &frame)
        packed.withUnsafeMutableBufferPointer { storage in
            var split = DSPSplitComplex(realp: storage.baseAddress!, imagp: storage.baseAddress! + half)
            frame.withUnsafeBytes { bytes in
                vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
            }
            vDSP_fft_zrip(plan, &split, 1, Self.exponent, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
        }
        for i in 0..<64 {
            let peak = power[Self.bands[i]..<Self.bands[i + 1]].max() ?? 0
            let amplitude = sqrt(peak) / Float(half)
            levels.append(amplitude.isFinite ? min(1, sqrt(amplitude)) : 0)
        }
    }
}
