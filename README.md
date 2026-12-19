<p align="center"><img src="Resources/AppIcon-1024.png" width="128" alt="Mirage icon"></p>

# Mirage

Set a video, photo, live web page or compatible Wallpaper Engine project behind your Mac’s desktop icons. Close Mirage and the menu bar player keeps it running.

<p>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 5.9 or later" src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-2F80ED"></a>
  <a href="https://github.com/bl4ck0uc4st/Mirage/actions/workflows/build.yml"><img alt="Build" src="https://github.com/bl4ck0uc4st/Mirage/actions/workflows/build.yml/badge.svg"></a>
</p>

<!-- screenshots -->

## Highlights

- **Plays what you download.** MP4, MOV and M4V (H.264, HEVC, AV1), WebM, GIF, animated PNG and WebP, still images, websites, HTML folders, and compatible Wallpaper Engine Video, Web and 2D Scene projects.
- **Keeps playing after you quit.** The wallpaper runs in **Mirage Engine**, a small background player. Close the Mirage window or press ⌘Q and the wallpaper stays.
- **Easy on your battery.** Playback pauses by itself when windows cover the desktop, when your Mac is locked, asleep or running hot, in Low Power Mode, and (if you want) on battery.
- **Every display.** Use one wallpaper everywhere or a different one on each screen.
- **Looks right everywhere.** Mirage sets a matching still as your regular macOS wallpaper, so Mission Control, Space switches and the lock screen match.
- **Shuffle.** Change wallpaper every 15 minutes up to once a day, from your favorites or the whole library.
- **Steam Workshop.** Paste an item link in Discover. Mirage finds local copies and asks Steam to download missing items.
- **Clock and audio.** Use a web project’s own controls or add a clock and date to any wallpaper. Adjust sound per wallpaper, or mute everything from the sidebar.
- **Grid and list views.** Find wallpapers by name, site, format, resolution or Workshop ID. Start a silent preview when you want one.
- **Native playback.** The player uses AVFoundation for local movies and keeps the source file intact, including 4K and 8K HEVC. Smooth playback depends on your Mac, codec, bitrate and frame rate.

## Install

You need **macOS 14 Sonoma or later** and the **Xcode Command Line Tools 16 or newer**. The full Xcode app isn't required.

1. If you don't have the command line tools yet, open Terminal and run:

   ```bash
   xcode-select --install
   ```

2. Build and install (takes about a minute the first time):

   ```bash
   git clone https://github.com/bl4ck0uc4st/Mirage.git
   cd Mirage
   ./build.sh --install
   ```

   That builds the app, copies it to `/Applications` and opens it.
   (No Git? Use the green **Code** button → **Download ZIP**, unzip it, `cd` into the folder and run `./build.sh --install`.)

To update later, run `git pull && ./build.sh --install` in the same folder.

## Quick start

The empty library includes **Blue Hour**, an offline Web wallpaper. Click **Set Wallpaper** next to it for a working example with a live clock, date and optional, locally generated music. The music switch starts off.

1. **Find a wallpaper.** Open the **Discover** tab and pick a site, such as Wallsflow, MoeWalls or MotionBGs. Download an MP4.
2. **Add it.** Drag the file onto the Mirage window, or press ⌘O. Your first wallpaper goes straight onto your desktop.
3. **Switch.** Double-click any wallpaper in your library to set it. With more than one display, choose the screen in the inspector on the right.
4. **Quit Mirage.** The wallpaper keeps playing. Control it from the menu bar icon: pause, next wallpaper, favorites, open Mirage, or turn it off.

The [user guide](docs/USER_GUIDE.md) walks through every feature.

## Using Mirage

### Adding wallpapers

- Drag files or folders onto the window, or press **⌘O**.
- Right-click a video in Finder → **Open With** → **Mirage**.
- Drag a direct video link from your browser, or copy it and press **⌘V** in Mirage.
- **⌘L** adds a website as a wallpaper.
- GIFs, animated PNGs and WebPs are converted to MP4 once when you add them, which uses far less CPU and memory.
- Mirage keeps its own copy of each wallpaper, so you can delete the download afterwards.

### Quitting and turning off

Mirage is two apps in one bundle:

| | What it does | When it runs |
| --- | --- | --- |
| **Mirage** | The window: library, Discover and Settings. | Only while the window is open. ⌘Q or closing the window quits it and frees its memory. |
| **Mirage Engine** | Plays the wallpaper and owns the menu bar icon. No library window and no SwiftUI views, so it stays light. | While a wallpaper is set. It quits by itself when nothing is playing. |

To stop the wallpaper completely, choose **Turn Off Live Wallpaper** from the menu bar icon, from the **Playback** menu, or in **Settings**. Hold **⌥** in the Mirage menu and **Quit** becomes **Quit and Turn Off Live Wallpaper** (⌥⌘Q).

