import AppKit
import SwiftUI

extension NSWorkspace {
  /// True when the user enabled Reduce Motion in Accessibility settings.
  var reduceMotionEnabled: Bool {
    accessibilityDisplayShouldReduceMotion
  }
}

// Allow optional strings as values for TextField
func ?? <T>(lhs: Binding<T?>, rhs: T) -> Binding<T> {
  Binding(
    get: { lhs.wrappedValue ?? rhs },
    set: { lhs.wrappedValue = $0 }
  )
}
