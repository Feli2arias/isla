import SwiftUI

struct NotchRootView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let notch = state.notch
        let activity = state.closedActivity
        let size = notch.isOpen ? notch.openSize : notch.closedSize(for: activity)
        let isGlass = notch.isOpen && state.settings.style == .glass
        let shape = NotchShape(topRadius: notch.isOpen ? 12 : NotchModel.ear, bottomRadius: notch.bottomRadius(for: activity))

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if notch.isOpen {
                    OpenNotchView()
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .top)).animation(.spring(response: 0.42, dampingFraction: 0.8).delay(0.05)),
                            removal: .opacity.animation(.easeOut(duration: 0.12))
                        ))
                } else {
                    ClosedNotchView(activity: activity)
                        .transition(.opacity.animation(.easeInOut(duration: 0.18)))
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .background { NotchBackground(isGlass: isGlass, shape: shape, look: state.glassLook) }
            .modifier(ClipUnlessGlass(isGlass: isGlass, shape: shape))
            .overlay {
                if notch.isDropTargeted {
                    shape.stroke(state.themeColors.accent.opacity(0.9), lineWidth: 2)
                }
            }
            .shadow(color: .black.opacity(notch.isOpen && !isGlass ? 0.5 : 0), radius: 22, y: 10)
            .contentShape(shape)
            .onTapGesture { if !notch.isOpen { state.tapClosed() } }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: size)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: notch.isOpen)
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .foregroundStyle(.white)
    }
}

/// Glass draws its own rounded edges (and reaches above the screen), so only black is clipped.
private struct ClipUnlessGlass: ViewModifier {
    let isGlass: Bool
    let shape: NotchShape

    func body(content: Content) -> some View {
        if isGlass { content } else { content.clipShape(shape) }
    }
}

/// Closed, the notch is pure black so it melts into the hardware notch. Open in glass style,
/// it becomes real Liquid Glass hanging from the top edge (its top corners sit above the screen).
struct NotchBackground: View {
    static let glassRadius: CGFloat = 30
    let isGlass: Bool
    let shape: NotchShape
    let look: GlassLook

    var body: some View {
        ZStack {
            shape.fill(Color.black)
                .opacity(isGlass ? 0 : 1)
            if isGlass {
                GlassSurface(look: look, cornerRadius: Self.glassRadius)
                    .padding(.top, -Self.glassRadius)
                    .transition(.opacity.animation(.easeOut(duration: 0.25)))
            }
        }
    }
}

/// Files dropped anywhere on the notch go to the shelf.
