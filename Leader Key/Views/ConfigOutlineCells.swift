import AppKit
import Defaults
import KeyboardShortcuts
import ObjectiveC
import SwiftUI
import SymbolPicker
import UniformTypeIdentifiers

class ActionCellView: NSTableCellView, NSWindowDelegate {
  private enum Layout {
    static let keyWidth: CGFloat = 28
    static let typeWidth: CGFloat = 110
    static let chooserWidth: CGFloat = 70
    static let valueWidth: CGFloat = 360
    static let labelWidth: CGFloat = 160
    static let iconButtonWidth: CGFloat = 28
    static let iconSize: CGFloat = 24
  }
  private var keyButton = NSButton()
  private var typePopup = NSPopUpButton()
  private var iconButton = NSButton()
  private var valueStack = NSStackView()
  private var labelButton = NSButton()
  private var moreBtn = NSButton()
  private var alertHandler: AlertHandler = DefaultAlertHandler.shared

  private var onChange: ((EditorPayload) -> Void)?
  private var onDelete: (() -> Void)?
  private var onDuplicate: (() -> Void)?
  private var node: EditorNode?
  private var currentValidationError: ValidationErrorType?
  private var symbolWindow: NSWindow?
  private weak var symbolParent: NSWindow?

  convenience init(identifier: NSUserInterfaceItemIdentifier) {
    self.init(frame: .zero)
    self.identifier = identifier
    setup()
  }

  private func setup() {
    wantsLayer = true

    let container = NSStackView()
    container.orientation = .horizontal
    container.spacing = 8
    container.translatesAutoresizingMaskIntoConstraints = false

    keyButton.bezelStyle = .rounded
    keyButton.controlSize = .regular
    keyButton.widthAnchor.constraint(equalToConstant: Layout.keyWidth).isActive = true
    keyButton.wantsLayer = true
    keyButton.setAccessibilityLabel("Shortcut key")
    keyButton.toolTip = "Choose a shortcut key"
    typePopup.addItems(withTitles: Type.actionTypes.map(\.displayName))
    typePopup.controlSize = .regular
    typePopup.widthAnchor.constraint(equalToConstant: Layout.typeWidth).isActive = true
    valueStack.orientation = .horizontal
    valueStack.spacing = 6
    labelButton.bezelStyle = .rounded
    labelButton.controlSize = .regular
    do {  // Ensure minimum width to prevent text from being cut off
      let minConstraint = labelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 60)
      minConstraint.priority = .required
      minConstraint.isActive = true
    }
    moreBtn.bezelStyle = .rounded
    moreBtn.controlSize = .regular
    moreBtn.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
    moreBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true
    moreBtn.setAccessibilityLabel("More actions")
    moreBtn.toolTip = "More actions"
    iconButton.bezelStyle = .rounded
    iconButton.controlSize = .regular
    iconButton.imagePosition = .imageOnly
    iconButton.imageScaling = .scaleProportionallyDown
    iconButton.widthAnchor.constraint(equalToConstant: Layout.iconButtonWidth).isActive = true
    iconButton.setAccessibilityLabel("Choose icon")
    iconButton.toolTip = "Choose icon"

    for view in [keyButton, typePopup, iconButton, labelButton, moreBtn] {
      view.makeRigid()
    }

    valueStack.makeFlex()

    for view in [keyButton, typePopup, iconButton, valueStack, labelButton, moreBtn] {
      container.addArrangedSubview(view)
    }
    addSubview(container)
    NSLayoutConstraint.activate([
      // Leave a small drag gutter so drags can start even when row is full of controls
      container.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      container.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      container.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      container.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
    ])

