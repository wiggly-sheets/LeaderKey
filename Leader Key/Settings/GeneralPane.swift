import Defaults
import LaunchAtLogin
import SwiftUI

struct GeneralPane: View {
  @EnvironmentObject private var config: UserConfig
  @Default(.configDir) var configDir
  @Default(.theme) var theme
  @Default(.backgroundStyle) var backgroundStyle
  @Default(.glassTintColor) var glassTintColor

  // Adds route through the editor (notifications) so they register Undo
  // snapshots like every other structural edit; appending to config.root
  // directly would bypass registration and be dropped by the next Undo.
  private func addAction() {
    NotificationCenter.default.post(name: .lkAddAction, object: nil)
  }

  private func addGroup() {
    NotificationCenter.default.post(name: .lkAddGroup, object: nil)
  }

  @ViewBuilder private var emptyEditorState: some View {
    if #available(macOS 14.0, *) {
      VStack(spacing: 12) {
        ContentUnavailableView(
          "No Actions Yet", systemImage: "list.bullet",
          description: Text("Add your first action to get started."))
        Button("Add Action", action: addAction)
      }
      .background(Color(nsColor: .windowBackgroundColor))
    } else {
      VStack(spacing: 8) {
        Image(systemName: "list.bullet")
          .font(.system(size: 28))
          .foregroundStyle(.secondary)
        Text("No Actions Yet")
          .font(.headline)
        Text("Add your first action to get started.")
          .foregroundStyle(.secondary)
        Button("Add Action", action: addAction)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: .windowBackgroundColor))
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      Form {
        Section("Config") {
          VStack(alignment: .leading, spacing: 8) {
            // AppKit-backed editor for maximum smoothness
            ConfigOutlineEditorView(root: $config.root)
              .frame(height: 500)
              .overlay(
                RoundedRectangle(cornerRadius: 12)
                  .inset(by: 1)
                  .stroke(Color.primary, lineWidth: 1)
                  .opacity(0.1)
              )
              .overlay {
                if config.root.actions.isEmpty {
                  emptyEditorState
                }
              }

            if !config.validationErrors.isEmpty {
              ValidationWarningView(errors: config.validationErrors)
                .transition(.opacity)
            }

            HStack {
              // Left-aligned buttons
              HStack(spacing: 8) {
                Button(action: addAction) {
                  Image(systemName: "rays")
                  Text("Add Action")
                }
                .help("Add a new action at the top level")

                Button(action: addGroup) {
                  Image(systemName: "folder")
                  Text("Add Group")
                }
                .help("Add a new group at the top level")

                Divider()
                  .frame(height: 20)

                Button("Reload Config") {
                  config.reloadFromFile()
                }
                .help("Reload config.json from disk")
              }

              Spacer()

              // Right-aligned buttons
              HStack(spacing: 8) {
                Button(action: {
                  NotificationCenter.default.post(name: .lkExpandAll, object: nil)
                }) {
                  Image(systemName: "chevron.down")
                  Text("Expand All")
                }
                .help("Expand all groups")

                Button(action: {
                  NotificationCenter.default.post(name: .lkCollapseAll, object: nil)
                }) {
                  Image(systemName: "chevron.right")
                  Text("Collapse All")
                }
                .help("Collapse all groups")

                Button(action: {
                  NotificationCenter.default.post(name: .lkSortAZ, object: nil)
                }) {
                  Image(systemName: "arrow.up.arrow.down")
                  Text("Sort")
                }
                .help("Sort actions and groups by key, A to Z, recursively")
              }
            }
          }
        }

        Section("Shortcut") {
          VStack(alignment: .leading, spacing: 8) {
            ShortcutRecorder(name: .activate)
            Defaults.Toggle(
              "Show hyper key as ✦", key: .showHyperKeySymbol)
          }
        }

        Section("Keyboard Shortcuts") {
          // id anchor for Help > Keyboard Shortcuts scroll-to (below)
          VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Show cheatsheet") { Text("?") }
            LabeledContent("Search cheatsheet") { Text("⌘F") }
            LabeledContent("Choose result") { Text("↑ ↓") }
            LabeledContent("Run selected item") { Text("Return") }
            LabeledContent("Back to top level") { Text("⌫") }
            LabeledContent("Close") { Text("Esc") }
          }
        }

