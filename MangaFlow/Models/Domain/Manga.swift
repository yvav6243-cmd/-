import Foundation

enum RussianTranslationStatus: Codable, Hashable {
    case fullTranslation(availableChapters: Int)
    case ongoingTranslation(availableChapters: Int, totalChapters: Int?)
    case partialTranslation(availableChapters: Int, totalChapters: Int?)
    case externalOfficialOnly(availableChapters: Int)
    case licensedNoOpenFeed(licensors: [String])
    case unavailable(otherLanguages: [String])
    case unchecked

    var badgeText: String {
        switch self {
        case .fullTranslation(let count):
            return count > 0 ? "Перевод завершён • \(count) гл." : "Перевод завершён"
        case .ongoingTranslation(let count, let total):
            if let total, total > 0, count > 0 {
                return "Перевод идёт • \(count)/\(total) гл."
            }
            return count > 0 ? "Перевод идёт • \(count) гл." : "Перевод идёт"
        case .partialTranslation(let count, let total):
            if let total, total > 0, count > 0 {
                return "Частичный RU • \(count)/\(total) гл."
            }
            return count > 0 ? "RU • \(count) гл." : "Есть главы RU"
        case .externalOfficialOnly(let count):
            return count > 0 ? "Офиц. ресурс • \(count) гл." : "Офиц. ссылка RU"
        case .licensedNoOpenFeed:
            return "Лицензия РФ"
        case .unavailable:
            return "Перевод RU не найден"
        case .unchecked:
            return "Каталог"
        }
    }

    var compactBadgeText: String? {
        switch self {
        case .fullTranslation:
            return "RU ✓"
        case .ongoingTranslation(let count, _):
            return count > 0 ? "RU \(count)" : "RU"
        case .partialTranslation(let count, _):
            return count > 0 ? "RU \(count)" : "RU"
        case .externalOfficialOnly:
            return "RU ↗"
        case .licensedNoOpenFeed:
            return "Лицензия"
        case .unavailable:
            return "Нет RU"
        case .unchecked:
            return nil
        }
    }

    var detailedTitle: String {
        switch self {
        case .fullTranslation:
            return "Перевод на русский завершён"
        case .ongoingTranslation:
            return "Перевод на русский продолжается"
        case .partialTranslation:
            return "Частичный перевод на русский"
        case .externalOfficialOnly:
            return "Официальный внешний источник (RU)"
        case .licensedNoOpenFeed:
            return "Официально лицензировано в РФ"
        case .unavailable:
            return "Перевод на русский не найден"
        case .unchecked:
            return "Статус перевода проверяется"
        }
    }

    var isReadableInApp: Bool {
        switch self {
        case .fullTranslation, .ongoingTranslation, .partialTranslation:
            return true
        default:
            return false
        }
    }
}

struct ChapterFeedMetadata: Equatable {
    let providerName: String
    let providerReportedReleaseCount: Int
    let fetchedReleaseCount: Int
    let pagesFetched: Int
    let failedPageCount: Int
    let isTruncatedByProviderLimit: Bool
    let unavailableRemovedCount: Int
    let fetchedAt: Date

    static let empty = ChapterFeedMetadata(
        providerName: "MangaDex",
        providerReportedReleaseCount: 0,
        fetchedReleaseCount: 0,
        pagesFetched: 0,
        failedPageCount: 0,
        isTruncatedByProviderLimit: false,
        unavailableRemovedCount: 0,
        fetchedAt: Date()
    )
}

struct ChapterFeedLoadResult {
    let availability: ChapterFeedAvailability
    let resolvedMangaDexId: String?
    let metadata: ChapterFeedMetadata
    let multiSourceReport: MultiSourceAvailabilityReport

    init(
        availability: ChapterFeedAvailability,
        resolvedMangaDexId: String?,
        metadata: ChapterFeedMetadata,
        multiSourceReport: MultiSourceAvailabilityReport = .empty
    ) {
        self.availability = availability
        self.resolvedMangaDexId = resolvedMangaDexId
        self.metadata = metadata
        self.multiSourceReport = multiSourceReport
    }
}

