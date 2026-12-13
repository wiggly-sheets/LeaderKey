import Defaults
import XCTest

@testable import Leader_Key

class TestAlertManager: AlertHandler {
  var shownAlerts: [(style: NSAlert.Style, message: String)] = []
  // Responses returned in order by the button alert; defaults to Overwrite.
  var queuedResponses: [NSApplication.ModalResponse] = []

  func showAlert(style: NSAlert.Style, message: String) {
    shownAlerts.append((style: style, message: message))
  }

  func showAlert(
    style: NSAlert.Style, message: String, informativeText: String, buttons: [String]
  ) -> NSApplication.ModalResponse {
    shownAlerts.append((style: style, message: message))
    return queuedResponses.isEmpty ? .alertFirstButtonReturn : queuedResponses.removeFirst()
  }

  func reset() {
    shownAlerts = []
    queuedResponses = []
  }
}

final class UserConfigTests: XCTestCase {
  var tempBaseDir: String!
  var testAlertManager: TestAlertManager!
  var subject: UserConfig!
  var originalSuite: UserDefaults!

  override func setUp() {
    super.setUp()

    // Create a temporary UserDefaults suite for testing
    originalSuite = defaultsSuite
    defaultsSuite = UserDefaults(suiteName: UUID().uuidString)!

    // Create a unique temporary directory for each test
    tempBaseDir = NSTemporaryDirectory().appending("/LeaderKeyTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(atPath: tempBaseDir, withIntermediateDirectories: true)

    testAlertManager = TestAlertManager()
    subject = UserConfig(alertHandler: testAlertManager)

    // Set the config directory to our temp directory by default
    Defaults[.configDir] = tempBaseDir
  }

  override func tearDown() {
    try? FileManager.default.removeItem(atPath: tempBaseDir)
    testAlertManager.reset()

    // Restore original UserDefaults suite
    defaultsSuite = originalSuite

    subject = nil
    super.tearDown()
  }

  func testInitializesWithDefaults() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()

    XCTAssertNotEqual(subject.root, emptyRoot)
    XCTAssertTrue(subject.exists)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
  }

  func testCreatesDefaultConfigDirIfNotExists() throws {
    let defaultDir = UserConfig.defaultDirectory()
    // Remove both directory and config file
    try? FileManager.default.removeItem(atPath: defaultDir)
    try? FileManager.default.removeItem(
      atPath: (defaultDir as NSString).appendingPathComponent("config.json"))
    Defaults[.configDir] = defaultDir

    subject.ensureAndLoad()
    waitForConfigLoad()

    XCTAssertTrue(FileManager.default.fileExists(atPath: defaultDir))
    XCTAssertTrue(subject.exists)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
    XCTAssertNotEqual(subject.root, emptyRoot)  // Verify the config was parsed successfully
  }

  func testResetsToDefaultDirWhenCustomDirDoesNotExist() throws {
    let nonExistentDir = tempBaseDir.appending("/DoesNotExist")
    Defaults[.configDir] = nonExistentDir

    subject.ensureAndLoad()
    waitForConfigLoad()

    XCTAssertEqual(Defaults[.configDir], UserConfig.defaultDirectory())
    XCTAssertEqual(testAlertManager.shownAlerts.count, 1)
    XCTAssertEqual(testAlertManager.shownAlerts[0].style, .warning)
    XCTAssertTrue(
      testAlertManager.shownAlerts[0].message.contains("Config directory does not exist"))
    XCTAssertTrue(subject.exists)
  }

  func testShowsAlertWhenConfigFileFailsToParse() throws {
    // First ensure we're in the default directory since custom dirs are no longer supported
    Defaults[.configDir] = UserConfig.defaultDirectory()

    let invalidJSON = "{ invalid json }"
    try invalidJSON.write(to: subject.url, atomically: true, encoding: .utf8)

    subject.ensureAndLoad()
    waitForConfigLoad()

    XCTAssertEqual(subject.root, emptyRoot)
    XCTAssertGreaterThan(testAlertManager.shownAlerts.count, 0)
    // Verify that at least one warning alert was shown (JSON parsing errors are non-critical)
    XCTAssertTrue(
      testAlertManager.shownAlerts.contains { alert in
        alert.style == .warning
      })
  }

  func testValidationIssuesDoNotTriggerAlerts() throws {
    let json = """
      {
        "actions": [
          { "key": "a", "type": "application", "value": "/Applications/Safari.app" },
          { "key": "a", "type": "url", "value": "https://example.com" }
        ]
      }
      """

    try json.write(to: subject.url, atomically: true, encoding: .utf8)

    subject.ensureAndLoad()
    waitForConfigLoad()

    XCTAssertFalse(subject.validationErrors.isEmpty)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)

    testAlertManager.reset()
    subject.saveConfig()

