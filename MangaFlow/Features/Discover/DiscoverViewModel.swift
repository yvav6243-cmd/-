import Foundation
import Observation

@MainActor
@Observable
final class DiscoverViewModel {
    var filters = SearchFilters()
    var results: [Manga] = []
    var activeProviders: [MetadataSourceKind] = []
    var currentPage: Int = 1
    var hasNextPage: Bool = false
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String? = nil
    var useDetailedListLayout = false

    private let mangaService: CompositeMangaService
    private var searchTask: Task<Void, Never>?
    private var hasPerformedInitialLoad = false

    init(mangaService: CompositeMangaService) {
        self.mangaService = mangaService
    }

    func loadInitialIfNeeded(preferredSource: MetadataSourceKind) async {
        guard !hasPerformedInitialLoad else { return }
        hasPerformedInitialLoad = true
        await executeSearch(resetPage: true, preferredSource: preferredSource)
    }

    func scheduleDebouncedSearch(preferredSource: MetadataSourceKind, onCommittedQuery: ((String) -> Void)? = nil) {
        searchTask?.cancel()
        let capturedQuery = filters.query
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            if capturedQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                onCommittedQuery?(capturedQuery)
            }
            await executeSearch(resetPage: true, preferredSource: preferredSource)
        }
    }

    func applyFiltersImmediately(preferredSource: MetadataSourceKind) {
        searchTask?.cancel()
        Task {
            await executeSearch(resetPage: true, preferredSource: preferredSource)
        }
    }

    func loadMoreIfNeeded(currentItem: Manga, preferredSource: MetadataSourceKind) async {
        guard hasNextPage, !isLoading, !isLoadingMore else { return }
        guard let thresholdIndex = results.index(results.endIndex, offsetBy: -5, limitedBy: results.startIndex),
              let itemIndex = results.firstIndex(where: { $0.id == currentItem.id }),
              itemIndex >= thresholdIndex else {
            return
        }

        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let nextPage = currentPage + 1
            let response = try await mangaService.searchManga(
                filters: filters,
                preferredSource: preferredSource,
                enabledProviders: AppPreferences.shared.enabledProviders,
                page: nextPage,
                perPage: 24
            )
            let existingIds = Set(results.map(\.id))
            let newItems = response.items.filter { !existingIds.contains($0.id) }
            results.append(contentsOf: newItems)
            if !response.activeProviders.isEmpty {
                activeProviders = (activeProviders + response.activeProviders).uniqued()
            }
            currentPage = response.currentPage
            hasNextPage = response.hasNextPage
        } catch {
            // Preserve existing results smoothly on transient pagination error
        }
    }

    func executeSearch(resetPage: Bool, preferredSource: MetadataSourceKind) async {
        if resetPage {
            currentPage = 1
            isLoading = true
            errorMessage = nil
        }

        do {
            let response = try await mangaService.searchManga(
                filters: filters,
                preferredSource: preferredSource,
                enabledProviders: AppPreferences.shared.enabledProviders,
                page: 1,
                perPage: 24
            )
            if !Task.isCancelled {
                results = response.items
                activeProviders = response.activeProviders
                currentPage = response.currentPage
                hasNextPage = response.hasNextPage
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        if !Task.isCancelled {
            isLoading = false
        }
    }
}
