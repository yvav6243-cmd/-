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

// MARK: - iOS 27 Refined Optical Liquid Glass Surfaces

struct IOS27GlassSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let tint: Color?
    let prominence: GlassElevation

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(prominence.material)

                    if let tint {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.10 : 0.055))
                    }

                    // Directional top specular refraction sheen
                    shape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.09 : 0.45), location: 0.0),
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.02 : 0.10), location: 0.35),
                                .init(color: Color.clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.30 : 0.85), location: 0.0),
                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.08 : 0.25), location: 0.45),
                            .init(color: Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.67
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.06),
                radius: prominence.shadowRadius,
                x: 0,
                y: prominence.shadowY
            )
    }
}

struct IOS27ChipModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isSelected: Bool
    let tint: Color

    func body(content: Content) -> some View {
        let capsule = Capsule(style: .continuous)
        content
            .background {
                if isSelected {
                    ZStack {
                        capsule.fill(tint.gradient)
                        capsule.fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                } else {
                    ZStack {
                        capsule.fill(.ultraThinMaterial)
                        capsule.fill(Color.white.opacity(colorScheme == .dark ? 0.04 : 0.28))
                    }
                }
            }
            .overlay {
                capsule.strokeBorder(
                    isSelected
                        ? Color.white.opacity(0.38)
                        : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09),
                    lineWidth: 0.67
                )
            }
            .shadow(
                color: isSelected
                    ? tint.opacity(colorScheme == .dark ? 0.34 : 0.22)
                    : Color.black.opacity(colorScheme == .dark ? 0.18 : 0.04),
                radius: isSelected ? 8 : 4,
                x: 0,
                y: isSelected ? 4 : 1.5
            )
    }
}

struct LiquidGlassPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.972 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

struct AdaptiveAppCanvas: View {
    @Environment(\.colorScheme) private var colorScheme
    var accent: Color = .accentColor

    var body: some View {
        ZStack(alignment: .top) {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            // Subtle top-edge ambient optical wash (restrained, Apple-native)
            LinearGradient(
                colors: [
                    accent.opacity(colorScheme == .dark ? 0.11 : 0.055),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 260)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }
}

extension ButtonStyle where Self == LiquidGlassPressButtonStyle {
    static var liquidGlassPress: LiquidGlassPressButtonStyle {
        LiquidGlassPressButtonStyle()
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

    func ios27Glass(
        cornerRadius: CGFloat = DesignTokens.Radius.lg,
        prominence: GlassElevation = .regular,
        tint: Color? = nil
    ) -> some View {
        modifier(IOS27GlassSurfaceModifier(cornerRadius: cornerRadius, tint: tint, prominence: prominence))
    }

    func ios27Chip(isSelected: Bool = false, tint: Color = .accentColor) -> some View {
        modifier(IOS27ChipModifier(isSelected: isSelected, tint: tint))
    }
}