    // Actions
    keyButton.targetClosure { [weak self] in self?.beginKeyCapture() }
    typePopup.targetClosure { [weak self] in self?.propagate() }
    iconButton.targetClosure { [weak self] in self?.showIconMenu(anchor: self?.iconButton) }
    labelButton.targetClosure { [weak self] in
      guard let self else { return }
      self.promptText(
        anchor: labelButton, title: "Label", initial: currentAction()?.label ?? ""
      ) { text in
        guard var a = self.currentAction() else { return }
        a.label = text.isEmpty ? nil : text
        self.onChange?(.action(a))
        self.updateButtons(for: a)
      }
    }
    moreBtn.targetClosure { [weak self] in self?.showMoreMenu(anchor: self?.moreBtn) }
  }

  func configure(
    node: EditorNode, validationError: ValidationErrorType? = nil,
    alertHandler: AlertHandler, onChange: @escaping (EditorPayload) -> Void,
    onDelete: @escaping () -> Void, onDuplicate: @escaping () -> Void
  ) {
    self.node = node
    self.currentValidationError = validationError
    self.onChange = onChange
    self.onDelete = onDelete
    self.onDuplicate = onDuplicate
    self.alertHandler = alertHandler
    guard case .action(let action) = node.kind else { return }

    updateButtons(for: action)
    typePopup.selectItem(at: Type.actionTypes.firstIndex(of: action.type) ?? 0)
    rebuildValue(for: action)
    updateIcon(for: action)
    updateValidationStyle(validationError)
  }

  func applyValidation(_ error: ValidationErrorType?) {
    currentValidationError = error
    updateValidationStyle(error)
  }

  private func showMoreMenu(anchor: NSView?) {
    ConfigEditorUI.presentMoreMenu(
      anchor: anchor,
      onDuplicate: { self.onDuplicate?() },
      onDelete: { self.onDelete?() }
    )
  }

  private func updateButtons(for action: Action) {
    keyButton.title =
      (action.key?.isEmpty ?? true)
      ? "Key" : (KeyMaps.glyph(for: action.key ?? "") ?? action.key ?? "Key")
    let isPlaceholder = (action.label?.isEmpty ?? true)
    ConfigEditorUI.setButtonTitle(
      labelButton,
      text: isPlaceholder ? "Label" : (action.label ?? "Label"),
      placeholder: isPlaceholder)
  }

  private func updateValidationStyle(_ error: ValidationErrorType?) {
    updateRowBackground(error)
    toolTip = error?.message

    // Don't override blue background when listening for keys
    guard keyMonitor == nil else { return }

    if error != nil {
      // Add subtle red border to indicate validation error
      keyButton.layer?.borderColor = NSColor.systemRed.cgColor
      keyButton.layer?.borderWidth = 1.0
      keyButton.layer?.cornerRadius = 4.0
    } else {
      // Remove validation error styling
      keyButton.layer?.borderColor = NSColor.clear.cgColor
      keyButton.layer?.borderWidth = 0.0
    }
  }

  private func updateRowBackground(_ error: ValidationErrorType?) {
    let color: NSColor?
    if error != nil {
      color = NSColor.systemRed.withAlphaComponent(0.08)
    } else {
      color = nil
    }
    layer?.backgroundColor = color?.cgColor
  }

  private func rebuildValue(for action: Action) {
    while let v = valueStack.arrangedSubviews.first { v.removeFromSuperview() }
    let descriptor = ValueDescriptor.forAction(action)
    switch descriptor.kind {
    case .picker(let picker):
      let choose = Self.chooseButton(
        title: picker.buttonTitle,
        chooseDir: picker.chooseDirectories,
        allowedTypes: picker.allowedTypes,
        width: Layout.chooserWidth
      ) { [weak self] url in
        guard var a = self?.currentAction() else { return }
        a.value = url.path
        self?.onChange?(.action(a))
        self?.rebuildValue(for: a)
        self?.updateIcon(for: a)
      }
      let label = Self.valueLabel(text: descriptor.display)
      for v in [choose, label] { valueStack.addArrangedSubview(v) }
    case .prompt(let promptTitle):
      let edit = Self.editButton(width: Layout.chooserWidth)
      edit.targetClosure { [weak self] in
        guard let self else { return }
        self.promptText(
          anchor: edit, title: promptTitle, initial: action.value
        ) { text in
          guard var a = self.currentAction() else { return }
          a.value = text
          self.onChange?(.action(a))
          self.rebuildValue(for: a)
        }
      }
      let preview = Self.valueLabel(text: descriptor.display)
      for v in [edit, preview] { valueStack.addArrangedSubview(v) }
    }
  }

  private func propagate() {
    guard let action = currentAction() else { return }
    onChange?(.action(action))
    rebuildValue(for: action)  // ensure value UI matches type after change
  }

  private struct ValueDescriptor {
    struct PickerConfig {
      let buttonTitle: String
      let chooseDirectories: Bool
      let allowedTypes: [UTType]?
    }
    enum Kind {
      case picker(PickerConfig)
      case prompt(String)
    }

    let kind: Kind
    let display: String

    static func forAction(_ action: Action) -> ValueDescriptor {
      switch action.type {
      case .application:
        let config = PickerConfig(
          buttonTitle: "Choose…",
          chooseDirectories: false,
          allowedTypes: [.application, .applicationBundle]
        )
        return ValueDescriptor(kind: .picker(config), display: action.value)
      case .folder:
        let config = PickerConfig(
          buttonTitle: "Choose…",
          chooseDirectories: true,
          allowedTypes: nil
        )
        return ValueDescriptor(kind: .picker(config), display: action.value)
      default:
        return ValueDescriptor(
          kind: .prompt(action.type.displayName), display: action.value)
      }
    }
  }

  private static func valueLabel(text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.lineBreakMode = .byTruncatingMiddle
    label.controlSize = .regular
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let constraint = label.widthAnchor.constraint(lessThanOrEqualToConstant: Layout.valueWidth)
    constraint.priority = .defaultHigh
    constraint.isActive = true
    return label
  }

  private static func editButton(width: CGFloat) -> NSButton {
    let button = NSButton(title: "Edit…", target: nil, action: nil)
    button.controlSize = .regular
    button.bezelStyle = .rounded
    button.widthAnchor.constraint(equalToConstant: width).isActive = true
    return button
  }

  private func currentAction() -> Action? {
    guard case .action(var a) = node?.kind else { return nil }
    let keyTitle = keyButton.title
    a.key = (keyTitle == "Key" || keyTitle.isEmpty) ? nil : keyTitle
    let typeIndex = typePopup.indexOfSelectedItem
    if Type.actionTypes.indices.contains(typeIndex) { a.type = Type.actionTypes[typeIndex] }
    let labelTitle = labelButton.title
    a.label = (labelTitle == "Label" || labelTitle.isEmpty) ? nil : labelTitle
    return a
  }

  private static func chooseButton(
    title: String, chooseDir: Bool, allowedTypes: [UTType]?, width: CGFloat,
    picked: @escaping (URL) -> Void
  ) -> NSButton {
    let b = NSButton(title: title, target: nil, action: nil)
    b.controlSize = .regular
    b.bezelStyle = .rounded
    b.widthAnchor.constraint(equalToConstant: width).isActive = true
    b.targetClosure {
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = false
      let allowsAppBundles = allowsAppBundles(allowedTypes)
      panel.treatsFilePackagesAsDirectories = false
      panel.canChooseDirectories = chooseDir || allowsAppBundles
      panel.canChooseFiles = !chooseDir || allowsAppBundles
      if let types = allowedTypes { panel.allowedContentTypes = types }
      panel.directoryURL =
        chooseDir
        ? FileManager.default.homeDirectoryForCurrentUser : URL(fileURLWithPath: "/Applications")
      if panel.runModal() == .OK, let url = panel.url { picked(url) }
    }
    return b
  }

  private static func allowsAppBundles(_ types: [UTType]?) -> Bool {
    guard let types else { return false }
    return types.contains { type in
      type == .application || type == .applicationBundle
    }
  }

  private func promptText(
    anchor: NSView, title: String, initial: String,
    onOK: @escaping (String) -> Void
  ) {
    anchor.presentTextPrompt(title: title, initial: initial, onCommit: onOK)
  }

  // MARK: Key capture logic (replicates SwiftUI KeyButton UX)
  private var keyMonitor: Any?
  private func beginKeyCapture() {
    guard keyMonitor == nil else { return }
    keyButton.title = ""

    // Highlighted blue style. White on fixed systemBlue passes contrast in
    // both appearances; this is not a user accent, so the on-accent rule
    // for accents does not apply (documented in docs/DESIGN.md).
    keyButton.contentTintColor = NSColor.white
    keyButton.bezelColor = NSColor.systemBlue

    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self else { return event }
      let handled = KeyCapture.handle(
        event: event,
        onSet: { self.endKeyCapture(set: $0) },
        onCancel: { self.endKeyCapture(set: nil) },
        onClear: { self.endKeyCapture(set: nil) }
      )
      return handled ? nil : event
    }
  }

  private func endKeyCapture(set char: String?) {
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }

    // Reset button style
    keyButton.contentTintColor = nil
    keyButton.bezelColor = nil

    guard var a = currentAction() else {
      keyButton.title = "Key"
      return
    }
    let normalized = char?.isEmpty == true ? nil : char
    a.key = normalized
    onChange?(.action(a))
    updateButtons(for: a)

    // Restore validation styling if there was an error
    updateValidationStyle(currentValidationError)
  }

  // MARK: Icon helpers (action)
  private func showIconMenu(anchor: NSView?) {
    ConfigEditorUI.presentIconMenu(
      anchor: anchor,
      onPickAppIcon: { self.handlePickAppIcon() },
      onPickSymbol: { self.handlePickSymbol() },
      onClear: { self.handleClearIcon() }
    )
  }

  @objc private func handlePickAppIcon() {
    guard var a = currentAction() else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle, .application]
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    if panel.runModal() == .OK {
      DispatchQueue.main.async {
        a.iconPath = panel.url?.path
        self.onChange?(.action(a))
        self.updateIcon(for: a)
      }
    }
  }

  @objc private func handlePickSymbol() {
    guard let anchor = iconButton as NSView? else { return }
    presentSymbolPickerSheet(
      anchor: anchor,
      initial: currentAction()?.iconPath,
      owner: self,
      getWindow: { self.symbolWindow },
      setWindow: { self.symbolWindow = $0 },
      getParent: { self.symbolParent },
      setParent: { self.symbolParent = $0 },
      onPicked: { [weak self] picked in
        guard let self, var a = self.currentAction() else { return }
        a.iconPath = picked?.isEmpty == true ? nil : picked
        self.onChange?(.action(a))
        self.updateIcon(for: a)
      }
    )
  }

  @objc private func handleClearIcon() {
    guard var a = currentAction() else { return }
    DispatchQueue.main.async {
      a.iconPath = nil
      self.onChange?(.action(a))
      self.updateIcon(for: a)
    }
  }

  private func updateIcon(for action: Action) {
    iconButton.image = action.resolvedIcon()
  }

  // symbol picker presenting delegated to shared helper
}

