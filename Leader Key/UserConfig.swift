import Cocoa
import Combine
import CryptoKit
import Defaults

let emptyRoot = Group(key: "🚫", label: "Config error", actions: [])

class UserConfig: ObservableObject {
  @Published var root = emptyRoot {
    didSet {
      if !isLoading && root != emptyRoot && root != oldValue {
        saveConfigAsync()
      } else if isLoading && !isApplyingLoadedRoot && root != oldValue {
        // Edits made while a load is in flight would otherwise be overwritten
        // by the load completion; tag the in-progress load so only its
        // completion keeps the current root and reschedules a save.
        mutatedDuringLoadID = latestLoadID
      }
    }
  }
  @Published var validationErrors: [ValidationError] = []
  // O(1) lookup for row validation; keys are path strings like "1/0/3"
  @Published var validationErrorsByPath: [String: ValidationErrorType] = [:]

  let fileName = "config.json"
  let alertHandler: AlertHandler
  private let fileManager: FileManager
  private var lastReadChecksum: String?
  private var isLoading = false
  // Main-thread load bookkeeping: loadConfig is called on the main thread and
  // its completions return there, same as isLoading above.
  private var latestLoadID = 0
  // Load ID an edit was made during; nil when no load window holds an edit.
  private var mutatedDuringLoadID: Int?
  private var isApplyingLoadedRoot = false
  private let configIOQueue = DispatchQueue(label: "ConfigIO", qos: .userInitiated)
  private var saveWorkItem: DispatchWorkItem?
  // Guards saveGeneration and lastReadChecksum. The lock is held only for
  // brief generation/checksum reads and writes, never across file I/O.
  private let stateLock = NSLock()
  // Bumped when the config directory changes so saves captured earlier are dropped.
  private var saveGeneration = 0

  init(
    alertHandler: AlertHandler = DefaultAlertHandler(),
    fileManager: FileManager = .default
  ) {
    self.alertHandler = alertHandler
    self.fileManager = fileManager
  }

  private func readSaveGeneration() -> Int {
    stateLock.lock()
    defer { stateLock.unlock() }
    return saveGeneration
  }

  /// Increments the generation under the lock and returns the new value.
  private func advanceSaveGeneration() -> Int {
    stateLock.lock()
    defer { stateLock.unlock() }
    saveGeneration &+= 1
    return saveGeneration
  }

  // Compare-and-restore: only roll back when the generation is still the
  // value the failed switch bumped to. A bump made during the switch modal
  // (synchronous save, reload, another switch) must not be overwritten, or
  // saves captured against it would look current again.
  private func restoreSaveGeneration(_ generation: Int, expectedCurrent: Int) {
    stateLock.lock()
    defer { stateLock.unlock() }
    if saveGeneration == expectedCurrent {
      saveGeneration = generation
    }
  }

  private func readLastReadChecksum() -> String? {
    stateLock.lock()
    defer { stateLock.unlock() }
    return lastReadChecksum
  }

  private func writeLastReadChecksum(_ checksum: String?) {
    stateLock.lock()
    defer { stateLock.unlock() }
    lastReadChecksum = checksum
  }

  // MARK: - Public Interface

  func ensureAndLoad() {
    ensureValidConfigDirectory()
    ensureConfigFileExists()
    loadConfig()
  }

  func reloadFromFile() {
    // Drain first, as in changeDirectory: an in-flight performSave write
    // must land (and publish its checksum) before the reload reads the
    // file, or the reload can read pre-write bytes. Deadlock-free: this
    // runs on main, and IO-queue work never sync-waits on main (hops are
    // main.async only), so main -> IO cannot cycle.
    configIOQueue.sync {}
    // Invalidate saves captured against the pre-reload root, mirroring a
    // directory switch: without this a debounced save scheduled before the
    // reload can fire after it and overwrite the reloaded file.
    saveWorkItem?.cancel()
    saveWorkItem = nil
    _ = advanceSaveGeneration()
    Events.send(.willReload)
    loadConfig()
    Events.send(.didReload)
  }

