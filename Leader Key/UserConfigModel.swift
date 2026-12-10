import Foundation

extension Action {
  var displayName: String {
    guard let labelValue = label else { return bestGuessDisplayName }
    guard !labelValue.isEmpty else { return bestGuessDisplayName }
    return labelValue
  }

  var bestGuessDisplayName: String {
    switch type {
    case .application:
      return (value as NSString).lastPathComponent.replacingOccurrences(
        of: ".app", with: "")
    case .command:
      return value.components(separatedBy: " ").first ?? value
    case .folder:
      return (value as NSString).lastPathComponent
    case .url:
      return "URL"
    case .text:
      let singleLine =
        value
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\t", with: " ")
      return String(singleLine.prefix(40))
    default:
      return value
    }
  }
}

extension Group {
  /// Every action labelled `label`, in document order, nested groups included.
  func actions(label: String) -> [Action] {
    var matches: [Action] = []

    func walk(_ group: Group) {
      for item in group.actions {
        switch item {
        case .action(let action):
          if action.label == label { matches.append(action) }
        case .group(let group):
          walk(group)
        }
      }
    }

    walk(self)
    return matches
  }
}