struct ChapterFeedSummary: Equatable {
    let language: ContentLanguage
    let totalUniqueChapters: Int
    let readableUniqueChapters: Int
    let externalOnlyUniqueChapters: Int
    let providerReportedReleaseCount: Int
    let providerReportedTotalChapters: Int?
    let missingRegularChapterCount: Int
    let decimalAndSpecialCount: Int
    let latestChapterNumberText: String?
    let latestChapterSource: ChapterContentSource?
    let latestChapterTeam: String?
    let latestChapterPublishedAt: Date?
    let translationGroups: [String]
    let contentSources: [ChapterContentSource]
    let pagesFetched: Int
    let failedPageCount: Int
    let isTruncatedByProviderLimit: Bool
    let isPartialCatalog: Bool
    let lastRefreshedAt: Date
    let translationStatus: RussianTranslationStatus

    init(
        language: ContentLanguage,
        totalUniqueChapters: Int,
        readableUniqueChapters: Int,
        externalOnlyUniqueChapters: Int = 0,
        providerReportedReleaseCount: Int = 0,
        providerReportedTotalChapters: Int? = nil,
        missingRegularChapterCount: Int = 0,
        decimalAndSpecialCount: Int = 0,
        latestChapterNumberText: String?,
        latestChapterSource: ChapterContentSource? = nil,
        latestChapterTeam: String? = nil,
        latestChapterPublishedAt: Date? = nil,
        translationGroups: [String],
        contentSources: [ChapterContentSource] = [],
        pagesFetched: Int = 0,
        failedPageCount: Int = 0,
        isTruncatedByProviderLimit: Bool = false,
        isPartialCatalog: Bool = false,
        lastRefreshedAt: Date = Date(),
        translationStatus: RussianTranslationStatus
    ) {
        self.language = language
        self.totalUniqueChapters = totalUniqueChapters
        self.readableUniqueChapters = readableUniqueChapters
        self.externalOnlyUniqueChapters = externalOnlyUniqueChapters
        self.providerReportedReleaseCount = providerReportedReleaseCount
        self.providerReportedTotalChapters = providerReportedTotalChapters
        self.missingRegularChapterCount = missingRegularChapterCount
        self.decimalAndSpecialCount = decimalAndSpecialCount
        self.latestChapterNumberText = latestChapterNumberText
        self.latestChapterSource = latestChapterSource
        self.latestChapterTeam = latestChapterTeam
        self.latestChapterPublishedAt = latestChapterPublishedAt
        self.translationGroups = translationGroups
        self.contentSources = contentSources
        self.pagesFetched = pagesFetched
        self.failedPageCount = failedPageCount
        self.isTruncatedByProviderLimit = isTruncatedByProviderLimit
        self.isPartialCatalog = isPartialCatalog
        self.lastRefreshedAt = lastRefreshedAt
        self.translationStatus = translationStatus
    }
}

enum MetadataSourceKind: String, CaseIterable, Codable, Identifiable, Hashable {
    case shikimori = "shikimori"
    case mangaDex = "mangadex"
    case aniList = "anilist"
    case jikan = "jikan"
    case kitsu = "kitsu"
    case mangaUpdates = "mangaupdates"
    case local = "local"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shikimori: return "Shikimori (RU метаданные)"
        case .mangaDex: return "MangaDex (главы + RU/EN)"
        case .aniList: return "AniList (каталог + оф. ссылки)"
        case .jikan: return "MyAnimeList / Jikan"
        case .kitsu: return "Kitsu (каталог + список глав)"
        case .mangaUpdates: return "MangaUpdates (релизы + издатели)"
        case .local: return "Локальная библиотека"
        }
    }

    var shortBadgeName: String {
        switch self {
        case .shikimori: return "Shikimori"
        case .mangaDex: return "MangaDex"
        case .aniList: return "AniList"
        case .jikan: return "MAL"
        case .kitsu: return "Kitsu"
        case .mangaUpdates: return "MangaUpdates"
        case .local: return "Локально"
        }
    }

    var capabilitiesDescription: String {
        switch self {
        case .shikimori: return "Русские названия, описания, жанры, авторы и лицензиары РФ"
        case .mangaDex: return "Открытые главы в читалке, команды перевода и официальные внешние главы"
        case .aniList: return "Глобальный каталог, баннеры и ссылки на WEBTOON, Tapas, MANGA Plus"
        case .jikan: return "Рейтинги MyAnimeList, количество глав и перекрёстная сверка ID"
        case .kitsu: return "Каталог манги/манхвы, постеры и постраничный список глав"
        case .mangaUpdates: return "Трекер релизов всех команд перевода и официальные платформы (Tapas, Comikey, INKR, K MANGA)"
        case .local: return "Ваши импортированные офлайн-главы на устройстве"
        }
    }

    static var remoteProviders: [MetadataSourceKind] {
        [.shikimori, .mangaDex, .aniList, .jikan, .kitsu, .mangaUpdates]
    }
}