  /// True when the file on disk differs from the checksum recorded at load or save.
  private func hasFileConflict() -> Bool {
    guard let lastChecksum = readLastReadChecksum(), exists else { return false }
    return getCurrentFileChecksum() != lastChecksum
  }

  private enum FileConflictResolution {
    case proceed
    case readFromFile
    case cancelled
  }

  /// Shows the conflict alert when the file changed on disk. Returns how the
  /// user resolved it; callers must distinguish read-from-file (state was
  /// already reloaded) from cancel (state unchanged) because rollback differs.
  /// Must be called on the main queue.
  private func resolveFileConflict() -> FileConflictResolution {
    guard hasFileConflict() else { return .proceed }

    let result = alertHandler.showAlert(
      style: .warning,
      message: "Configuration file changed on disk",
      informativeText:
        "The configuration file has been modified outside of the app. Choose 'Read from File' to load the external changes, or 'Overwrite' to save your current changes.",
      buttons: ["Overwrite", "Cancel", "Read from File"]
    )

    switch result {
    case .alertThirdButtonReturn:  // Read from File (rightmost, default)
      reloadFromFile()
      return .readFromFile
    case .alertFirstButtonReturn:  // Overwrite
      return .proceed
    default:  // Cancel
      return .cancelled
    }
  }

  func saveConfig() {
    // A synchronous save supersedes debounced saves captured against the same root.
    saveWorkItem?.cancel()
    saveWorkItem = nil
    // Drain so an in-flight performSave write cannot land after this write
    // with older bytes. Safe here: every caller runs on main (tests) or not
    // at all (prod saves go through saveConfigAsync/performSave), never on
    // configIOQueue, and IO work never sync-waits on main.
    configIOQueue.sync {}
    let targetURL = url
    // Bump so an already-executing async save drops at its generation guards
    // instead of overwriting this write afterwards with an older root.
    let generation = advanceSaveGeneration()
    let currentRoot = root

    guard resolveFileConflict() == .proceed else { return }

    let validationErrors = ConfigValidator.validate(group: currentRoot)
    guard generation == readSaveGeneration() else { return }
    setValidationErrors(validationErrors)

    let jsonData: Data
    do {
      jsonData = try Self.makeEncoder().encode(currentRoot)
    } catch {
      handleError(error, critical: true)
      return
    }

    // Unlocked write to the captured URL: a mid-write directory switch leaves
    // a stale write in the abandoned directory; the recheck keeps it unpublished.
    stateLock.lock()
    let isCurrent = generation == saveGeneration
    stateLock.unlock()
    guard isCurrent else { return }

    var writeError: Error?
    do {
      try writeFile(data: jsonData, to: targetURL)
    } catch {
      writeError = error
    }

    stateLock.lock()
    let stillCurrent = generation == saveGeneration
    if stillCurrent, writeError == nil {
      lastReadChecksum = calculateChecksum(jsonData)
    }
    stateLock.unlock()

    if let writeError, stillCurrent {
      handleError(writeError, critical: true)
    }
  }

  private func saveConfigAsync() {
    // Cancel any pending save
    saveWorkItem?.cancel()

    // Create a new debounced save work item
    let currentRoot = root
    let targetURL = url
    let generation = readSaveGeneration()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self = self else { return }

      // Perform file I/O on background queue
      do {
        let jsonData = try Self.makeEncoder().encode(currentRoot)

        // Check conflicts on background queue first, then switch to main for UI.
        if generation == self.readSaveGeneration(), self.hasFileConflict() {
          DispatchQueue.main.async {
            guard generation == self.readSaveGeneration(),
              self.resolveFileConflict() == .proceed else {
              return
            }
            self.performSave(
              jsonData, currentRoot: currentRoot, targetURL: targetURL,
              generation: generation)
          }
          return
        }

        DispatchQueue.main.async {
          self.performSave(
            jsonData, currentRoot: currentRoot, targetURL: targetURL, generation: generation)
        }
      } catch {
        DispatchQueue.main.async {
          self.handleError(error, critical: true)
        }
      }
    }