class GroupCellView: NSTableCellView, NSWindowDelegate {
  private enum Layout {
    static let keyWidth: CGFloat = 28
    static let labelWidth: CGFloat = 160
    static let iconButtonWidth: CGFloat = 28
    static let globalShortcutWidth: CGFloat = 120
  }
  private var keyButton = NSButton()
  private var iconButton = NSButton()
  private var labelButton = NSButton()
  private var globalShortcutView: NSView?
  private var addActionBtn = NSButton()
  private var addGroupBtn = NSButton()
  private var moreBtn = NSButton()
  private var alertHandler: AlertHandler = DefaultAlertHandler.shared

  private var node: EditorNode?
  private var onChange: ((EditorPayload) -> Void)?
  private var onDelete: (() -> Void)?
  private var onDuplicate: (() -> Void)?
  private var currentValidationError: ValidationErrorType?
  private var onAddAction: (() -> Void)?
  private var onAddGroup: (() -> Void)?
  private var symbolWindow: NSWindow?
  private weak var symbolParent: NSWindow?

  convenience init(identifier: NSUserInterfaceItemIdentifier) {
    self.init(frame: .zero)
    self.identifier = identifier
    setup()
  }

  private func setup() {
    let container = NSStackView()
    container.orientation = .horizontal
    container.spacing = 8
    container.translatesAutoresizingMaskIntoConstraints = false
    keyButton.bezelStyle = .rounded
    keyButton.controlSize = .regular
    keyButton.widthAnchor.constraint(equalToConstant: Layout.keyWidth).isActive = true
    keyButton.wantsLayer = true
    keyButton.setAccessibilityLabel("Shortcut key")
    keyButton.toolTip = "Choose a shortcut key"
    iconButton.bezelStyle = .rounded
    iconButton.controlSize = .regular
    iconButton.imagePosition = .imageOnly
    iconButton.imageScaling = .scaleProportionallyDown
    iconButton.widthAnchor.constraint(equalToConstant: Layout.iconButtonWidth).isActive = true
    iconButton.setAccessibilityLabel("Choose icon")
    iconButton.toolTip = "Choose icon"
    labelButton.bezelStyle = .rounded
    labelButton.controlSize = .regular

    addActionBtn.title = "+ Action"
    addActionBtn.bezelStyle = .rounded
    addActionBtn.controlSize = .regular
    addActionBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
    addGroupBtn.title = "+ Group"
    addGroupBtn.bezelStyle = .rounded
    addGroupBtn.controlSize = .regular
    addGroupBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
    addActionBtn.toolTip = "Add an action to this group"
    addGroupBtn.toolTip = "Add a group to this group"
    moreBtn.bezelStyle = .rounded
    moreBtn.controlSize = .regular
    moreBtn.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
    moreBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true
    moreBtn.setAccessibilityLabel("More actions")
    moreBtn.toolTip = "More actions"

    let spacer2 = NSView()

    let globalShortcutContainer = NSView()
    globalShortcutContainer.widthAnchor.constraint(
      equalToConstant: Layout.globalShortcutWidth
    ).isActive = true
    globalShortcutView = globalShortcutContainer

    for view in [
      keyButton, iconButton, addActionBtn, addGroupBtn, labelButton, moreBtn,
      globalShortcutContainer,
    ] {
      view.makeRigid()
    }

    spacer2.makeFlex()

    for v in [keyButton, iconButton] {
      container.addArrangedSubview(v)
    }
    container.addArrangedSubview(globalShortcutContainer)

    for v in [spacer2, addActionBtn, addGroupBtn, labelButton, moreBtn] {
      container.addArrangedSubview(v)
    }
    addSubview(container)
    NSLayoutConstraint.activate([
      container.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      container.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      container.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      container.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
    ])

    keyButton.targetClosure { [weak self] in self?.beginKeyCapture() }
    iconButton.targetClosure { [weak self] in self?.showIconMenu(anchor: self?.iconButton) }
    labelButton.targetClosure { [weak self] in
      guard let self else { return }
      self.prompt(anchor: labelButton, title: "Label", initial: currentGroup()?.label ?? "") {
        text in
        guard var g = self.currentGroup() else { return }
        g.label = text.isEmpty ? nil : text
        self.onChange?(.group(g))
        self.updateButtons(for: g)
      }
    }
    addActionBtn.targetClosure { [weak self] in self?.onAddAction?() }
    addGroupBtn.targetClosure { [weak self] in self?.onAddGroup?() }
    moreBtn.targetClosure { [weak self] in self?.showMoreMenu(anchor: self?.moreBtn) }
  }

