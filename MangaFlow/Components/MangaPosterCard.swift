import SwiftUI

struct MangaPosterCard: View {
    let manga: Manga
    var savedRecord: SavedManga? = nil
    var fixedWidth: CGFloat? = nil
    var showCategoryBadge: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                Color.secondary.opacity(0.10)
                    .aspectRatio(DesignTokens.posterAspectRatio, contentMode: .fit)
                    .overlay {
                        CachedAsyncImage(url: manga.coverURL, contentMode: .fill) {
                            DefaultCoverPlaceholder(title: manga.title)
                        }
                    }
                    .clipped()

                // Top glass badges: Russian translation status + rating
                HStack(spacing: 4) {
                    TranslationStatusPill(status: manga.russianTranslationStatus, compact: true)

                    Spacer(minLength: 2)

                    if let rating = manga.formattedRating {
                        HStack(spacing: 2.5) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.yellow)
                            Text(rating)
                                .font(.mfMicro)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3.5)
                        .background(.black.opacity(0.58), in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                        }
                    }
                }
                .padding(7)

                // Bottom category / library progress glass gradient bar
                VStack {
                    Spacer()
                    HStack(spacing: 5) {
                        if let savedRecord {
                            if savedRecord.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.pink)
                            }
                            if let status = savedRecord.readingStatus {
                                Image(systemName: status.icon)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            if savedRecord.chaptersRead > 0 {
                                Text("Гл. \(savedRecord.chaptersRead)")
                                    .font(.mfMicro)
                                    .foregroundStyle(.white)
                            }
                        } else if showCategoryBadge {
                            Text(manga.category.displayName)
                                .font(.mfMicro)
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.76)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.28), Color.primary.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.67
                    )
            }
            .shadow(color: .black.opacity(0.13), radius: 8, x: 0, y: 4)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(manga.title)
                    .font(.mfCardTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(subtitleText)
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: fixedWidth)
    }

    private var subtitleText: String {
        if let savedRecord, savedRecord.chaptersRead > 0 {
            return savedRecord.progressLabel
        }
        let prefix = manga.isOriginalOnlyTitle ? "Ориг. • " : ""
        if let firstGenre = manga.genres.first {
            if let year = manga.releaseYear {
                return "\(prefix)\(firstGenre) • \(String(year))"
            }
            return "\(prefix)\(firstGenre)"
        }
        return "\(prefix)\(manga.status.displayName)"
    }
}