struct AuthorizedPlatformLink: Identifiable, Hashable, Codable {
    var id: String { "\(platformName)::\(url)" }
    let platformName: String
    let url: String
    let languageBadge: String
    let sourceKind: ChapterContentSource
    let requiresOfficialAppOrAuth: Bool
}

enum ProviderAvailabilityState: Equatable {
    case readableInApp(uniqueChapters: Int, releaseCount: Int, language: String)
    case externalOfficialChapters(chapterCount: Int, platform: String)
    case metadataCatalogOnly(chapterCount: Int?, latestChapter: String?, groups: [String])
    case unavailableInRequestedLanguage(otherLanguages: [String], removedCount: Int)
    case officialPlatformOnly(platforms: [String])
    case disabledByUser
    case error(message: String)
}

struct ProviderAvailabilityReport: Identifiable, Equatable {
    var id: String { providerId }
    let providerId: String
    let providerName: String
    let state: ProviderAvailabilityState
    let requiresAuthentication: Bool
}

struct MultiSourceAvailabilityReport: Equatable {
    let checkedAt: Date
    let providerReports: [ProviderAvailabilityReport]
    let otherAvailableLanguages: [String]
    let otherLanguageChapterCounts: [String: Int]
    let authorizedPlatforms: [AuthorizedPlatformLink]
    let discoveredTotalChapters: Int?
    let discoveredLatestChapter: String?
    let discoveredGroups: [String]
    let officialExternalEpisodes: [Chapter]
    let officialExternalLanguageCode: String?

    init(
        checkedAt: Date,
        providerReports: [ProviderAvailabilityReport],
        otherAvailableLanguages: [String],
        otherLanguageChapterCounts: [String: Int] = [:],
        authorizedPlatforms: [AuthorizedPlatformLink],
        discoveredTotalChapters: Int?,
        discoveredLatestChapter: String?,
        discoveredGroups: [String],
        officialExternalEpisodes: [Chapter] = [],
        officialExternalLanguageCode: String? = nil
    ) {
        self.checkedAt = checkedAt
        self.providerReports = providerReports
        self.otherAvailableLanguages = otherAvailableLanguages
        self.otherLanguageChapterCounts = otherLanguageChapterCounts
        self.authorizedPlatforms = authorizedPlatforms
        self.discoveredTotalChapters = discoveredTotalChapters
        self.discoveredLatestChapter = discoveredLatestChapter
        self.discoveredGroups = discoveredGroups
        self.officialExternalEpisodes = officialExternalEpisodes
        self.officialExternalLanguageCode = officialExternalLanguageCode
    }

    static let empty = MultiSourceAvailabilityReport(
        checkedAt: Date(),
        providerReports: [],
        otherAvailableLanguages: [],
        otherLanguageChapterCounts: [:],
        authorizedPlatforms: [],
        discoveredTotalChapters: nil,
        discoveredLatestChapter: nil,
        discoveredGroups: [],
        officialExternalEpisodes: [],
        officialExternalLanguageCode: nil
    )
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

