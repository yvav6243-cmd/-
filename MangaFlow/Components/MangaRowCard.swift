import SwiftUI

struct MangaRowCard: View {
    let manga: Manga
    var savedRecord: SavedManga? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CachedAsyncImage(url: manga.coverURL, contentMode: .fill) {
                DefaultCoverPlaceholder(title: manga.title)
            }
            .frame(width: 78, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manga.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let orig = manga.originalTitle,
                           orig.caseInsensitiveCompare(manga.title) != .orderedSame {
                            Text(orig)
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if let rating = manga.formattedRating {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.yellow)
                            Text(rating)
                                .font(.mfCaption)
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    }
                }

                HStack(spacing: 6) {
                    StatusBadge(text: manga.category.displayName, tint: .accentColor)
                    StatusBadge(text: manga.status.displayName, tint: .secondary)
                    if manga.hasVerifiedRussianChapters {
                        StatusBadge(text: "Главы RU", tint: .green)
                    } else if !manga.availableTranslatedLanguages.isEmpty {
                        StatusBadge(text: "Нет перевода RU", tint: .orange)
                    }
                    if let year = manga.releaseYear {
                        Text(String(year))
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !manga.genres.isEmpty {
                    Text(manga.genres.prefix(3).joined(separator: " • "))
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if manga.hasRussianSynopsis && !manga.synopsis.isEmpty {
                    Text(manga.synopsis)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else if !manga.hasRussianTitle {
                    Text("Русское название не указано в каталоге")
                        .font(.mfMicro)
                        .foregroundStyle(.orange)
                }

                if let savedRecord, (savedRecord.readingStatus != nil || savedRecord.chaptersRead > 0) {
                    HStack(spacing: 6) {
                        if let status = savedRecord.readingStatus {
                            Image(systemName: status.icon)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(status.displayName)
                                .font(.mfMicro)
                                .foregroundStyle(Color.accentColor)
                        }
                        if savedRecord.chaptersRead > 0 {
                            Text("• \(savedRecord.progressLabel)")
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle)
    }
}
