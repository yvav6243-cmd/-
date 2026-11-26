import Foundation

enum MetadataSourceKind: String, CaseIterable, Codable, Identifiable, Hashable {
    case shikimori = "shikimori"
    case mangaDex = "mangadex"
    case aniList = "anilist"
    case local = "local"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shikimori: return "Shikimori + MangaDex (RU)"
        case .mangaDex: return "MangaDex (RU)"
        case .aniList: return "AniList + Shikimori (RU)"
        case .local: return "Локальная библиотека"
        }
    }

    static var remoteProviders: [MetadataSourceKind] {
        [.shikimori, .mangaDex, .aniList]
    }
}

enum MangaCategory: String, CaseIterable, Codable, Identifiable, Hashable {
    case manga = "MANGA"
    case manhwa = "MANHWA"
    case manhua = "MANHUA"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manga: return "Манга"
        case .manhwa: return "Манхва"
        case .manhua: return "Маньхуа"
        }
    }

    var countryCode: String {
        switch self {
        case .manga: return "JP"
        case .manhwa: return "KR"
        case .manhua: return "CN"
        }
    }

    var shikimoriKind: String {
        switch self {
        case .manga: return "manga"
        case .manhwa: return "manhwa"
        case .manhua: return "manhua"
        }
    }

    var recommendedReadingMode: ReadingMode {
        switch self {
        case .manga:
            return .horizontalPaged
        case .manhwa, .manhua:
            return .verticalScroll
        }
    }

    var recommendedDirection: ReadingDirection {
        switch self {
        case .manga:
            return .rightToLeft
        case .manhwa, .manhua:
            return .leftToRight
        }
    }

    static func fromCountryCode(_ code: String?) -> MangaCategory {
        switch code?.uppercased() {
        case "KR": return .manhwa
        case "CN", "TW", "HK": return .manhua
        default: return .manga
        }
    }

    static func fromShikimoriKind(_ kind: String?) -> MangaCategory {
        switch kind?.lowercased() {
        case "manhwa": return .manhwa
        case "manhua": return .manhua
        default: return .manga
        }
    }
}

enum PublicationStatus: String, CaseIterable, Codable, Identifiable, Hashable {
    case releasing = "RELEASING"
    case finished = "FINISHED"
    case hiatus = "HIATUS"
    case cancelled = "CANCELLED"
    case notYetReleased = "NOT_YET_RELEASED"
    case unknown = "UNKNOWN"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .releasing: return "Онгоинг"
        case .finished: return "Завершён"
        case .hiatus: return "На паузе"
        case .cancelled: return "Прекращён"
        case .notYetReleased: return "Анонс"
        case .unknown: return "Неизвестно"
        }
    }
}

enum LibraryReadingStatus: String, CaseIterable, Codable, Identifiable, Hashable {
    case reading = "READING"
    case planToRead = "PLAN_TO_READ"
    case completed = "COMPLETED"
    case onHold = "ON_HOLD"
    case dropped = "DROPPED"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .reading: return "Читаю"
        case .planToRead: return "В планах"
        case .completed: return "Прочитано"
        case .onHold: return "Отложено"
        case .dropped: return "Брошено"
        }
    }

    var icon: String {
        switch self {
        case .reading: return "book.fill"
        case .planToRead: return "bookmark.fill"
        case .completed: return "checkmark.seal.fill"
        case .onHold: return "pause.circle.fill"
        case .dropped: return "xmark.circle.fill"
        }
    }
}

enum ReadingMode: String, CaseIterable, Codable, Identifiable, Hashable {
    case verticalScroll = "verticalScroll"
    case horizontalPaged = "horizontalPaged"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .verticalScroll: return "Вертикально"
        case .horizontalPaged: return "Постранично"
        }
    }

    var icon: String {
        switch self {
        case .verticalScroll: return "arrow.up.and.down.text.horizontal"
        case .horizontalPaged: return "book.pages"
        }
    }
}

enum ReadingDirection: String, CaseIterable, Codable, Identifiable, Hashable {
    case rightToLeft = "rightToLeft"
    case leftToRight = "leftToRight"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightToLeft: return "Справа налево"
        case .leftToRight: return "Слева направо"
        }
    }

    var shortLabel: String {
        switch self {
        case .rightToLeft: return "П→Л"
        case .leftToRight: return "Л→П"
        }
    }

    var icon: String {
        switch self {
        case .rightToLeft: return "arrow.left.to.line"
        case .leftToRight: return "arrow.right.to.line"
        }
    }
}

enum ReaderFitMode: String, CaseIterable, Codable, Identifiable, Hashable {
    case fitWidth = "fitWidth"
    case fitScreen = "fitScreen"
    case fitHeight = "fitHeight"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fitWidth: return "По ширине"
        case .fitScreen: return "Весь экран"
        case .fitHeight: return "По высоте"
        }
    }
}

struct ExternalMangaLink: Codable, Hashable, Identifiable {
    var id: String { url }
    let siteName: String
    let url: String
    let language: String?
}

