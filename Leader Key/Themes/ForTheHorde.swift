import SwiftUI

/// Draws its own artwork card on a transparent window, so it opts out of `ThemeBackground`
/// (Material and Tint settings in Settings do not apply to this theme).
enum ForTheHorde {
  static let rotationDuration: CGFloat = 0.3  // Slightly longer for rotation to complete

  class Window: MainWindow {
    private var animationState = AnimationState()

    required init(controller: Controller) {
      super.init(
        controller: controller,
        contentRect: NSRect(
          x: 0, y: 0, width: MysteryBox.size, height: MysteryBox.size))

      backgroundColor = .clear
      isOpaque = false
      hasShadow = false

      let view = MainView()
        .environmentObject(self.controller.userState)
        .environmentObject(animationState)
      contentView = NSHostingView(rootView: view)
    }

    override func show(on screen: NSScreen, after: (() -> Void)? = nil) {
      let center = screen.center()
      let newOriginX = center.x - MysteryBox.size / 2
      let newOriginY = center.y + MysteryBox.size / 8
      self.setFrameOrigin(NSPoint(x: newOriginX, y: newOriginY))

      // Trigger animation by updating the shared state
      animationState.isShowing = true

      makeKeyAndOrderFront(nil)
      alphaValue = 0

      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = NSWorkspace.shared.reduceMotionEnabled ? 0 : ForTheHorde.rotationDuration
          context.timingFunction = CAMediaTimingFunction(name: .easeOut)
          animator().alphaValue = 1.0
        },
        completionHandler: {
          after?()
        })
    }

    override func hide(after: (() -> Void)? = nil) {
      // Reset animation state when hiding
      animationState.isShowing = false

      // Custom fade out animation to match the show animation
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = NSWorkspace.shared.reduceMotionEnabled ? 0 : ForTheHorde.rotationDuration
          context.timingFunction = CAMediaTimingFunction(name: .easeIn)
          animator().alphaValue = 0.0
        },
        completionHandler: {
          super.hide(after: after)
        })
    }

    override func notFound() {
      shake()
    }

    override func cheatsheetOrigin(cheatsheetSize: NSSize) -> NSPoint {
      return NSPoint(
        x: frame.maxX + 20,
        y: frame.midY - cheatsheetSize.height / 2
      )
    }
  }

  class AnimationState: ObservableObject {
    @Published var isShowing: Bool = false
  }

  struct MainView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var userState: UserState
    @EnvironmentObject var animationState: AnimationState
    @State private var bgRotation: Double = -15
    @State private var fgRotation: Double = 15
    @State private var scale: CGFloat = 0.95

    var body: some View {
      ZStack {
        // Background image
        Image("ForTheHorde-bg", bundle: .main)
          .rotationEffect(.degrees(bgRotation))
          .shadow(color: .black.opacity(0.3), radius: 10, x: 0, y: 2)

        // Foreground image
        Image("ForTheHorde-fg", bundle: .main)
          .rotationEffect(.degrees(fgRotation))

        // Text in the middle
        let keyText = userState.currentGroup?.key ?? userState.display ?? "●"
        let glyphText = KeyMaps.glyph(for: keyText) ?? keyText
        let text = Text(glyphText)
          .fontDesign(.rounded)
          .fontWeight(.semibold)
          .font(.system(size: 28, weight: .semibold, design: .rounded))
          // Fixed gold is this theme's identity over its own artwork (documented
          // deviation in docs/DESIGN.md); the shadow keeps it legible on bright art.
          .foregroundColor(Color(red: 1, green: 0.769, blue: 0))
          .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)

        if userState.isShowingRefreshState {
          text.pulsate()
        } else {
          text
        }

      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      .scaleEffect(scale)
      .onChange(of: animationState.isShowing) { newValue in
        if reduceMotion {
          bgRotation = newValue ? 0 : 15
          fgRotation = newValue ? 0 : -15
          scale = newValue ? 1.0 : 0.95
        } else if newValue {
          // Animate rotations and scale to 100% when showing
          withAnimation(.easeOut(duration: ForTheHorde.rotationDuration)) {
            bgRotation = 0
            fgRotation = 0
            scale = 1.0
          }
        } else {
          // Animate rotations the other way and scale down when hiding
          withAnimation(.easeIn(duration: ForTheHorde.rotationDuration)) {
            bgRotation = 15
            fgRotation = -15
            scale = 0.95
          }
        }
      }
      .onAppear {
        if reduceMotion {
          bgRotation = 0
          fgRotation = 0
          scale = 1.0
        } else {
          bgRotation = -15
          fgRotation = 15
          scale = 0.95
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
      let names = userState.navigationPath.map(\.displayName)
      return names.isEmpty ? "Leader Key" : names.joined(separator: " › ")
    }
  }
}

struct Legacy_MainView_Previews: PreviewProvider {
  static var previews: some View {
    ForTheHorde.MainView()
      .environmentObject(UserState(userConfig: UserConfig()))
      .environmentObject(ForTheHorde.AnimationState())
      .frame(
        width: MysteryBox.size, height: MysteryBox.size, alignment: .center)
  }
}
