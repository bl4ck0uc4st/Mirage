import Foundation
import JavaScriptCore
import Testing
@testable import Mirage

struct DesktopMusicTests {
    private func song(_ source: MusicPlayer, _ title: String, pos: Double = 5) -> MusicTrack? {
        MusicTrack(player: source, title: title, artist: "Test", album: "Mix", cover: "", duration: 90, position: pos)
    }

    @Test func selectPlayingSourcesAndClearTerminatedPlayers() {
        var selection = MusicSelection()
        var settings = CyberDeckSettings()
        #expect(settings.musicPlayers.isEmpty)
        settings.spotifyEnabled = true
        settings.appleMusicEnabled = true
        settings.browserMusicEnabled = true
        let all = settings.musicPlayers
        selection.update(.spotify, track: song(.spotify, "One"))
        #expect(selection.current(for: all)?.title == "One")
        selection.update(.apple, track: song(.apple, "Two"))
        selection.update(.spotify, track: song(.spotify, "One", pos: 8))
        #expect(selection.current(for: all)?.player == .apple)
        selection.update(.youtube, track: song(.youtube, "Three"))
        #expect(selection.current(for: all)?.player == .youtube)
        #expect(selection.current(for: [.spotify])?.position == 8)
        selection.update(.youtube, track: nil)
        selection.update(.apple, track: nil)
        #expect(selection.current(for: all)?.player == .spotify)
        settings.hiddenPanels.insert(.media)
        #expect(selection.current(for: settings.musicPlayers) == nil)
        selection.update(.spotify, track: nil)
        #expect(selection.current(for: all) == nil)
    }

    @Test func onlySupportedArtAndFiniteValuesReachTheProject() {
        #expect(MusicTrack.safeCover("https://i.scdn.co/image/cover", player: .spotify) != "")
        for url in ["file:///music.jpg", "https://i.scdn.co.invalid/", "https://i.scdn.co@other.example/"] {
            #expect(MusicTrack.safeCover(url, player: .spotify) == "")
        }
        #expect(song(.spotify, "   ") == nil)
        #expect(song(.apple, "Song", pos: .infinity)?.position == 0)
        #expect(song(.apple, "Song", pos: 999)?.position == 90)
        #expect(PlayerReader.youtubeTrack("idle") == nil)
    }

    @Test func browserReadsOnlyAnActiveYouTubeMusicPlayer() throws {
        let js = try #require(JSContext())
        js.evaluateScript("""
        const location = {origin:"https://music.youtube.com"};
        const v = {paused:false, ended:false, readyState:4, volume:0.8, currentTime:10, duration:119};
        const document = {querySelector:()=>v};
        const navigator = {mediaSession:{metadata:{title:"Test Song",artist:"Artist"}}};
        """)
        func result() -> String { js.evaluateScript(PlayerReader.youtubeStatus).toString() }
        let track = try #require(PlayerReader.youtubeTrack(result()))
        #expect(track.player == .youtube && track.title == "Test Song")
        #expect(track.position == 10 && track.duration == 119)
        js.evaluateScript("v.paused = true")
        #expect(result() == "idle")
        js.evaluateScript("v.paused = false; v.ended = true")
        #expect(result() == "idle")
        js.evaluateScript("v.ended = false; location.origin = 'https://music.youtube.com.example.com'")
        #expect(result() == "idle")
    }

    @Test func mediaCallbacksCoverPlayingAndIdleStatesAndDisableLookup() throws {
        let js = try #require(JSContext())
        js.evaluateScript("""
        const window = globalThis, location = {protocol:'file:'}, CONFIG = {lyrics:'lrclib'};
        const document = {getElementById:()=>null};
        const clearTimeout=()=>{}, setTimeout=()=>{};
        let title = '', duration = 0, state = 0, bars = 0, lookup = true, audioWarned = false;
        const lines = [];
        const logger = window.log = message => lines.push(message);
        """)
        js.evaluateScript(CyberDeckMedia.script)
        js.evaluateScript("""
        wallpaperRegisterMediaStatusListener(v=>{if (!v.enabled) title=''});
        wallpaperRegisterMediaPlaybackListener(v=>state=v.state);
        wallpaperRegisterMediaPropertiesListener(v=>{
            title=v.title;
            lookup=CONFIG.lyrics!=='off';
            log('MEDIA ' + title + ' - ' + v.artist);
            log('WEATHER loaded');
        });
        wallpaperRegisterMediaTimelineListener(v=>duration=v.duration);
        wallpaperRegisterAudioListener(v=>bars=v.length)
        """)
        let track = try #require(song(.spotify, "A 'quote' and 🌙"))
        js.setObject(track.payload, forKeyedSubscript: "song" as NSString)
        js.evaluateScript("__mirageDeck.update(song);__mirageDeck.levels(new Array(128).fill(0.1))")
        #expect(js.evaluateScript("!lookup && title===song.title && duration===90 && state===1 && bars===128").toBool())
        #expect(js.evaluateScript("audioWarned && window.log===logger").toBool())
        #expect(js.evaluateScript("lines.join('|')").toString() == "MEDIA Spotify|WEATHER loaded")
        js.evaluateScript("__mirageDeck.update(null)")
        #expect(js.evaluateScript("state===0 && title===''").toBool())
        #expect(js.exception == nil)
    }
}