    XCTAssertFalse(subject.validationErrors.isEmpty)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
  }

  func testChangeDirectoryCopiesCurrentConfig() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()
    let expectedRoot = subject.root

    let newDir = tempBaseDir.appending("/NewConfigDir")
    XCTAssertTrue(subject.changeDirectory(to: newDir))
    waitForConfigLoad()

    XCTAssertEqual(Defaults[.configDir], (newDir as NSString).expandingTildeInPath)
    XCTAssertTrue(FileManager.default.fileExists(atPath: subject.path))

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    XCTAssertEqual(try encoder.encode(subject.root), try encoder.encode(expectedRoot))
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
  }

  func testChangeDirectoryKeepsOldDirectoryWhenTargetIsNotAFolder() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()

    let filePath = tempBaseDir.appending("/NotAFolder")
    try "x".write(toFile: filePath, atomically: true, encoding: .utf8)

    XCTAssertFalse(subject.changeDirectory(to: filePath))
    XCTAssertEqual(Defaults[.configDir], tempBaseDir)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 1)
  }

  func testChangeDirectoryPreservesPendingEditWhenTargetHasNoConfig() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()

    // Edit inside the 300ms debounce window: the save has not run yet.
    subject.root = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "z", type: .url, label: "PendingEdit", value: "https://pending.example"))
      ])

    let newDir = tempBaseDir.appending("/PendingEditDir")
    XCTAssertTrue(subject.changeDirectory(to: newDir))
    waitForConfigLoad()

    let onDisk = try String(contentsOfFile: subject.path, encoding: .utf8)
    XCTAssertTrue(onDisk.contains("PendingEdit"))
    XCTAssertEqual(subject.root.actions(label: "PendingEdit").count, 1)
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
  }

  func testStaleSaveDoesNotPublishValidationErrorsOrChecksum() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()

    // The target config fails to decode, so loading it after the switch
    // cannot overwrite the validation/checksum state asserted below.
    let newDir = tempBaseDir.appending("/StaleSaveDir")
    try FileManager.default.createDirectory(atPath: newDir, withIntermediateDirectories: true)
    try "{ invalid json }".write(
      to: URL(fileURLWithPath: newDir).appendingPathComponent("config.json"),
      atomically: true, encoding: .utf8)
    let oldPath = subject.path

    // Schedule a real debounced save captured against the old directory.
    let capturedRoot = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "c", type: .url, label: "Captured", value: "https://captured.example"))
      ])
    subject.root = capturedRoot
    let sentinel = ValidationError(path: [9], message: "sentinel", type: .emptyKey)
    subject.setValidationErrors([sentinel])

    // Queue the directory switch on the main queue, then block main past the
    // 300ms debounce so the save enqueues performSave behind the switch.
    // Releasing main runs the switch's generation bump before performSave.
    DispatchQueue.main.async {
      self.subject.changeDirectory(to: newDir)
    }
    let gate = DispatchSemaphore(value: 0)
    _ = gate.wait(timeout: .now() + 0.8)

    // The switch snapshots this root, so its flushed checksum differs from
    // the stale save's captured payload.
    let flushedRoot = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "d", type: .url, label: "Flushed", value: "https://flushed.example"))
      ])
    subject.root = flushedRoot
    waitForConfigLoad()

    // The stale save was dropped entirely: sentinel validation survives
    // (a live save of the valid captured root would publish no errors).
    XCTAssertEqual(subject.validationErrors, [sentinel])

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    XCTAssertEqual(
      try Data(contentsOf: URL(fileURLWithPath: oldPath)), try encoder.encode(flushedRoot))

    // The recorded checksum is the flushed snapshot's, not the stale
    // payload's: writing the captured payload externally still conflicts.
    // (If the stale save had published its checksum, this would match.)
    testAlertManager.reset()
    try encoder.encode(capturedRoot).write(to: subject.url)
    subject.saveConfig()
    XCTAssertTrue(
      testAlertManager.shownAlerts.contains {
        $0.message.contains("Configuration file changed on disk")
      })
  }

  func testReloadFromFileInvalidatesPendingDebouncedSave() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()
    let reloadedRoot = subject.root

    // Edit inside the 300ms debounce window: the save has not run yet.
    subject.root = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "z", type: .url, label: "DiscardedEdit", value: "https://discarded.example"))
      ])

    subject.reloadFromFile()
    waitForConfigLoad()

    // Wait past the debounce window so a save that was not invalidated
    // would have fired and overwritten the reloaded file by now.
    let flushed = expectation(description: "debounce window elapsed")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { flushed.fulfill() }
    wait(for: [flushed], timeout: 2.0)

    // Cross-decode equality would compare fresh Action uiids minted by
    // each decode; compare persisted JSON with app encoder settings instead.
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    XCTAssertEqual(try encoder.encode(subject.root), try encoder.encode(reloadedRoot))
    XCTAssertEqual(subject.root.actions(label: "DiscardedEdit").count, 0)
    let onDisk = try String(contentsOfFile: subject.path, encoding: .utf8)
    XCTAssertFalse(onDisk.contains("DiscardedEdit"))
    XCTAssertEqual(testAlertManager.shownAlerts.count, 0)
  }

  func testCancelledDirectorySwitchReschedulesPendingEdit() throws {
    subject.ensureAndLoad()
    waitForConfigLoad()
    let oldDir = tempBaseDir
    let oldPath = subject.path

    // Target directory already has a config, so the switch asks first.
    let newDir = tempBaseDir.appending("/CancelSwitchDir")
    try FileManager.default.createDirectory(atPath: newDir, withIntermediateDirectories: true)
    try String(contentsOfFile: oldPath, encoding: .utf8).write(
      to: URL(fileURLWithPath: newDir).appendingPathComponent("config.json"),
      atomically: true, encoding: .utf8)

    // External change to the old file, so the switch prompt appears.
    let external = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "e", type: .url, label: "ExternalEdit", value: "https://external.example"))
      ])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    try encoder.encode(external).write(to: subject.url)

    testAlertManager.reset()
    // First prompt (the switch) is cancelled; the rescheduled save then
    // prompts again for the same external change and is overwritten.
    testAlertManager.queuedResponses = [.alertSecondButtonReturn, .alertFirstButtonReturn]

    // Pending edit inside the debounce window.
    subject.root = Group(
      key: nil,
      actions: [
        .action(
          Action(key: "z", type: .url, label: "PendingEdit", value: "https://pending.example"))
      ])

    XCTAssertFalse(subject.changeDirectory(to: newDir))
    XCTAssertEqual(Defaults[.configDir], oldDir)

    // The rescheduled save debounces 300ms, prompts, then writes.
    let flushed = expectation(description: "rescheduled save flushed")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { flushed.fulfill() }
    wait(for: [flushed], timeout: 2.0)

    XCTAssertEqual(Defaults[.configDir], oldDir)
    let onDisk = try String(contentsOfFile: oldPath, encoding: .utf8)
    XCTAssertTrue(onDisk.contains("PendingEdit"))
    XCTAssertFalse(onDisk.contains("ExternalEdit"))
    XCTAssertEqual(testAlertManager.shownAlerts.count, 2)
  }

  func testTextActionRoundTrips() throws {
    let action = Action(key: "s", type: .text, label: "Reply", value: "Thanks\nfor the review")

    let data = try JSONEncoder().encode(ActionOrGroup.action(action))
    guard case .action(let decoded) = try JSONDecoder().decode(ActionOrGroup.self, from: data)
    else {
      return XCTFail("Expected an action")
    }

    XCTAssertEqual(decoded.key, "s")
    XCTAssertEqual(decoded.type, .text)
    XCTAssertEqual(decoded.label, "Reply")
    XCTAssertEqual(decoded.value, "Thanks\nfor the review")
  }

  func testTextActionDisplayNameIsTruncatedToOneLine() {
    let value = String(repeating: "x", count: 50)
    let action = Action(key: "s", type: .text, value: "first\nsecond")

    XCTAssertEqual(action.displayName, "first second")
    XCTAssertEqual(
      Action(key: "s", type: .text, value: value).displayName,
      String(value.prefix(40)))
  }

  func testActionsByLabelCollectsNestedMatchesInDocumentOrder() {
    let root = Group(
      key: nil,
      actions: [
        .action(Action(key: "a", type: .url, label: "Open", value: "https://one.example")),
        .group(
          Group(
            key: "g",
            actions: [
              .action(Action(key: "b", type: .url, label: "Open", value: "https://two.example")),
              .group(
                Group(
                  key: "h",
                  actions: [
                    .action(
                      Action(
                        key: "c", type: .url, label: "Open", value: "https://three.example")),
                    .action(
                      Action(
                        key: "d", type: .url, label: "Other", value: "https://four.example")),
                  ])),
            ])),
      ])

    let matches = root.actions(label: "Open")

    // Duplicate labels stay visible as a count, which is how the URL scheme rejects ambiguity.
    XCTAssertEqual(
      matches.map(\.value),
      ["https://one.example", "https://two.example", "https://three.example"])
  }

  func testActionsByLabelReturnsEmptyWhenLabelIsMissing() {
    let root = Group(
      key: nil,
      actions: [
        .action(Action(key: "a", type: .url, label: "Open", value: "https://one.example"))
      ])

    XCTAssertTrue(root.actions(label: "Missing").isEmpty)
  }

  private func waitForConfigLoad() {
    let expectation = expectation(description: "config load flush")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      expectation.fulfill()
    }
    self.wait(for: [expectation], timeout: 1.0)
  }
}

final class EditorNodeDuplicationTests: XCTestCase {
  func testDuplicateLandsAfterOriginalWithFreshStableID() {
    let parent = EditorNode.group(
      Group(
        key: nil,
        actions: [.action(Action(key: "a", type: .url, value: "https://example.com"))]),
      parent: nil)
    let original = parent.children[0]

    guard let copy = original.duplicateInParent() else {
      XCTFail("duplicateInParent returned nil")
      return
    }

    XCTAssertEqual(parent.children.count, 2)
    XCTAssertTrue(parent.children[0] === original)
    XCTAssertTrue(parent.children[1] === copy)
    XCTAssertNotEqual(original.stableID, copy.stableID)
  }
}
