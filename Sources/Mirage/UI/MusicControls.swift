import SwiftUI

struct MusicControls: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var library: LibraryStore
    @LocalState private var status: [String: String] = [:]

    var body: some View {
        if let settings = wallpaper.cyberDeckSettings {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Now playing")
                if settings.hiddenPanels.contains(.media) {
                    Text("Enable Media under Panels & performance to show songs.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Toggle("Spotify", isOn: option(\.spotifyEnabled))
                    Toggle("Apple Music", isOn: option(\.appleMusicEnabled))
                    Toggle("YouTube Music in Chrome", isOn: option(\.browserMusicEnabled))
                    if settings.spotifyEnabled {
                        DisclosureGroup("Spotify visualizer") {
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle("React to Spotify audio", isOn: option(\.spotifySpectrumEnabled))
                                Text("Uses Screen & System Audio Recording permission to analyze Spotify audio on this Mac. No audio is saved.")
                                    .font(.caption).foregroundStyle(.secondary)
                                if settings.spotifySpectrumEnabled, let warning = status["spectrum"] {
                                    Text(warning).font(.caption).foregroundStyle(.orange)
                                }
                            }.padding(.top, 6)
                        }
                    }
                    if let active = status["active"], settings.musicPlayers.contains(where: { $0.rawValue == active }) {
                        Label("Playing from " + active, systemImage: "music.note").font(.caption)
                    }
                    ForEach(MusicPlayer.allCases, id: \.self) { player in
                        if settings.musicPlayers.contains(player), let error = status[player.rawValue] {
                            Text(message(player, error)).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Text("The active song appears on your desktop and in screen shares. Allow Mirage to read playback when macOS asks. Lyrics lookups are off.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .miragePanel()
            .onReceive(DistributedNotificationCenter.default().publisher(for: EngineLink.Message.musicStatus.name)
                .receive(on: RunLoop.main)) { note in
                    status = note.userInfo as? [String: String] ?? [:]
                }
            .onAppear { EngineLink.post(.musicRequest) }
        }
    }

    private func message(_ player: MusicPlayer, _ code: String) -> String {
        if code == "automation" {
            return "Allow Mirage to read \(player == .youtube ? "Chrome" : player.rawValue) in System Settings → Privacy & Security → Automation, then toggle this source off and on."
        }
        if code == "browser" { return "Chrome blocked the YouTube Music playback check. Only tabs on music.youtube.com are supported." }
        return "Unable to read playback from \(player.rawValue)."
    }

    private func option(_ key: WritableKeyPath<CyberDeckSettings, Bool>) -> Binding<Bool> {
        Binding(get: { wallpaper.cyberDeckSettings?[keyPath: key] ?? false }, set: { enabled in
            library.update(wallpaper.id) { item in
                item.updateCyberDeck {
                    $0[keyPath: key] = enabled
                    if !$0.spotifyEnabled { $0.spotifySpectrumEnabled = false }
                }
            }
        })
    }
}
