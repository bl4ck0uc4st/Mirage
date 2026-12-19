import AppKit

enum MusicPlayer: String, CaseIterable, Hashable, Sendable {
    case spotify = "Spotify"
    case apple = "Music"
    case youtube = "YouTube Music"

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .apple: return "com.apple.Music"
        case .youtube: return "com.google.Chrome"
        }
    }
}

struct MusicTrack: Equatable, Sendable {
    let player: MusicPlayer
    let title, artist, album, cover: String
    let duration, position: Double

    init?(player: MusicPlayer, title: String, artist: String, album: String, cover: String,
          duration: Double, position: Double) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        self.player = player
        self.title = String(name.prefix(384))
        self.artist = String(artist.prefix(384))
        self.album = String(album.prefix(384))
        self.cover = Self.safeCover(cover, player: player)
        self.duration = duration.isFinite ? max(0, duration) : 0
        let now = position.isFinite ? max(0, position) : 0
        self.position = self.duration > 0 ? min(self.duration, now) : now
    }

    static func safeCover(_ value: String, player: MusicPlayer) -> String {
        guard value.utf8.count < 2048, let url = URL(string: value),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return "" }
        switch player {
        case .spotify: return ["i.scdn.co", "image-cdn-ak.spotifycdn.com", "image-cdn-fa.spotifycdn.com"].contains(host) ? value : ""
        case .youtube: return ["lh3.googleusercontent.com", "yt3.ggpht.com", "i.ytimg.com"].contains(host) ? value : ""
        case .apple: return ""
        }
    }

    var payload: [String: Any] {
        ["title": title, "artist": artist, "albumTitle": album, "thumbnail": cover,
         "duration": duration, "position": position, "source": player.rawValue]
    }
}

extension CyberDeckSettings {
    var musicPlayers: Set<MusicPlayer> {
        guard !hiddenPanels.contains(.media) else { return [] }
        var players = Set<MusicPlayer>()
        if spotifyEnabled { players.insert(.spotify) }
        if appleMusicEnabled { players.insert(.apple) }
        if browserMusicEnabled { players.insert(.youtube) }
        return players
    }
}

/// Read-only Apple events are addressed to a running process, never an application URL.
/// Quitting a player during a request cannot relaunch it. No script or selector comes from the wallpaper.
struct PlayerReader {
    private typealias Descriptor = NSAppleEventDescriptor
    private let target: Descriptor

    init(pid: pid_t) { target = Descriptor(processIdentifier: pid) }

    enum Failure: Error { case unavailable, automation, browser }

