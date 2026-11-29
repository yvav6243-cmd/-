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
    private var lastLoadedSignature: String? = nil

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
        enabledProviders: Set<MetadataSourceKind>,
        favoriteGenres: [String]
    ) async {
        let sig = "\(language.rawValue)|\(enabledProviders.map(\.rawValue).sorted().joined(separator: ","))"
        guard lastLoadedSignature != sig || (trendingManga.isEmpty && popularManhwa.isEmpty && topRatedTitles.isEmpty) else {
            return
        }
        await reload(
            preferredSource: preferredSource,
            language: language,
            enabledProviders: enabledProviders,
            favoriteGenres: favoriteGenres
        )
    }

    func reload(
        preferredSource: MetadataSourceKind,
        language: ContentLanguage,
        enabledProviders: Set<MetadataSourceKind>,
        favoriteGenres: [String]
    ) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        let enabled = enabledProviders.isEmpty ? Set(MetadataSourceKind.remoteProviders) : enabledProviders

        // Fault-isolate every single Home section independently so one slow or failing endpoint
        // never wipes out the remaining 6 sections of the screen.
        async let topRatedRes = fetchSectionSafe(.topRated, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 12)
        async let trendingRes = fetchSectionSafe(.trendingManga, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 12)
        async let manhwaRes = fetchSectionSafe(.popularManhwa, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 12)
        async let manhuaRes = fetchSectionSafe(.popularManhua, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 10)
        async let completedRes = fetchSectionSafe(.completedClassics, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 12)
        async let recommendedRes = fetchRecommendationsSafe(preferredGenres: favoriteGenres, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 10)
        async let recentRes = fetchSectionSafe(.recentlyUpdated, preferredSource: preferredSource, language: language, enabled: enabled, perPage: 12)

        let (topRated, trending, manhwa, manhua, completed, recommended, recent) = await (
            topRatedRes, trendingRes, manhwaRes, manhuaRes, completedRes, recommendedRes, recentRes
        )

        var anySucceeded = false
        var firstError: Error? = nil

        func absorb(_ result: Result<[Manga], Error>, assign: ([Manga]) -> Void) {
            switch result {
            case .success(let items):
                if !items.isEmpty { anySucceeded = true }
                assign(items)
            case .failure(let err):
                if firstError == nil { firstError = err }
            }
        }

        absorb(topRated) { if !$0.isEmpty { self.topRatedTitles = $0 } }
        absorb(trending) { if !$0.isEmpty { self.trendingManga = $0 } }
        absorb(manhwa) { if !$0.isEmpty { self.popularManhwa = $0 } }
        absorb(manhua) { if !$0.isEmpty { self.popularManhua = $0 } }
        absorb(completed) { if !$0.isEmpty { self.completedClassics = $0 } }
        absorb(recommended) { if !$0.isEmpty { self.recommendedTitles = $0 } }
        absorb(recent) { if !$0.isEmpty { self.recentlyUpdatedTitles = $0 } }

        if anySucceeded {
            self.lastLoadedSignature = "\(language.rawValue)|\(enabled.map(\.rawValue).sorted().joined(separator: ","))"
        } else if let firstError, trendingManga.isEmpty && popularManhwa.isEmpty && topRatedTitles.isEmpty {
            self.errorMessage = (firstError as? LocalizedError)?.errorDescription ?? firstError.localizedDescription
        }

        isLoading = false
    }

    private func fetchSectionSafe(
        _ section: DiscoveryFeedSection,
        preferredSource: MetadataSourceKind,
        language: ContentLanguage,
        enabled: Set<MetadataSourceKind>,
        perPage: Int
    ) async -> Result<[Manga], Error> {
        do {
            let resp = try await mangaService.fetchDiscoverySection(
                section,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: perPage
            )
            return .success(resp.items)
        } catch {
            return .failure(error)
        }
    }

    private func fetchRecommendationsSafe(
        preferredGenres: [String],
        preferredSource: MetadataSourceKind,
        language: ContentLanguage,
        enabled: Set<MetadataSourceKind>,
        perPage: Int
    ) async -> Result<[Manga], Error> {
        do {
            let items = try await mangaService.fetchRecommendations(
                preferredGenres: preferredGenres,
                preferredSource: preferredSource,
                language: language,
                enabledProviders: enabled,
                page: 1,
                perPage: perPage
            )
            return .success(items)
        } catch {
            return .failure(error)
        }
    }
}