**Start live wallpaper at login** (Settings) starts only Mirage Engine; the window stays closed.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O | Add wallpapers |
| ⌘L | Add a website |
| ⌘V | Add a copied file or link |
| ⌘↩ | Set the selected wallpaper |
| ⌘D | Add to or remove from Favorites |
| ⇧⌘R | Show in Finder |
| ⌘⌫ | Remove from library |
| ⌘P | Pause or resume |
| ⌘J | Shuffle |
| ⌘1 / ⌘2 / ⌘3 | All Wallpapers / Favorites / Discover |
| ⌥⌘I | Show or hide the inspector |
| ⌘, | Settings |
| ⌘Q | Quit Mirage (the wallpaper keeps playing) |
| ⌥⌘Q | Quit and turn off the live wallpaper |

## Formats

| Type | Notes |
| --- | --- |
| MP4, MOV, M4V | H.264, HEVC, and AV1 on Macs that decode it. Hardware decoded, loops without a gap. |
| GIF, animated PNG and WebP | Converted once to MP4 when added. |
| WebM | Played through WebKit. |
| JPG, PNG, HEIC, WebP | Still wallpapers. |
| Websites and HTML folders | View-only on the desktop. |
| Wallpaper Engine folders | Drop the project folder or its `scene.pkg` file. Mirage supports Video, Web and selected 2D Scene projects. |

MKV and AVI files can't be played by macOS; download the MP4 version instead.

## Where to find wallpapers

The Discover tab links to all of these:

| Site | Good for |
| --- | --- |
| [MotionBGs](https://motionbgs.com) | Anime, games and scenery, most in HD and 4K |
| [MoeWalls](https://moewalls.com) | Anime and game loops, up to 4K and ultrawide |
| [Wallsflow](https://wallsflow.com) | Free HD and 4K MP4s: anime, games, cars, space |
| [DesktopHut](https://www.desktophut.com) | A large community library |
| [MyLiveWallpapers](https://mylivewallpapers.com) | Anime, game, movie and music loops |
| [Pixabay Videos](https://pixabay.com/videos/search/loop/) | Royalty-free clips that loop |
| [Mixkit](https://mixkit.co/free-stock-video/) | Free 4K stock footage, no sign-up |
| [Coverr](https://coverr.co/stock-video-footage/looped) | Looped footage made for backgrounds |
| [Pexels Videos](https://www.pexels.com/videos/) | Calm, minimal backgrounds |
| [Wallpaper Engine Workshop](https://steamcommunity.com/app/431960/workshop/) | Needs Wallpaper Engine; see below |

Check each site's license. Most allow personal use only.

### Steam Workshop

1. Sign in to Steam with an account that owns Wallpaper Engine. Open **Discover → Browse Workshop** and choose a Video, Web or Scene wallpaper.
2. Paste its link in Discover. Mirage checks for an existing copy and requests missing items through Steam. For a typed ID, press Return or click **Download**.
3. When **Downloaded** appears, click **Add**. Use **Show in Library** for an existing import. **Choose Folder** also accepts a custom Steam library project or a complete `431960` folder.
4. If Steam cannot start the download, expand **Manual download options** for the Steam console and [SteamCMD](https://developer.valvesoftware.com/wiki/SteamCMD) alternatives. Steam controls availability and handles sign-in.

**What carries over** — Video files keep their original pixels and embedded tracks. Web projects use WebKit with the author’s [property callbacks](https://docs.wallpaperengine.io/en/web/api/propertylistener.html), including supported switches for clocks, dates and music. Imported Wallpaper Engine projects with audio controls start at 25% volume. Your usual movies and live previews start silent.

**[Cyber Deck](https://steamcommunity.com/sharedfiles/filedetails/?id=3834380877)** has its own [controls in the library](docs/USER_GUIDE.md#cyber-deck). Edit six clocks, weather, panels and markets. Turn on **Now playing** sources to share song details from Spotify, Apple Music or YouTube Music in Chrome with the wallpaper. Spotify audio bars are optional.

**2D scenes** — Import a compatible `scene.pkg` or select **Add** in Discover. Open **Scenes → Scene controls** to customize supported clock, date, motion, light ray and lightning settings. Mirage reads the original image layers, masks and fonts. Native effects can look different from Wallpaper Engine. See the [scene guide](docs/USER_GUIDE.md#2d-scenes).

**What needs Wallpaper Engine** — [Wallpaper Engine has no native macOS version](https://help.wallpaperengine.io/en/functionality/linuxmacos.html). Mirage skips SceneScript, custom shaders, unsupported layers and Windows apps. If a packed scene cannot be rendered, Mirage checks for a separate background video or image and labels it in the inspector. Preview artwork stays out of the library.

## Battery and performance

- Each display gets a click-through desktop window. Native video uses AVFoundation and hardware decoding where available. Mirage never transcodes MP4, MOV, M4V or WebM files to create smaller playback copies.
- The library loads still thumbnails on demand, with a 24 MiB cache cost target. This limit applies to the thumbnail cache only. Live previews stop when hidden. Each wallpaper's optional date and time overlay updates once a minute.
- Playback pauses when windows cover the desktop (checked per display), when the screen is locked, asleep or showing the screen saver, in Low Power Mode, when the Mac is running hot, and optionally on battery.
- When the same wallpaper plays on several displays, only one plays sound.
- Mirage Engine never builds the library window, so with Mirage quit you're only running the player. Check it in Activity Monitor under **Mirage Engine**.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Start live wallpaper at login | On (set on the welcome screen) | Starts Mirage Engine at login. The window stays closed. |
| Match the macOS wallpaper | On | Sets a still from the live wallpaper as the regular wallpaper. |
| Hide desktop icons | Off | Draws the wallpaper above your desktop files. |
| Pause when windows cover the desktop | On | Full-screen apps and maximized windows hide the wallpaper anyway. |
| Pause in Low Power Mode | On | |
| Pause on battery power | Off | Plays again when you plug in. |
| Pause when your Mac is running hot | On | |
| Mute all wallpapers | Off | Overrides each wallpaper's sound level. |
| Change wallpaper | Never | Every 15 minutes, 30 minutes, hour, 3 hours or day. |
| Shuffle favorites only | On | Uses the whole library if you have fewer than two favorites. |

Choose **Desktop Overlay → Clock** for a per-wallpaper time, date or both. The inspector also offers compatible scaling, playback speed, sound and project controls.

## Troubleshooting

- **"Mirage can't be opened."** You built it on your Mac, so Gatekeeper normally allows it. If it complains, right-click Mirage in Applications → **Open**.
- **The wallpaper doesn't come back after restarting.** Turn on **Start live wallpaper at login** in Settings. If macOS asks, allow **Mirage Engine** in System Settings → General → Login Items & Extensions.
- **The background player is off.** Open **Settings → Background Playback**. If a wallpaper is assigned, click **Start Player**.
- **It says Paused or Waiting.** Something in the pause rules applies: windows covering the desktop, Low Power Mode, battery, or heat. The menu bar icon shows which one; change the rules in Settings.
- **A file won't add.** MKV and AVI aren't supported by macOS. If a scene lacks supported 2D layers or separate playable media, look for a Video or Web version.
- **Discover can't see Downloads.** Allow Mirage in System Settings → Privacy & Security → Files and Folders. Rebuilding the app can make macOS ask again.
- **The lock screen isn't animated.** On purpose. On macOS 26 that needs editing Apple's private wallpaper catalog, which can break between updates. The lock screen shows the matching still instead.
- **Screen Time counts Mirage Engine as always open.** Its wallpaper window is always on screen. Every live wallpaper app on macOS has this quirk.
- **`swift: command not found` when building.** Install the command line tools with `xcode-select --install`.

## How it works

```mermaid
flowchart LR
    subgraph bundle["Mirage.app"]
        windowApp["Mirage<br/>library window"]
        engineApp["Mirage Engine<br/>background player"]
    end
    windowApp <-->|what plays where| stateFile[("state.json")]
    engineApp <--> stateFile
    windowApp -->|saves| libraryFile[("library.json<br/>and media files")]
    libraryFile -->|reads| engineApp
    windowApp -.->|nudges| engineApp
    engineApp -.->|status| windowApp
    engineApp --> desktopWindows["Desktop windows<br/>one per display"]
    engineApp --> menuIcon["Menu bar icon"]
```

Both apps are built from the same Swift program. The copy inside `Contents/Library/LoginItems` has its own bundle ID and starts as Mirage Engine. The window writes what should play to `state.json` and sends a distributed notification; the engine plays it and reports its status back. Details are in [How it works](docs/HOW_IT_WORKS.md).

## Project layout

```
Sources/Mirage/
  App/      app lifecycle, menus, and Mirage Engine's menu bar menu
  Engine/   Mirage Engine (background player), the link between it and the window app,
            desktop windows, renderers (video, web, image), pause rules, power and coverage monitoring
  Import/   importing and converting files, thumbnails, Downloads scanner
  Model/    wallpaper model, library storage, preferences, app state
  UI/       SwiftUI views
Resources/  Info.plist, Engine-Info.plist and the app icon
scripts/    make_icon.py (redraws the icon; needs Python with cairocffi and Pillow)
docs/       user guide, how it works, images
```

Where things live on your Mac:

- Library: `~/Library/Application Support/Mirage` (wallpapers, thumbnails, stills, `library.json`, `state.json`)
- Settings: `defaults read io.github.bl4ck0uc4st.Mirage`

## Uninstall

Open the installed copy and choose **Settings → Uninstall Mirage…**. Review the library, settings and optional originals in Downloads or Wallpaper Engine Workshop. Select only the extra files you want removed. Choose **Review Removal…**, check the full list, then confirm **Uninstall Mirage**.

The app goes to Trash. The selected data is permanently deleted. Mirage also stops playback, removes its login items and requests a privacy reset for Mirage and Mirage Engine. Steam, its manifests and other games stay installed. Steam may download subscribed items again. See the [cleanup guide](docs/USER_GUIDE.md#updating-and-uninstalling).

## License

[MIT](LICENSE) © 2026 Vraj Patel

Made by [Vraj Patel](https://github.com/bl4ck0uc4st).