    private static func code(_ name: String) -> UInt32 {
        precondition(name.utf8.count == 4)
        return name.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func specifier(_ type: String, _ form: String, _ data: Descriptor, in parent: Descriptor?) throws -> Descriptor {
        let value = Descriptor.record()
        value.setDescriptor(Descriptor(typeCode: Self.code(type)), forKeyword: Self.code("want"))
        value.setDescriptor(Descriptor(enumCode: Self.code(form)), forKeyword: Self.code("form"))
        value.setDescriptor(data, forKeyword: Self.code("seld"))
        value.setDescriptor(parent ?? Descriptor.null(), forKeyword: Self.code("from"))
        guard let spec = value.coerce(toDescriptorType: Self.code("obj ")) else { throw Failure.unavailable }
        return spec
    }

    private func property(_ name: String, in parent: Descriptor? = nil) throws -> Descriptor {
        try specifier("prop", "prop", Descriptor(typeCode: Self.code(name)), in: parent)
    }

    private func query(_ specifier: Descriptor, browserStatus: Bool = false) throws -> Descriptor {
        let event = Descriptor(eventClass: Self.code(browserStatus ? "CrSu" : "core"),
                               eventID: Self.code(browserStatus ? "ExJa" : "getd"),
                               targetDescriptor: target, returnID: -1, transactionID: 0)
        event.setParam(specifier, forKeyword: Self.code("----"))
        if browserStatus {
            event.setParam(Descriptor(string: Self.youtubeStatus), forKeyword: Self.code("JvSc"))
        }
        let response: Descriptor
        do { response = try event.sendEvent(options: [.waitForReply], timeout: 1.5) }
        catch {
            if [-1743, -1744].contains((error as NSError).code) { throw Failure.automation }
            throw error
        }
        let error = response.paramDescriptor(forKeyword: Self.code("errn"))?.int32Value ?? 0
        if error == -1743 || error == -1744 { throw Failure.automation }
        guard error == 0, let result = response.paramDescriptor(forKeyword: Self.code("----")) else {
            throw browserStatus ? Failure.browser : Failure.unavailable
        }
        return result
    }

    func current(_ player: MusicPlayer) throws -> MusicTrack? {
        if player == .youtube { return try youtubeMusic() }
        guard try query(property("pPlS")).enumCodeValue == Self.code("kPSP") else { return nil }
        let current = try property("pTrk")
        let title = try query(property("pnam", in: current)).stringValue ?? ""
        let artist = (try? query(property("pArt", in: current)).stringValue) ?? ""
        let album = (try? query(property("pAlb", in: current)).stringValue) ?? ""
        let cover = player == .spotify ? (try? query(property("aUrl", in: current)).stringValue) ?? "" : ""
        let length = (try? query(property("pDur", in: current)).doubleValue) ?? 0
        let position = (try? query(property("pPos")).doubleValue) ?? 0
        // Spotify's desktop dictionary reports milliseconds. Music reports seconds.
        return MusicTrack(player: player, title: title, artist: artist, album: album, cover: cover,
                          duration: player == .spotify ? length / 1000 : length, position: position)
    }

    // Chrome evaluates both predicates. Only object references for regular windows and
    // music.youtube.com tabs are requested, never the titles or URLs of unrelated tabs.
    private func matching(_ type: String, _ field: String, _ operation: String,
                          _ text: String, in parent: Descriptor? = nil) throws -> [Descriptor] {
        let comparison = Descriptor.record()
        let examined = Descriptor(descriptorType: Self.code("exmn"), data: Data())
        comparison.setDescriptor(try property(field, in: examined), forKeyword: Self.code("obj1"))
        comparison.setDescriptor(Descriptor(enumCode: Self.code(operation)), forKeyword: Self.code("relo"))
        comparison.setDescriptor(Descriptor(string: text), forKeyword: Self.code("obj2"))
        guard let predicate = comparison.coerce(toDescriptorType: Self.code("cmpd")) else { throw Failure.unavailable }
        let result = try query(specifier(type, "test", predicate, in: parent))
        guard result.numberOfItems > 0 else { return [] }
        return (1...min(24, result.numberOfItems)).compactMap { result.atIndex($0) }
    }

    private func youtubeMusic() throws -> MusicTrack? {
        for window in try matching("cwin", "mode", "=   ", "normal") {
            for tab in try matching("CrTb", "URL ", "bgwt", "https://music.youtube.com/", in: window) {
                guard let result = try query(tab, browserStatus: true).stringValue, result.utf8.count < 16384 else {
                    throw Failure.browser
                }
                if result == "idle" { continue }
                guard let track = Self.youtubeTrack(result) else { throw Failure.browser }
                return track
            }
        }
        return nil
    }

    static func youtubeTrack(_ result: String) -> MusicTrack? {
        struct Song: Decodable { let title, artist, album, cover: String; let duration, position: Double }
        guard result.utf8.count < 16384,
              let song = try? JSONDecoder().decode(Song.self, from: Data(result.utf8)) else { return nil }
        return MusicTrack(player: .youtube, title: song.title, artist: song.artist, album: song.album,
                          cover: song.cover, duration: song.duration, position: song.position)
    }

    // Read the current media session only. Recheck the origin in case the tab navigated.
    static let youtubeStatus = #"""
    (() => {
      if (location.origin !== 'https://music.youtube.com') return 'idle';
      const v = document.querySelector('video, audio');
      if (!v || v.paused || v.ended || v.muted || v.volume === 0 || v.readyState < 2) return 'idle';
      const m = navigator.mediaSession?.metadata;
      const title = m?.title || document.querySelector('ytmusic-player-bar .title')?.textContent?.trim();
      if (!title) return 'idle';
      return JSON.stringify({title, artist:m?.artist || '', album:m?.album || '',
        cover:m?.artwork?.at(-1)?.src || '', duration:Number.isFinite(v.duration) ? v.duration : 0,
        position:v.currentTime || 0});
    })()
    """#
}
