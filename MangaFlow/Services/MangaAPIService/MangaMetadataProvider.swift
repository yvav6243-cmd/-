import Foundation

enum DiscoveryFeedSection: String, CaseIterable {
    case trendingManga
    case popularManhwa
    case popularManhua
    case topRated
    case recentlyUpdated
    case completedClassics
}

protocol MangaMetadataProvider {
    var sourceKind: MetadataSourceKind { get }

    func fetchDiscoverySection(
        _ section: DiscoveryFeedSection,
        language: ContentLanguage,
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage,
        page: Int,
        perPage: Int
    ) async throws -> [Manga]

    func searchManga(
        filters: SearchFilters,
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga
}
