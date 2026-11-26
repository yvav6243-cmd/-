import SwiftUI

struct MangaPosterCard: View {
    let manga: Manga
    var savedRecord: SavedManga? = nil
    var fixedWidth: CGFloat? = nil
    var showCategoryBadge: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                Color.secondary.opacity(0.1)
                    .aspectRatio(DesignTokens.posterAspectRatio, contentMode: .fit)
                    .overlay {
                        CachedAsyncImage(url: manga.coverURL, contentMode: .fill) {
                            DefaultCoverPlaceholder(title: manga.title)
                        }
                    }
                    .clipped()

                // Top badges: category + RU availability + rating
                HStack(spacing: 4) {
                    if showCategoryBadge {
                        Text(manga.category.displayName)
                            .font(.mfMicro)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(.black.opacity(0.64), in: Capsule(style: .continuous))
                    }

                    if manga.hasVerifiedRussianChapters {
                        Text("RU")
                            .font(.mfMicro)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(Color.accentColor.opacity(0.88), in: Capsule(style: .continuous))
                    } else if !manga.availableTranslatedLanguages.isEmpty {
                        Text("Нет RU")
                            .font(.mfMicro)
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(.orange.opacity(0.82), in: Capsule(style: .continuous))
                    }

                    Spacer(minLength: 2)

                    if let rating = manga.formattedRating {
                        HStack(spacing: 2.5) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.yellow)
                            Text(rating)
                                .font(.mfMicro)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3.5)
                        .background(.black.opacity(0.64), in: Capsule(style: .continuous))
                    }
                }
                .padding(7)

                // Bottom library status / progress overlay
                if let savedRecord {
                    VStack {
                        Spacer()
                        HStack(spacing: 5) {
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
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.78)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 3)

            VStack(alignment: .leading, spacing: 2) {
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
        if let firstGenre = manga.genres.first {
            if let year = manga.releaseYear {
                return "\(firstGenre) • \(String(year))"
            }
            return firstGenre
        }
        return manga.status.displayName
    }
}