    saveWorkItem = workItem

    // Execute with 300ms debounce
    configIOQueue.asyncAfter(deadline: .now() + .milliseconds(300), execute: workItem)
  }

  /// Writes a captured snapshot only while the config directory is unchanged since capture.
  /// Internal seam for saveConfigAsync's main-queue hops.
  func performSave(
    _ jsonData: Data, currentRoot: Group, targetURL: URL, generation: Int
  ) {
    // Validate into a local first. A stale save must not publish validation
    // errors or a checksum for a directory it no longer belongs to.
    let validationErrors = ConfigValidator.validate(group: currentRoot)
    guard generation == readSaveGeneration() else { return }
    setValidationErrors(validationErrors)

    // Back to background for the file write. Unlocked write to the captured
    // URL: a mid-write directory switch leaves a stale write in the abandoned
    // directory, and the recheck below keeps it unpublished.
    configIOQueue.async { [weak self] in
      guard let self = self else { return }

      self.stateLock.lock()
      let isCurrent = generation == self.saveGeneration
      self.stateLock.unlock()
      guard isCurrent else { return }

      var writeError: Error?
      do {
        try self.writeFile(data: jsonData, to: targetURL)
      } catch {
        writeError = error
      }

      self.stateLock.lock()
      let stillCurrent = generation == self.saveGeneration
      if stillCurrent, writeError == nil {
        self.lastReadChecksum = self.calculateChecksum(jsonData)
      }
      self.stateLock.unlock()

      if let writeError, stillCurrent {
        DispatchQueue.main.async {
          self.handleError(writeError, critical: true)
        }
      }
    }
  }

  // MARK: - Directory Management

  static func defaultDirectory() -> String {
    let appSupportDir = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let path = (appSupportDir.path as NSString).appendingPathComponent(
      "Leader Key")
    do {
      try FileManager.default.createDirectory(
        atPath: path, withIntermediateDirectories: true)
    } catch {
      fatalError("Failed to create config directory")
    }
    return path
  }

  private func ensureValidConfigDirectory() {
    let dir = Defaults[.configDir]
    let defaultDir = Self.defaultDirectory()

    if !fileManager.fileExists(atPath: dir) {
      alertHandler.showAlert(
        style: .warning,
        message:
          "Config directory does not exist: \(dir)\nResetting to default location."
      )
      Defaults[.configDir] = defaultDir
    }
  }

  /// Switch the config directory, keeping the current config file available.
  /// Returns false and shows one alert when the target directory is unusable.
  @discardableResult
  func changeDirectory(to newPath: String) -> Bool {
    let newDir = (newPath as NSString).expandingTildeInPath
    let oldDir = Defaults[.configDir]
    guard newDir != oldDir else { return true }

    var isDir: ObjCBool = false
    if fileManager.fileExists(atPath: newDir, isDirectory: &isDir), !isDir.boolValue {
      alertHandler.showAlert(
        style: .warning,
        message: "Cannot use \(newDir) as config directory: it is not a folder.")
      return false
    }
    do {
      try fileManager.createDirectory(atPath: newDir, withIntermediateDirectories: true)
    } catch {
      alertHandler.showAlert(
        style: .warning,
        message:
          "Cannot use \(newDir) as config directory: \(error.localizedDescription)")
      return false
    }
    guard fileManager.isWritableFile(atPath: newDir) else {
      alertHandler.showAlert(
        style: .warning,
        message: "Cannot use \(newDir) as config directory: it is not writable.")
      return false
    }

    // Stop a pending save so it cannot write into the new directory.
    saveWorkItem?.cancel()
    saveWorkItem = nil

    // Drain the serial IO queue before snapshotting or bumping the generation.
    // A performSave write runs unlocked on this queue after passing its
    // generation check, so it can still be in flight here; without the barrier
    // it could land after the flush-write below and leave stale bytes against
    // the snapshot checksum. Deadlock-free: this runs on the main thread and
    // IO-queue work never synchronously waits on main (alerts and main-queue
    // hops are async-dispatch only), so main -> IO cannot cycle.
    configIOQueue.sync {}

    let previousRoot = root
    let previousGeneration = readSaveGeneration()
    // Bump the generation before copying so in-flight saves captured against
    // the old directory drop their checksum publish. The snapshot, not the
    // on-disk file, carries edits still inside the debounce window.
    let switchGeneration = advanceSaveGeneration()

    let snapshotData: Data
    do {
      snapshotData = try Self.makeEncoder().encode(previousRoot)
    } catch {
      restoreSaveGeneration(previousGeneration, expectedCurrent: switchGeneration)
      saveConfigAsync()
      alertHandler.showAlert(
        style: .critical,
        message: "Failed to copy config to \(newDir): \(error)\nKeeping \(oldDir).")
      return false
    }

    let targetPath = (newDir as NSString).appendingPathComponent(fileName)
    if fileManager.fileExists(atPath: targetPath) {
      // Never overwrite a config already present in the target directory.
      // Flush pending edits to the old file first so they are not lost when
      // the target config is loaded below, after the same conflict prompt
      // the save paths use.
      switch resolveFileConflict() {
      case .readFromFile:
        // The prompt already reloaded the old file, and that reload bumped
        // the generation again. Keep the bumped generation: restoring the
        // previous one would resurrect pre-reload saves, whose captured
        // root would then overwrite the reloaded file. Nothing to
        // reschedule: the reloaded root already matches the file on disk.
        return false
      case .cancelled:
        // Nothing was reloaded, so the previous generation is valid again
        // unless the generation moved during the modal; the CAS restore
        // then no-ops rather than resurrecting pre-modal saves.
        // Reschedule so edits still in memory are not stranded by the
        // cancelled switch. The drain above left file and checksum
        // consistent, so the rescheduled save prompts only for a genuine
        // external change, not a switch-induced mismatch. After a CAS
        // miss the reschedule is still safe: saveConfigAsync captures the
        // current generation and root at schedule time.
        restoreSaveGeneration(previousGeneration, expectedCurrent: switchGeneration)
        saveConfigAsync()
        return false
      case .proceed:
        break
      }
      do {
        try writeFile(data: snapshotData, to: url)
        writeLastReadChecksum(calculateChecksum(snapshotData))
      } catch {
        restoreSaveGeneration(previousGeneration, expectedCurrent: switchGeneration)
        saveConfigAsync()
        alertHandler.showAlert(
          style: .critical,
          message: "Failed to copy config to \(newDir): \(error)\nKeeping \(oldDir).")
        return false
      }
    }

    Defaults[.configDir] = newDir

    if !fileManager.fileExists(atPath: targetPath) {
      do {
        try writeFile(data: snapshotData)
      } catch {
        Defaults[.configDir] = oldDir
        // Back to the old directory, so its earlier saves are valid again.
        // Reschedule so the pending edits survive the failed switch.
        restoreSaveGeneration(previousGeneration, expectedCurrent: switchGeneration)
        saveConfigAsync()
        alertHandler.showAlert(
          style: .critical,
          message: "Failed to copy config to \(newDir): \(error)\nKeeping \(oldDir).")
        return false
      }
    }

    // Reload so the checksum and validation state match the new file.
    loadConfig()
    return true
  }

  // MARK: - File Operations

  var path: String {
    (Defaults[.configDir] as NSString).appendingPathComponent(fileName)
  }

  var url: URL {
    URL(fileURLWithPath: path)
  }

  var exists: Bool {
    fileManager.fileExists(atPath: path)
  }

  private func ensureConfigFileExists() {
    guard !exists else { return }

    do {
      try bootstrapConfig()
    } catch {
      handleError(error, critical: true)
    }
  }

  private func bootstrapConfig() throws {
    guard let data = defaultConfig.data(using: .utf8) else {
      throw NSError(
        domain: "UserConfig",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Failed to encode default config"]
      )
    }
    try writeFile(data: data)
  }

  private static func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    return encoder
  }

  /// Single write path; targetURL pins the directory a save was captured against.
  private func writeFile(data: Data, to targetURL: URL? = nil) throws {
    try data.write(to: targetURL ?? url, options: .atomic)
  }

  private func readFile() throws -> String {
    try String(contentsOfFile: path, encoding: .utf8)
  }

  private func calculateChecksum(_ content: String) -> String {
    let data = Data(content.utf8)
    return calculateChecksum(data)
  }

  private func calculateChecksum(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return digest.compactMap { String(format: "%02x", $0) }.joined()
  }

  private func getCurrentFileChecksum() -> String? {
    guard exists else { return nil }
    do {
      let content = try readFile()
      return calculateChecksum(content)
    } catch {
      return nil
    }
  }

  // MARK: - Config Loading

  private func loadConfig() {
    isLoading = true
    latestLoadID += 1
    let loadID = latestLoadID
    // An explicit newer load supersedes an earlier load's edit window: a
    // pre-switch edit tagged to the old load must not make this load keep
    // the pre-switch root.
    if mutatedDuringLoadID != nil && mutatedDuringLoadID != loadID {
      mutatedDuringLoadID = nil
    }
    let loadGeneration = readSaveGeneration()
    let loadURL = url

    guard exists else {
      isApplyingLoadedRoot = true
      root = emptyRoot
      isApplyingLoadedRoot = false
      setValidationErrors([])
      mutatedDuringLoadID = nil
      isLoading = false
      return
    }

    configIOQueue.async { [weak self] in
      guard let self = self else { return }

      do {
        let configString = try String(contentsOf: loadURL, encoding: .utf8)

        guard let jsonData = configString.data(using: .utf8) else {
          throw NSError(
            domain: "UserConfig",
            code: 1,
            userInfo: [
              NSLocalizedDescriptionKey: "Failed to encode config file as UTF-8"
            ]
          )
        }

        let decoder = JSONDecoder()
        let decodedRoot = try decoder.decode(Group.self, from: jsonData)
        let checksum = self.calculateChecksum(configString)
        let validationErrors = ConfigValidator.validate(group: decodedRoot)

        DispatchQueue.main.async {
          // A newer load supersedes this one: drop the publish entirely and
          // leave isLoading and any edit tag to the newer load, whose start
          // already cleared or retagged it.
          guard loadID == self.latestLoadID else { return }
          // The generation moved without a newer load (synchronous save, or
          // a bump during a switch modal): drop the publish and clear an
          // edit tagged to this load; the bumper owns the current root, so
          // the edit must not carry into a later load.
          guard loadGeneration == self.readSaveGeneration() else {
            if self.mutatedDuringLoadID == loadID {
              self.mutatedDuringLoadID = nil
            }
            self.isLoading = false
            return
          }
          let mutated = self.mutatedDuringLoadID == loadID && self.root != emptyRoot
          if self.mutatedDuringLoadID == loadID {
            self.mutatedDuringLoadID = nil
          }
          if mutated {
            // Keep the edited root. Publishing the loaded checksum anchors
            // conflict detection to the file as read, so the rescheduled
            // save prompts only if the file diverged externally since.
            // Publish validation for the kept root, as performSave does.
            self.writeLastReadChecksum(checksum)
            self.setValidationErrors(ConfigValidator.validate(group: self.root))
            self.isLoading = false
            self.saveConfigAsync()
          } else {
            self.isApplyingLoadedRoot = true
            self.root = decodedRoot
            self.isApplyingLoadedRoot = false
            self.writeLastReadChecksum(checksum)
            self.setValidationErrors(validationErrors)
            self.isLoading = false
          }
        }
      } catch {
        DispatchQueue.main.async {
          // Superseded: leave the edit tag to the newer load.
          guard loadID == self.latestLoadID else { return }
          let editDuringLoad =
            self.mutatedDuringLoadID == loadID && self.root != emptyRoot
          if self.mutatedDuringLoadID == loadID {
            self.mutatedDuringLoadID = nil
          }
          self.isLoading = false
          // Generation moved: the bumper owns the current root, as on the
          // success path above, so no reschedule here.
          guard loadGeneration == self.readSaveGeneration() else { return }
          self.handleError(error, critical: false)
          // didSet suppressed scheduling during the failed load; reschedule
          // or the edit stays in memory only.
          if editDuringLoad {
            self.saveConfigAsync()
          }
        }
      }
    }
  }

  // MARK: - Error Handling

  private func handleError(_ error: Error, critical: Bool) {
    alertHandler.showAlert(
      style: critical ? .critical : .warning, message: "\(error)")
    if critical {
      root = emptyRoot
      setValidationErrors([])
    }
  }
}

