import Cocoa

protocol AlertHandler {
  func showAlert(style: NSAlert.Style, message: String)
  func showAlert(style: NSAlert.Style, message: String, informativeText: String, buttons: [String])
    -> NSApplication.ModalResponse
  func showTextPrompt(title: String, initial: String) -> String?
}

extension AlertHandler {
  /// Warning alert with an OK button; the title becomes the alert's message text.
  func showAlert(title: String, message: String) {
    _ = showAlert(style: .warning, message: title, informativeText: message, buttons: ["OK"])
  }

  /// Text prompt (accessory field, OK/Cancel) that showAlert cannot express; returns field text on OK, nil on Cancel.
  func showTextPrompt(title: String, initial: String) -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    let field = NSTextField(string: initial)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
    alert.accessoryView = field
    // Focus and select all when the dialog opens
    alert.window.initialFirstResponder = field
    field.selectText(nil)
    return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
  }
}

class DefaultAlertHandler: AlertHandler {
  static let shared = DefaultAlertHandler()

  func showAlert(style: NSAlert.Style, message: String) {
    let alert = NSAlert()
    alert.alertStyle = style
    alert.messageText = message
    alert.runModal()
  }

  func showAlert(style: NSAlert.Style, message: String, informativeText: String, buttons: [String])
    -> NSApplication.ModalResponse
  {
    let alert = NSAlert()
    alert.alertStyle = style
    alert.messageText = message
    alert.informativeText = informativeText

    for button in buttons {
      alert.addButton(withTitle: button)
    }

    return alert.runModal()
  }
}
