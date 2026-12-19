# Mirage user guide

Everything Mirage can do, in the order you'll probably need it. For installing, see the [README](../README.md#install).

- [First launch](#first-launch)
- [Getting wallpapers](#getting-wallpapers)
- [Adding wallpapers](#adding-wallpapers)
- [The library window](#the-library-window)
- [Setting a wallpaper](#setting-a-wallpaper)
- [Several displays](#several-displays)
- [Fill, speed and sound](#fill-speed-and-sound)
- [Clock and date](#clock-and-date)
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

In an empty library, choose **Set Wallpaper** beside **Blue Hour** for the included clock wallpaper. In its inspector, switch **Music** on for soft ambient chords. You can also add any compatible files you download.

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
- Your first wallpaper goes straight onto the desktop. If Mirage finds only a scene’s separate media, it adds that to the library for you to review first.

## The library window

- **Sidebar:** All Wallpapers, Favorites, Videos, Web & HTML, Still Images, Scenes, Discover and Settings. The card at the bottom shows what's playing, with pause and shuffle buttons.
- Switch between **Grid** and **List** above the collection. Badges show the detected resolution, and icons mark audio tracks and native clocks.
- Search for a name, website, format, quality such as **4K**, or a Workshop item ID. The sort menu offers Recently Added, Name and Length.
- Use **Add** to import files, find Steam projects or check Downloads. The inspector button (⌥⌘I) shows the selected wallpaper’s controls.
- Choose **Preview** to start a silent live preview. Click **Stop preview** to release it. Click the name to rename the wallpaper. Expand **File details** for the source resolution and file size.

## Setting a wallpaper

Double-click it, select it and press **⌘↩**, or use **Set as Wallpaper** in the inspector or the card's menu. It cross-fades in on your desktop.

## Several displays

With more than one display, the inspector has a **Show on** menu: **All Displays** or one screen. Set a different wallpaper per screen, or one for all. Mirage remembers each display, even after you unplug and reconnect it.

When the same video plays on several displays, only one plays its sound, so there's no echo.

## Fill, speed and sound

Each wallpaper has its own settings in the inspector:

- **Fill** covers the screen and crops the edges. **Fit** shows the whole video with bars if the shapes differ. **Stretch** fills the screen and distorts.
- **Speed** from a quarter speed up to double.
- **Sound** adjusts the volume of the wallpaper on your desktop. Regular videos start muted. Wallpaper Engine imports with sound controls start at 25%. A soundtrack included as one separate, playable audio file may accompany a video or image. The speaker button in the sidebar or **Mute all wallpapers** in Settings overrides all individual levels.

Changes show on the desktop right away.

## Clock and date

For a Web project, try **Workshop Controls** first. When a project exposes common clock, date or music switches, these controls use the author’s own design. The project may need its music switch and a nonzero wallpaper volume.

To add Mirage’s clock to any wallpaper, choose **Desktop Overlay → Clock**. Pick **Time**, **Date** or **Time & Date**, then choose where to place it. Use **Off** when the project already shows a clock. This setting belongs to that wallpaper and survives quitting the library.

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

Mirage also pauses on its own. You'll see the reason in the menu bar menu and in Settings → **Background Playback**:

| Status | Why |
| --- | --- |
| Waiting, windows cover the desktop | A full-screen app or maximized windows hide the desktop on that display |
| Paused while your Mac sleeps | The screen is off, locked, or showing the screen saver |
| Paused in Low Power Mode | Low Power Mode is on |
| Paused on battery | You turned on Pause on battery power and you're unplugged |
| Paused while your Mac cools down | macOS reports heavy thermal pressure |

When you put one native video on multiple screens, the displays share a player and stay in sync. The player can pause when all its screens are covered. For a local web wallpaper, each display has its own page so the layout can adapt. If another display is still playing that project, Mirage can release the covered copy after five seconds. When you uncover it, you may see a still briefly as that copy restarts from the beginning.

## Settings

Open with **⌘,** or the Settings item in the sidebar.

**Background Playback and Desktop**
- *Start live wallpaper at login:* starts only Mirage Engine at login.
- **Mirage Engine** shows playback status. If you have a wallpaper selected and the player is stopped, click **Start Player**. Use **Turn Off Live Wallpaper** to clear the desktop.
- *Match the macOS wallpaper:* sets a still frame as your regular wallpaper, so Mission Control, Space switches and the lock screen match.
- *Hide desktop icons:* draws the wallpaper above your desktop files for a clean look. Your files are still there.

**Battery & Performance**
- *Pause when windows cover the desktop*, *Pause in Low Power Mode*, *Pause on battery power*, *Pause when your Mac is running hot.*

**Shuffle**
- *Change wallpaper* and *Shuffle favorites only*, described above.

**Library**
- How many wallpapers you have and how much space they use, and **Show Library in Finder**.

## Removing wallpapers

Select a wallpaper and press **⌘⌫**, or use **Remove from Library…** in the card's menu. Mirage deletes its own copy and the thumbnails it made. Your original download is never touched.

## Steam Workshop wallpapers

Paste a Wallpaper Engine item link into **Discover** or press ⌘V in the library. Mirage checks your Mac for the project first. If it’s missing, Mirage requests the download through Steam. You can also type an ID and press Return or click **Download**. Sign in directly in Steam if prompted.

When the project is ready, click **Add**. For an existing import, choose **Show in Library**. Clearing the field stops tracking progress in Mirage. Steam handles the transfer and can keep downloading after you close the library. If you use a custom Steam folder, click **Choose Folder** and select the folder containing `project.json`. See the [Steam guide](../README.md#steam-workshop) for manual alternatives.

Use **Browse Workshop → Web Clocks** to find projects that display live time. Web content runs in WebKit and compatibility varies. Import only projects you trust. A Web project may fetch its own online content. Mirage skips external file references, and the wallpaper cannot click or type on your behalf.

Some web wallpapers animate bars in time with a bundled song. Mirage can load the project's own `spectrum.bin` from beside its HTML page. Choose the bundled music option if the project offers a choice of sources. Bundled music requires no audio capture.

### 2D scenes

Choose **Discover → Browse Workshop → Scene Wallpapers**. Paste the item link and choose **Add** once Steam finishes downloading it. You can also drop the complete project folder or its `scene.pkg` into Mirage. Keep `project.json` beside the package when available so Mirage can read the title and defaults.

Open **Scenes** and select the wallpaper. In **Scene controls**, switch individual features on or off. For example, [Thor Marvel (clock removable)](https://steamcommunity.com/sharedfiles/filedetails/?id=2600810722) has a clock, date, 24-hour mode, seconds, motion, light rays and lightning. Choose **All Displays → Set as Wallpaper**. Closing the library leaves the engine running. **Turn Off Live Wallpaper** stops playback and keeps the project in your library.

Mirage supports a subset of 2D scenes up to 512 MiB. It reads supported image layers and embedded fonts, and recreates some effects locally. Appearance can vary when resources normally come from Wallpaper Engine. Mirage skips downloaded scene scripts, custom shaders, unsupported textures and packed audio. Check the notice in the inspector for skipped effects. If only a separate background movie or image can be imported, Mirage identifies it and ignores the preview artwork.

### Cyber Deck

Select [Cyber Deck](https://steamcommunity.com/sharedfiles/filedetails/?id=3834380877) in the library. Use the controls on the right. The settings follow this wallpaper to every display, even when the library is closed.

- **Edit cities & weather…** lets you choose the main forecast and six cities. Select a slot, search by city or country, choose a result and click **Apply**. The main forecast starts in Greenwich. Hiding its name changes the label to **Local**. The center clock follows the Mac. Weather requests use the selected coordinates.
- **Panels & performance** controls which panels appear, automatic page changes and the project's rendering mode. Hiding a panel leaves its space empty. Balanced keeps the standard effects. Eco simplifies some animations.
- **Markets** sets the currency, conversion and crypto page. Look under each price for its UTC time, daily date or cache status. Spot checks can be five minutes or more apart. Some assets have only daily data. Network limits can leave charts unavailable.
- **Now playing** lets you enable each music source separately. Start a song in Spotify, Apple Music or a regular Chrome tab on music.youtube.com. If prompted, macOS Automation permission lets Mirage read playback from the selected app. Chrome can block the playback check when JavaScript from Apple Events is disabled. Other tabs, streams and private windows are excluded.

Only enable music sources for a project you trust. The local wallpaper receives the song details and can access the network. Song information can appear in screen shares. Mirage disables Cyber Deck’s lyrics lookups. If several players are active, the most recently detected song takes priority. When all sources pause or quit, the panel returns to **Nothing Playing**.

**Spotify visualizer → React to Spotify audio** is separate and off by default. It needs Screen & System Audio Recording access. Mirage analyzes Spotify’s audio on the Mac and sends only band levels to the wallpaper. It saves no audio. You can show song details without turning this on.

## Updating and uninstalling

**Update:** in the folder you cloned, run:

```bash
git pull && ./build.sh --install
```

Your library and settings stay as they are.

### Remove Mirage and its data

1. Open `/Applications/Mirage.app` and choose **Settings → Uninstall Mirage…**. Wait for active imports or downloads to finish. If macOS asks for access to Downloads, it is used to review originals.
2. Expand **Mirage library and settings** to inspect the required data. This includes imported copies, thumbnails, stills and local preferences.
3. Expand **Original downloads** or **Wallpaper Engine Workshop** to select individual items or **Select all** in that group. Both groups start unchecked. Mirage identifies matching originals and downloads from known wallpaper sites. Use **Choose other wallpaper downloads…** to include individual images, videos or `scene.pkg` files from any site in Downloads.
4. Select **Review Removal…**. Check the paths and any items skipped because of access or links. **Cancel** leaves everything in place. Choosing **Uninstall Mirage** permanently deletes the listed data. Only the application moves to Trash.

Mirage stops the player and unregisters its login items. Connected desktops using files being removed switch to the macOS default image. Mirage asks macOS to [reset privacy decisions](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos) for its own app and engine. If you reinstall, macOS may ask again. If a reset fails, the app stays installed and shows the error. Some data may already be deleted. Retry to review what remains.

Steam itself, other games, Workshop subscriptions and Steam manifests stay in place. Steam may fetch subscribed items again. To prevent this, unsubscribe from those items in Steam.