// MARK: - Validation helpers
extension UserConfig {
  private func pathKey(_ path: [Int]) -> String { path.map(String.init).joined(separator: "/") }

  func setValidationErrors(_ errors: [ValidationError]) {
    validationErrors = errors
    var map: [String: ValidationErrorType] = [:]
    for e in errors {
      map[pathKey(e.path)] = e.type
    }
    validationErrorsByPath = map
  }

  func validationError(at path: [Int]) -> ValidationErrorType? {
    validationErrorsByPath[pathKey(path)]
  }
}

let defaultConfig = """
  {
      "type": "group",
      "actions": [
          { "key": "t", "type": "application", "value": "/System/Applications/Utilities/Terminal.app" },
          {
              "key": "o",
              "type": "group",
              "actions": [
                  { "key": "s", "type": "application", "value": "/Applications/Safari.app" },
                  { "key": "e", "type": "application", "value": "/Applications/Mail.app" },
                  { "key": "i", "type": "application", "value": "/System/Applications/Music.app" },
                  { "key": "m", "type": "application", "value": "/Applications/Messages.app" }
              ]
          },
          {
              "key": "r",
              "type": "group",
              "actions": [
                  { "key": "e", "type": "url", "value": "raycast://extensions/raycast/emoji-symbols/search-emoji-symbols" },
                  { "key": "p", "type": "url", "value": "raycast://confetti" },
                  { "key": "c", "type": "url", "value": "raycast://extensions/raycast/system/open-camera" }
              ]
          }
      ]
  }
  """

