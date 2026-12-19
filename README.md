<p align="center">
  <img src="Resources/AppIcon-1024.png" width="104" alt="Mirage sunset icon">
</p>

<h1 align="center">Mirage</h1>

<p align="center">
  <strong>Live wallpapers for macOS</strong><br>
  Play a favorite video, add a live clock or bring a Steam Workshop wallpaper to every display.
</p>

<p align="center">
  <a href="#install"><strong>Install</strong></a> ·
  <a href="#steam-workshop"><strong>Steam Workshop</strong></a> ·
  <a href="#videos-and-websites"><strong>Videos and websites</strong></a> ·
  <a href="docs/USER_GUIDE.md"><strong>User guide</strong></a>
</p>

<p align="center">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-252333?logo=apple&amp;logoColor=white">
  <a href="CHANGELOG.md"><img alt="Version 1.5.1" src="https://img.shields.io/badge/version-1.5.1-8058C7"></a>
  <a href="https://github.com/bl4ck0uc4st/Mirage/actions/workflows/build.yml"><img alt="Build status" src="https://github.com/bl4ck0uc4st/Mirage/actions/workflows/build.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-D55278"></a>
</p>

![Mirage sample library with the same wallpaper playing on two displays, playback settings and a clock overlay](docs/images/library.png)

Choose a different wallpaper for each display or share one across them all. Close the library and **Mirage Engine** keeps playing in the background. Use the menu bar to pause, switch wallpapers or turn playback off.

## Install

You need **macOS 14 Sonoma or later** and **Xcode Command Line Tools 16 or later**. You can build Mirage without the full Xcode app. Steam is optional.

**1. Prepare your Mac.** Open Terminal and run the [Apple developer tools installer](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/). If the tools are already installed, continue to step 2.

```bash
xcode-select --install
```

**2. Build and open Mirage.** When the installer finishes, paste these commands into Terminal.

```bash
git clone https://github.com/bl4ck0uc4st/Mirage.git
cd Mirage
./build.sh --install
```

The script builds and signs Mirage locally, copies it to Applications and opens it. If the system Applications folder is read-only, it uses `~/Applications`. Keep the cloned folder for updates.

**3. Try the included wallpaper.** Choose whether to start playback at login and click **Get Started**. In the empty library, click **Set Wallpaper** beside **Blue Hour**. It works offline and has separate switches for the clock, date and music. Music starts off.

![Blue Hour, the built-in wallpaper with a live clock and date above a mountain lake at sunset](docs/images/blue-hour.png)

## Steam Workshop

1. **Sign in to [Steam for Mac](https://store.steampowered.com/about/)** with the account that owns [Wallpaper Engine](https://store.steampowered.com/app/431960/). Complete Steam Guard in Steam if prompted.
2. **Find a wallpaper.** Open [Wallpaper Engine Workshop](https://steamcommunity.com/app/431960/workshop/) or choose **Discover → Browse Workshop** in Mirage. Open an individual item and copy its page link.
3. **Paste the link into Discover.** Mirage checks for a local copy and asks Steam to download anything missing. If you enter just the numeric item ID, press **Return**.
4. **Click Add** when the project appears. If you already imported it, choose **Show in Library**.
5. **Choose your display.** Select the wallpaper, choose a screen or **All Displays** under **Show on**, then click **Set as Wallpaper**. The first import usually starts automatically.

![Discover showing a downloaded Cyber Deck Workshop item with the Add button ready](docs/images/workshop.png)

**Try the example above.** Copy this [Cyber Deck](https://steamcommunity.com/sharedfiles/filedetails/?id=3834380877) link into Discover.

```text
https://steamcommunity.com/sharedfiles/filedetails/?id=3834380877
```

| Workshop type | What to expect |
| --- | --- |
| **Video** | The original movie and its supported audio tracks. Add a clock under **Desktop Overlay**. |
| **Web** | The project's HTML, animations and supported switches. [Cyber Deck](docs/USER_GUIDE.md#cyber-deck) adds cities, weather and optional song details. |
| **Scene** | [Supported 2D packages](docs/USER_GUIDE.md#2d-scenes) can show image layers, clocks, dates, motion, light rays and lightning. Check **Scene controls** for the options in each project. |

Mirage reads compatible projects independently. [Wallpaper Engine has no native macOS version](https://help.wallpaperengine.io/en/functionality/linuxmacos.html). Custom shaders, SceneScript, packed scene audio and Windows applications are unsupported. Some effects can look different. If Mirage finds only a separate background image or movie, it labels that fallback in the library.

<details>
<summary><strong>Steam finished downloading, but I don’t see Add</strong></summary>

Return to **Discover** and click **Refresh**. For a custom Steam library, choose **Choose Folder…** and select the item folder containing `project.json`. To find the default folder, press **⇧⌘G** in Finder and paste this path.

```text
~/Library/Application Support/Steam/steamapps/workshop/content/431960/
```

If the download never started, check your Steam sign-in and open **Manual download options** in Discover. For the Steam Console route, choose **Copy & Open Steam**, paste the command into the Console tab and press **Return**. Come back to Mirage when Steam finishes.

</details>

## Videos and websites

| What you have | How to add it |
| --- | --- |
| A movie or image on your Mac | Drag it into Mirage or press **⌘O**. MP4, MOV, M4V, WebM, GIF and common image formats are supported. |
| A download from [MotionBGs](https://motionbgs.com), [MoeWalls](https://moewalls.com) or another site | Download the MP4 from the creator's page, then drag it in or use **Discover → Look in Downloads**. |
| A direct media link | Copy the URL ending in a media extension such as `.mp4` and press **⌘V** in the library. |
| A live website or local HTML project | Press **⌘L** to add a web address, or drop a folder containing `index.html`. Web content can access the network. Only import projects you trust. |

Mirage stores imported files in its own library. Removing a library entry leaves the original download in place.

## Playback and performance

- **4K and 8K.** Mirage keeps the source video intact. Playback depends on the Mac, codec, bitrate and frame rate. Displays showing the same native video share a player and play sound once.
- **Clocks and audio.** Use the project's own controls first. For a movie or photo, choose **Desktop Overlay → Clock**. Ordinary videos start muted. Live previews are silent.
- **Background playback.** Closing the library or pressing **⌘Q** leaves the engine running. Choose **Turn Off Live Wallpaper** from the menu bar to stop it without deleting your library.
- **Battery life.** Mirage can pause covered displays independently. If playback stops unexpectedly, check **Settings → Background Playback** for the reason and **Battery & Performance** for pause rules.

## Update or uninstall

**Update** from the folder you cloned during installation. Your wallpaper library and settings are stored separately.

```bash
git pull --ff-only
./build.sh --install
```

**Uninstall** from the copy in `/Applications/Mirage.app`. Choose **Settings → Uninstall Mirage…** and review the list. Original downloads and Wallpaper Engine Workshop folders start unchecked. Expand either group to choose individual files or **Select all**.

> [!WARNING]
> **Review Removal… → Uninstall Mirage** permanently deletes the selected data. Only the app goes to Trash. Mirage stops playback, removes its login items and requests a privacy reset for its two app bundles. Steam and other games stay installed. Steam may download subscribed items again.

[Full cleanup instructions](docs/USER_GUIDE.md#remove-mirage-and-its-data) · [Keyboard shortcuts and settings](docs/USER_GUIDE.md) · [How it works](docs/HOW_IT_WORKS.md) · [Changelog](CHANGELOG.md)

---

<p align="center">Made by <a href="https://github.com/bl4ck0uc4st"><strong>Vraj Patel</strong></a> · <a href="LICENSE">MIT License</a></p>