        Section("Theme") {
          Picker("Theme", selection: $theme) {
            ForEach(Theme.all, id: \.self) { value in
              Text(Theme.name(value)).tag(value)
            }
          }.frame(width: 220).labelsHidden()
        }

        Section("Material") {
          VStack(alignment: .leading, spacing: 8) {
            Picker(
              "Material",
              selection: Binding(
                get: {
                  BackgroundStyle.available.contains(backgroundStyle) ? backgroundStyle : .classic
                },
                set: { backgroundStyle = $0 }))
            {
              ForEach(BackgroundStyle.available, id: \.self) { value in
                Text(value.description).tag(value)
              }
            }.frame(width: 220).labelsHidden()

            Text(
              "Applies to Mystery Box, Breadcrumbs, Mini, Cheater and the cheatsheet. For The Horde draws its own artwork, so it ignores this setting."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }

        Section("Tint") {
          VStack(alignment: .leading, spacing: 8) {
            if backgroundStyle.resolved == .classic {
              Text("Requires Liquid Glass")
                .foregroundStyle(.secondary)
            } else {
              HStack(spacing: 8) {
                ColorPicker(
                  "Tint color", selection: $glassTintColor, supportsOpacity: true
                )
                .labelsHidden()

                // Stored value .clear is what ThemeBackground reads as "no tint".
                Button("None") {
                  glassTintColor = .clear
                }
                .buttonStyle(.link)
              }
            }

            Text(
              "Tints Mystery Box, Breadcrumbs, Mini, Cheater and the cheatsheet. For The Horde ignores tint."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }

        Section("App") {
          LaunchAtLogin.Toggle()
        }
      }
      .formStyle(.grouped)
      .frame(width: 760, height: 640)
      .id("keyboardShortcutsSection")
      .onReceive(NotificationCenter.default.publisher(for: .lkScrollToKeyboardShortcuts)) { _ in
        proxy.scrollTo("keyboardShortcutsSection", anchor: .top)
      }
    }
  }
}

struct GeneralPane_Previews: PreviewProvider {
  static var previews: some View {
    return GeneralPane()
      .environmentObject(UserConfig())
  }
}

/// Compact banner that surfaces validation issues directly in the settings UI.
private struct ValidationWarningView: View {
  private let errors: [ValidationError]
  private let maxVisibleErrors = 3

  init(errors: [ValidationError]) {
    self.errors = errors
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(Color(nsColor: .systemRed))
        Text(warningTitle)
          .font(.callout)
          .fontWeight(.semibold)
      }

      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(errors.prefix(maxVisibleErrors))) { error in
          Text("• \(error.message)")
            .font(.caption)
        }

        if errors.count > maxVisibleErrors {
          Text("• …and \(errors.count - maxVisibleErrors) more issues")
            .font(.caption)
        }

        Text(
          "Configuration saves continue, but shortcuts tied to these keys may misbehave until fixed."
        )
        .font(.caption)
        .padding(.top, 4)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(nsColor: .textBackgroundColor))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color(nsColor: .systemRed).opacity(0.6), lineWidth: 1)
    )
    .cornerRadius(8)
    .foregroundStyle(.primary)
  }

  private var warningTitle: String {
    let count = errors.count
    let issueText = count == 1 ? "1 issue" : "\(count) issues"
    let pronoun = count == 1 ? "it" : "they"
    return "Configuration has \(issueText). Some shortcuts may not work until \(pronoun) are fixed."
  }
}
