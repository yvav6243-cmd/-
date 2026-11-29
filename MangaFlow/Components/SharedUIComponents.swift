import SwiftUI

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.mfSectionTitle)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.10), in: Capsule(style: .continuous))
                }
                .buttonStyle(.liquidGlassPress)
            }
        }
    }
}

struct StatusBadge: View {
    let text: String
    var tint: Color = .accentColor

    var body: some View {
        Text(text)
            .font(.mfMicro)
            .foregroundStyle(tint)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4)
            .background(tint.opacity(0.13), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
            }
    }
}

struct TranslationStatusPill: View {
    let status: RussianTranslationStatus
    var compact: Bool = false

    private var tint: Color {
        switch status {
        case .fullTranslation: return .green
        case .ongoingTranslation: return .teal
        case .partialTranslation: return .accentColor
        case .externalOfficialOnly: return .blue
        case .licensedNoOpenFeed: return .orange
        case .unavailable: return .red
        case .unchecked: return .secondary
        }
    }

    private var iconName: String {
        switch status {
        case .fullTranslation: return "checkmark.seal.fill"
        case .ongoingTranslation: return "arrow.triangle.2.circlepath.circle.fill"
        case .partialTranslation: return "book.pages.fill"
        case .externalOfficialOnly: return "arrow.up.right.circle.fill"
        case .licensedNoOpenFeed: return "building.columns.fill"
        case .unavailable: return "exclamationmark.circle.fill"
        case .unchecked: return "globe"
        }
    }

    var body: some View {
        if compact {
            if let text = status.compactBadgeText {
                Text(text)
                    .font(.mfMicro)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3.5)
                    .background(tint.opacity(0.90), in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.26), lineWidth: 0.5)
                    }
            }
        } else {
            HStack(spacing: 4.5) {
                Image(systemName: iconName)
                    .font(.system(size: 10, weight: .bold))
                Text(status.badgeText)
                    .font(.mfMicro)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(tint.opacity(0.13), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(0.24), lineWidth: 0.5)
            }
        }
    }
}

struct ProviderAttributionBar: View {
    let providers: [MetadataSourceKind]
    var resultCount: Int? = nil

    var body: some View {
        if !providers.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text(providers.map(\.shortBadgeName).joined(separator: " • "))
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let resultCount {
                    Spacer(minLength: 4)
                    Text("Найдено: \(resultCount)")
                        .font(.mfMicro)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .ios27Glass(cornerRadius: DesignTokens.Radius.pill, prominence: .subtle)
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 68, height: 68)
                Circle()
                    .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.8)
                    .frame(width: 68, height: 68)
                Image(systemName: icon)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            Text(title)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)

            Text(message)
                .font(.mfBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 310)

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .ios27Chip(isSelected: true)
                }
                .buttonStyle(.liquidGlassPress)
                .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

struct ErrorStateView: View {
    let message: String
    let retryAction: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.orange)

            Text("Не удалось загрузить данные")
                .font(.system(size: 17, weight: .semibold, design: .rounded))

            Text(message)
                .font(.mfCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 310)

            Button(action: retryAction) {
                Label("Повторить", systemImage: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .ios27Chip(isSelected: true)
            }
            .buttonStyle(.liquidGlassPress)
            .padding(.top, 4)
        }
        .padding(24)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
    }
}

struct StarRatingControl: View {
    @Binding var rating: Double? // 1 ... 10

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    ForEach(1...5, id: \.self) { star in
                        let threshold = Double(star * 2)
                        let halfThreshold = threshold - 1.0
                        let current = rating ?? 0

                        Button {
                            Haptics.selection()
                            if rating == threshold {
                                rating = halfThreshold
                            } else {
                                rating = threshold
                            }
                        } label: {
                            Image(systemName: symbolName(current: current, half: halfThreshold, full: threshold))
                                .font(.system(size: 22))
                                .foregroundStyle(current >= halfThreshold ? .yellow : .secondary.opacity(0.35))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                if let rating {
                    HStack(spacing: 8) {
                        Text(String(format: "%.0f из 10", rating))
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())

                        Button {
                            Haptics.selection()
                            self.rating = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("Оценить")
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func symbolName(current: Double, half: Double, full: Double) -> String {
        if current >= full {
            return "star.fill"
        } else if current >= half {
            return "star.leadinghalf.filled"
        } else {
            return "star"
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
            maxUsedWidth = max(maxUsedWidth, currentX - spacing)
        }

        return CGSize(width: min(maxUsedWidth, maxWidth), height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
        }
    }
}

struct PosterSkeletonRow: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                            .fill(Color.secondary.opacity(0.14))
                            .frame(width: 136, height: 194)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.secondary.opacity(0.14))
                            .frame(width: 112, height: 14)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.secondary.opacity(0.10))
                            .frame(width: 74, height: 11)
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }
}
