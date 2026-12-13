import Defaults
import SwiftUI

struct VisualEffectView: NSViewRepresentable {
  var material: NSVisualEffectView.Material
  var blendingMode: NSVisualEffectView.BlendingMode

  func makeNSView(context _: Context) -> NSVisualEffectView {
    let visualEffectView = NSVisualEffectView()
    visualEffectView.material = material
    visualEffectView.blendingMode = blendingMode
    visualEffectView.state = .active
    visualEffectView.wantsLayer = true
    visualEffectView.layer?.cornerRadius = 15
    return visualEffectView
  }

  func updateNSView(_ visualEffectView: NSVisualEffectView, context _: Context) {
    visualEffectView.material = material
    visualEffectView.blendingMode = blendingMode
  }
}

/// Theme background that follows the user's background style setting.
struct ThemeBackground: View {
  @Default(.backgroundStyle) var style
  @Default(.glassTintColor) var tint
  var cornerRadius: CGFloat = 15

  var body: some View {
    if style.resolved == .classic {
      VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
    } else {
      GlassBackground(
        style: style.resolved,
        tint: resolvedTint,
        shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
  }

  /// Single interpretation point for the tint: `.clear` is the stored "no tint" value.
  private var resolvedTint: Color? {
    tint == .clear ? nil : tint
  }
}

/// Draws Liquid Glass. Reached only when `BackgroundStyle.resolved` picks a glass style,
/// which needs macOS 26; the availability check here is the SDK gate for `Glass` itself.
private struct GlassBackground: View {
  let style: BackgroundStyle
  let tint: Color?
  let shape: RoundedRectangle

  var body: some View {
    if #available(macOS 26.0, *) {
      let glass = (style == .glassClear ? Glass.clear : Glass.regular).tint(tint)
      if style == .glassClear {
        // Clear glass over bright content needs a dark dim layer behind the text
        // to stay legible (mac-design glass rules). Black here is the scrim
        // exception, not chrome color.
        Color.clear.glassEffect(glass, in: shape)
          .background(shape.fill(Color.black.opacity(0.35)))
      } else {
        Color.clear.glassEffect(glass, in: shape)
      }
    } else {
      VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
    }
  }
}
