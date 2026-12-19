import AppKit

/// Prefer the player that most recently started a song. When it stops the
/// previous player can take over, but a paused or terminated app never can.
struct MusicSelection {
    private(set) var tracks: [MusicPlayer: MusicTrack] = [:]
    private var recent: [MusicPlayer] = []

    mutating func update(_ player: MusicPlayer, track: MusicTrack?) {
        let previous = tracks[player]
        tracks[player] = track
        if previous?.title != track?.title || previous?.artist != track?.artist || track == nil {
            recent.removeAll { $0 == player }
            if track != nil { recent.insert(player, at: 0) }
        }
    }

    func current(for allowed: Set<MusicPlayer>) -> MusicTrack? {
        recent.first(where: allowed.contains).flatMap { tracks[$0] }
    }
}

/// A single reader for the desktop, shared across displays. No album or song names
/// are stored in settings or sent over distributed notifications.
@MainActor
final class DesktopMusic {
    static let shared = DesktopMusic()

    struct Client {
        var players: Set<MusicPlayer>
        var spectrum: Bool
        let receive: (MusicTrack?) -> Void
        let levels: ([Float]) -> Void
    }

    private var clients: [UUID: Client] = [:]
    private var readers: [MusicPlayer: Task<Void, Never>] = [:]
    private var processes: [MusicPlayer: pid_t] = [:]
    private var selection = MusicSelection()
    private var observers: [NSObjectProtocol] = []
    private var subscriptions: [NSObjectProtocol] = []
    private var failures: [MusicPlayer: String] = [:]
    private var spectrum = SpotifySpectrum()
    private var spectrumPID: pid_t?
    private var spectrumError: String?

    private init() {}

    func set(_ client: Client?, for id: UUID) {
        guard client != nil || clients[id] != nil else { return }
        clients[id] = client
        if clients.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for observer in observers { center.removeObserver(observer) }
            observers.removeAll()
            for observer in subscriptions { DistributedNotificationCenter.default().removeObserver(observer) }
            subscriptions.removeAll()
        } else if observers.isEmpty {
            installObservers()
        }
        if !clients.values.contains(where: { $0.spectrum }) { spectrumError = nil }
        refreshPlayers()
        publish()
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshPlayers() }
            })
        }
        // Notifications only wake the reader. Trust the signed-in player's own state.
        let events: [(MusicPlayer, String)] = [(.spotify, "com.spotify.client.PlaybackStateChanged"),
                                               (.apple, "com.apple.Music.playerInfo")]
        for (source, name) in events {
            subscriptions.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.wake(source) }
                })
        }
        subscriptions.append(DistributedNotificationCenter.default().addObserver(
            forName: EngineLink.Message.musicRequest.name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sendStatus() }
            })
    }

    private func wake(_ player: MusicPlayer) {
        guard let pid = processes[player], failures[player] == nil else { return }
        start(player, pid: pid)
    }

    private func refreshPlayers() {
        let wanted = clients.values.reduce(into: Set<MusicPlayer>()) { $0.formUnion($1.players) }
        for player in MusicPlayer.allCases {
            let running = wanted.contains(player) ? NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID)
                .first { !$0.isTerminated } : nil
            let pid = running?.processIdentifier
            guard processes[player] != pid else { continue }
            readers.removeValue(forKey: player)?.cancel()
            selection.update(player, track: nil)
            processes[player] = pid
            failures[player] = nil
            if let pid { start(player, pid: pid) }
            publish()
        }
    }

    private func start(_ player: MusicPlayer, pid: pid_t) {
        readers[player]?.cancel()
        readers[player] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // A player may still be starting when the desktop or a new display
                // appears. Wait for it without losing the launch notification.
                if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                   app.bundleIdentifier == player.bundleID, !app.isFinishedLaunching {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                // Apple event IPC (including any system permission prompt) must not block the UI.
                let result = await Task.detached(priority: .utility) {
                    Result { try PlayerReader(pid: pid).current(player) }
                }.value
                guard let self, !Task.isCancelled, self.processes[player] == pid else { return }
                guard let app = NSRunningApplication(processIdentifier: pid),
                      !app.isTerminated, app.bundleIdentifier == player.bundleID else {
                    self.refreshPlayers()
                    return
                }
                let previous = self.selection.tracks[player]
                var delay = 3.0
                switch result {
                case .success(let track):
                    self.failures[player] = nil
                    self.selection.update(player, track: track)
                    if previous != track { self.publish() }
                    if track == nil && player != .youtube { delay = 6 }
                case .failure(let error):
                    self.selection.update(player, track: nil)
                    switch error {
                    case PlayerReader.Failure.automation: self.failures[player] = "automation"
                    case PlayerReader.Failure.browser: self.failures[player] = "browser"
                    default: self.failures[player] = "unavailable"
                    }
                    self.publish()
                    // Do not repeat denied requests. Re-enable the source to retry.
                    if self.failures[player] == "automation" { return }
                    delay = 12
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func publish() {
        var wantsSpectrum = false
        for client in clients.values {
            let track = selection.current(for: client.players)
            client.receive(track)
            if track?.player == .spotify && client.spectrum { wantsSpectrum = true }
        }
        let next = (wantsSpectrum && spectrumError == nil) ? processes[.spotify] : nil
        if spectrumPID != next {
            spectrum.stop()
            spectrumPID = next
            if next != nil {
                spectrum.start { [weak self] levels in
                    guard let self else { return }
                    for client in self.clients.values where client.spectrum &&
                        self.selection.current(for: client.players)?.player == .spotify {
                        client.levels(levels)
                    }
                } onFailure: { [weak self] message in
                    self?.spectrumPID = nil
                    self?.spectrumError = message
                    self?.sendStatus()
                }
            }
        }
        sendStatus(force: false)
    }

    private var lastStatus: [String: String]?
    private func sendStatus(force: Bool = true) {
        let wanted = clients.values.reduce(into: Set<MusicPlayer>()) { $0.formUnion($1.players) }
        var message = Dictionary(uniqueKeysWithValues: failures.map { ($0.key.rawValue, $0.value) })
        message["active"] = selection.current(for: wanted)?.player.rawValue ?? ""
        message["spectrum"] = spectrumError
        guard force || message != lastStatus else { return }
        lastStatus = message
        EngineLink.post(.musicStatus, message)
    }
}
