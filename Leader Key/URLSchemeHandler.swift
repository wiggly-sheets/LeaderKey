import Defaults
import Foundation
import os

enum URLSchemeAction: Equatable {
  case settings
  case about
  case configReload
  case configReveal
  case activate
  case hide
  case reset
  case navigate(keys: [String], execute: Bool)
  case run(name: String)
  case show  // Fallback for unknown hosts
  case invalid  // Invalid scheme
}

class URLSchemeHandler {
  /// Single URL automation setting read by every `leaderkey://` gate.
  static var automationEnabled: Bool { Defaults[.urlSchemeAutomationEnabled] }

  static func parse(_ url: URL) -> URLSchemeAction {
    guard url.scheme == "leaderkey" else {
      return .invalid
    }

    switch url.host {
    case "settings":
      return .settings
    case "about":
      return .about
    case "config-reload":
      return .configReload
    case "config-reveal":
      return .configReveal
    case "activate":
      return .activate
    case "hide":
      return .hide
    case "reset":
      return .reset
    case "navigate":
      guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        let queryItems = components.queryItems,
        let keysParam = queryItems.first(where: { $0.name == "keys" })?.value
      else {
        return .show
      }
      let keys = keysParam.split(separator: ",").map(String.init)
      let execute = queryItems.first(where: { $0.name == "execute" })?.value != "false"
      return .navigate(keys: keys, execute: execute)
    case "run":
      guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        let queryItems = components.queryItems,
        let rawName = queryItems.first(where: { $0.name == "name" })?.value
      else {
        return .show
      }
      let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
      return name.isEmpty ? .show : .run(name: name)
    default:
      return .show
    }
  }
}

extension URLSchemeAction {
  private static let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "LeaderKey",
    category: "LeaderKey.URLScheme")

  /// Whether this request may proceed under the current automation setting.
  /// Only requests that can run configured actions need the toggle; UI-only
  /// navigation (`execute=false`) runs nothing.
  func isPermitted(automationEnabled: Bool) -> Bool {
    switch self {
    case .run, .navigate(_, true): return automationEnabled
    default: return true
    }
  }

  func resolvedAction(in root: Group) -> Action? {
    guard case .run(let name) = self else { return nil }

    let matches = root.actions(label: name)
    switch matches.count {
    case 0:
      Self.logger.info("No action named \(name, privacy: .public)")
      return nil
    case 1:
      Self.logger.info("Resolved action named \(name, privacy: .public)")
      return matches[0]
    default:
      Self.logger.info("Multiple actions named \(name, privacy: .public)")
      return nil
    }
  }
}
