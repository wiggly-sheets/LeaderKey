import Combine
import Defaults
import Kingfisher
import SwiftUI

enum Cheatsheet {
  private static let iconSize = NSSize(width: 24, height: 24)

  struct KeyBadge: SwiftUI.View {
    let key: String

    var body: some SwiftUI.View {
      Text(KeyMaps.glyph(for: key) ?? key)
        .font(.system(.body, design: .rounded))
        .multilineTextAlignment(.center)
        .fontWeight(.bold)
        .padding(.vertical, 4)
        .frame(width: 24)
        .background(.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 5.0, style: .continuous))
    }
  }

  struct ActionRow: SwiftUI.View {
    let action: Action
    let indent: Int
    @Default(.showDetailsInCheatsheet) var showDetails
    @Default(.showAppIconsInCheatsheet) var showIcons

    var body: some SwiftUI.View {
      HStack {
        HStack {
          KeyBadge(key: action.key ?? "●")

          if showIcons {
            actionIcon(item: ActionOrGroup.action(action), iconSize: iconSize)
          }

          Text(action.displayName)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .padding(.leading, CGFloat(indent) * 16)
        Spacer()
        if showDetails {
          Text(action.value)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
    }
  }

  struct GroupRow: SwiftUI.View {
    @Default(.expandGroupsInCheatsheet) var expand
    @Default(.showDetailsInCheatsheet) var showDetails
    @Default(.showAppIconsInCheatsheet) var showIcons

    let group: Group
    let indent: Int

    var body: some SwiftUI.View {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          KeyBadge(key: group.key ?? "")

          if showIcons {
            actionIcon(item: ActionOrGroup.group(group), iconSize: iconSize)
          }

          Image(systemName: expand ? "chevron.down" : "chevron.right")
            .foregroundStyle(.secondary)

          Text(group.displayName)

          Spacer()
          if showDetails {
            Text("\(group.actions.count.description) item(s)")
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        .padding(.leading, CGFloat(indent) * 16)
        if expand {
          ForEach(Array(group.actions.enumerated()), id: \.offset) { _, item in
            switch item {
            case .action(let action):
              Cheatsheet.ActionRow(action: action, indent: indent + 1)
            case .group(let group):
              Cheatsheet.GroupRow(group: group, indent: indent + 1)
            }
          }
        }
      }
    }
  }

  struct SearchResultRow: SwiftUI.View {
    let result: CheatsheetSearch.Result
    let isSelected: Bool
    @Default(.showDetailsInCheatsheet) var showDetails
    @Default(.showAppIconsInCheatsheet) var showIcons

    var body: some SwiftUI.View {
      HStack {
        KeyBadge(key: result.item.item.key ?? "●")

        if showIcons {
          actionIcon(item: result.item, iconSize: iconSize)
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(highlightedName)
            .lineLimit(1)
            .truncationMode(.middle)

          if !result.path.isEmpty {
            Text(result.path.joined(separator: " › "))
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }

        Spacer()

        if showDetails, case .action(let action) = result.item {
          Text(action.value)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .padding(.vertical, 3)
      .padding(.horizontal, 4)
      .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
      .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    private var highlightedName: AttributedString {
      let text = result.item.item.displayName
      let ranges = FuzzyMatcher.originalRanges(
        in: text, normalizedRanges: result.highlights)
      guard !ranges.isEmpty else { return AttributedString(text) }

      var highlighted = AttributedString()
      var cursor = text.startIndex
      for range in ranges {
        if cursor < range.lowerBound {
          highlighted.append(AttributedString(String(text[cursor..<range.lowerBound])))
        }
        var part = AttributedString(String(text[range]))
        part.foregroundColor = .accentColor
        part.underlineStyle = .single
        highlighted.append(part)
        cursor = range.upperBound
      }
      if cursor < text.endIndex {
        highlighted.append(AttributedString(String(text[cursor...])))
      }
      return highlighted
    }
  }

  struct CheatsheetView: SwiftUI.View {
    @EnvironmentObject var userState: UserState
    @State private var contentHeight: CGFloat = 0
    @State private var lastContentHeight: CGFloat = 0
    @State private var query = ""
    @State private var results: [CheatsheetSearch.Result] = []
    @State private var isSearchActive = false
    @State private var selectedIndex = 0
    @State private var isDebouncing = false
    @State private var configVersion = 0
    @State private var window: NSWindow?
    @FocusState private var searchFocused: Bool

    var maxHeight: CGFloat {
      if let screen = NSScreen.main {
        return screen.visibleFrame.height - 40  // Leave some margin
      }
      return 640
    }

    // Constrain to edge of screen
    static var preferredWidth: CGFloat {
      if let screen = NSScreen.main {
        let screenHalf = screen.visibleFrame.width / 2
        let desiredWidth: CGFloat = 580
        let margin: CGFloat = 20
        return desiredWidth > screenHalf ? screenHalf - margin : desiredWidth
      }
      return 580
    }

    var actions: [ActionOrGroup] {
      (userState.currentGroup != nil)
        ? userState.currentGroup!.actions : userState.userConfig.root.actions
    }

    private struct SearchTaskID: Equatable {
      let query: String
      let root: Group
    }

    var body: some SwiftUI.View {
      ScrollView {
        SwiftUI.VStack(alignment: .leading, spacing: 4) {
          searchHeader

          if query.isEmpty {
            if let group = userState.currentGroup {
              HStack {
                KeyBadge(key: group.key ?? "•")
                Text(group.key == nil ? "Leader Key" : group.displayName)
                  .foregroundStyle(.secondary)
              }
              .padding(.bottom, 8)
              Divider()
                .padding(.bottom, 8)
            }

            if actions.isEmpty, userState.currentGroup == nil {
              emptyActionsState
            }

            ForEach(Array(actions.enumerated()), id: \.offset) { _, item in
              switch item {
              case .action(let action):
                Cheatsheet.ActionRow(action: action, indent: 0)
              case .group(let group):
                Cheatsheet.GroupRow(group: group, indent: 0)
              }
            }
          } else if results.isEmpty && !isDebouncing {
            if #available(macOS 14.0, *) {
              ContentUnavailableView.search(text: query)
            } else {
              Text("No matches for \"\(query)\"")
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
            }
          } else if isDebouncing && results.isEmpty {
            Color.clear
              .frame(height: lastContentHeight)
          } else {
            Text(results.count == 1 ? "1 result" : "\(results.count) results")
              .font(.caption)
              .foregroundStyle(.secondary)

            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
              Cheatsheet.SearchResultRow(
                result: result,
                isSelected: index == selectedIndex
              )
              .contentShape(Rectangle())
              .onTapGesture {
                selectedIndex = index
                activate(result)
              }
            }
          }
        }
        .padding()
        .overlay(
          GeometryReader { geo in
            Color.clear.preference(
              key: HeightPreferenceKey.self,
              value: geo.size.height
            )
          }
        )
      }
      .frame(width: Cheatsheet.CheatsheetView.preferredWidth)
      .frame(height: min(contentHeight, maxHeight))
      .background(
        ThemeBackground()
      )
      .background(
        WindowAccessor { newWindow in
          if window !== newWindow { window = newWindow }
        }
      )
      .onPreferenceChange(HeightPreferenceKey.self) { height in
        if self.isDebouncing && !self.query.isEmpty && self.results.isEmpty { return }
        self.contentHeight = height
        self.lastContentHeight = height
      }
      .onReceive(Events.shared.publisher) { event in
        if case .cheatsheetBeginSearch = event {
          beginSearch()
        }
      }
      .onReceive(userState.userConfig.objectWillChange) { _ in
        // userConfig is nested in UserState (not itself observed), so a root
        // change alone does not invalidate this view. Bump to re-read root
        // for the search task id below.
        configVersion &+= 1
      }
      .task(id: SearchTaskID(query: query, root: userState.userConfig.root)) {
        selectedIndex = 0
        results = []
        isDebouncing = true
        guard !query.isEmpty else {
          isDebouncing = false
          return
        }
        if query.count > 1 {
          try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Cancelled (sleep throws CancellationError, swallowed by try?):
        // the successor task for the new query/root owns results and
        // isDebouncing, so leave both untouched here.
        guard !Task.isCancelled else { return }
        results = CheatsheetSearch.results(in: userState.userConfig.root, query: query)
        isDebouncing = false
      }
    }

    @ViewBuilder private var emptyActionsState: some SwiftUI.View {
      if #available(macOS 14.0, *) {
        ContentUnavailableView(
          "No Actions", systemImage: "list.bullet",
          description: Text("Add shortcuts in Settings to see them here."))
      } else {
        VStack(spacing: 4) {
          Text("No Actions")
            .font(.headline)
          Text("Add shortcuts in Settings to see them here.")
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
      }
    }

    private var searchHeader: some SwiftUI.View {
      HStack(spacing: 6) {
        Button {
          beginSearch()
        } label: {
          Image(systemName: "magnifyingglass")
        }
        .buttonStyle(.plain)
        .help("Search cheatsheet (⌘F)")
        .accessibilityLabel("Search cheatsheet")

        if isSearchActive {
          TextField("Search", text: $query)
            .textFieldStyle(.plain)
            .focused($searchFocused)
            .onSubmit { activateSelected() }
            .onMoveCommand { direction in
              switch direction {
              case .up:
                selectedIndex = max(0, selectedIndex - 1)
              case .down:
                selectedIndex = min(max(0, results.count - 1), selectedIndex + 1)
              default:
                break
              }
            }
            .onExitCommand { handleEscape() }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 5))

          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Clear search")
            .accessibilityLabel("Clear search")
          }
        }

        Spacer()
      }
      .padding(.bottom, 6)
    }

    private func beginSearch() {
      // Re-read root in case it changed while hidden with a stale query.
      configVersion &+= 1
      isSearchActive = true
      window?.makeKey()
      DispatchQueue.main.async {
        searchFocused = true
      }
    }

    private func endSearch() {
      isSearchActive = false
      query = ""
      searchFocused = false
      selectedIndex = 0
      Events.send(.cheatsheetEndSearch)
    }

    private func handleEscape() {
      if !query.isEmpty {
        query = ""
        return
      }
      endSearch()
    }

    private func activateSelected() {
      guard results.indices.contains(selectedIndex) else { return }
      activate(results[selectedIndex])
    }

    private func normalizedKey(_ key: String?) -> String? {
      key.map { KeyMaps.text(for: $0) ?? $0 }
    }

    private func normalizedLabel(_ label: String?) -> String? {
      label?.isEmpty == true ? nil : label
    }

    private func normalizedPath(_ path: [String]) -> [String] {
      path.map { KeyMaps.text(for: $0) ?? $0 }
    }

    private func activate(_ result: CheatsheetSearch.Result) {
      // Rendered results may predate the latest config publish: the
      // successor search task clears them only when it starts, so a
      // tap/Enter in that gap would run a stale or removed action.
      // Recompute from the current root/query at activation time only
      // (tap/Enter), not per keystroke.
      let freshResults = CheatsheetSearch.results(
        in: userState.userConfig.root, query: query)
      // uiid is regenerated on every JSON decode (not persisted), so a
      // reload-while-open misses the id lookup even for an unchanged
      // action. Durable identity is path + kind + key + label/displayName;
      // fall back to it only when exactly one fresh result matches.
      // Ambiguity (zero or multiple matches) fails closed.
      let fresh: CheatsheetSearch.Result
      if let byID = freshResults.first(where: { $0.id == result.id }) {
        fresh = byID
      } else {
        // JSON round-trip stores keys in text form (KeyMaps.text) and omits
        // empty labels, so normalize both sides before comparing.
        let renderedPath = normalizedPath(result.path)
        let semanticMatches = freshResults.filter { candidate in
          guard normalizedPath(candidate.path) == renderedPath else { return false }
          switch (result.item, candidate.item) {
          case let (.action(old), .action(new)):
            return normalizedKey(old.key) == normalizedKey(new.key)
              && normalizedLabel(old.label) == normalizedLabel(new.label)
              && old.displayName == new.displayName
          case let (.group(old), .group(new)):
            return normalizedKey(old.key) == normalizedKey(new.key)
              && normalizedLabel(old.label) == normalizedLabel(new.label)
              && old.displayName == new.displayName
          default:
            return false
          }
        }
        guard semanticMatches.count == 1, let match = semanticMatches.first else {
          // Removed, moved, or ambiguous since render: post no events.
          // freshResults is current truth (current root + query), so show
          // it directly; the search task id has no root/query change to
          // trigger a refill here.
          results = freshResults
          selectedIndex = 0
          isDebouncing = false
          return
        }
        fresh = match
      }

      isSearchActive = false
      query = ""
      searchFocused = false

      switch fresh.item {
      case .action(let action):
        Events.send(.cheatsheetRunAction(action))
      case .group(let group):
        Events.send(.cheatsheetNavigate(group))
      }
    }

    private struct WindowAccessor: NSViewRepresentable {
      let onWindow: (NSWindow?) -> Void

      func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
      }

      func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
      }
    }
  }

  struct HeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
      value = nextValue()
    }
  }

  static func createWindow(for userState: UserState) -> NSWindow {
    let view = CheatsheetView().environmentObject(userState)
    let controller = NSHostingController(rootView: view)
    let cheatsheet = PanelWindow(
      contentRect: NSRect(x: 0, y: 0, width: 580, height: 640)
    )
    cheatsheet.contentViewController = controller
    return cheatsheet
  }
}

struct CheatsheetView_Previews: PreviewProvider {
  static var previews: some View {
    Cheatsheet.CheatsheetView()
      .environmentObject(UserState(userConfig: UserConfig()))
  }
}
