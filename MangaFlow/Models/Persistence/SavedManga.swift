import Foundation
import SwiftData

@Model
final class SavedManga {
    @Attribute(.unique) var mangaId: String
    var sourceRaw: String
    var shikimoriId: Int?
    var malId: Int?
    var anilistId: Int?
    var mangaDexId: String?
    var kitsuId: String?
    var mangaUpdatesId: Int?

    var title: String
    var russianTitle: String?
    var englishTitle: String?
    var originalTitle: String?
    var romajiTitle: String?
    var nativeTitle: String?
    var alternativeTitles: [String]
    var synopsis: String
    var englishSynopsis: String?
    var fallbackOriginalSynopsis: String?
    var hasRussianSynopsis: Bool
    var availableTranslatedLanguages: [String]
    var russianLicensors: [String]
    var coverURLString: String?
    var bannerURLString: String?
    var authors: [String]
    var artists: [String]
    var genres: [String]
    var tags: [String]
    var releaseYear: Int?
    var publicationStatusRaw: String
    var categoryRaw: String
    var communityRating: Double?
    var popularityCount: Int?
    var totalChapters: Int?
    var totalVolumes: Int?
    var externalLinksJSON: String?

    // User Library & Tracker Fields
    var readingStatusRaw: String?
    var isFavorite: Bool
    var personalRating: Double? // 1.0 ... 10.0
    var notes: String
    var chaptersRead: Int
    var lastReadChapterId: String?
    var lastReadChapterNumber: String?
    var lastReadChapterTitle: String?
    var lastReadPageIndex: Int
    var lastReadTotalPages: Int
    var preferredReadingModeRaw: String?
    var preferredDirectionRaw: String?
    var preferredTranslationGroupKey: String?
    var preferredTranslationGroupName: String?
    var chapterTranslationOverridesJSON: String?
    var dateAdded: Date
    var lastReadAt: Date?
    var completedAt: Date?

    @Relationship(inverse: \MangaCollection.items)
    var collections: [MangaCollection] = []

    init(
        manga: Manga,
        readingStatus: LibraryReadingStatus? = nil,
        isFavorite: Bool = false
    ) {
        self.mangaId = manga.id
        self.sourceRaw = manga.source.rawValue
        self.shikimoriId = manga.shikimoriId
        self.malId = manga.malId ?? manga.shikimoriId
        self.anilistId = manga.anilistId
        self.mangaDexId = manga.mangaDexId
        self.kitsuId = manga.kitsuId
        self.mangaUpdatesId = manga.mangaUpdatesId
        self.title = manga.title
        self.russianTitle = manga.russianTitle
        self.englishTitle = manga.englishTitle
        self.originalTitle = manga.originalTitle
        self.romajiTitle = manga.romajiTitle
        self.nativeTitle = manga.nativeTitle
        self.alternativeTitles = manga.alternativeTitles
        self.synopsis = manga.synopsis
        self.englishSynopsis = manga.englishSynopsis
        self.fallbackOriginalSynopsis = manga.fallbackOriginalSynopsis
        self.hasRussianSynopsis = manga.hasRussianSynopsis
        self.availableTranslatedLanguages = manga.availableTranslatedLanguages
        self.russianLicensors = manga.russianLicensors
        self.coverURLString = manga.coverURL?.absoluteString
        self.bannerURLString = manga.bannerURL?.absoluteString
        self.authors = manga.authors
        self.artists = manga.artists
        self.genres = manga.genres
        self.tags = manga.tags
        self.releaseYear = manga.releaseYear
        self.publicationStatusRaw = manga.status.rawValue
        self.categoryRaw = manga.category.rawValue
        self.communityRating = manga.averageRating
        self.popularityCount = manga.popularityCount
        self.totalChapters = manga.totalChapters
        self.totalVolumes = manga.totalVolumes
        if let encoded = try? JSONEncoder().encode(manga.externalLinks) {
            self.externalLinksJSON = String(data: encoded, encoding: .utf8)
        } else {
            self.externalLinksJSON = nil
        }

        self.readingStatusRaw = readingStatus?.rawValue
        self.isFavorite = isFavorite
        self.personalRating = nil
        self.notes = ""
        self.chaptersRead = 0
        self.lastReadChapterId = nil
        self.lastReadChapterNumber = nil
        self.lastReadChapterTitle = nil
        self.lastReadPageIndex = 0
        self.lastReadTotalPages = 0
        self.preferredReadingModeRaw = nil
        self.preferredDirectionRaw = nil
        self.preferredTranslationGroupKey = nil
        self.preferredTranslationGroupName = nil
        self.chapterTranslationOverridesJSON = nil
        self.dateAdded = Date()
        self.lastReadAt = nil
        self.completedAt = nil
    }

