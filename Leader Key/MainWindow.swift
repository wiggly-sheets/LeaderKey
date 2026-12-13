import Cocoa
import QuartzCore
import SwiftUI

class PanelWindow: NSPanel {
  override var canBecomeKey: Bool { return true }

  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.nonactivatingPanel],
      backing: .buffered, defer: false
    )

    isFloatingPanel = true
    isReleasedWhenClosed = false
    animationBehavior = .none
    backgroundColor = .clear
    isOpaque = false
  }
}

class MainWindow: PanelWindow {
  override var acceptsFirstResponder: Bool { return true }
  override var canBecomeKey: Bool { return true }
  override var canBecomeMain: Bool { return true }

  var hasCheatsheet: Bool { return true }
  var controller: Controller

  required init(controller: Controller) {
    // Here to provide general interface
    // Themes should call super.init(controller:, contentRect:) to get a frame as well
    self.controller = controller
    super.init(contentRect: NSRect())
  }

  init(controller: Controller, contentRect: NSRect) {
    self.controller = controller
    super.init(contentRect: contentRect)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.modifierFlags.contains(.command) else { return false }
    // Let standard Edit shortcuts reach the menu/text system only while a
    // text control is editing (e.g. Undo in a text field). The overlay
    // panel holds no editable text, so otherwise Cmd+Z/X/C/V/A must still
    // fire leader-key bindings for those letters.
    let editShortcuts: Set<String> = ["z", "x", "c", "v", "a"]
    if let chars = event.charactersIgnoringModifiers?.lowercased(),
      chars.count == 1, editShortcuts.contains(chars),
      firstResponder is NSText
    {
      return false
    }
    controller.keyDown(with: event)
    return true
  }

  override func keyDown(with event: NSEvent) {
    controller.keyDown(with: event)
  }

  func show(on screen: NSScreen, after: (() -> Void)?) {
    makeKeyAndOrderFront(nil)
    after?()
  }

  func hide(after: (() -> Void)?) {
    close()
    after?()
  }

  func notFound() {
  }

  func cheatsheetOrigin(cheatsheetSize: NSSize) -> NSPoint {
    return NSPoint(x: 0, y: 0)
  }
}
