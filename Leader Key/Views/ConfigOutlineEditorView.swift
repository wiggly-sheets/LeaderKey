import AppKit
import Combine
import Defaults
import KeyboardShortcuts
import ObjectiveC
import SwiftUI
import SymbolPicker
import UniformTypeIdentifiers

// An ultra-smooth, virtualized AppKit editor using NSOutlineView.
// Keeps file-format JSON unchanged by converting the tree to/from
// our existing Action/Group structs.

struct ConfigOutlineEditorView: NSViewRepresentable {
  @Binding var root: Group
  var onChange: ((Group) -> Void)? = nil
  @EnvironmentObject private var userConfig: UserConfig

  func makeNSView(context: Context) -> NSScrollView {
    let controller = OutlineController()
    controller.onChange = { updatedRoot in
      onChange?(updatedRoot)
      root = updatedRoot
    }
    controller.userConfig = userConfig
    context.coordinator.controller = controller

    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.drawsBackground = true
    scroll.backgroundColor = .windowBackgroundColor
    controller.outline.backgroundColor = .windowBackgroundColor
    scroll.documentView = controller.outline
    controller.render(root: root)
    return scroll
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    context.coordinator.controller?.userConfig = userConfig
    context.coordinator.controller?.render(root: root)
  }

  func makeCoordinator() -> Coordinator { Coordinator() }
  class Coordinator { fileprivate var controller: OutlineController? }
}

// MARK: - Controller