  func configure(
    node: EditorNode, validationError: ValidationErrorType? = nil,
    alertHandler: AlertHandler, onChange: @escaping (EditorPayload) -> Void,
    onDelete: @escaping () -> Void, onDuplicate: @escaping () -> Void,
    onAddAction: @escaping () -> Void, onAddGroup: @escaping () -> Void
  ) {
    self.node = node
    self.currentValidationError = validationError
    self.onChange = onChange
    self.onDelete = onDelete
    self.onDuplicate = onDuplicate
    self.alertHandler = alertHandler
    self.onAddAction = onAddAction
    self.onAddGroup = onAddGroup
    guard case .group(let group) = node.kind else { return }
    updateButtons(for: group)
    updateIcon(for: group)
    updateValidationStyle(validationError)
  }

  func applyValidation(_ error: ValidationErrorType?) {
    currentValidationError = error
    updateValidationStyle(error)
  }

  private func updateButtons(for group: Group) {
    keyButton.title =
      (group.key?.isEmpty ?? true)
      ? "Group Key" : (KeyMaps.glyph(for: group.key ?? "") ?? group.key ?? "Group Key")
    let isPlaceholder = (group.label?.isEmpty ?? true)
    ConfigEditorUI.setButtonTitle(
      labelButton,
      text: isPlaceholder ? "Label" : (group.label ?? "Label"),
      placeholder: isPlaceholder)
    updateGlobalShortcutView(for: group)
  }

