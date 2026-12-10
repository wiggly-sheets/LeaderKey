import AppKit
import ApplicationServices
import Carbon

enum TextInserter {
  enum Segment: Equatable {
    case text(String)
    case newline
    case tab
  }

  /// Bounds UTF-16 units in the unicode payload of a single CGEvent, which large
  /// strings can stall. A single grapheme larger than the limit (e.g. a ZWJ emoji
  /// sequence) goes in its own chunk and exceeds the limit; a cluster cannot be split.
  static let maxChunkUTF16Length = 20

  private static let promptLock = NSLock()
  private static var promptedForAccessibility = false

  static func segments(for text: String) -> [Segment] {
    var result: [Segment] = []
    var buffer = ""
    var bufferUTF16Length = 0

    func flush() {
      guard !buffer.isEmpty else { return }
      result.append(.text(buffer))
      buffer.removeAll(keepingCapacity: true)
      bufferUTF16Length = 0
    }

    for character in text {
      switch character {
      case "\n", "\r\n":
        flush()
        result.append(.newline)
      case "\t":
        flush()
        result.append(.tab)
      default:
        // Drop control characters, which cannot be typed as text.
        if character.unicodeScalars.allSatisfy({ $0.value < 0x20 || $0.value == 0x7F }) {
          continue
        }

        let utf16Length = String(character).utf16.count
        if !buffer.isEmpty && bufferUTF16Length + utf16Length > maxChunkUTF16Length {
          flush()
        }
        buffer.append(character)
        bufferUTF16Length += utf16Length
      }
    }

    flush()
    return result
  }

  static func insert(_ text: String, alertHandler: AlertHandler = DefaultAlertHandler.shared) {
    guard !text.isEmpty else { return }

    guard !IsSecureEventInputEnabled() else {
      alertHandler.showAlert(
        title: "Secure input is active",
        message: "Leader Key cannot insert text while secure input is enabled.")
      return
    }

    guard AXIsProcessTrusted() else {
      if claimAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
      }
      alertHandler.showAlert(
        title: "Accessibility permission required",
        message:
          "Enable Leader Key in System Settings > Privacy & Security > Accessibility to insert text snippets."
      )
      return
    }

    DispatchQueue.global(qos: .userInteractive).async {
      post(segments(for: text))
    }
  }

  /// Returns true only on the first call, so the system prompt is shown once.
  private static func claimAccessibilityPrompt() -> Bool {
    promptLock.lock()
    defer { promptLock.unlock() }

    if promptedForAccessibility {
      return false
    }
    promptedForAccessibility = true
    return true
  }

  private static func post(_ segments: [Segment]) {
    let source = CGEventSource(stateID: .hidSystemState)

    for segment in segments {
      switch segment {
      case .text(let text):
        postUnicode(text, source: source)
      case .newline:
        postKey(CGKeyCode(kVK_Return), source: source)
      case .tab:
        postKey(CGKeyCode(kVK_Tab), source: source)
      }
    }
  }

  private static func postUnicode(_ text: String, source: CGEventSource?) {
    let units = Array(text.utf16)
    guard
      let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
    else { return }

    units.withUnsafeBufferPointer { buffer in
      down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress)
      up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress)
    }
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
  }

  private static func postKey(_ keyCode: CGKeyCode, source: CGEventSource?) {
    CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)?
      .post(tap: .cghidEventTap)
    CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)?
      .post(tap: .cghidEventTap)
  }
}
