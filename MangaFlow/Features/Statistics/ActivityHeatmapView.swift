import SwiftUI

struct ActivityHeatmapView: View {
    let columns: [[ActivityDayCell]]
    @State private var selectedCell: ActivityDayCell? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Календарь чтения", systemImage: "calendar")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Spacer()
                if let selectedCell {
                    Text("\(DateFormatters.mediumDate.string(from: selectedCell.date)): \(selectedCell.pagesRead) стр.")
                        .font(.mfMicro)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text("14 недель")
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: 4) {
                            ForEach(week) { cell in
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(color(for: cell.intensityLevel))
                                    .frame(width: 15, height: 15)
                                    .overlay {
                                        if selectedCell?.id == cell.id {
                                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                                .strokeBorder(Color.primary, lineWidth: 1.2)
                                        }
                                    }
                                    .onTapGesture {
                                        Haptics.selection()
                                        selectedCell = cell
                                    }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 6) {
                Text("Меньше")
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
                ForEach(0...4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(color(for: level))
                        .frame(width: 11, height: 11)
                }
                Text("Больше")
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle)
    }

    private func color(for level: Int) -> Color {
        switch level {
        case 0: return Color.secondary.opacity(0.14)
        case 1: return Color.accentColor.opacity(0.30)
        case 2: return Color.accentColor.opacity(0.52)
        case 3: return Color.accentColor.opacity(0.76)
        default: return Color.accentColor
        }
    }
}
