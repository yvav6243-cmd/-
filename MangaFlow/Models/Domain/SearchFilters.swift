import Foundation

enum DiscoverSortOption: String, CaseIterable, Codable, Identifiable {
    case popularity = "POPULARITY_DESC"
    case trending = "TRENDING_DESC"
    case rating = "SCORE_DESC"
    case latestUpdates = "UPDATED_AT_DESC"
    case newestRelease = "START_DATE_DESC"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .popularity: return "По популярности"
        case .trending: return "В тренде"
        case .rating: return "По рейтингу"
        case .latestUpdates: return "Новые главы"
        case .newestRelease: return "По дате выхода"
        }
    }

    var icon: String {
        switch self {
        case .popularity: return "flame.fill"
        case .trending: return "chart.line.uptrend.xyaxis"
        case .rating: return "star.fill"
        case .latestUpdates: return "clock.arrow.circlepath"
        case .newestRelease: return "sparkles"
        }
    }
}

enum TranslationAvailabilityFilter: String, CaseIterable, Codable, Identifiable {
    case withTranslatedChapters = "withChapters"
    case allCatalog = "allCatalog"
    case russianLicensed = "russianLicensed"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .withTranslatedChapters: return "С главами на выбранном языке"
        case .allCatalog: return "Весь мульти-каталог"
        case .russianLicensed: return "С официальным изданием в РФ"
        }
    }

    var shortLabel: String {
        switch self {
        case .withTranslatedChapters: return "С главами"
        case .allCatalog: return "Все источники"
        case .russianLicensed: return "Лицензия РФ"
        }
    }
}

struct SearchFilters: Equatable, Codable {
    var query: String = ""
    var language: ContentLanguage = .russian
    var availabilityFilter: TranslationAvailabilityFilter = .withTranslatedChapters
    var selectedGenres: Set<String> = []
    var category: MangaCategory? = nil
    var status: PublicationStatus? = nil
    var readingStatusFilter: LibraryReadingStatus? = nil
    var releaseYear: Int? = nil
    var minimumRating: Double? = nil // 0 ... 10
    var sortBy: DiscoverSortOption = .popularity

    var requireTranslatedChapters: Bool {
        get { availabilityFilter == .withTranslatedChapters }
        set { availabilityFilter = newValue ? .withTranslatedChapters : .allCatalog }
    }

    var hasActiveFilters: Bool {
        !selectedGenres.isEmpty
            || category != nil
            || status != nil
            || readingStatusFilter != nil
            || releaseYear != nil
            || (minimumRating != nil && (minimumRating ?? 0) > 0)
            || language != .russian
            || availabilityFilter != .withTranslatedChapters
            || sortBy != .popularity
    }

    var activeFilterCount: Int {
        var count = 0
        if !selectedGenres.isEmpty { count += selectedGenres.count }
        if category != nil { count += 1 }
        if status != nil { count += 1 }
        if readingStatusFilter != nil { count += 1 }
        if releaseYear != nil { count += 1 }
        if let minimumRating, minimumRating > 0 { count += 1 }
        if language != .russian { count += 1 }
        if availabilityFilter != .withTranslatedChapters { count += 1 }
        return count
    }

    mutating func reset() {
        language = .russian
        availabilityFilter = .withTranslatedChapters
        selectedGenres.removeAll()
        category = nil
        status = nil
        readingStatusFilter = nil
        releaseYear = nil
        minimumRating = nil
        sortBy = .popularity
    }

    static let availableGenres: [String] = [
        "Экшен", "Приключения", "Комедия", "Драма", "Фэнтези",
        "Ужасы", "Детектив", "Психология", "Романтика", "Фантастика",
        "Повседневность", "Спорт", "Сверхъестественное", "Триллер",
        "Исекай", "Боевые искусства", "История", "Школа"
    ]
}

struct PaginatedMangaResponse {
    let items: [Manga]
    let currentPage: Int
    let hasNextPage: Bool
    let activeProviders: [MetadataSourceKind]

    init(
        items: [Manga],
        currentPage: Int,
        hasNextPage: Bool,
        activeProviders: [MetadataSourceKind] = []
    ) {
        self.items = items
        self.currentPage = currentPage
        self.hasNextPage = hasNextPage
        self.activeProviders = activeProviders
    }
}
