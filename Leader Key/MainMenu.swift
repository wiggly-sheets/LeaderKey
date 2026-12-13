import Cocoa

class MainMenu: NSMenu {
  init() {
    super.init(title: "MainMenu")

    let appMenu = NSMenuItem()
    appMenu.submenu = NSMenu(title: "Leader Key")
    appMenu.submenu?.items = [
      NSMenuItem(
        title: "About Leader Key",
        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
      .separator(),
      NSMenuItem(
        title: "Settings…", action: #selector(AppDelegate.settingsMenuItemActionHandler(_:)),
        keyEquivalent: ","),
      .separator(),
      NSMenuItem(
        title: "Quit Leader Key", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
      ),
    ]

    let editMenu = NSMenuItem()
    editMenu.submenu = NSMenu(title: "Edit")
    let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redoItem.keyEquivalentModifierMask = [.command, .shift]
    editMenu.submenu?.items = [
      NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
      redoItem,
      .separator(),
      NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
      NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
      NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
      NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
    ]

    let windowMenu = NSMenuItem()
    windowMenu.submenu = NSMenu(title: "Window")
    windowMenu.submenu?.items = [
      NSMenuItem(
        title: "Minimize", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m"),
      NSMenuItem(title: "Zoom", action: #selector(NSWindow.zoom(_:)), keyEquivalent: ""),
      .separator(),
      NSMenuItem(
        title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
      .separator(),
      NSMenuItem(
        title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)),
        keyEquivalent: ""),
    ]

    let helpMenu = NSMenuItem()
    helpMenu.submenu = NSMenu(title: "Help")
    helpMenu.submenu?.items = [
      NSMenuItem(
        title: "Keyboard Shortcuts…",
        action: #selector(AppDelegate.showKeyboardShortcutsMenuItemHandler(_:)),
        keyEquivalent: ""),
    ]

    items = [appMenu, editMenu, windowMenu, helpMenu]
  }

  required init(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}