enum Type: String, Codable {
  case group
  case application
  case url
  case command
  case folder
  /// Inserts literal text. Newlines press Return, so terminals and editors may execute commands.
  case text
}

protocol Item {
  var key: String? { get }
  var type: Type { get }
  var label: String? { get }
  var displayName: String { get }
  var iconPath: String? { get set }
}

struct Action: Item, Codable, Equatable {
  // UI-only stable identity. Not persisted to JSON.
  var uiid: UUID = UUID()

  var key: String?
  var type: Type
  var label: String?
  var value: String
  var iconPath: String?

  private enum CodingKeys: String, CodingKey { case key, type, label, value, iconPath }

  init(
    uiid: UUID = UUID(), key: String?, type: Type, label: String? = nil, value: String,
    iconPath: String? = nil
  ) {
    self.uiid = uiid
    self.key = key
    self.type = type
    self.label = label
    self.value = value
    self.iconPath = iconPath
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.uiid = UUID()
    self.key = try c.decodeIfPresent(String.self, forKey: .key)
    self.type = try c.decode(Type.self, forKey: .type)
    self.label = try c.decodeIfPresent(String.self, forKey: .label)
    self.value = try c.decode(String.self, forKey: .value)
    self.iconPath = try c.decodeIfPresent(String.self, forKey: .iconPath)
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    // Always encode key in textual form for JSON
    if let keyValue = key {
      let textualKey = KeyMaps.text(for: keyValue) ?? keyValue
      try c.encode(textualKey, forKey: .key)
    }
    try c.encode(type, forKey: .type)
    try c.encode(value, forKey: .value)
    if let l = label, !l.isEmpty { try c.encode(l, forKey: .label) }
    try c.encodeIfPresent(iconPath, forKey: .iconPath)
  }
}

