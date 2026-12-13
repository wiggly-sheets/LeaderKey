import Settings

typealias SettingsPaneIdentifier = Settings.PaneIdentifier

extension Settings.PaneIdentifier {
  static let general = Self("general")
  static let advanced = Self("advanced")
}
