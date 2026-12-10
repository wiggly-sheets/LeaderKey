import KeyboardShortcuts
import XCTest

@testable import Leader_Key

@MainActor
final class ShortcutDisplayTests: XCTestCase {
  func testHyperShortcutUsesSymbolWhenEnabled() {
    let shortcut = KeyboardShortcuts.Shortcut(
      .b, modifiers: [.control, .option, .shift, .command])

    XCTAssertEqual(
      ShortcutDisplay.text(for: shortcut, showHyperKeySymbol: true),
      "✦ + b")
  }

  func testHyperShortcutKeepsGlyphsWhenDisabled() {
    let shortcut = KeyboardShortcuts.Shortcut(
      .b, modifiers: [.control, .option, .shift, .command])

    XCTAssertEqual(
      ShortcutDisplay.text(for: shortcut, showHyperKeySymbol: false),
      shortcut.description)
  }

  func testHyperReturnKeepsGlyphs() {
    let shortcut = KeyboardShortcuts.Shortcut(
      .return, modifiers: [.control, .option, .shift, .command])

    XCTAssertEqual(
      ShortcutDisplay.text(for: shortcut, showHyperKeySymbol: true),
      shortcut.description)
  }

  func testPartialModifiersKeepGlyphs() {
    let shortcut = KeyboardShortcuts.Shortcut(
      .b, modifiers: [.control, .command])

    XCTAssertEqual(
      ShortcutDisplay.text(for: shortcut, showHyperKeySymbol: true),
      shortcut.description)
  }
}