  private func updateValidationStyle(_ error: ValidationErrorType?) {
    updateRowBackground(error)
    toolTip = error?.message

    // Don't override blue background when listening for keys
    guard keyMonitor == nil else { return }

    if error != nil {
      // Add subtle red border to indicate validation error
      keyButton.layer?.borderColor = NSColor.systemRed.cgColor
      keyButton.layer?.borderWidth = 1.0
      keyButton.layer?.cornerRadius = 4.0
    } else {
      // Remove validation error styling
      keyButton.layer?.borderColor = NSColor.clear.cgColor
      keyButton.layer?.borderWidth = 0.0
    }
  }

  private func updateRowBackground(_ error: ValidationErrorType?) {
    let color: NSColor?
    if error != nil {
      color = NSColor.systemRed.withAlphaComponent(0.08)
    } else {
      color = nil
    }
    layer?.backgroundColor = color?.cgColor
  }

  private func updateGlobalShortcutView(for group: Group) {
    guard let container = globalShortcutView else { return }

    // Clear existing content
    container.subviews.removeAll()

    let isFirstLevel = node?.parent?.parent == nil  // First level groups are children of root
    let hasValidKey = group.key != nil && !group.key!.isEmpty

    if isFirstLevel && hasValidKey, let key = group.key {
      let recorder = ShortcutRecorderView(
        name: KeyboardShortcuts.Name("group-\(key)")
      ) { _ in
        // Update the groupShortcuts set when shortcut changes
        let shortcutName = KeyboardShortcuts.Name("group-\(key)")
        if KeyboardShortcuts.getShortcut(for: shortcutName) != nil {
          Defaults[.groupShortcuts].insert(key)
        } else {
          Defaults[.groupShortcuts].remove(key)
        }

        // Re-register global shortcuts
        (NSApplication.shared.delegate as! AppDelegate).registerGlobalShortcuts()
      }
      recorder.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(recorder)
      NSLayoutConstraint.activate([
        recorder.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        recorder.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        recorder.topAnchor.constraint(equalTo: container.topAnchor),
        recorder.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      ])
    }
  }

