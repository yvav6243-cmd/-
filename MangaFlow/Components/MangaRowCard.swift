import SwiftUI

struct MangaRowCard: View {
    let manga: Manga
    var savedRecord: SavedManga? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CachedAsyncImage(url: manga.coverURL, contentMode: .fill) {
                DefaultCoverPlaceholder(title: manga.title)
            }
            .frame(width: 82, height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.67)
            }
            .shadow(color: .black.opacity(0.12), radius: 5, x: 0, y: 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manga.title)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let secondary = manga.secondaryDisplayTitle {
                            Text(secondary)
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
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .ios27Chip(isSelected: false)
                    }
                }

                FlowLayout(spacing: 5, lineSpacing: 5) {
                    TranslationStatusPill(status: manga.russianTranslationStatus, compact: false)
                    StatusBadge(text: manga.category.displayName, tint: .accentColor)
                    StatusBadge(text: manga.status.displayName, tint: .secondary)
                    if let year = manga.releaseYear {
                        Text(String(year))
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 3.5)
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
                } else if manga.isOriginalOnlyTitle {
                    Text("Оригинальное название (перевод RU/EN недоступен)")
                        .font(.mfMicro)
                        .foregroundStyle(.orange)
                } else if let enSyn = manga.englishSynopsis, !enSyn.isEmpty {
                    Text(enSyn)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else if manga.displayTitleLanguage == .english {
                    Text("Название на английском (русское название отсутствует)")
                        .font(.mfMicro)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    if let savedRecord, (savedRecord.readingStatus != nil || savedRecord.chaptersRead > 0) {
                        if let status = savedRecord.readingStatus {
                            Image(systemName: status.icon)
                                .font(.system(size: 10.5, weight: .semibold))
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

                    Spacer(minLength: 4)

                    if !manga.contributingSources.isEmpty {
                        Text(manga.contributingSources.map(\.shortBadgeName).joined(separator: " + "))
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(13)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
    }
}
