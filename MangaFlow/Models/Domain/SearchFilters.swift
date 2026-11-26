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

struct SearchFilters: Equatable, Codable {
    var query: String = ""
    var language: ContentLanguage = .russian
    var requireTranslatedChapters: Bool = true
    var selectedGenres: Set<String> = []
    var category: MangaCategory? = nil
    var status: PublicationStatus? = nil
    var releaseYear: Int? = nil
    var minimumRating: Double? = nil // 0 ... 10
    var sortBy: DiscoverSortOption = .popularity

    var hasActiveFilters: Bool {
        !selectedGenres.isEmpty
            || category != nil
            || status != nil
            || releaseYear != nil
            || (minimumRating != nil && (minimumRating ?? 0) > 0)
            || language != .russian
            || !requireTranslatedChapters
            || sortBy != .popularity
    }

    var activeFilterCount: Int {
        var count = 0
        if !selectedGenres.isEmpty { count += selectedGenres.count }
        if category != nil { count += 1 }
        if status != nil { count += 1 }
        if releaseYear != nil { count += 1 }
        if let minimumRating, minimumRating > 0 { count += 1 }
        if language != .russian { count += 1 }
        return count
    }

    mutating func reset() {
        language = .russian
        requireTranslatedChapters = true
        selectedGenres.removeAll()
        category = nil
        status = nil
        releaseYear = nil
        minimumRating = nil
        sortBy = .popularity
    }

    static let availableGenres: [String] = [
        "Экшен", "Приключения", "Комедия", "Драма", "Фэнтези",
        "Ужасы", "Детектив", "Психология", "Романтика", "Фантастика",
        "Повседневность", "Спорт", "Сверхъестественное", "Триллер"
    ]
}

struct PaginatedMangaResponse {
    let items: [Manga]
    let currentPage: Int
    let hasNextPage: Bool
}