  private func currentGroup() -> Group? {
    if case .group(let g) = node?.kind { return g } else { return nil }
  }

  private func prompt(
    anchor: NSView, title: String, initial: String?, onOK: @escaping (String) -> Void
  ) {
    anchor.presentTextPrompt(title: title, initial: initial ?? "", onCommit: onOK)
  }

  // MARK: Key capture (group)
  private var keyMonitor: Any?
  private func beginKeyCapture() {
    guard keyMonitor == nil else { return }
    keyButton.title = ""

    // Highlighted blue style. White on fixed systemBlue passes contrast in
    // both appearances; this is not a user accent, so the on-accent rule
    // for accents does not apply (documented in docs/DESIGN.md).
    keyButton.contentTintColor = NSColor.white
    keyButton.bezelColor = NSColor.systemBlue

    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self else { return event }
      let handled = KeyCapture.handle(
        event: event,
        onSet: { self.endKeyCapture(set: $0) },
        onCancel: { self.endKeyCapture(set: nil) },
        onClear: { self.endKeyCapture(set: nil) }
      )
      return handled ? nil : event
    }
  }

  private func endKeyCapture(set char: String?) {
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }

    // Reset button style
    keyButton.contentTintColor = nil
    keyButton.bezelColor = nil

    guard var g = currentGroup() else {
      keyButton.title = "Group Key"
      return
    }

    let normalized = char?.isEmpty == true ? nil : char

    // If key changed and there was a global shortcut, remove it
    if let oldKey = g.key, !oldKey.isEmpty, normalized != oldKey {
      var shortcuts = Defaults[.groupShortcuts]
      shortcuts.remove(oldKey)
      Defaults[.groupShortcuts] = shortcuts
      KeyboardShortcuts.reset([KeyboardShortcuts.Name("group-\(oldKey)")])
    }

    g.key = normalized
    onChange?(.group(g))
    updateButtons(for: g)

    // Restore validation styling if there was an error
    updateValidationStyle(currentValidationError)

    // Re-register global shortcuts after key change
    let appDelegate = NSApp.delegate as? AppDelegate
    appDelegate?.registerGlobalShortcuts()
  }

  // MARK: Icon helpers (group)
  private func showIconMenu(anchor: NSView?) {
    ConfigEditorUI.presentIconMenu(
      anchor: anchor,
      onPickAppIcon: { self.handlePickAppIcon() },
      onPickSymbol: { self.handlePickSymbol() },
      onClear: { self.handleClearIcon() }
    )
  }

  @objc private func handlePickAppIcon() {
    guard var g = currentGroup() else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle, .application]
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    if panel.runModal() == .OK {
      DispatchQueue.main.async {
        g.iconPath = panel.url?.path
        self.onChange?(.group(g))
        self.updateIcon(for: g)
      }
    }
  }

  @objc private func handlePickSymbol() {
    guard let anchor = iconButton as NSView? else { return }
    presentSymbolPickerSheet(
      anchor: anchor,
      initial: currentGroup()?.iconPath,
      owner: self,
      getWindow: { self.symbolWindow },
      setWindow: { self.symbolWindow = $0 },
      getParent: { self.symbolParent },
      setParent: { self.symbolParent = $0 },
      onPicked: { [weak self] picked in
        guard let self, var g = self.currentGroup() else { return }
        g.iconPath = picked?.isEmpty == true ? nil : picked
        self.onChange?(.group(g))
        self.updateIcon(for: g)
      }
    )
  }

  @objc private func handleClearIcon() {
    guard var g = currentGroup() else { return }
    DispatchQueue.main.async {
      g.iconPath = nil
      self.onChange?(.group(g))
      self.updateIcon(for: g)
    }
  }

  private func updateIcon(for group: Group) {
    iconButton.image = group.resolvedIcon()
  }

  private func showMoreMenu(anchor: NSView?) {
    ConfigEditorUI.presentMoreMenu(
      anchor: anchor,
      onDuplicate: { self.onDuplicate?() },
      onDelete: { self.onDelete?() }
    )
  }
}