private class OutlineController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
  let outline = NSOutlineView()
  private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
  private let actionID = NSUserInterfaceItemIdentifier("ActionCell")
  private let groupID = NSUserInterfaceItemIdentifier("GroupCell")
  private var rootNode: EditorNode = EditorNode.group(Group(key: nil, actions: []))
  var onChange: ((Group) -> Void)?
  var userConfig: UserConfig? {
    didSet {
      guard userConfig !== oldValue else { return }
      validationCancellable = userConfig?
        .$validationErrors
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
          self?.applyValidationErrors()
        }
    }
  }
  private var observers: [NSObjectProtocol] = []
  private var didApplyInitialExpansion = false
  private let expandedDefaultsKey = "ConfigOutlineEditor.ExpandedIndexPaths"
  private let dragType = NSPasteboard.PasteboardType("com.leaderkey.node")
  private var lastRenderedRoot: Group?
  private var validationCancellable: AnyCancellable?
  /// Flags the next render call to skip a full reload because we already mutated `rootNode` locally.
  private var skipNextRender = false

  override init() {
    super.init()
    outline.rowHeight = 36
    outline.headerView = nil
    outline.usesAlternatingRowBackgroundColors = false
    outline.style = .sourceList
    outline.allowsColumnReordering = false
    outline.allowsMultipleSelection = false
    outline.intercellSpacing = NSSize(width: 0, height: 4)  // add spacing between rows
    outline.addTableColumn(column)
    outline.outlineTableColumn = column
    outline.delegate = self
    outline.dataSource = self
    outline.registerForDraggedTypes([dragType])
    outline.setDraggingSourceOperationMask(.move, forLocal: true)

    // Expand/Collapse all via notifications from SwiftUI container
    let nc = NotificationCenter.default
    observers.append(
      nc.addObserver(forName: .lkExpandAll, object: nil, queue: .main) { [weak self] _ in
        guard let self else { return }
        self.expandAll()
        self.saveCurrentExpandedState()
      })
    observers.append(
      nc.addObserver(forName: .lkCollapseAll, object: nil, queue: .main) { [weak self] _ in
        guard let self else { return }
        self.collapseAll()
        self.saveCurrentExpandedState()
      })
    observers.append(
      nc.addObserver(forName: .lkSortAZ, object: nil, queue: .main) { [weak self] _ in
        self?.sortAll()
      })
  }

  deinit {
    for o in observers {
      NotificationCenter.default.removeObserver(o)
    }
  }

  func render(root: Group) {
    if skipNextRender {
      lastRenderedRoot = root
      skipNextRender = false
      applyValidationErrors()
      return
    }

    if let last = lastRenderedRoot, last == root { return }
    // Capture current expansions by IDs for stability across reorder/sort
    let expandedIDs = collectExpandedIDs()
    // Also load persisted paths (for fresh launches)
    let savedPaths = loadExpandedState() ?? Set<String>()

    // Save scroll position before reload
    let scrollPosition = outline.enclosingScrollView?.documentVisibleRect.origin ?? .zero

    rootNode = EditorNode.from(group: root)
    outline.reloadData()

    if !savedPaths.isEmpty {
      restoreExpandedState(savedPaths)
    } else if !expandedIDs.isEmpty {
      restoreExpandedByIDs(expandedIDs)
    } else if !didApplyInitialExpansion {
      outline.expandItem(nil, expandChildren: true)
    }
    didApplyInitialExpansion = true
    lastRenderedRoot = root

    // Restore scroll position after reload
    DispatchQueue.main.async {
      self.outline.enclosingScrollView?.documentView?.scroll(scrollPosition)
      self.applyValidationErrors()
    }
  }

  // MARK: DataSource
  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    let node = (item as? EditorNode) ?? rootNode
    return node.children.count
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    guard let node = item as? EditorNode else { return false }
    return node.isGroup
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    let node = (item as? EditorNode) ?? rootNode
    return node.children[index]
  }

  // MARK: Delegate
  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any)
    -> NSView?
  {
    guard let node = item as? EditorNode else { return nil }

    if node.isGroup {
      let cell =
        outlineView.makeView(withIdentifier: groupID, owner: self) as? GroupCellView
        ?? GroupCellView(identifier: groupID)
      let path = indexPath(for: node) ?? []
      cell.configure(
        node: node,
        validationError: userConfig?.validationError(at: path),
        alertHandler: userConfig?.alertHandler ?? DefaultAlertHandler.shared,
        onChange: { [weak self] payload in
          guard let self = self else { return }
          node.apply(payload)
          self.propagateRootChange()
        },
        onDelete: { [weak self] in
          guard let self = self else { return }
          node.deleteFromParent()
          outlineView.reloadData()
          self.propagateRootChange()
        },
        onDuplicate: { [weak self] in
          guard let self = self else { return }
          node.duplicateInParent()
          outlineView.reloadData()
          self.propagateRootChange()
        },
        onAddAction: { [weak self] in
          guard let self else { return }
          node.children.append(
            EditorNode.action(Action(key: "", type: .application, value: ""), parent: node))
          outlineView.reloadData()
          outlineView.expandItem(node)
          self.saveCurrentExpandedState()
          self.propagateRootChange()
        },
        onAddGroup: { [weak self] in
          guard let self else { return }
          node.children.append(EditorNode.group(Group(key: "", actions: []), parent: node))
          outlineView.reloadData()
          outlineView.expandItem(node)
          self.saveCurrentExpandedState()
          self.propagateRootChange()
        })
      return cell
    } else {
      let cell =
        outlineView.makeView(withIdentifier: actionID, owner: self) as? ActionCellView
        ?? ActionCellView(identifier: actionID)
      let path = indexPath(for: node) ?? []
      cell.configure(
        node: node,
        validationError: userConfig?.validationError(at: path),
        alertHandler: userConfig?.alertHandler ?? DefaultAlertHandler.shared,
        onChange: { [weak self] payload in
          guard let self = self else { return }
          node.apply(payload)
          self.propagateRootChange()
        },
        onDelete: { [weak self] in
          guard let self = self else { return }
          node.deleteFromParent()
          outlineView.reloadData()
          self.propagateRootChange()
        },
        onDuplicate: { [weak self] in
          guard let self = self else { return }
          node.duplicateInParent()
          outlineView.reloadData()
          self.propagateRootChange()
        })
      return cell
    }
  }

  func outlineView(_ outlineView: NSOutlineView, shouldEdit tableColumn: NSTableColumn?, item: Any)
    -> Bool
  {
    // Allow text fields inside cells to begin editing
    return true
  }

  // MARK: Expand/Collapse helpers
  private func expandAll() {
    outline.expandItem(nil, expandChildren: true)
  }

  private func collapseAll() {
    outline.collapseItem(nil, collapseChildren: true)
  }

  /// Mirrors the latest validation state into the visible outline row views.
  private func applyValidationErrors() {
    guard let userConfig else { return }

    let rows = outline.numberOfRows
    guard rows > 0 else { return }

    for row in 0..<rows {
      guard let node = outline.item(atRow: row) as? EditorNode else { continue }
      let path = indexPath(for: node) ?? []
      let validation = userConfig.validationError(at: path)

      guard let view = outline.view(atColumn: 0, row: row, makeIfNecessary: false) else {
        continue
      }

      if let actionCell = view as? ActionCellView {
        actionCell.applyValidation(validation)
      } else if let groupCell = view as? GroupCellView {
        groupCell.applyValidation(validation)
      }
    }
  }

  private func propagateRootChange() {
    // The SwiftUI binding will call back into `render` immediately; skip that pass so the outline keeps its current expansion state.
    skipNextRender = true
    onChange?(rootNode.toGroup())
  }

  // MARK: Persisted expansion state
  private func indexPath(for node: EditorNode) -> [Int]? {
    var path: [Int] = []
    var current: EditorNode? = node
    while let n = current, let p = n.parent {
      guard let idx = p.children.firstIndex(where: { $0 === n }) else { return nil }
      path.insert(idx, at: 0)
      current = p
    }
    // If current has no parent, n is root; paths are from root's children
    return path
  }

  private func node(at path: [Int]) -> EditorNode? {
    var node: EditorNode = rootNode
    var cursor = path[...]
    while let first = cursor.first {
      guard first >= 0 && first < node.children.count else { return nil }
      node = node.children[first]
      cursor = cursor.dropFirst()
    }
    return node
  }

  private func encode(path: [Int]) -> String { path.map(String.init).joined(separator: ".") }
  private func decode(path: String) -> [Int] { path.split(separator: ".").compactMap { Int($0) } }

  private func collectExpandedPaths() -> Set<String> {
    var set: Set<String> = []
    func walk(node: EditorNode, path: [Int]) {
      if node.isGroup && outline.isItemExpanded(node) {
        set.insert(encode(path: path))
      }
      for (i, child) in node.children.enumerated() {
        walk(node: child, path: path + [i])
      }
    }
    for (i, child) in rootNode.children.enumerated() { walk(node: child, path: [i]) }
    return set
  }

  private func collectExpandedIDs() -> Set<UUID> {
    var set: Set<UUID> = []
    func walk(node: EditorNode) {
      if node.isGroup && outline.isItemExpanded(node) { set.insert(node.id) }
      for child in node.children { walk(node: child) }
    }
    walk(node: rootNode)
    return set
  }

  private func saveCurrentExpandedState() {
    let set = collectExpandedPaths()
    UserDefaults.standard.set(Array(set), forKey: expandedDefaultsKey)
  }

  private func loadExpandedState() -> Set<String>? {
    if let arr = UserDefaults.standard.array(forKey: expandedDefaultsKey) as? [String] {
      return Set(arr)
    }
    return nil
  }

  private func restoreExpandedState(_ saved: Set<String>) {
    // After reload, items are collapsed; just expand saved nodes.
    for key in saved.sorted() {  // deterministic order
      let path = decode(path: key)
      if let n = node(at: path) { outline.expandItem(n, expandChildren: false) }
    }
  }

  private func restoreExpandedByIDs(_ ids: Set<UUID>) {
    func walk(node: EditorNode) {
      if ids.contains(node.id) { outline.expandItem(node, expandChildren: false) }
      for child in node.children { walk(node: child) }
    }
    walk(node: rootNode)
  }

  // MARK: NSOutlineViewDelegate expansion tracking
  func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
    defer { saveCurrentExpandedState() }
    return true
  }

  func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
    defer { saveCurrentExpandedState() }
    return true
  }

  // MARK: Drag & Drop reordering
  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any)
    -> NSPasteboardWriting?
  {
    guard let node = item as? EditorNode else { return nil }
    let pb = NSPasteboardItem()
    pb.setString(node.id.uuidString, forType: dragType)
    return pb
  }

  func outlineView(
    _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    // Be permissive; we will normalize the target in acceptDrop
    return .move
  }

  func outlineView(
    _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex: Int
  ) -> Bool {
    guard let str = info.draggingPasteboard.string(forType: dragType),
      let dragged = findNode(by: str)
    else { return false }

    // Normalize drop target: drop into groups; otherwise drop next to the leaf within its parent
    var targetParent: EditorNode
    var insertIndex = childIndex
    if let target = item as? EditorNode {
      if target.isGroup {
        targetParent = target
        if insertIndex == NSOutlineViewDropOnItemIndex { insertIndex = targetParent.children.count }
      } else {
        targetParent = target.parent ?? rootNode
        if insertIndex == NSOutlineViewDropOnItemIndex {
          // Dropped "on" a leaf; place after it
          insertIndex =
            (targetParent.children.firstIndex(where: { $0 === target })
              ?? targetParent.children.count) + 1
        }
      }
    } else {
      targetParent = rootNode
      if insertIndex == NSOutlineViewDropOnItemIndex { insertIndex = targetParent.children.count }
    }

    // Snapshot expansion state
    let snapshotIDs = collectExpandedIDs()

    // Remove from old parent
    guard let oldParent = dragged.parent,
      let oldIndex = oldParent.children.firstIndex(where: { $0 === dragged })
    else { return false }

    // Prevent moving a node into its own descendant
    var ancestor: EditorNode? = targetParent
    while let a = ancestor {
      if a === dragged { return false }
      ancestor = a.parent
    }
    oldParent.children.remove(at: oldIndex)

    // Adjust index if moving within same parent and removing an earlier index
    if oldParent === targetParent && oldIndex < insertIndex { insertIndex -= 1 }

    // Insert at target
    dragged.parent = targetParent
    insertIndex = max(0, min(targetParent.children.count, insertIndex))
    targetParent.children.insert(dragged, at: insertIndex)

    outline.reloadData()
    restoreExpandedByIDs(snapshotIDs)
    saveCurrentExpandedState()
    propagateRootChange()
    return true
  }

  private func findNode(by idString: String) -> EditorNode? {
    func walk(_ node: EditorNode) -> EditorNode? {
      if node.id.uuidString == idString { return node }
      for child in node.children { if let f = walk(child) { return f } }
      return nil
    }
    return walk(rootNode)
  }

  // MARK: Sort A→Z
  private func sortAll() {
    let expansionIDs = collectExpandedIDs()

    func sortRec(_ node: EditorNode) {
      for child in node.children { sortRec(child) }
      node.children.sort(by: { a, b in
        let ka = keyString(for: a)
        let kb = keyString(for: b)
        if ka.isEmpty != kb.isEmpty { return !ka.isEmpty }  // non-empty first
        return ka.localizedCaseInsensitiveCompare(kb) == .orderedAscending
      })
    }
    sortRec(rootNode)
    outline.reloadData()
    restoreExpandedByIDs(expansionIDs)
    saveCurrentExpandedState()
    propagateRootChange()
  }

  private func keyString(for node: EditorNode) -> String {
    switch node.kind {
    case .action(let a): return a.key ?? ""
    case .group(let g): return g.key ?? ""
    }
  }
}

