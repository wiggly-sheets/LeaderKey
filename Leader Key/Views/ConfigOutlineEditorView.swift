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
  let outline = ConfigOutlineView()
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
  /// Last root handed to the binding; Undo snapshots diff against it.
  private var undoBaseline: Group?

  override init() {
    super.init()
    outline.rowHeight = 36
    outline.headerView = nil
    outline.usesAlternatingRowBackgroundColors = false
    outline.style = .sourceList
    outline.allowsColumnReordering = false
    outline.allowsMultipleSelection = true
    outline.intercellSpacing = NSSize(width: 0, height: 4)  // add spacing between rows
    outline.addTableColumn(column)
    outline.outlineTableColumn = column
    outline.delegate = self
    outline.dataSource = self
    outline.contextMenuProvider = { [weak self] node in
      self?.makeContextMenu(for: node)
    }
    outline.deleteSelectionHandler = { [weak self] in
      guard let self, !self.selectedNodes().isEmpty else { return }
      self.deleteNodes(self.selectedNodes())
    }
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
    observers.append(
      nc.addObserver(forName: .lkAddAction, object: nil, queue: .main) { [weak self] _ in
        self?.addTopLevelAction()
      })
    observers.append(
      nc.addObserver(forName: .lkAddGroup, object: nil, queue: .main) { [weak self] _ in
        self?.addTopLevelGroup()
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
    // External change (reload, folder switch): any registered undo snapshot
    // now predates the current config. Applying it would silently overwrite
    // the reloaded file, so drop this controller's undo entries only.
    // Other targets (config directory changes, text fields) stay valid.
    outline.window?.undoManager?.removeAllActions(withTarget: self)
    undoBaseline = root
    // Capture expansions by stable uiid (survives rebuilds this session)
    // and load persisted index paths (survive relaunch).
    let expandedIDs = collectExpandedIDs()
    let savedPaths = loadExpandedState() ?? Set<String>()

    // Save scroll position before reload
    let scrollPosition = outline.enclosingScrollView?.documentVisibleRect.origin ?? .zero

    rootNode = EditorNode.from(group: root)
    outline.reloadData()

    // IDs win when they match: after an in-session move, a saved index path
    // can name a different sibling. After a reload the decoded tree carries
    // fresh uiids, so no ID matches and saved index paths take over.
    if expandedIDs.isEmpty || restoreExpandedByIDs(expandedIDs) == 0 {
      restoreExpandedState(savedPaths)
    }
    if expandedIDs.isEmpty && savedPaths.isEmpty && !didApplyInitialExpansion {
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
          self?.deleteNodes([node])
        },
        onDuplicate: { [weak self] in
          self?.duplicateNodes([node])
        },
        onAddAction: { [weak self] in
          guard let self else { return }
          node.children.append(
            EditorNode.action(Action(key: "", type: .application, value: ""), parent: node))
          outlineView.reloadData()
          outlineView.expandItem(node)
          self.saveCurrentExpandedState()
          self.propagateRootChange(actionName: "Add Action")
        },
        onAddGroup: { [weak self] in
          guard let self else { return }
          node.children.append(EditorNode.group(Group(key: "", actions: []), parent: node))
          outlineView.reloadData()
          outlineView.expandItem(node)
          self.saveCurrentExpandedState()
          self.propagateRootChange(actionName: "Add Group")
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
          self?.deleteNodes([node])
        },
        onDuplicate: { [weak self] in
          self?.duplicateNodes([node])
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

  private func propagateRootChange(actionName: String = "Edit Config") {
    let newRoot = rootNode.toGroup()
    if let baseline = undoBaseline, baseline != newRoot {
      registerUndo(previous: baseline, next: newRoot, actionName: actionName)
    }
    undoBaseline = newRoot
    // The SwiftUI binding will call back into render immediately; skip that pass so the outline keeps its current expansion state.
    skipNextRender = true
    onChange?(newRoot)
  }

  private func registerUndo(previous: Group, next: Group, actionName: String) {
    guard let undoManager = outline.window?.undoManager else { return }
    undoManager.setActionName(actionName)
    undoManager.registerUndo(withTarget: self) { [weak self] _ in
      self?.restoreFromUndo(previous, redoTo: next, expectedCurrent: next, actionName: actionName)
    }
  }

  private func restoreFromUndo(
    _ group: Group, redoTo next: Group, expectedCurrent: Group, actionName: String
  ) {
    // Stale snapshot (e.g. config reloaded underneath): abort instead of
    // overwriting the current config, and drop the rest of the stack.
    guard rootNode.toGroup() == expectedCurrent else {
      outline.window?.undoManager?.removeAllActions(withTarget: self)
      return
    }
    let expanded = collectExpandedIDs()
    let paths = collectExpandedPaths()
    rootNode = EditorNode.from(group: group)
    outline.reloadData()
    if !expanded.isEmpty {
      restoreExpandedByIDs(expanded)
    } else {
      restoreExpandedState(paths)
    }
    undoBaseline = group
    // The SwiftUI binding will call back into render; skip that pass.
    skipNextRender = true
    onChange?(group)
    // Registering during Undo puts this on the Redo stack, and vice versa.
    if let undoManager = outline.window?.undoManager {
      undoManager.setActionName(actionName)
      undoManager.registerUndo(withTarget: self) { [weak self] _ in
        self?.restoreFromUndo(next, redoTo: group, expectedCurrent: group, actionName: actionName)
      }
    }
  }

    private func addTopLevelAction() {
    let node = EditorNode.action(
      Action(key: "", type: .application, value: ""), parent: rootNode)
    rootNode.children.append(node)
    outline.reloadData()
    expandAncestors(of: node)
    select(node: node)
    propagateRootChange(actionName: "Add Action")
  }

  private func addTopLevelGroup() {
    let node = EditorNode.group(Group(key: "", actions: []), parent: rootNode)
    rootNode.children.append(node)
    outline.reloadData()
    expandAncestors(of: node)
    select(node: node)
    propagateRootChange(actionName: "Add Group")
  }

  // MARK: - Selection-aware structural edits

  private func selectedNodes() -> [EditorNode] {
    outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? EditorNode }
  }

  private func select(node: EditorNode) {
    let row = outline.row(forItem: node)
    guard row >= 0 else { return }
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    outline.scrollRowToVisible(row)
  }

  private func expandAncestors(of node: EditorNode) {
    var ancestor = node.parent
    while let a = ancestor, a !== rootNode {
      outline.expandItem(a)
      ancestor = a.parent
    }
  }

  private func deleteNodes(_ nodes: [EditorNode]) {
    guard !nodes.isEmpty else { return }
    // Capture a restore candidate per deleted node, in order: the first
    // parent that still has children after deletion supplies the new
    // selection (the first node's parent may end up empty).
    var candidates: [(parent: EditorNode, index: Int)] = []
    for node in nodes {
      if let parent = node.parent,
        let idx = parent.children.firstIndex(where: { $0 === node })
      {
        candidates.append((parent, idx))
      }
    }
    for node in nodes { node.deleteFromParent() }
    outline.reloadData()
    for candidate in candidates where !candidate.parent.children.isEmpty {
      let target =
        candidate.parent.children[min(candidate.index, candidate.parent.children.count - 1)]
      expandAncestors(of: target)
      select(node: target)
      break
    }
    saveCurrentExpandedState()
    propagateRootChange(actionName: "Delete")
  }

  private func duplicateNodes(_ nodes: [EditorNode]) {
    guard !nodes.isEmpty else { return }
    var copies: [EditorNode] = []
    for node in nodes {
      if let copy = node.duplicateInParent() { copies.append(copy) }
    }
    outline.reloadData()
    if let first = copies.first {
      expandAncestors(of: first)
      select(node: first)
    }
    propagateRootChange(actionName: "Duplicate")
  }

  // MARK: - Context menu

  fileprivate func makeContextMenu(for node: EditorNode) -> NSMenu? {
    if !selectedNodes().contains(where: { $0 === node }) {
      select(node: node)
    }
    let targets = selectedNodes()
    let menu = NSMenu()
    let count = targets.count
    let dupItem = NSMenuItem(
      title: count > 1 ? "Duplicate \(count) Items" : "Duplicate",
      action: #selector(duplicateSelection(_:)), keyEquivalent: "")
    dupItem.target = self
    menu.addItem(dupItem)
    let delItem = NSMenuItem(
      title: count > 1 ? "Delete \(count) Items" : "Delete",
      action: #selector(deleteSelection(_:)), keyEquivalent: "")
    delItem.target = self
    menu.addItem(delItem)
    if node.isGroup {
      menu.addItem(.separator())
      let addActionItem = NSMenuItem(
        title: "Add Action", action: #selector(addActionToGroup(_:)), keyEquivalent: "")
      addActionItem.target = self
      addActionItem.representedObject = node
      menu.addItem(addActionItem)
      let addGroupItem = NSMenuItem(
        title: "Add Group", action: #selector(addGroupToGroup(_:)), keyEquivalent: "")
      addGroupItem.target = self
      addGroupItem.representedObject = node
      menu.addItem(addGroupItem)
      menu.addItem(.separator())
      let expandItem = NSMenuItem(
        title: "Expand Group", action: #selector(expandGroup(_:)), keyEquivalent: "")
      expandItem.target = self
      expandItem.representedObject = node
      menu.addItem(expandItem)
      let collapseItem = NSMenuItem(
        title: "Collapse Group", action: #selector(collapseGroup(_:)), keyEquivalent: "")
      collapseItem.target = self
      collapseItem.representedObject = node
      menu.addItem(collapseItem)
    }
    return menu
  }

  @objc private func duplicateSelection(_ sender: NSMenuItem) {
    duplicateNodes(selectedNodes())
  }

  @objc private func deleteSelection(_ sender: NSMenuItem) {
    deleteNodes(selectedNodes())
  }

  @objc private func addActionToGroup(_ sender: NSMenuItem) {
    guard let group = sender.representedObject as? EditorNode, group.isGroup else { return }
    group.children.append(
      EditorNode.action(Action(key: "", type: .application, value: ""), parent: group))
    outline.reloadData()
    outline.expandItem(group)
    saveCurrentExpandedState()
    propagateRootChange(actionName: "Add Action")
  }

  @objc private func addGroupToGroup(_ sender: NSMenuItem) {
    guard let group = sender.representedObject as? EditorNode, group.isGroup else { return }
    group.children.append(EditorNode.group(Group(key: "", actions: []), parent: group))
    outline.reloadData()
    outline.expandItem(group)
    saveCurrentExpandedState()
    propagateRootChange(actionName: "Add Group")
  }

  @objc private func expandGroup(_ sender: NSMenuItem) {
    guard let group = sender.representedObject as? EditorNode else { return }
    outline.expandItem(group, expandChildren: true)
    saveCurrentExpandedState()
  }

  @objc private func collapseGroup(_ sender: NSMenuItem) {
    guard let group = sender.representedObject as? EditorNode else { return }
    outline.collapseItem(group, collapseChildren: true)
    saveCurrentExpandedState()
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
      if node.isGroup && outline.isItemExpanded(node) { set.insert(node.stableID) }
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

  @discardableResult private func restoreExpandedByIDs(_ ids: Set<UUID>) -> Int {
    var matched = 0
    func walk(node: EditorNode) {
      if ids.contains(node.stableID) {
        matched += 1
        outline.expandItem(node, expandChildren: false)
      }
      for child in node.children { walk(node: child) }
    }
    walk(node: rootNode)
    return matched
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
    // One pasteboard item per dragged row; collect them all so a
    // multi-selection drag moves every selected node, not just the first.
    guard
      let draggedNodes = info.draggingPasteboard.pasteboardItems?
        .compactMap({ $0.string(forType: dragType) })
        .compactMap({ findNode(by: $0) }),
      !draggedNodes.isEmpty
    else { return false }
    let draggedSet = Set(draggedNodes.map { ObjectIdentifier($0) })
    // Drop nodes already covered by a dragged ancestor.
    func hasDraggedAncestor(_ node: EditorNode) -> Bool {
      var ancestor = node.parent
      while let a = ancestor {
        if draggedSet.contains(ObjectIdentifier(a)) { return true }
        ancestor = a.parent
      }
      return false
    }
    var ordered = draggedNodes.filter { !hasDraggedAncestor($0) }
    // Document order (preorder) so insertion indices stay predictable.
    var documentIndex: [ObjectIdentifier: Int] = [:]
    func walkDoc(_ node: EditorNode) {
      documentIndex[ObjectIdentifier(node)] = documentIndex.count
      for child in node.children { walkDoc(child) }
    }
    walkDoc(rootNode)
    ordered.sort {
      (documentIndex[ObjectIdentifier($0)] ?? 0) < (documentIndex[ObjectIdentifier($1)] ?? 0)
    }
    guard !ordered.isEmpty else { return false }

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

    // Prevent moving a node into its own descendant
    var ancestor: EditorNode? = targetParent
    while let a = ancestor {
      if draggedSet.contains(ObjectIdentifier(a)) { return false }
      ancestor = a.parent
    }

    // Adjust index for dragged siblings already before the insertion point
    // in the target parent (indices captured pre-removal).
    var sameParentBefore = 0
    for node in ordered {
      if let p = node.parent, p === targetParent,
        let idx = p.children.firstIndex(where: { $0 === node }), idx < insertIndex
      {
        sameParentBefore += 1
      }
    }
    insertIndex -= sameParentBefore

    for node in ordered { node.deleteFromParent() }

    insertIndex = max(0, min(targetParent.children.count, insertIndex))
    for (offset, node) in ordered.enumerated() {
      node.parent = targetParent
      targetParent.children.insert(node, at: min(insertIndex + offset, targetParent.children.count))
    }

    outline.reloadData()
    restoreExpandedByIDs(snapshotIDs)
    saveCurrentExpandedState()
    propagateRootChange(actionName: "Move")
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
    propagateRootChange(actionName: "Sort")
  }

  private func keyString(for node: EditorNode) -> String {
    switch node.kind {
    case .action(let a): return a.key ?? ""
    case .group(let g): return g.key ?? ""
    }
  }
}

private final class ConfigOutlineView: NSOutlineView {
  var contextMenuProvider: ((EditorNode) -> NSMenu?)?
  var deleteSelectionHandler: (() -> Void)?

  override func keyDown(with event: NSEvent) {
    // Delete (51) / forward delete (117) remove the selected rows. Text
    // fields inside cells receive these keys themselves while editing, so
    // this only fires when the outline itself has focus.
    let plainDelete =
      event.modifierFlags.intersection([.command, .control, .option]).isEmpty
    if plainDelete && (event.keyCode == 51 || event.keyCode == 117) {
      deleteSelectionHandler?()
      return
    }
    super.keyDown(with: event)
  }


  override func menu(for event: NSEvent) -> NSMenu? {
    let point = convert(event.locationInWindow, from: nil)
    let row = row(at: point)
    guard row >= 0, let node = item(atRow: row) as? EditorNode else { return nil }
    return contextMenuProvider?(node)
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

  /// Identity carried by the wrapped model value. Unlike id, this survives
  /// EditorNode.from(group:) rebuilds within a session because Action and
  /// Group carry their uiid through edits. It does not survive relaunch
  /// (uiids regenerate on decode), so persisted expansion uses index paths.
  var stableID: UUID {
    switch kind {
    case .action(let a): return a.uiid
    case .group(let g): return g.uiid
    }
  }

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
    let node = EditorNode(kind: .group(g), parent: parent)
    node.children = g.actions.map { child in
      switch child {
      case .action(let a):
        return EditorNode.action(a, parent: node)
      case .group(let childGroup):
        return from(group: childGroup, parent: node)
      }
    }
    return node
  }

  static func from(group sourceGroup: Group, parent: EditorNode? = nil) -> EditorNode {
    group(sourceGroup, parent: parent)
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

  @discardableResult
  func duplicateInParent() -> EditorNode? {
    guard let p = parent else { return nil }
    let copy = deepCopy(newParent: p)
    if let idx = p.children.firstIndex(where: { $0 === self }) {
      p.children.insert(copy, at: idx + 1)
      return copy
    }
    return nil
  }

  private func deepCopy(newParent: EditorNode?) -> EditorNode {
    var copyKind = kind
    switch copyKind {
    case .action(var a):
      a.uiid = UUID()
      copyKind = .action(a)
    case .group(var g):
      g.uiid = UUID()
      copyKind = .group(g)
    }
    let copy = EditorNode(kind: copyKind, parent: newParent)
    copy.children = children.map { $0.deepCopy(newParent: copy) }
    return copy
  }
}

extension Notification.Name {
  static let lkExpandAll = Notification.Name("LKExpandAll")
  static let lkCollapseAll = Notification.Name("LKCollapseAll")
  static let lkSortAZ = Notification.Name("LKSortAZ")
  static let lkAddAction = Notification.Name("LKAddAction")
  static let lkAddGroup = Notification.Name("LKAddGroup")
  static let lkScrollToKeyboardShortcuts = Notification.Name("LKScrollToKeyboardShortcuts")
}
