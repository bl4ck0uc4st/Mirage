import AVFoundation
import Foundation

/// A separate pool for each desktop engine. Previews never join the pool.
@MainActor
final class DesktopVideoSessions {
    private struct Key: Hashable {
        let wallpaperID: UUID
        let url: URL
    }

    private struct Entry {
        weak var session: NativeVideoSession?
    }

    private var sessions: [Key: Entry] = [:]

    func makeRenderer(for source: MediaSource, id: UUID, options: PlaybackOptions) -> RendererView {
        guard case .video(let url) = source else {
            return RendererView.make(for: source, options: options)
        }
        let key = Key(wallpaperID: id, url: url)
        if let existing = sessions[key]?.session {
            return VideoRendererView(session: existing, options: options)
        }
        sessions = sessions.filter { $0.value.session != nil }
        let session = NativeVideoSession(url: url)
        sessions[key] = Entry(session: session)
        return VideoRendererView(session: session, options: options)
    }
}

/// Each screen keeps its own layer and scaling, while a single AVFoundation
/// queue decodes the original asset. Covered layers stay in sync with a live peer.
@MainActor
final class NativeVideoSession {
    private struct Output {
        var playing = false
        var volume: Float = 0
        var speed: Float = 1
    }

    private let player = AVQueuePlayer()
    private var outputs: [ObjectIdentifier: Output] = [:]
    private var looper: AVPlayerLooper?
    private var preparation: Task<Void, Never>?

    init(url: URL) {
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.isMuted = true

        // Probe asynchronously so a dismissed preview never builds a loop queue.
        preparation = Task { @MainActor [weak self] in
            let asset = AVURLAsset(url: url)
            guard !Task.isCancelled,
                  let duration = try? await asset.load(.duration), duration.seconds.isFinite,
                  duration.seconds > 0, !Task.isCancelled, let self else { return }
            self.looper = AVPlayerLooper(player: self.player, templateItem: AVPlayerItem(asset: asset))
            self.synchronize()
        }
    }

    func attach(_ layer: AVPlayerLayer) {
        outputs[ObjectIdentifier(layer)] = Output()
        layer.player = player
    }

    func apply(_ options: PlaybackOptions, to layer: AVPlayerLayer) {
        let key = ObjectIdentifier(layer)
        outputs[key]?.speed = Float(min(max(options.speed, 0.25), 2))
        outputs[key]?.volume = Float(min(max(options.volume, 0), 1))
        synchronize()
    }

    func setPlaying(_ playing: Bool, on layer: AVPlayerLayer) {
        let key = ObjectIdentifier(layer)
        guard outputs[key]?.playing != playing else { return }
        outputs[key]?.playing = playing
        synchronize()
    }

    private func synchronize() {
        // PlaybackPolicy grants sound to a single screen. A silent mirror should
        // never mute the owner or pause the shared queue.
        let active = outputs.values.lazy.filter(\.playing)
        let volume = active.map(\.volume).max() ?? outputs.values.lazy.map(\.volume).max() ?? 0
        if player.volume != volume { player.volume = volume }
        if player.isMuted != (volume < 0.01) { player.isMuted = volume < 0.01 }
        guard looper != nil else { return }
        let rate = active.first?.speed ?? 0
        if player.rate != rate { player.rate = rate }
    }

    func detach(_ layer: AVPlayerLayer) {
        layer.player = nil
        outputs[ObjectIdentifier(layer)] = nil
        guard outputs.isEmpty else {
            synchronize()
            return
        }
        preparation?.cancel()
        preparation = nil
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}