struct Group: Item, Codable, Equatable {
  // UI-only stable identity. Not persisted to JSON.
  var uiid: UUID = UUID()

  var key: String?
  var type: Type = .group
  var label: String?
  var iconPath: String?
  var actions: [ActionOrGroup]

  var displayName: String {
    guard let labelValue = label else { return "Group" }
    if labelValue.isEmpty { return "Group" }
    return labelValue
  }

  static func == (lhs: Group, rhs: Group) -> Bool {
    return lhs.key == rhs.key && lhs.type == rhs.type && lhs.label == rhs.label
      && lhs.iconPath == rhs.iconPath && lhs.actions == rhs.actions
  }
  private enum CodingKeys: String, CodingKey { case key, type, label, iconPath, actions }

  init(
    uiid: UUID = UUID(), key: String?, type: Type = .group, label: String? = nil,
    iconPath: String? = nil, actions: [ActionOrGroup]
  ) {
    self.uiid = uiid
    self.key = key
    self.type = type
    self.label = label
    self.iconPath = iconPath
    self.actions = actions
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.uiid = UUID()
    self.key = try c.decodeIfPresent(String.self, forKey: .key)
    self.type = .group
    self.label = try c.decodeIfPresent(String.self, forKey: .label)
    self.iconPath = try c.decodeIfPresent(String.self, forKey: .iconPath)
    self.actions = try c.decode([ActionOrGroup].self, forKey: .actions)
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    // Always encode key in textual form for JSON
    if let keyValue = key {
      let textualKey = KeyMaps.text(for: keyValue) ?? keyValue
      try c.encode(textualKey, forKey: .key)
    }
    try c.encode(Type.group, forKey: .type)
    try c.encode(actions, forKey: .actions)
    if let l = label, !l.isEmpty { try c.encode(l, forKey: .label) }
    try c.encodeIfPresent(iconPath, forKey: .iconPath)
  }
}