// MARK: - Row Views

enum EditorPayload {
  case action(Action)
  case group(Group)
}

// MARK: - Editor Node

class EditorNode: NSObject {
  enum Kind {
    case action(Action)
    case group(Group)
  }
  var id = UUID()
  var kind: Kind
  weak var parent: EditorNode?
  var children: [EditorNode] = []

  var isGroup: Bool { if case .group = kind { return true } else { return false } }

  init(kind: Kind, parent: EditorNode? = nil) {
    self.kind = kind
    self.parent = parent
    super.init()
  }

  static func action(_ a: Action, parent: EditorNode?) -> EditorNode {
    EditorNode(kind: .action(a), parent: parent)
  }
  static func group(_ g: Group, parent: EditorNode? = nil) -> EditorNode {
    EditorNode(kind: .group(g), parent: parent)
  }

  static func from(group: Group, parent: EditorNode? = nil) -> EditorNode {
    let node = EditorNode.group(group, parent: parent)
    node.children = group.actions.map { child in
      switch child {
      case .action(let a):
        return EditorNode.action(a, parent: node)
      case .group(let g):
        return from(group: g, parent: node)
      }
    }
    return node
  }

  func toGroup() -> Group {
    switch kind {
    case .group(var g):
      g.actions = children.map { $0.toActionOrGroup() }
      return g
    case .action:
      // Root always a group
      return Group(key: nil, actions: children.map { $0.toActionOrGroup() })
    }
  }

