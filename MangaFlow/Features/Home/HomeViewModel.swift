import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    var trendingManga: [Manga] = []
    var popularManhwa: [Manga] = []
    var popularManhua: [Manga] = []
    var recommendedTitles: [Manga] = []
    var recentlyUpdatedTitles: [Manga] = []

    var isLoading = false
    var errorMessage: String? = nil
    private var lastLoadedLanguage: ContentLanguage? = nil

    private let mangaService: CompositeMangaService

    init(mangaService: CompositeMangaService) {
        self.mangaService = mangaService
    }

    func loadIfNeeded(
        preferredSource: MetadataSourceKind,
        language: ContentLanguage,
        favoriteGenres: [String]
    ) async {
        guard lastLoadedLanguage != language || trendingManga.isEmpty else { return }
        await reload(preferredSource: preferredSource, language: language, favoriteGenres: favoriteGenres)
    }

    func reload(
        preferredSource: MetadataSourceKind,
        language: ContentLanguage,
        favoriteGenres: [String]
    ) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        do {
            async let trendingTask = mangaService.fetchDiscoverySection(
                .trendingManga,
                preferredSource: preferredSource,
                language: language,
                page: 1,
                perPage: 12
            )
            async let manhwaTask = mangaService.fetchDiscoverySection(
                .popularManhwa,
                preferredSource: preferredSource,
                language: language,
                page: 1,
                perPage: 12
            )
            async let manhuaTask = mangaService.fetchDiscoverySection(
                .popularManhua,
                preferredSource: preferredSource,
                language: language,
                page: 1,
                perPage: 10
            )
            async let recommendedTask = mangaService.fetchRecommendations(
                preferredGenres: favoriteGenres,
                preferredSource: preferredSource,
                language: language,
                page: 1,
                perPage: 10
            )
            async let recentTask = mangaService.fetchDiscoverySection(
                .recentlyUpdated,
                preferredSource: preferredSource,
                language: language,
                page: 1,
                perPage: 12
            )

            let (trending, manhwa, manhua, recommended, recent) = try await (
                trendingTask,
                manhwaTask,
                manhuaTask,
                recommendedTask,
                recentTask
            )

            self.trendingManga = trending.items
            self.popularManhwa = manhwa.items
            self.popularManhua = manhua.items
            self.recommendedTitles = recommended
            self.recentlyUpdatedTitles = recent.items
            self.lastLoadedLanguage = language
        } catch {
            if trendingManga.isEmpty && popularManhwa.isEmpty {
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        isLoading = false
    }
}
