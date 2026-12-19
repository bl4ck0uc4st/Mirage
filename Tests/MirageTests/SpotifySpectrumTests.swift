import AVFoundation
import Testing
@testable import Mirage

struct SpotifySpectrumTests {
    private func tones(interleaved: Bool) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: interleaved))
        let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_048))
        audio.frameLength = audio.frameCapacity
        let pcm = try #require(audio.floatChannelData)
        let stride = audio.stride
        for i in 0..<Int(audio.frameLength) {
            let phase = 2 * Double.pi * Double(i) / 48_000
            pcm[0][i * stride] = Float(sin(phase * 188))
            pcm[interleaved ? 0 : 1][i * stride + stride - 1] = Float(0.5 * sin(phase * 6_000))
        }
        return audio
    }

    @Test func separatesStereoTonesAndThrottlesUpdates() throws {
        let analyzer = SpotifySpectrumAnalyzer()
        let planar = try tones(interleaved: false)
        let packed = try tones(interleaved: true)
        let first = try #require(analyzer.consume(.init(planar.mutableAudioBufferList), now: 0))
        #expect(first.count == 128)
        #expect(first.allSatisfy { $0.isFinite && (0...1).contains($0) })
        #expect(first[..<12].contains { $0 > 0.8 })
        #expect(first[12..<64].allSatisfy { $0 < 0.1 })
        #expect(first[64..<80].allSatisfy { $0 < 0.1 })
        #expect(first[80...].contains { $0 > 0.6 })
        #expect(analyzer.consume(.init(packed.mutableAudioBufferList), now: 0.05) == nil)
        #expect(analyzer.consume(.init(packed.mutableAudioBufferList), now: 0.07) == first)
    }

    @Test func silenceClearsBothChannelsAcrossShortBuffers() throws {
        let analyzer = SpotifySpectrumAnalyzer()
        let audio = try tones(interleaved: false)
        _ = analyzer.consume(.init(audio.mutableAudioBufferList), now: 0)
        audio.frameLength = 512
        let pcm = try #require(audio.floatChannelData)
        for i in 0..<512 {
            pcm[0][i] = 0
            pcm[1][i] = 0
        }
        for i in 1...3 {
            _ = analyzer.consume(.init(audio.mutableAudioBufferList), now: Double(i) / 100)
        }
        let levels = analyzer.consume(.init(audio.mutableAudioBufferList), now: 0.1)
        #expect(levels == [Float](repeating: 0, count: 128))
    }
}