    var jikanType: String {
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
    let contributingSources: [MetadataSourceKind]
    let shikimoriId: Int?
    let malId: Int?
    let anilistId: Int?
    let mangaDexId: String?
    let kitsuId: String?
    let mangaUpdatesId: Int?
    let title: String                      // Primary displayed title: strict 1. Russian -> 2. English -> 3. Original
    let displayTitleLanguage: DisplayTitleLanguage
    let russianTitle: String?              // Verified Russian title
    let englishTitle: String?              // Verified English title (never CJK/Hangul/Pinyin/Romaji)
    let originalTitle: String?             // Original/Romaji title
    let romajiTitle: String?
    let nativeTitle: String?
    let alternativeTitles: [String]        // All raw searchable aliases across scripts
    let synopsis: String                   // Russian synopsis when available
    let englishSynopsis: String?           // Verified English synopsis when available
    let fallbackOriginalSynopsis: String?  // English or original fallback synopsis (kept separate from Russian)
    let hasRussianSynopsis: Bool
    let availableTranslatedLanguages: [String]
    let verifiedRussianChapterCount: Int?
    let russianLicensors: [String]
    let coverURL: URL?
    let bannerURL: URL?
    let authors: [String]
    let artists: [String]
    let genres: [String]                   // Localized to Russian
    let tags: [String]                     // Localized to Russian
    let releaseYear: Int?
    let status: PublicationStatus
    let category: MangaCategory
    let averageRating: Double?             // 0.0 ... 10.0
    let popularityCount: Int?
    let totalChapters: Int?
    let totalVolumes: Int?
    let externalLinks: [ExternalMangaLink]
    let updatedAt: Date?

    init(
        id: String,
        source: MetadataSourceKind,
        contributingSources: [MetadataSourceKind]? = nil,
        shikimoriId: Int? = nil,
        malId: Int? = nil,
        anilistId: Int? = nil,
        mangaDexId: String? = nil,
        kitsuId: String? = nil,
        mangaUpdatesId: Int? = nil,
        title: String,
        russianTitle: String? = nil,
        englishTitle: String? = nil,
        originalTitle: String? = nil,
        romajiTitle: String? = nil,
        nativeTitle: String? = nil,
        alternativeTitles: [String] = [],
        synopsis: String = "",
        englishSynopsis: String? = nil,
        fallbackOriginalSynopsis: String? = nil,
        hasRussianSynopsis: Bool? = nil,
        availableTranslatedLanguages: [String] = [],
        verifiedRussianChapterCount: Int? = nil,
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
        let inferredRuCandidates: [String?] = [
            russianTitle,
            TitleLocalizationEngine.isVerifiedRussianText(title) ? title : nil
        ]

        let cleanRomajiNorm = romajiTitle.map(RussianCatalogLocalization.normalizeForMatching)
        let titleMatchesRomaji = cleanRomajiNorm != nil
            && RussianCatalogLocalization.normalizeForMatching(title) == cleanRomajiNorm
        let origMatchesRomaji = cleanRomajiNorm != nil
            && originalTitle.map(RussianCatalogLocalization.normalizeForMatching) == cleanRomajiNorm

        let inferredEnCandidates: [String?] = [
            englishTitle,
            (!titleMatchesRomaji && TitleLocalizationEngine.isVerifiedEnglishTitle(title, romajiReference: romajiTitle)) ? title : nil,
            (!origMatchesRomaji && TitleLocalizationEngine.isVerifiedEnglishTitle(originalTitle, romajiReference: romajiTitle)) ? originalTitle : nil
        ]

        let resolved = TitleLocalizationEngine.resolveTitle(
            russianCandidates: inferredRuCandidates,
            englishCandidates: inferredEnCandidates,
            romajiTitle: romajiTitle,
            originalFallback: originalTitle ?? title,
            nativeTitle: nativeTitle
        )

        self.id = id
        self.source = source
        self.contributingSources = (contributingSources ?? [source]).uniqued()
        self.shikimoriId = shikimoriId
        self.malId = malId ?? shikimoriId
        self.anilistId = anilistId
        self.mangaDexId = mangaDexId
        self.kitsuId = kitsuId
        self.mangaUpdatesId = mangaUpdatesId
        self.title = resolved.displayTitle
        self.displayTitleLanguage = resolved.displayLanguage
        self.russianTitle = resolved.russianTitle
        self.englishTitle = resolved.englishTitle
        self.originalTitle = resolved.originalTitle
        self.romajiTitle = resolved.romajiTitle
        self.nativeTitle = resolved.nativeTitle
        self.alternativeTitles = alternativeTitles

        let cleanRuSyn = synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        let verifiedRuSyn = hasRussianSynopsis ?? (!cleanRuSyn.isEmpty && TitleLocalizationEngine.isVerifiedRussianText(cleanRuSyn))
        self.synopsis = verifiedRuSyn ? cleanRuSyn : ""
        self.hasRussianSynopsis = verifiedRuSyn

        let resolvedEnSyn: String? = {
            if let explicit = englishSynopsis?.trimmingCharacters(in: .whitespacesAndNewlines),
               !explicit.isEmpty,
               !TitleLocalizationEngine.containsEastAsianOrNonLatinForeignScript(explicit),
               !RussianCatalogLocalization.containsCyrillic(explicit) {
                return explicit
            }
            if let fallback = fallbackOriginalSynopsis?.trimmingCharacters(in: .whitespacesAndNewlines),
               !fallback.isEmpty,
               !TitleLocalizationEngine.containsEastAsianOrNonLatinForeignScript(fallback),
               !RussianCatalogLocalization.containsCyrillic(fallback) {
                return fallback
            }
            return nil
        }()
        self.englishSynopsis = resolvedEnSyn
        self.fallbackOriginalSynopsis = fallbackOriginalSynopsis ?? resolvedEnSyn

        self.availableTranslatedLanguages = availableTranslatedLanguages
        self.verifiedRussianChapterCount = verifiedRussianChapterCount
        self.russianLicensors = russianLicensors
        self.coverURL = coverURL
        self.bannerURL = bannerURL
        self.authors = authors
        self.artists = artists
        self.genres = genres.map(RussianCatalogLocalization.localizeGenreOrTag).uniqued()
        self.tags = tags.map(RussianCatalogLocalization.localizeGenreOrTag).uniqued()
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

    var hasEnglishTitle: Bool {
        englishTitle != nil
    }

    var hasEnglishSynopsis: Bool {
        guard let englishSynopsis else { return false }
        return !englishSynopsis.isEmpty
    }

    var isOriginalOnlyTitle: Bool {
        displayTitleLanguage == .original
    }

    /// Clean secondary title shown underneath the primary title (never duplicating transliterations):
    /// - If primary is Russian -> shows verified English title first, else Original title.
    /// - If primary is English -> shows Original title if meaningfully distinct.
    /// - If primary is Original -> shows Native script if distinct.
    var secondaryDisplayTitle: String? {
        let primaryKey = TitleLocalizationEngine.canonicalTransliterationKey(title)
        let candidates: [String?]
        switch displayTitleLanguage {
        case .russian:
            candidates = [englishTitle, romajiTitle, originalTitle]
        case .english:
            candidates = [romajiTitle, originalTitle, nativeTitle]
        case .original:
            candidates = [nativeTitle]
        }
        for candidate in candidates.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }) where !candidate.isEmpty {
            if candidate.caseInsensitiveCompare(title) == .orderedSame { continue }
            let candKey = TitleLocalizationEngine.canonicalTransliterationKey(candidate)
            if !TitleLocalizationEngine.containsCJKOrHangul(candidate) && !candKey.isEmpty && candKey == primaryKey {
                continue
            }
            return candidate
        }
        return nil
    }

