import AppKit

/// The app's menu bar menus, built in code (there's no storyboard).
@MainActor
enum MainMenu {
    static func build(target: AppDelegate) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenu(appMenu(target: target), title: "Mirage"))
        mainMenu.addItem(submenu(fileMenu(target: target), title: "File"))
        mainMenu.addItem(submenu(editMenu(), title: "Edit"))
        mainMenu.addItem(submenu(viewMenu(target: target), title: "View"))
        mainMenu.addItem(submenu(wallpaperMenu(target: target), title: "Wallpaper"))
        mainMenu.addItem(submenu(playbackMenu(target: target), title: "Playback"))
        let window = windowMenu()
        mainMenu.addItem(submenu(window, title: "Window"))
        NSApp.windowsMenu = window
        return mainMenu
    }

    private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        item.submenu = menu
        return item
    }

    private static func item(_ title: String,
                             _ action: Selector?,
                             _ key: String = "",
                             modifiers: NSEvent.ModifierFlags = [.command],
                             target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

    private static func appMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("About Mirage", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.menuShowSettings(_:)), ",", target: target))
        menu.addItem(.separator())
        let services = NSMenu()
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(servicesItem)
        menu.addItem(.separator())
        menu.addItem(item("Hide Mirage", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        // Quitting leaves the wallpaper playing in Mirage Engine; hold Option to stop it as well.
        menu.addItem(item("Quit Mirage", #selector(NSApplication.terminate(_:)), "q"))
        let quitAndTurnOff = item("Quit and Turn Off Live Wallpaper",
                                  #selector(AppDelegate.menuQuitAndTurnOff(_:)),
                                  "q",
                                  modifiers: [.command, .option],
                                  target: target)
        quitAndTurnOff.isAlternate = true
        menu.addItem(quitAndTurnOff)
        return menu
    }

    private static func fileMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Add Wallpapers…", #selector(AppDelegate.menuImport(_:)), "o", target: target))
        menu.addItem(item("Add Website…", #selector(AppDelegate.menuAddWebsite(_:)), "l", target: target))
        menu.addItem(.separator())
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private static func viewMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("All Wallpapers", #selector(AppDelegate.menuShowAll(_:)), "1", target: target))
        menu.addItem(item("Favorites", #selector(AppDelegate.menuShowFavorites(_:)), "2", target: target))
        menu.addItem(item("Discover", #selector(AppDelegate.menuShowDiscover(_:)), "3", target: target))
        menu.addItem(.separator())
        menu.addItem(item("Show Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", modifiers: [.command, .control]))
        menu.addItem(item("Show Inspector", #selector(AppDelegate.menuToggleInspector(_:)), "i", modifiers: [.command, .option], target: target))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command, .control]))
        return menu
    }

    private static func wallpaperMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Set as Wallpaper", #selector(AppDelegate.menuApplySelected(_:)), "\r", target: target))
        menu.addItem(item("Add to Favorites", #selector(AppDelegate.menuToggleFavorite(_:)), "d", target: target))
        menu.addItem(item("Show in Finder", #selector(AppDelegate.menuRevealSelected(_:)), "r", modifiers: [.command, .shift], target: target))
        menu.addItem(.separator())
        menu.addItem(item("Remove from Library…", #selector(AppDelegate.menuDeleteSelected(_:)), "\u{8}", target: target))
        return menu
    }

    private static func playbackMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Pause Wallpapers", #selector(AppDelegate.menuTogglePause(_:)), "p", target: target))
        menu.addItem(item("Shuffle", #selector(AppDelegate.menuShuffle(_:)), "j", target: target))
        menu.addItem(.separator())
        menu.addItem(item("Turn Off Live Wallpaper", #selector(AppDelegate.menuTurnOff(_:)), target: target))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }
}
