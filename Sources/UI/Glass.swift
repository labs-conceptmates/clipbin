import AppKit
import SwiftUI

/// The blur behind the search panel on anything before Tahoe.
///
/// Not `.ultraThinMaterial`: a SwiftUI material samples the *window's* own backdrop, and this
/// panel is borderless over a clear window, so there is nothing behind it to sample and it comes
/// out as flat grey. Spotlight blurs the desktop and the windows underneath it, which is
/// `NSVisualEffectView` with `.behindWindow` — the one thing SwiftUI has no equivalent for.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        // `.followsWindowActiveState` would drop the blur to grey the moment the panel stops being
        // key — which, for a panel that closes on losing focus, means every time it is dismissed.
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
    }
}

/// macOS 26 (Tahoe) draws its own controls as Liquid Glass, which leaves a hand-rolled
/// translucent chip sitting next to them looking flat and dated. These wrappers opt the app's own
/// surfaces into the real material where the API exists, and keep the previous fill on Sonoma and
/// Sequoia — so every call site stays a single line regardless of which OS is running it.
extension View {
    /// Controls — buttons, chips. `.interactive()` is what gives the glass its press response.
    @ViewBuilder
    func glassControl(_ shape: some Shape, tint: Color? = nil, fallback: Color) -> some View {
        if #available(macOS 26, *) {
            glassEffect((tint.map { Glass.regular.tint($0) } ?? Glass.regular).interactive(),
                        in: shape)
        } else {
            background(fallback, in: shape)
        }
    }

    /// Passive surfaces — the search panel's own backing. No press state, so no `.interactive()`:
    /// a panel that responds to being clicked reads as a button.
    ///
    /// Tahoe's Liquid Glass already samples what is behind the window, so it needs no help;
    /// everything earlier gets the behind-window blur by hand.
    @ViewBuilder
    func glassCard(_ shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background { VisualEffectBackground().clipShape(shape) }
        }
    }

    /// Tahoe blends neighbouring glass surfaces into one another when they share a container, and
    /// samples what's behind them once instead of once per surface. Without it the row buttons
    /// sitting side by side each refract independently and read as separate little panes.
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 12) -> some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}