// MARK: - Target/Action helpers

private class ClosureTarget: NSObject {
  let handler: () -> Void
  init(_ handler: @escaping () -> Void) { self.handler = handler }
  @objc func go() { handler() }
}

extension NSControl {
  fileprivate func targetClosure(_ action: @escaping () -> Void) {
    let t = ClosureTarget(action)
    self.target = t
    self.action = #selector(ClosureTarget.go)
    objc_setAssociatedObject(
      self, Unmanaged.passUnretained(self).toOpaque(), t, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  }
}

// Popover lifecycle cleanup
// No longer using popovers for symbol picking; presented as sheets/windows instead
// Small SwiftUI bridge around the package view so we can observe changes
private struct SymbolPickerBridge: View {
  @State var symbol: String?
  var onChange: (String?) -> Void
  var onClose: () -> Void

  init(initial: String?, onChange: @escaping (String?) -> Void, onClose: @escaping () -> Void) {
    _symbol = State(initialValue: initial)
    self.onChange = onChange
    self.onClose = onClose
  }

  var body: some View {
    VStack(spacing: 12) {
      SymbolPicker(
        symbol: Binding(
          get: { symbol },
          set: { newVal in
            symbol = newVal
            onChange(newVal)
          }
        ))
      HStack {
        Spacer()
        Button("Close") { onClose() }
          .keyboardShortcut(.cancelAction)
      }
    }
    .padding()
  }
}

// Shared presenter for the symbol picker sheet used by both cell types
private func presentSymbolPickerSheet(
  anchor: NSView,
  initial: String?,
  owner: NSWindowDelegate,
  getWindow: @escaping () -> NSWindow?,
  setWindow: @escaping (NSWindow?) -> Void,
  getParent: @escaping () -> NSWindow?,
  setParent: @escaping (NSWindow?) -> Void,
  onPicked: @escaping (String?) -> Void
) {
  if let parent = getParent(), let win = getWindow() { parent.endSheet(win) }
  setWindow(nil)
  setParent(nil)

  let host = NSHostingController(
    rootView: SymbolPickerBridge(
      initial: initial,
      onChange: { value in
        onPicked(value)
        if let win = getWindow() {
          if let parent = getParent() ?? anchor.window ?? NSApp.keyWindow {
            parent.endSheet(win, returnCode: .OK)
          } else {
            win.close()
          }
          setWindow(nil)
          setParent(nil)
        }
      },
      onClose: {
        guard let win = getWindow() else { return }
        if let parent = getParent() ?? anchor.window ?? NSApp.keyWindow {
          parent.endSheet(win, returnCode: .cancel)
        } else {
          win.close()
        }
        setWindow(nil)
        setParent(nil)
      }
    ))
  let win = NSWindow(contentViewController: host)
  win.title = "Choose Symbol"
  win.styleMask.insert(.titled)
  win.styleMask.insert(.closable)
  win.setContentSize(NSSize(width: 560, height: 640))
  win.delegate = owner
  setWindow(win)
  let parent = anchor.window ?? NSApp.keyWindow
  setParent(parent)
  if let parent {
    parent.beginSheet(win) { _ in
      setWindow(nil)
      setParent(nil)
    }
  } else {
    win.center()
    win.makeKeyAndOrderFront(nil)
  }
}

// MARK: - NSWindowDelegate for symbol sheets
extension ActionCellView {
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    (sender.sheetParent ?? symbolParent)?.endSheet(sender)
    symbolWindow = nil
    symbolParent = nil
    return true
  }
}
extension GroupCellView {
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    (sender.sheetParent ?? symbolParent)?.endSheet(sender)
    symbolWindow = nil
    symbolParent = nil
    return true
  }
}

