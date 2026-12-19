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

- `library.json`: every wallpaper and its options (scaling, speed, sound, optional native clock and web project switches). Only the window app writes it. The engine opens it read-only (`LibraryStore(readOnly: true)`).
- `state.json`: which wallpaper is on which display and whether you paused. Both apps write it, always as a whole file with an atomic write.

After writing, the writer posts a distributed notification (`EngineLink.Message`):

| Message | Sent by | Meaning |
| --- | --- | --- |
| `stateChanged` | both | `state.json` changed; read it again |
| `libraryChanged` | window | `library.json` was saved |
| `thumbnailChanged` | engine | New web artwork is ready to display in the library |
| `prefsChanged` | window | A setting the engine uses changed; the new values come with the message |
| `optionsChanged` | window | Live slider changes (fill, speed, sound) before the library is saved |
| `statusRequest` | window | Asks the engine to report |
| `status` | engine | Playing, or paused and why; `running: false` when it quits |

The window starts the engine with `NSWorkspace.openApplication` whenever something is assigned. Because what should play is in `state.json`, the engine picks it up whenever it starts, so nothing is lost if a message arrives before it's ready. If the window closes while the engine launches, the app briefly waits for the launch to finish. After the last assignment is removed, the engine rechecks state before exiting to handle quick Off → Set changes.

Settings are ordinary `UserDefaults` in the window app's domain. The engine adds that domain to its search list (`UserDefaults.standard.addSuite(named:)`), and uses the values sent with `prefsChanged` in the meantime.

## Drawing on the desktop

`DesktopWindow` is a borderless, click-through window per display at `kCGDesktopWindowLevel + 1`, which is above the system wallpaper and below the desktop icons. With **Hide desktop icons** on, it moves to `kCGDesktopIconWindowLevel + 1`. It joins all Spaces and stays put in Mission Control.

`DisplaySurface` owns one window and its current renderer, and cross-fades when the wallpaper changes. Displays are identified by vendor, model and serial number, so assignments survive reboots and reconnecting.

Renderers (`Engine/Renderers.swift`):

- **Video:** `AVQueuePlayer` with `AVPlayerLooper` into an `AVPlayerLayer`. The renderer loads duration asynchronously, plays the original local asset and never sets a lower resolution or bandwidth preference. The player doesn't keep the display awake.
- **Image:** a `CALayer` with the image decoded once at up to 8K.
- **Web:** `WKWebView` for websites, HTML folders and WebM (through a small player page). A paused page suspends media and receives the project's pause callback. After a delay, a snapshot can replace the view so WebKit can throttle it. A cancelled transition skips the capture.
- **Clock** uses two native text labels with a minute-boundary timer. Pausing, turning the overlay off or removing the renderer cancels the timer. There is no video compositing or re-encoding step.
- **Audio** follows the first playing display per wallpaper. Embedded video audio goes through AVFoundation. For web projects, a script applies master volume to HTML media and Web Audio outputs. A single separate soundtrack uses a looping audio player only when audible.

The library uses static, size-appropriate previews. An actor decodes thumbnails serially with ImageIO and keeps an NSCache with a 24 MiB cost target and 64 entries. Opening the inspector alone never starts another video player. The optional live preview is released when occluded or dismissed.

### Repeated wallpapers

Desktop layers for one native video share an AVFoundation queue, looper and playback position. Each layer keeps its own bounds, gravity and display scale. A covered display can stay in sync with a visible one. When no display needs playback, the queue pauses. Library previews stay independent.

Each web page keeps its own viewport. If a local project is playing elsewhere and a second copy stays covered for five seconds, Mirage can retire the second WebKit view after a successful full-size snapshot. Uncovering the display starts a fresh page behind that still. A failed snapshot leaves the paused view in place. A manual or system pause never initiates retirement.

### Local music visualizers

`LocalSpectrum` accepts a regular file named `spectrum.bin` beside the declared HTML entry of a local web project. It checks each path component and caps the file at 4 MiB. A main-frame script supplies the bytes for a plain relative fetch of that file in the entry page. Other requests stay with WebKit.

For compatible round vertical bars on a 2D `#spectrum` canvas, Mirage caches blurred shadows in a 1024 × 768 surface. Only the diffuse shadow length is rounded to a device pixel. WebKit still draws the original gradient stroke at its fractional coordinates. Unsupported paths, filters, transforms, translucent gradients and cache overflow use the normal canvas implementation. Video decoding, frame timing and the original project files are independent of this cache.

### Cyber Deck

The web folder with Workshop ID `3834380877` has per-wallpaper settings. The inspector reads the bundled GeoNames index as JSON. It passes city coordinates, time zones and display settings through the project's property listener. The original files stay intact.

