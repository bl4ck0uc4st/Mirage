import SwiftUI

/// Hand-picked places to download live wallpapers. Mirage opens them in your browser;
/// you download the file and drop it in.
struct WallpaperSource: Identifiable {
    let name: String
    let url: URL
    let blurb: String
    let tags: [String]
    let symbol: String
    let colors: [Color]

    var id: String { name }
    var host: String { url.displayHost ?? url.absoluteString }

    static let all: [WallpaperSource] = [
        WallpaperSource(
            name: "MotionBGs",
            url: URL(string: "https://motionbgs.com")!,
            blurb: "Thousands of free animated wallpapers (anime, games, scenery), most with HD and 4K MP4 downloads.",
            tags: ["Anime", "Games", "4K"],
            symbol: "sparkles.rectangle.stack",
            colors: [Color(red: 0.36, green: 0.27, blue: 0.95), Color(red: 0.13, green: 0.68, blue: 0.95)]
        ),
        WallpaperSource(
            name: "MoeWalls",
            url: URL(string: "https://moewalls.com")!,
            blurb: "Anime and game live wallpapers, from 1080p up to 4K and ultrawide sizes.",
            tags: ["Anime", "Games", "Ultrawide"],
            symbol: "moon.stars.fill",
            colors: [Color(red: 0.93, green: 0.33, blue: 0.56), Color(red: 0.55, green: 0.29, blue: 0.93)]
        ),
        WallpaperSource(
            name: "Wallsflow",
            url: URL(string: "https://wallsflow.com")!,
            blurb: "Free HD and 4K MP4 loops: anime, games, cars, space and more. Signing in lifts the download limit.",
            tags: ["Anime", "Cars", "4K"],
            symbol: "water.waves",
            colors: [Color(red: 0.22, green: 0.16, blue: 0.52), Color(red: 0.95, green: 0.45, blue: 0.45)]
        ),
        WallpaperSource(
            name: "DesktopHut",
            url: URL(string: "https://www.desktophut.com")!,
            blurb: "A community library of 3,000+ live wallpapers, from calm scenery to action loops.",
            tags: ["Community", "MP4"],
            symbol: "person.3.fill",
            colors: [Color(red: 0.98, green: 0.55, blue: 0.22), Color(red: 0.92, green: 0.27, blue: 0.35)]
        ),
        WallpaperSource(
            name: "MyLiveWallpapers",
            url: URL(string: "https://mylivewallpapers.com")!,
            blurb: "Anime, game, movie and music loops in MP4 and WebM.",
            tags: ["MP4", "WebM"],
            symbol: "play.square.stack.fill",
            colors: [Color(red: 0.13, green: 0.72, blue: 0.62), Color(red: 0.09, green: 0.42, blue: 0.75)]
        ),
        WallpaperSource(
            name: "Pixabay Videos",
            url: URL(string: "https://pixabay.com/videos/search/loop/")!,
            blurb: "Royalty-free HD and 4K clips. This link searches “loop” for ones that repeat seamlessly.",
            tags: ["Free license", "Nature", "Abstract"],
            symbol: "leaf.fill",
            colors: [Color(red: 0.20, green: 0.70, blue: 0.38), Color(red: 0.08, green: 0.48, blue: 0.40)]
        ),
        WallpaperSource(
            name: "Mixkit",
            url: URL(string: "https://mixkit.co/free-stock-video/")!,
            blurb: "Free 4K stock footage with no watermark and no sign-up.",
            tags: ["No sign-up", "4K"],
            symbol: "film.stack",
            colors: [Color(red: 0.55, green: 0.32, blue: 0.95), Color(red: 0.93, green: 0.40, blue: 0.70)]
        ),
        WallpaperSource(
            name: "Coverr",
            url: URL(string: "https://coverr.co/stock-video-footage/looped")!,
            blurb: "Free looped stock footage, made to repeat cleanly as a background.",
            tags: ["Seamless loops", "Free"],
            symbol: "repeat",
            colors: [Color(red: 0.10, green: 0.55, blue: 0.95), Color(red: 0.36, green: 0.30, blue: 0.90)]
        ),
        WallpaperSource(
            name: "Pexels Videos",
            url: URL(string: "https://www.pexels.com/videos/")!,
            blurb: "A huge library of free stock video, good for calm, minimal backgrounds.",
            tags: ["Free license", "Minimal"],
            symbol: "camera.aperture",
            colors: [Color(red: 0.05, green: 0.62, blue: 0.55), Color(red: 0.10, green: 0.35, blue: 0.40)]
        ),
    ]

    private static let workshop = "https://steamcommunity.com/workshop/browse/?appid=431960&requiredtags%5B%5D="
    static let workshopScenes = URL(string: workshop + "Scene")!
    static let workshopVideos = URL(string: workshop + "Video")!
    static let workshopWeb = URL(string: workshop + "Web")!
    static let workshopClocks = URL(string: workshop + "Web&searchtext=clock")!
    static let steamCMDGuide = URL(string: "https://developer.valvesoftware.com/wiki/SteamCMD")!
    static let steamCMDArchive = URL(string: "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_osx.tar.gz")!
}