// MARK: - Inline text prompt popover (replaces modal alert prompts)

private var textPromptPresenterAssociationKey: UInt8 = 0

extension NSView {
  fileprivate func presentTextPrompt(
    title: String, initial: String, onCommit: @escaping (String) -> Void
  ) {
    _ = TextPromptPresenter(anchor: self, title: title, initial: initial, onCommit: onCommit)
  }
}

private final class TextPromptPresenter: NSObject, NSTextFieldDelegate, NSPopoverDelegate {
  private let popover = NSPopover()
  private let field = NSTextField()
  private weak var anchor: NSView?
  private var onCommit: ((String) -> Void)?
  private var finished = false

  init(anchor: NSView, title: String, initial: String, onCommit: @escaping (String) -> Void) {
    self.anchor = anchor
    self.onCommit = onCommit
    super.init()

    let content = NSView(frame: NSRect(x: 0, y: 0, width: 248, height: 92))
    let label = NSTextField(labelWithString: title)
    label.frame = NSRect(x: 12, y: 64, width: 224, height: 20)
    content.addSubview(label)

    field.stringValue = initial
    field.delegate = self
    field.frame = NSRect(x: 12, y: 36, width: 224, height: 24)
    content.addSubview(field)

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPrompt))
    cancel.frame = NSRect(x: 84, y: 6, width: 72, height: 24)
    content.addSubview(cancel)

    let ok = NSButton(title: "OK", target: self, action: #selector(commitPrompt))
    ok.keyEquivalent = "\r"
    ok.frame = NSRect(x: 164, y: 6, width: 72, height: 24)
    content.addSubview(ok)

    let controller = NSViewController()
    controller.view = content
    popover.contentViewController = controller
    popover.behavior = .transient
    popover.animates = false
    popover.delegate = self

    // The anchor retains this presenter while the popover is open.
    objc_setAssociatedObject(
      anchor, &textPromptPresenterAssociationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    anchor.window?.makeFirstResponder(field)
    field.selectText(nil)
  }

  @objc private func commitPrompt() { finish(field.stringValue) }

  @objc private func cancelPrompt() { finish(nil) }

  private func finish(_ value: String?) {
    guard !finished else { return }
    finished = true
    popover.close()
    if let anchor {
      objc_setAssociatedObject(
        anchor, &textPromptPresenterAssociationKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
    let commit = onCommit
    onCommit = nil
    if let value { commit?(value) }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) {
      commitPrompt()
      return true
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      cancelPrompt()
      return true
    }
    return false
  }

  func popoverWillClose(_ notification: Notification) {
    finish(nil)
  }
}

extension NSView {
  fileprivate func makeFlex() {
    setContentHuggingPriority(.init(10), for: .horizontal)
    setContentCompressionResistancePriority(.init(10), for: .horizontal)
  }

  fileprivate func makeSoft() {
    setContentHuggingPriority(.defaultLow, for: .horizontal)  // 250
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)  // 250
  }

  fileprivate func makeRigid() {
    setContentHuggingPriority(.defaultHigh, for: .horizontal)  // 750
    setContentCompressionResistancePriority(.init(999), for: .horizontal)
  }
}
