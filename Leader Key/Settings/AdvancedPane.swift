import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Settings
import SwiftUI

struct AdvancedPane: View {
  private let contentWidth = 720.0

  @EnvironmentObject private var config: UserConfig

  @Default(.configDir) var configDir
  @Default(.modifierKeyConfiguration) var modifierKeyConfiguration
  @Default(.autoOpenCheatsheet) var autoOpenCheatsheet
  @Default(.cheatsheetDelayMS) var cheatsheetDelayMS
  @Default(.reactivateBehavior) var reactivateBehavior
  @Default(.showAppIconsInCheatsheet) var showAppIconsInCheatsheet
  @Default(.screen) var screen

  @Environment(\.undoManager) private var undoManager
  @State private var showResetConfirm = false

  private func changeDirectoryWithUndo(to newPath: String, actionName: String) {
    let oldPath = configDir
    guard config.changeDirectory(to: newPath) else { return }
    registerDirectoryUndo(from: oldPath, to: newPath, actionName: actionName)
  }

  private func registerDirectoryUndo(from oldPath: String, to newPath: String, actionName: String) {
    guard let undoManager else { return }
    undoManager.setActionName(actionName)
    undoManager.registerUndo(withTarget: config) { cfg in
      _ = cfg.changeDirectory(to: oldPath)
      registerDirectoryUndo(from: newPath, to: oldPath, actionName: actionName)
    }
  }

  var body: some View {
    Settings.Container(contentWidth: contentWidth) {
      Settings.Section(
        title: "Config directory",
        bottomDivider: true
      ) {
        HStack {
          Text(configDir).lineLimit(1).truncationMode(.middle)
        }
        HStack {
          Button("Choose…") {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            if panel.runModal() != .OK { return }
            guard let selectedPath = panel.url else { return }
            changeDirectoryWithUndo(
              to: selectedPath.path, actionName: "Change Config Directory")
          }
          .help("Choose a different folder for config.json")

          Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([
              config.url
            ])
          }
          .help("Show config.json in Finder")
        }
      }

      Settings.Section(
        title: "Modifier Keys", bottomDivider: true
      ) {
        VStack(alignment: .leading, spacing: 16) {
          HStack {
            Picker("", selection: $modifierKeyConfiguration) {
              ForEach(ModifierKeyConfig.allCases) { config in
                Text(config.description).tag(config)
              }
            }
            .frame(width: 280)
            .labelsHidden()
          }

          VStack(alignment: .leading, spacing: 8) {
            Text(
              "Group Actions: When the modifier key is held while pressing a group key, it runs all actions in that group and its sub-groups."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }

          VStack(alignment: .leading, spacing: 8) {
            Text(
              "Sticky Mode: When the modifier key is held while triggering an action, Leader Key stays open after the action completes."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
        .padding(.top, 2)
      }

      Settings.Section(title: "Cheatsheet", bottomDivider: true) {
        HStack(alignment: .firstTextBaseline) {
          Picker("Show cheatsheet", selection: $autoOpenCheatsheet) {
            Text("Always").tag(AutoOpenCheatsheetSetting.always)
            Text("After …").tag(AutoOpenCheatsheetSetting.delay)
            Text("Never").tag(AutoOpenCheatsheetSetting.never)
          }.frame(width: 170)

          if autoOpenCheatsheet == .delay {
            TextField(
              "", value: $cheatsheetDelayMS, formatter: NumberFormatter()
            )
            .frame(width: 50)
            Text("milliseconds")
          }

          Spacer()
        }

        Text(
          "The cheatsheet can always be manually shown by \"?\" when Leader Key is activated."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.vertical, 2)

        Defaults.Toggle(
          "Show expanded groups in cheatsheet", key: .expandGroupsInCheatsheet)
        Defaults.Toggle(
          "Show app icons in cheatsheet", key: .showAppIconsInCheatsheet)
        Defaults.Toggle(
          "Use favicons for URLs", key: .showFaviconsInCheatsheet
        ).padding(.leading, 20).disabled(!showAppIconsInCheatsheet)
        Defaults.Toggle(
          "Show item details in cheatsheet", key: .showDetailsInCheatsheet)

      }

      Settings.Section(title: "Activation", bottomDivider: true) {
        VStack(alignment: .leading) {
          Text(
            "Pressing the global shortcut key while Leader Key is active should …"
          )

          Picker(
            "Reactivation behavior", selection: $reactivateBehavior
          ) {
            Text("Hide Leader Key").tag(ReactivateBehavior.hide)
            Text("Reset group selection").tag(ReactivateBehavior.reset)
            Text("Do nothing").tag(ReactivateBehavior.nothing)
          }
          .labelsHidden()
          .pickerStyle(.radioGroup)
        }
      }

      Settings.Section(title: "Show Leader Key on", bottomDivider: true) {
        Picker("", selection: $screen) {
          Text("Screen containing mouse").tag(Screen.mouse)
          Text("Primary screen").tag(Screen.primary)
          Text("Screen with active window").tag(Screen.activeWindow)
        }
        .labelsHidden()
        .frame(width: 220)
      }
      Settings.Section(title: "Other") {
        Defaults.Toggle("Show Leader Key in menubar", key: .showMenuBarIcon)
        VStack(alignment: .leading, spacing: 4) {
          Defaults.Toggle(
            "Allow URL scheme automation", key: .urlSchemeAutomationEnabled)
          Text(
            "When enabled, other apps and scripts can trigger leaderkey://navigate and run configured actions."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 4) {
          Defaults.Toggle(
            "Force English keyboard layout", key: .forceEnglishKeyboardLayout)
          Text(
            "When enabled, letter keys are interpreted in US-English (QWERTY) regardless of your current keyboard layout."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }

      Settings.Section(title: "Reset") {
        VStack(alignment: .leading, spacing: 8) {
          Button("Reset Config Directory…", role: .destructive) {
            showResetConfirm = true
          }
          .help("Move config.json back to the default folder")

          Text(
            "Leader Key will use the default folder for config.json again. The file in your current folder is left untouched."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog(
          "Reset Config Directory?", isPresented: $showResetConfirm,
          titleVisibility: .visible
        ) {
          Button("Reset Config Directory", role: .destructive) {
            changeDirectoryWithUndo(
              to: UserConfig.defaultDirectory(), actionName: "Reset Config Directory")
          }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("Change the config folder back to \(UserConfig.defaultDirectory())?")
        }
      }
    }
  }
}

struct AdvancedPane_Previews: PreviewProvider {
  static var previews: some View {
    return AdvancedPane()
    //      .environmentObject(UserConfig())
  }
}
