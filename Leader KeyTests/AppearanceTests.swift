import Defaults
import SwiftUI
import XCTest

@testable import LeaderKey

final class AppearanceTests: XCTestCase {
  func testGlassTintColorDefaultsToClear() {
    XCTAssertEqual(Defaults.Keys.glassTintColor.defaultValue, Color.clear)
  }
}
