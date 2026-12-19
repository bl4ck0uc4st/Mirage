# Changelog

## 1.5.1

- Close the progress sheet before quitting after a successful uninstall. This fixes a window that could remain open after Mirage had moved to Trash.
- Show how many optional downloads and Workshop folders will remain on the Mac before you confirm removal.

## 1.5

- Import supported 2D `scene.pkg` projects from Discover, a folder or the package file. Edit supported clocks, dates, motion, light rays and lightning in **Scenes**.
- Share one native Metal render across displays. Pause GPU rendering when every display is paused and use full-size scene artwork for the macOS still.
- Review and uninstall Mirage from Settings. Remove its library, preferences and login items, reset privacy decisions for both Mirage bundles, and optionally remove specific Downloads originals and Wallpaper Engine Workshop folders.

## 1.4

- Edit Cyber Deck’s main forecast, six world clocks, units, panels, rendering mode and market currency in the library. Existing imports gain these controls automatically.
- Show playing tracks from Spotify, Apple Music or YouTube Music in Chrome on Cyber Deck. Music sources are opt-in. The panel clears when playback stops. Spotify audio bars have a separate switch.
- Restore missing news and NASA fire data, share those requests across displays, and label market data with its update time or availability.

## 1.3.1

- Paste a Workshop link in Discover to start a download through Steam. Mirage checks for existing copies first and shows **Add** when the project is ready. Type an ID and press Return for the same result.
- Keep manual Steam and SteamCMD instructions available if the download fails.

## 1.3

- Share one native video player across desktop displays showing the same video. Keep separate display sizing and play the soundtrack once.
- Release a covered duplicate local web page after five seconds when another screen is playing it. Keep a full-size still while it reloads.
- Support bundled `spectrum.bin` music data in local Workshop web projects and reuse the glow around compatible spectrum bars. Video files, playback speed and resolution are unchanged.

## 1.2.1

- Recover when WebKit stalls on the last frame of a looping local WebM, including video backgrounds in Workshop projects. The page, clock and music keep running.

## 1.2

- Browse in a grid or list, search by resolution and Workshop ID, and start silent previews on demand.
- Paste a Wallpaper Engine item into Discover to find local projects, open Steam or get SteamCMD instructions.
- Import compatible project clocks, dates, music switches and soundtracks. A native clock and date can be added to any wallpaper.
- Try Blue Hour, an optional offline clock wallpaper with locally synthesized music.
- Keep native video files at source quality. Limit thumbnail caching, release previous players promptly and share still-frame extraction across displays.
- Improve background launch when closing the library, and transfer audio to a visible display when the first one is covered.

## 1.1 (2026-12-13)

- **The wallpaper keeps playing after you quit.** Playback moved to Mirage Engine, a small background app inside Mirage.app. Quitting Mirage with ⌘Q or closing its window no longer stops the wallpaper.
- The menu bar icon now belongs to Mirage Engine and uses a plain, lightweight menu: Pause, Next Wallpaper, Favorites (or Recent), Open Mirage, and Turn Off Live Wallpaper.
- New: **Quit and Turn Off Live Wallpaper** (⌥⌘Q, or hold ⌥ in the Mirage menu).
- **Start live wallpaper at login** starts only the background player. If you had "Open Mirage at login" on, it moves over automatically.
- Mirage is now a regular app with a Dock icon while its window is open, and quits when you close the window.
- Settings shows whether the background player is running.
- Discover: added Wallsflow, and the Steam Workshop card explains what works on a Mac.

## 1.0 (2026-12-13)

First release.

- Plays MP4, MOV and M4V (H.264, HEVC, AV1), WebM, GIF, animated PNG and WebP (converted to MP4 once), still images, websites, HTML folders, and Wallpaper Engine video and web projects.
- One wallpaper on every display, or a different one per display.
- Pauses by itself when windows cover the desktop, when the Mac is locked or asleep, in Low Power Mode, when it's running hot, and optionally on battery.
- Library with search, sorting, favorites, hover previews and an inspector for fill, speed and sound.
- Discover tab with free wallpaper sites, plus a scan of your Downloads folder.
- Shuffle on a timer, a matching still for the regular macOS wallpaper, an option to hide desktop icons, and mute all.
