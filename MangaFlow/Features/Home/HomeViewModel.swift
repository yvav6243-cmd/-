import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    var topRatedTitles: [Manga] = []
    var trendingManga: [Manga] = []
    var popularManhwa: [Manga] = []
    var popularManhua: [Manga] = []
    var completedClassics: [Manga] = []
    var recommendedTitles: [Manga] = []
    var recentlyUpdatedTitles: [Manga] = []

    var isLoading = false
    var errorMessage: String? = nil
    private var lastLoadedLanguage: ContentLanguage? = nil

    private let mangaService: CompositeMangaService

    init(mangaService: CompositeMangaService) {
        self.mangaService = mangaService
    }

    var spotlightManga: Manga? {
        topRatedTitles.first(where: { $0.hasRussianTitle && $0.coverURL != nil })
            ?? trendingManga.first(where: { $0.hasRussianTitle && $0.coverURL != nil })
            ?? popularManhwa.first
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

        let enabled = AppPreferences.shared.enabledProviders

        do {
            async let topRatedTask = mangaService.fetchDiscoverySection(
                .topRated,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 12
            )
            async let trendingTask = mangaService.fetchDiscoverySection(
                .trendingManga,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 12
            )
            async let manhwaTask = mangaService.fetchDiscoverySection(
                .popularManhwa,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 12
            )
            async let manhuaTask = mangaService.fetchDiscoverySection(
                .popularManhua,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 10
            )
            async let completedTask = mangaService.fetchDiscoverySection(
                .completedClassics,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 12
            )
            async let recommendedTask = mangaService.fetchRecommendations(
                preferredGenres: favoriteGenres,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 10
            )
            async let recentTask = mangaService.fetchDiscoverySection(
                .recentlyUpdated,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: 12
            )

            let (topRated, trending, manhwa, manhua, completed, recommended, recent) = try await (
                topRatedTask,
                trendingTask,
                manhwaTask,
                manhuaTask,
                completedTask,
                recommendedTask,
                recentTask
            )

            self.topRatedTitles = topRated.items
            self.trendingManga = trending.items
            self.popularManhwa = manhwa.items
            self.popularManhua = manhua.items
            self.completedClassics = completed.items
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