enum ActionOrGroup: Codable, Equatable {
  case action(Action)
  case group(Group)

  var item: Item {
    switch self {
    case .group(let group): return group
    case .action(let action): return action
    }
  }

  private enum CodingKeys: String, CodingKey {
    case key, type, value, actions, label, iconPath
  }

  var uiid: UUID {
    switch self {
    case .action(let a): return a.uiid
    case .group(let g): return g.uiid
    }
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let key = try container.decode(String?.self, forKey: .key)
    let type = try container.decode(Type.self, forKey: .type)
    let label = try container.decodeIfPresent(String.self, forKey: .label)
    let iconPath = try container.decodeIfPresent(String.self, forKey: .iconPath)

    switch type {
    case .group:
      let actions = try container.decode([ActionOrGroup].self, forKey: .actions)
      self = .group(Group(key: key, label: label, iconPath: iconPath, actions: actions))
    default:
      let value = try container.decode(String.self, forKey: .value)
      self = .action(Action(key: key, type: type, label: label, value: value, iconPath: iconPath))
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .action(let action):
      // Always encode key in textual form for JSON
      if let keyValue = action.key {
        let textualKey = KeyMaps.text(for: keyValue) ?? keyValue
        try container.encode(textualKey, forKey: .key)
      } else {
        try container.encodeIfPresent(action.key, forKey: .key)
      }
      try container.encode(action.type, forKey: .type)
      try container.encode(action.value, forKey: .value)
      if action.label != nil && !action.label!.isEmpty {
        try container.encodeIfPresent(action.label, forKey: .label)
      }
      try container.encodeIfPresent(action.iconPath, forKey: .iconPath)
    case .group(let group):
      // Always encode key in textual form for JSON
      if let keyValue = group.key {
        let textualKey = KeyMaps.text(for: keyValue) ?? keyValue
        try container.encode(textualKey, forKey: .key)
      } else {
        try container.encodeIfPresent(group.key, forKey: .key)
      }
      try container.encode(Type.group, forKey: .type)
      try container.encode(group.actions, forKey: .actions)
      if group.label != nil && !group.label!.isEmpty {
        try container.encodeIfPresent(group.label, forKey: .label)
      }
      try container.encodeIfPresent(group.iconPath, forKey: .iconPath)
    }
  }
}
