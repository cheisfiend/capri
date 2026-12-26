import SwiftUI

// Liquid Glass styling for the side panel. Liquid Glass needs macOS 26, and Xcode 26 to
// build it; older versions get the frosted materials Capri used before.

extension View {
    /// The panel's own surface: frosted Liquid Glass, tinted so it never goes fully clear,
    /// with a lit edge and a layered shadow that lifts it off the page.
    func panelGlass(cornerRadius: CGFloat, isFloating: Bool, tint: Color? = nil) -> some View {
        modifier(PanelGlass(cornerRadius: cornerRadius, isFloating: isFloating, tint: tint))
    }

    /// A raised glass surface for a control inside the panel, such as the address field
    /// or the selected tab. Draws nothing while `isActive` is false.
    func glassChip(cornerRadius: CGFloat, isActive: Bool = true, emphasis: Double = 1) -> some View {
        modifier(GlassChip(cornerRadius: cornerRadius, isActive: isActive, emphasis: emphasis))
    }
}

private struct PanelGlass: ViewModifier {
    let cornerRadius: CGFloat
    let isFloating: Bool
    /// An extra color laid into the glass, such as purple for private windows.
    var tint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // Frosting: enough of the window color laid into the glass that the page behind
        // only shows through as soft color, never as readable detail.
        let frost = tint.map { $0.opacity(colorScheme == .dark ? 0.30 : 0.22) }
            ?? (colorScheme == .dark ? Color(white: 0.10).opacity(0.28) : Color(white: 1.0).opacity(0.30))

        content
            .background {
                if isOpaque {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                    if let tint { shape.fill(tint.opacity(0.12)) }
                } else {
                    glass(in: shape, frost: frost)
                }
            }
            .overlay {
                // A clear edge for Increase Contrast, in place of the lit rim.
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(0.7), lineWidth: 1).allowsHitTesting(false)
                }
            }
            .overlay {
                // A lit rim, brightest along the top-left as if light falls on the glass.
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(colorScheme == .dark ? 0.32 : 0.75),
                            .white.opacity(0.06),
                            .white.opacity(colorScheme == .dark ? 0.14 : 0.35),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
            // Two shadows: a tight one that defines the edge, and a wide, soft one for depth.
            .shadow(color: .black.opacity(isFloating ? 0.18 : 0.06), radius: 1.5, x: 0, y: 1)
            .shadow(color: .black.opacity(isFloating ? 0.30 : 0), radius: 28, x: 0, y: 14)
    }

    @ViewBuilder
    private func glass(in shape: RoundedRectangle, frost: Color) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            shape
                .fill(.clear)
                .glassEffect(.regular.tint(frost), in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
        #else
        shape.fill(.regularMaterial)
        #endif
    }
}

private struct GlassChip: ViewModifier {
    let cornerRadius: CGFloat
    let isActive: Bool
    let emphasis: Double

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let tint = Color.white.opacity((colorScheme == .dark ? 0.06 : 0.35) * emphasis)

        content
            .background {
                if isActive {
                    #if compiler(>=6.2)
                    if #available(macOS 26.0, *) {
                        shape
                            .fill(tint)
                            .glassEffect(.regular.tint(tint).interactive(), in: shape)
                    } else {
                        shape.fill(Color.primary.opacity(0.08 * emphasis))
                    }
                    #else
                    shape.fill(Color.primary.opacity(0.08 * emphasis))
                    #endif
                }
            }
            .overlay {
                if isActive {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.28 * emphasis), .white.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(isActive ? 0.10 * emphasis : 0), radius: 3, x: 0, y: 1.5)
    }
}