    var readingStatus: LibraryReadingStatus? {
        get { readingStatusRaw.flatMap(LibraryReadingStatus.init(rawValue:)) }
        set {
            readingStatusRaw = newValue?.rawValue
            if newValue == .completed && completedAt == nil {
                completedAt = Date()
                if let totalChapters, totalChapters > chaptersRead {
                    chaptersRead = totalChapters
                }
            }
        }
    }

    var category: MangaCategory {
        MangaCategory(rawValue: categoryRaw) ?? .manga
    }

    var publicationStatus: PublicationStatus {
        PublicationStatus(rawValue: publicationStatusRaw) ?? .unknown
    }

    var coverURL: URL? {
        guard let coverURLString else { return nil }
        return URL(string: coverURLString)
    }

    var bannerURL: URL? {
        guard let bannerURLString else { return nil }
        return URL(string: bannerURLString)
    }

    var externalLinks: [ExternalMangaLink] {
        guard let json = externalLinksJSON, let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([ExternalMangaLink].self, from: data) else {
            return []
        }
        return decoded
    }

    var progressFraction: Double {
        guard let totalChapters, totalChapters > 0 else {
            return chaptersRead > 0 ? 1.0 : 0.0
        }
        return min(1.0, max(0.0, Double(chaptersRead) / Double(totalChapters)))
    }

    var progressLabel: String {
        if let totalChapters, totalChapters > 0 {
            return "\(chaptersRead) из \(totalChapters) гл."
        }
        return "Прочитано: \(chaptersRead) гл."
    }

    var isInLibrary: Bool {
        readingStatus != nil || isFavorite || !collections.isEmpty
    }

