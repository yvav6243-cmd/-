import SwiftUI

enum GlassElevation {
    case subtle
    case regular
    case floating

    var material: Material {
        switch self {
        case .subtle:
            return .ultraThinMaterial
        case .regular:
            return .thinMaterial
        case .floating:
            return .regularMaterial
        }
    }

    var shadowRadius: CGFloat {
        switch self {
        case .subtle: return 6
        case .regular: return 12
        case .floating: return 20
        }
    }

    var shadowY: CGFloat {
        switch self {
        case .subtle: return 2
        case .regular: return 6
        case .floating: return 10
        }
    }
}

struct LiquidGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let elevation: GlassElevation
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(elevation.material)
                    if let tint {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.08 : 0.05))
                    }
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.07 : 0.32),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.65),
                            Color.white.opacity(colorScheme == .dark ? 0.05 : 0.18),
                            Color.primary.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07),
                radius: elevation.shadowRadius,
                x: 0,
                y: elevation.shadowY
            )
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isSelected: Bool
    let accent: Color

    func body(content: Content) -> some View {
        content
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(accent.gradient)
                } else {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? Color.white.opacity(0.32)
                            : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09),
                        lineWidth: 0.75
                    )
            }
    }
}

extension View {
    func liquidGlassCard(
        cornerRadius: CGFloat = DesignTokens.Radius.md,
        elevation: GlassElevation = .regular,
        tint: Color? = nil
    ) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, elevation: elevation, tint: tint))
    }

    func liquidGlassPill(isSelected: Bool = false, accent: Color = .accentColor) -> some View {
        modifier(LiquidGlassCapsuleModifier(isSelected: isSelected, accent: accent))
    }
}