struct Manga: Identifiable, Codable, Hashable {
    let id: String
    let source: MetadataSourceKind
    let shikimoriId: Int?
    let anilistId: Int?
    let mangaDexId: String?
    let title: String                 // Primary displayed title (Russian whenever available)
    let russianTitle: String?         // Explicit verified Russian translation of the title
    let originalTitle: String?        // English or Romaji title
    let romajiTitle: String?
    let nativeTitle: String?
    let alternativeTitles: [String]
    let synopsis: String              // Russian synopsis when available
    let fallbackOriginalSynopsis: String? // Original/English synopsis kept separate, never passed off as Russian
    let hasRussianSynopsis: Bool
    let availableTranslatedLanguages: [String]
    let russianLicensors: [String]
    let coverURL: URL?
    let bannerURL: URL?
    let authors: [String]
    let artists: [String]
    let genres: [String]              // Localized to Russian
    let tags: [String]                // Localized to Russian
    let releaseYear: Int?
    let status: PublicationStatus
    let category: MangaCategory
    let averageRating: Double?        // 0.0 ... 10.0
    let popularityCount: Int?
    let totalChapters: Int?
    let totalVolumes: Int?
    let externalLinks: [ExternalMangaLink]
    let updatedAt: Date?

    init(
        id: String,
        source: MetadataSourceKind,
        shikimoriId: Int? = nil,
        anilistId: Int? = nil,
        mangaDexId: String? = nil,
        title: String,
        russianTitle: String? = nil,
        originalTitle: String? = nil,
        romajiTitle: String? = nil,
        nativeTitle: String? = nil,
        alternativeTitles: [String] = [],
        synopsis: String = "",
        fallbackOriginalSynopsis: String? = nil,
        hasRussianSynopsis: Bool? = nil,
        availableTranslatedLanguages: [String] = [],
        russianLicensors: [String] = [],
        coverURL: URL? = nil,
        bannerURL: URL? = nil,
        authors: [String] = [],
        artists: [String] = [],
        genres: [String] = [],
        tags: [String] = [],
        releaseYear: Int? = nil,
        status: PublicationStatus = .unknown,
        category: MangaCategory = .manga,
        averageRating: Double? = nil,
        popularityCount: Int? = nil,
        totalChapters: Int? = nil,
        totalVolumes: Int? = nil,
        externalLinks: [ExternalMangaLink] = [],
        updatedAt: Date? = nil
    ) {
        let verifiedRuTitle: String? = {
            if let russianTitle, !russianTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return russianTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if RussianCatalogLocalization.containsCyrillic(title) {
                return title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let altRu = alternativeTitles.first(where: { RussianCatalogLocalization.containsCyrillic($0) }) {
                return altRu.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }()

        self.id = id
        self.source = source
        self.shikimoriId = shikimoriId
        self.anilistId = anilistId
        self.mangaDexId = mangaDexId
        self.russianTitle = verifiedRuTitle
        self.title = verifiedRuTitle ?? title
        self.originalTitle = originalTitle ?? romajiTitle ?? (verifiedRuTitle != nil && verifiedRuTitle != title ? title : nil)
        self.romajiTitle = romajiTitle
        self.nativeTitle = nativeTitle
        self.alternativeTitles = alternativeTitles
        self.synopsis = synopsis
        self.fallbackOriginalSynopsis = fallbackOriginalSynopsis
        self.hasRussianSynopsis = hasRussianSynopsis ?? (!synopsis.isEmpty && RussianCatalogLocalization.containsCyrillic(synopsis))
        self.availableTranslatedLanguages = availableTranslatedLanguages
        self.russianLicensors = russianLicensors
        self.coverURL = coverURL
        self.bannerURL = bannerURL
        self.authors = authors
        self.artists = artists
        self.genres = genres.map(RussianCatalogLocalization.localizeGenreOrTag)
        self.tags = tags.map(RussianCatalogLocalization.localizeGenreOrTag)
        self.releaseYear = releaseYear
        self.status = status
        self.category = category
        self.averageRating = averageRating
        self.popularityCount = popularityCount
        self.totalChapters = totalChapters
        self.totalVolumes = totalVolumes
        self.externalLinks = externalLinks
        self.updatedAt = updatedAt
    }

    var hasRussianTitle: Bool {
        russianTitle != nil
    }

    var hasVerifiedRussianChapters: Bool {
        availableTranslatedLanguages.contains(where: { $0.lowercased() == "ru" }) || source == .local
    }

    var formattedRating: String? {
        guard let averageRating, averageRating > 0 else { return nil }
        return String(format: "%.1f", averageRating)
    }

    var creatorLine: String {
        let combined = (authors + artists).uniqued()
        if combined.isEmpty {
            return "Автор не указан"
        }
        return combined.prefix(2).joined(separator: " • ")
    }

    var subtitleTitles: [String] {
        var list: [String] = []
        let candidates = [originalTitle, romajiTitle, nativeTitle].compactMap { $0 } + alternativeTitles
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.caseInsensitiveCompare(title) != .orderedSame && !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                list.append(trimmed)
            }
        }
        return Array(list.prefix(6))
    }

    var allSearchableTitles: [String] {
        var all: [String] = [title]
        if let russianTitle { all.append(russianTitle) }
        if let originalTitle { all.append(originalTitle) }
        if let romajiTitle { all.append(romajiTitle) }
        if let nativeTitle { all.append(nativeTitle) }
        all.append(contentsOf: alternativeTitles)
        return all
    }
}