    var chapterTranslationOverrides: [String: String] {
        get {
            guard let json = chapterTranslationOverridesJSON,
                  let data = json.data(using: .utf8),
                  let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
                return [:]
            }
            return dict
        }
        set {
            if newValue.isEmpty {
                chapterTranslationOverridesJSON = nil
            } else if let encoded = try? JSONEncoder().encode(newValue) {
                chapterTranslationOverridesJSON = String(data: encoded, encoding: .utf8)
            }
        }
    }

    func updateMetadata(from manga: Manga) {
        let resolved = TitleLocalizationEngine.resolveTitle(
            russianCandidates: [manga.russianTitle, self.russianTitle],
            englishCandidates: [manga.englishTitle, self.englishTitle],
            romajiTitle: manga.romajiTitle ?? self.romajiTitle,
            originalFallback: manga.originalTitle ?? self.originalTitle,
            nativeTitle: manga.nativeTitle ?? self.nativeTitle
        )
        self.russianTitle = resolved.russianTitle
        self.englishTitle = resolved.englishTitle
        self.title = resolved.displayTitle
        self.originalTitle = resolved.originalTitle
        self.romajiTitle = resolved.romajiTitle
        self.nativeTitle = resolved.nativeTitle
        if !manga.alternativeTitles.isEmpty {
            self.alternativeTitles = (self.alternativeTitles + manga.alternativeTitles).uniqued()
        }
        if manga.hasRussianSynopsis && !manga.synopsis.isEmpty {
            self.synopsis = manga.synopsis
            self.hasRussianSynopsis = true
        } else if self.synopsis.isEmpty && !manga.synopsis.isEmpty {
            self.synopsis = manga.synopsis
            self.hasRussianSynopsis = manga.hasRussianSynopsis
        }
        if let enSyn = manga.englishSynopsis, !enSyn.isEmpty {
            self.englishSynopsis = enSyn
        }
        if let fallback = manga.fallbackOriginalSynopsis, !fallback.isEmpty {
            self.fallbackOriginalSynopsis = fallback
        }
        if !manga.availableTranslatedLanguages.isEmpty {
            self.availableTranslatedLanguages = manga.availableTranslatedLanguages
        }
        if !manga.russianLicensors.isEmpty {
            self.russianLicensors = manga.russianLicensors
        }
        if let cover = manga.coverURL?.absoluteString {
            self.coverURLString = cover
        }
        if let banner = manga.bannerURL?.absoluteString {
            self.bannerURLString = banner
        }
        if !manga.authors.isEmpty { self.authors = manga.authors }
        if !manga.artists.isEmpty { self.artists = manga.artists }
        if !manga.genres.isEmpty { self.genres = manga.genres }
        if !manga.tags.isEmpty { self.tags = manga.tags }
        if let year = manga.releaseYear { self.releaseYear = year }
        if manga.status != .unknown { self.publicationStatusRaw = manga.status.rawValue }
        if self.category == .manga || manga.category != .manga {
            self.categoryRaw = manga.category.rawValue
        }
        if let rating = manga.averageRating { self.communityRating = rating }
        if let popularity = manga.popularityCount { self.popularityCount = popularity }
        if let totalChapters = manga.totalChapters, totalChapters > 0 {
            self.totalChapters = max(self.totalChapters ?? 0, totalChapters)
        }
        if let totalVolumes = manga.totalVolumes { self.totalVolumes = totalVolumes }
        if let shikimoriId = manga.shikimoriId { self.shikimoriId = shikimoriId }
        if let malId = manga.malId ?? manga.shikimoriId { self.malId = malId }
        if let mangaDexId = manga.mangaDexId { self.mangaDexId = mangaDexId }
        if let anilistId = manga.anilistId { self.anilistId = anilistId }
        if let kitsuId = manga.kitsuId { self.kitsuId = kitsuId }
        if let mangaUpdatesId = manga.mangaUpdatesId { self.mangaUpdatesId = mangaUpdatesId }
        if !manga.externalLinks.isEmpty, let encoded = try? JSONEncoder().encode(manga.externalLinks) {
            self.externalLinksJSON = String(data: encoded, encoding: .utf8)
        }
    }

    func toDomainManga() -> Manga {
        Manga(
            id: mangaId,
            source: MetadataSourceKind(rawValue: sourceRaw) ?? .shikimori,
            shikimoriId: shikimoriId,
            malId: malId ?? shikimoriId,
            anilistId: anilistId,
            mangaDexId: mangaDexId,
            kitsuId: kitsuId,
            mangaUpdatesId: mangaUpdatesId,
            title: title,
            russianTitle: russianTitle,
            englishTitle: englishTitle,
            originalTitle: originalTitle,
            romajiTitle: romajiTitle,
            nativeTitle: nativeTitle,
            alternativeTitles: alternativeTitles,
            synopsis: synopsis,
            englishSynopsis: englishSynopsis,
            fallbackOriginalSynopsis: fallbackOriginalSynopsis,
            hasRussianSynopsis: hasRussianSynopsis,
            availableTranslatedLanguages: availableTranslatedLanguages,
            russianLicensors: russianLicensors,
            coverURL: coverURL,
            bannerURL: bannerURL,
            authors: authors,
            artists: artists,
            genres: genres,
            tags: tags,
            releaseYear: releaseYear,
            status: publicationStatus,
            category: category,
            averageRating: communityRating,
            popularityCount: popularityCount,
            totalChapters: totalChapters,
            totalVolumes: totalVolumes,
            externalLinks: externalLinks,
            updatedAt: lastReadAt ?? dateAdded
        )
    }
}