  func toActionOrGroup() -> ActionOrGroup {
    switch kind {
    case .action(let a): return .action(a)
    case .group(var g):
      g.actions = children.map { $0.toActionOrGroup() }
      return .group(g)
    }
  }

  func apply(_ payload: EditorPayload) {
    switch (kind, payload) {
    case (.action, .action(let a)): kind = .action(a)
    case (.group, .group(let g)): kind = .group(g)
    default: break
    }
  }

  func deleteFromParent() {
    guard let p = parent else { return }
    if let idx = p.children.firstIndex(where: { $0 === self }) { p.children.remove(at: idx) }
  }

  func duplicateInParent() {
    guard let p = parent else { return }
    let copy = deepCopy(newParent: p)
    if let idx = p.children.firstIndex(where: { $0 === self }) { p.children.insert(copy, at: idx) }
  }

  private func deepCopy(newParent: EditorNode?) -> EditorNode {
    let copy = EditorNode(kind: kind, parent: newParent)
    copy.children = children.map { $0.deepCopy(newParent: copy) }
    return copy
  }
}

extension Notification.Name {
  static let lkExpandAll = Notification.Name("LKExpandAll")
  static let lkCollapseAll = Notification.Name("LKCollapseAll")
  static let lkSortAZ = Notification.Name("LKSortAZ")
}
