# How Mirage works

A tour of the code for anyone who wants to change it. Everything is plain Swift with AppKit, SwiftUI and AVFoundation, built with Swift Package Manager and no Xcode project.

## Two apps, one program

`build.sh` compiles a single executable and puts it in two bundles:

```
Mirage.app                                  io.github.bl4ck0uc4st.Mirage
└── Contents/Library/LoginItems/
    └── Mirage Engine.app                   io.github.bl4ck0uc4st.Mirage.Engine
```

At launch, `AppDelegate.main()` checks the bundle identifier. Inside `Mirage Engine.app` it hands over to `EngineDelegate` and never touches SwiftUI or the library window. Otherwise it starts the normal app.

| | Mirage (window) | Mirage Engine (background) |
| --- | --- | --- |
| Entry point | `AppDelegate` | `EngineDelegate` |
| Shows | Library, Discover, Settings | Desktop windows, menu bar icon |
| Writes | `library.json`, media, thumbnails, `state.json` | `state.json` (from its own menu and the shuffle timer), stills |
| Lifetime | While the window is open | While a wallpaper is set; starts at login if enabled |

Keeping the player separate means the library UI, thumbnails and previews are gone from memory as soon as you quit the window, and the wallpaper doesn't depend on it.

## Talking to each other

Shared files live in `~/Library/Application Support/Mirage`:

- `library.json`: every wallpaper and its options (fill, speed, sound). Only the window app writes it. The engine opens it read-only (`LibraryStore(readOnly: true)`).
- `state.json`: which wallpaper is on which display and whether you paused. Both apps write it, always as a whole file with an atomic write.

After writing, the writer posts a distributed notification (`EngineLink.Message`):

| Message | Sent by | Meaning |
| --- | --- | --- |
| `stateChanged` | both | `state.json` changed; read it again |
| `libraryChanged` | window | `library.json` was saved |
| `prefsChanged` | window | A setting the engine uses changed; the new values come with the message |
| `optionsChanged` | window | Live slider changes (fill, speed, sound) before the library is saved |
| `statusRequest` | window | Asks the engine to report |
| `status` | engine | Playing, or paused and why; `running: false` when it quits |

The window starts the engine with `NSWorkspace.openApplication` whenever something is assigned. Because what should play is in `state.json`, the engine picks it up whenever it starts, so nothing is lost if a message arrives before it's ready. When nothing is assigned, the engine quits.

Settings are ordinary `UserDefaults` in the window app's domain. The engine adds that domain to its search list (`UserDefaults.standard.addSuite(named:)`), and uses the values sent with `prefsChanged` in the meantime.

## Drawing on the desktop

`DesktopWindow` is a borderless, click-through window per display at `kCGDesktopWindowLevel + 1`, which is above the system wallpaper and below the desktop icons. With **Hide desktop icons** on, it moves to `kCGDesktopIconWindowLevel + 1`. It joins all Spaces and stays put in Mission Control.

`DisplaySurface` owns one window and its current renderer, and cross-fades when the wallpaper changes. Displays are identified by vendor, model and serial number, so assignments survive reboots and reconnecting.

Renderers (`Engine/Renderers.swift`):

- **Video:** `AVQueuePlayer` with `AVPlayerLooper` into an `AVPlayerLayer`. Hardware decoded and gapless. The player doesn't keep the display awake.
- **Image:** a `CALayer` with the image decoded once at up to 8K.
- **Web:** `WKWebView` for websites, HTML folders and WebM (through a small player page). A paused page is swapped for a snapshot so WebKit can throttle it.

## When it pauses

`PlaybackPolicy` is plain logic over a few inputs from `SystemMonitor`:

- You paused
- The screens are asleep, the system is sleeping, the session is inactive, the screen is locked, or the screen saver is running
- Low Power Mode
- On battery (only if you turned that setting on)
- Thermal state is serious or critical
- Windows cover a display

Coverage is checked per display by sampling a grid over the display's visible area against the frames of on-screen windows (`CGWindowListCopyWindowInfo`). A display counts as covered at 94%. It's checked on a timer only while playback could resume, plus shortly after Space switches and app activations.

## Importing

`Importer` expands dropped folders, recognizes Wallpaper Engine projects (`project.json`) and HTML folders, and copies everything into the library. GIF, animated PNG and WebP are re-encoded to H.264 with `AVAssetWriter`. Videos are probed with AVFoundation for size and length, and a thumbnail is written for each wallpaper. Duplicates are skipped by file name and size.

## Matching the macOS wallpaper

When enabled, the engine grabs a full-resolution frame half a second into the video (`StillMaker`) and sets it with `NSWorkspace.setDesktopImageURL`, so Mission Control, Space switches and the lock screen show a matching still.

## Building

`build.sh` runs `swift build`, assembles both bundles, and signs them ad hoc (the engine first, then the app around it). `--install` also stops any running copy of either app, copies the result to `/Applications` and opens it. GitHub Actions runs the same script on macOS for every push.

The views avoid SwiftUI's macro-based `@State` (it uses a small `LocalState` wrapper instead), so the project builds with the Command Line Tools alone, without the full Xcode app.