    var hasVerifiedRussianChapters: Bool {
        availableTranslatedLanguages.contains(where: { $0.lowercased() == "ru" })
            || (verifiedRussianChapterCount ?? 0) > 0
            || source == .local
    }

    var russianTranslationStatus: RussianTranslationStatus {
        if hasVerifiedRussianChapters {
            let count = verifiedRussianChapterCount ?? 0
            if status == .finished, let total = totalChapters, total > 0, count >= total {
                return .fullTranslation(availableChapters: count)
            }
            return .partialTranslation(availableChapters: count, totalChapters: totalChapters)
        }
        if !russianLicensors.isEmpty && mangaDexId != nil && !availableTranslatedLanguages.isEmpty {
            return .licensedNoOpenFeed(licensors: russianLicensors)
        }
        if !availableTranslatedLanguages.isEmpty {
            return .unavailable(otherLanguages: availableTranslatedLanguages)
        }
        if !russianLicensors.isEmpty {
            return .licensedNoOpenFeed(licensors: russianLicensors)
        }
        return .unchecked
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
        let ruAlts = ([russianTitle].compactMap { $0 } + alternativeTitles.filter { TitleLocalizationEngine.isVerifiedRussianText($0) })
        let enAlts = ([englishTitle].compactMap { $0 } + alternativeTitles.filter { TitleLocalizationEngine.isVerifiedEnglishTitle($0, romajiReference: romajiTitle) })
        let origAlts = [romajiTitle, originalTitle, nativeTitle].compactMap { $0 }

        return TitleLocalizationEngine.deduplicateDisplayTitles(
            primaryTitle: title,
            russianTitles: ruAlts,
            englishTitles: enAlts,
            originalTitles: origAlts,
            maxCount: 6
        )
    }

    var allSearchableTitles: [String] {
        var all: [String] = [title]
        if let russianTitle { all.append(russianTitle) }
        if let englishTitle { all.append(englishTitle) }
        if let originalTitle { all.append(originalTitle) }
        if let romajiTitle { all.append(romajiTitle) }
        if let nativeTitle { all.append(nativeTitle) }
        all.append(contentsOf: alternativeTitles)
        return all.uniqued()
    }
}
