# Mirage user guide

Everything Mirage can do, in the order you'll probably need it. For installing, see the [README](../README.md#install).

- [First launch](#first-launch)
- [Getting wallpapers](#getting-wallpapers)
- [Adding wallpapers](#adding-wallpapers)
- [The library window](#the-library-window)
- [Setting a wallpaper](#setting-a-wallpaper)
- [Several displays](#several-displays)
- [Fill, speed and sound](#fill-speed-and-sound)
- [Favorites and shuffle](#favorites-and-shuffle)
- [The menu bar icon](#the-menu-bar-icon)
- [Quitting, pausing and turning off](#quitting-pausing-and-turning-off)
- [Settings](#settings)
- [Removing wallpapers](#removing-wallpapers)
- [Steam Workshop wallpapers](#steam-workshop-wallpapers)
- [Updating and uninstalling](#updating-and-uninstalling)

## First launch

The welcome screen explains the basics and has one choice: **Start live wallpaper at login**. Leave it on if you want your wallpaper back every time you log in. Only the small background player starts at login; the Mirage window stays closed. You can change this later in Settings.

## Getting wallpapers

Mirage doesn't come with wallpapers. It plays files you download, so you can use any site you like.

1. Open the **Discover** tab (⌘3).
2. Click a site card. It opens in your browser.
3. Download an MP4 (or WebM, GIF, and so on). Pick a resolution close to your display: 4K for a 4K or 5K display, 1080p or 1440p for a MacBook.

Discover can also find wallpapers already in your **Downloads** folder that aren't in your library yet. Click **Look in Downloads** (the first time, macOS asks whether Mirage may look there), then click a tile to add it, or **Add All**.

Good sites to start with: Wallsflow, MoeWalls and MotionBGs for anime, games and scenery; Pixabay, Mixkit and Coverr for calm, royalty-free loops.

## Adding wallpapers

Any of these work:

- Drag files or whole folders onto the Mirage window.
- Press **⌘O** and choose files.
- In Finder, right-click a video → **Open With** → **Mirage**.
- Drag a direct video link (one that ends in `.mp4`, `.webm`, and so on) from your browser onto Mirage, or copy it and press **⌘V**. Mirage downloads it.
- Press **⌘L** to add a website. It shows on the desktop as a live page.

What happens when you add something:

- Mirage copies it into its own library, so deleting or moving the original is fine.
- GIFs, animated PNGs and WebPs are converted to MP4 once. Video uses far less CPU and memory than animated images.
- Adding the same file twice is caught and skipped.
- Your very first wallpaper goes straight onto the desktop.

## The library window

- **Sidebar:** All Wallpapers, Favorites, Videos, Web & HTML, Still Images, Discover and Settings. The card at the bottom shows what's playing, with pause and shuffle buttons.
- **Grid:** hover a video card to preview it. Badges show the quality (4K, 1080p) and length.
- **Toolbar:** search by name, site or format; sort by Recently Added, Name or Length; the **+** button adds wallpapers or a website; the right-hand button shows or hides the inspector (⌥⌘I).
- **Inspector:** a live preview, the name (click to rename), details like resolution, size and where it was downloaded from, and the controls described below.

## Setting a wallpaper

Double-click it, select it and press **⌘↩**, or use **Set as Wallpaper** in the inspector or the card's menu. It cross-fades in on your desktop.

## Several displays

With more than one display, the inspector has a **Show on** menu: **All Displays** or one screen. Set a different wallpaper per screen, or one for all. Mirage remembers each display, even after you unplug and reconnect it.

When the same video plays on several displays, only one plays its sound, so there's no echo.

## Fill, speed and sound

Each wallpaper has its own settings in the inspector:

- **Fill** covers the screen and crops the edges. **Fit** shows the whole video with bars if the shapes differ. **Stretch** fills the screen and distorts.
- **Speed** from a quarter speed up to double.
- **Sound** level. Wallpapers start muted. **Mute all wallpapers** in Settings overrides this.

Changes show on the desktop right away.

## Favorites and shuffle

- Click the heart on a card, or press **⌘D**, to add it to Favorites. Favorites also show in the menu bar menu.
- **Shuffle** (⌘J) jumps to a random wallpaper.
- To shuffle on a timer, go to **Settings → Shuffle → Change wallpaper** and pick every 15 minutes up to once a day. With **Shuffle favorites only** on, it picks from your favorites (or everything, if you have fewer than two).

## The menu bar icon

The icon is a little screen with a sun. The sun turns into pause bars while playback is paused. Click it for:

- the wallpaper's name and what it's doing right now (playing, or why it's paused)
- **Pause / Resume**
- **Next Wallpaper**
- **Favorites** (or **Recent**, if you have no favorites yet) to switch in one click
- **Open Mirage…**
- **Turn Off Live Wallpaper**

The icon belongs to Mirage Engine, so it stays there after you quit the Mirage window.

## Quitting, pausing and turning off

- **Quit Mirage** (⌘Q or close the window): the window app quits and frees its memory. The wallpaper keeps playing.
- **Pause** (⌘P, or Pause in the menu bar menu): the wallpaper freezes on the current frame until you resume.
- **Turn Off Live Wallpaper** (menu bar menu, Playback menu, or Settings): the desktop goes back to the regular macOS wallpaper and Mirage Engine quits.
- **Quit and Turn Off** (⌥⌘Q, or hold ⌥ in the Mirage menu): both at once.

Mirage also pauses on its own. You'll see the reason in the menu bar menu and in Settings → **Right now**:

| Status | Why |
| --- | --- |
| Waiting, windows cover the desktop | A full-screen app or maximized windows hide the desktop on that display |
| Paused while your Mac sleeps | The screen is off, locked, or showing the screen saver |
| Paused in Low Power Mode | Low Power Mode is on |
| Paused on battery | You turned on Pause on battery power and you're unplugged |
| Paused while your Mac cools down | macOS reports heavy thermal pressure |

## Settings

Open with **⌘,** or the Settings item in the sidebar.

**General**
- *Start live wallpaper at login:* starts only Mirage Engine at login.
- *Background player:* shows whether Mirage Engine is running.
- *Match the macOS wallpaper:* sets a still frame as your regular wallpaper, so Mission Control, Space switches and the lock screen match.
- *Hide desktop icons:* draws the wallpaper above your desktop files for a clean look. Your files are still there.

**Battery & Performance**
- *Pause when windows cover the desktop*, *Pause in Low Power Mode*, *Pause on battery power*, *Pause when your Mac is running hot.*

**Sound**
- *Mute all wallpapers.*

**Shuffle**
- *Change wallpaper* and *Shuffle favorites only*, described above.

**Library**
- How many wallpapers you have and how much space they use, **Show Library in Finder**, and **Turn Off Live Wallpaper**.

## Removing wallpapers

Select a wallpaper and press **⌘⌫**, or use **Remove from Library…** in the card's menu. Mirage deletes its own copy and the thumbnails it made. Your original download is never touched.

## Steam Workshop wallpapers

Subscribing on the Steam Workshop doesn't download anything on a Mac. Steam only downloads Workshop items into Wallpaper Engine, which runs on Windows, and only for an account that owns it. If you own Wallpaper Engine, see [Steam Workshop](../README.md#steam-workshop) in the README for the SteamCMD steps. Only **Video** and **Web** items work; **Scene** items need Wallpaper Engine itself.

## Updating and uninstalling

**Update:** in the folder you cloned, run:

```bash
git pull && ./build.sh --install
```

Your library and settings stay as they are.

**Uninstall:**

1. In Settings, turn off **Start live wallpaper at login**.
2. Choose **Turn Off Live Wallpaper**, then quit Mirage.
3. Delete `/Applications/Mirage.app` and `~/Library/Application Support/Mirage`.