`DesktopMusic` shares one reader per enabled player across active desktops. Apple events target running process IDs. Chrome filters normal windows and YouTube Music tabs before the read-only playback check. The engine sends metadata to the matching local entry page through [media callbacks](https://docs.wallpaperengine.io/en/web/audio/media.html). The library preview receives no tracks. The optional Spotify visualizer filters by application and runs a stereo FFT on a serial queue.

`DeckFeeds` supports the project's exact public RSS URLs for The Guardian, The Economist and BBC Technology plus the NASA FIRMS daily CSV. Both displays share an ephemeral, size-limited cache. The reader rejects redirects, filters recent satellite detections and passes up to 1,500 points to the map. The finance labels use the project's own quote responses. The engine makes no extra market requests.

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

`Importer` expands dropped folders, recognizes Wallpaper Engine projects (`project.json`) and HTML folders, and copies everything into the library. GIF, animated PNG and WebP are re-encoded to H.264 with `AVAssetWriter`. Videos are probed with AVFoundation for size and length, and a thumbnail is written for each wallpaper. Regular files use name and size for duplicate detection. Identified Workshop projects use their item ID. Local web folders must be self-contained. Web project values from `general.properties` are passed as data through WebKit's JavaScript API. The listener gets initial values and later receives the changed controls. See [Wallpaper Engine's listener reference](https://docs.wallpaperengine.io/en/web/api/propertylistener.html).

Discover checks common Steam and SteamCMD Workshop paths on demand. For a pasted Workshop link or an explicit download, it verifies Valve’s signature on Steam and passes the fixed Wallpaper Engine app ID `431960` and a validated decimal item ID as separate process arguments. It never invokes a shell or receives login details. URL events from other applications only open Discover.

While tracking a download, the library checks new Workshop log entries for the requested item and verifies the project manifest on disk before offering **Add**. It reads at most 64 KiB of new log data per check. Tracking stops on completion, error, timeout, replacement or clearing the input. The background renderer never polls Steam. Manual download options remain available.

## Local 2D scenes

`SceneArchive` reads a bounded PKGV0016 directory, checks the offsets and reads only requested entries. Scene imports keep the package and optional manifest in a private per-wallpaper folder. No archive paths are extracted or executed. `SceneDocument` resolves supported layer properties and textures, including raw pixels, LZ4 masks and embedded JPEG or PNG images. It reports partial support when it skips features.

Each active project has one `SceneSession`. The Metal renderer uses the full canvas for motion and compositing, half-size temporary buffers for rays, and a bounded pool of shared display buffers. It skips a frame when the pool is busy. With all displays paused, it stops scheduling GPU work. Native text and lightning layers respect each screen’s scaling. The engine uses its own fixed shaders and procedural lighting where Wallpaper Engine normally supplies textures.

## Uninstall

`UninstallPlan` snapshots reviewed paths and identities. It checks the selection again before deletion, rejects links and changed files, and removes only the reviewed children through open parent directories. Workshop cleanup is restricted to numeric Wallpaper Engine item folders below `workshop/{content,downloads,temp}/431960`. Downloads are optional. The application checks the installed bundles, stops the embedded player, unregisters its login items and replaces desktop pictures that depend on selected files. It removes selected files before requesting privacy resets so the Downloads permission remains available. Each `tccutil` request includes an explicit Mirage bundle identifier. `MirageRemoval` verifies the installed app and player again before moving the app to Trash.

## Matching the macOS wallpaper

When enabled, the engine grabs a full-resolution frame half a second into the video (`StillMaker`) and sets it with `NSWorkspace.setDesktopImageURL`, so Mission Control, Space switches and the lock screen show a matching still. A scene uses its full-size base artwork without a frozen clock.

## Building

`build.sh` runs `swift build`, assembles both bundles, and signs them ad hoc (the engine first, then the app around it). `--install` also stops any running copy of either app, copies the result to `/Applications` and opens it. Run `swift test --disable-xctest` with the Swift Testing framework. GitHub Actions builds the bundle on main and pull requests. Optional hardware checks use two silent, one-second landscape HEVC movies named `probe-4k-hevc.mov` and `probe-8k-hevc.mov` in a directory specified by `MIRAGE_MEDIA_FIXTURES`. They compare source and copy, validate stills, check AVPlayerLayer presentation size and looping, and verify embedded audio detection.

The views avoid SwiftUI's macro-based `@State` (it uses a small `LocalState` wrapper instead), so the project builds with the Command Line Tools alone, without the full Xcode app.

For optional integration checks, `MIRAGE_SCENE_FIXTURE` points to the downloaded project directory for Workshop item `2600810722`, `MIRAGE_TEST_SIGNED_APP` points to a signed Mirage.app, and `MIRAGE_TEST_STEAM_APP` points to Steam.app. Cleanup tests use temporary files and simulated privacy requests.

To test the last step of uninstall on a Mac with a graphical session, run this standalone check from the repository root. It presents an isolated progress sheet, ends the sheet and verifies that AppKit accepts Quit. It cannot uninstall an app or reset permissions.

~~~bash
mkdir -p .build
swiftc -parse-as-library Sources/Mirage/App/UninstallExit.swift \
  Tests/Integration/UninstallExitCheck.swift -o .build/check-uninstall-exit
.build/check-uninstall-exit
~~~
