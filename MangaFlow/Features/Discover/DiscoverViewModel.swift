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
    private var loadMoreTask: Task<Void, Never>?
    private var searchGeneration: Int = 0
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
        loadMoreTask?.cancel()
        let capturedQuery = filters.query
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            if capturedQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                onCommittedQuery?(capturedQuery)
            }
            await executeSearch(resetPage: true, preferredSource: preferredSource)
        }
    }

    func applyFiltersImmediately(preferredSource: MetadataSourceKind) {
        searchTask?.cancel()
        loadMoreTask?.cancel()
        searchTask = Task {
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

        let capturedGeneration = searchGeneration
        let capturedFilters = filters
        let nextPage = currentPage + 1
        isLoadingMore = true

        loadMoreTask?.cancel()
        let task = Task { @MainActor in
            defer {
                if self.searchGeneration == capturedGeneration {
                    self.isLoadingMore = false
                }
            }
            do {
                let response = try await mangaService.searchManga(
                    filters: capturedFilters,
                    preferredSource: preferredSource,
                    enabledProviders: AppPreferences.shared.enabledProviders,
                    page: nextPage,
                    perPage: 24
                )
                guard !Task.isCancelled, self.searchGeneration == capturedGeneration else { return }
                let existingIds = Set(self.results.map(\.id))
                let newItems = response.items.filter { !existingIds.contains($0.id) }
                self.results.append(contentsOf: newItems)
                if !response.activeProviders.isEmpty {
                    self.activeProviders = (self.activeProviders + response.activeProviders).uniqued()
                }
                self.currentPage = response.currentPage
                self.hasNextPage = response.hasNextPage
            } catch {
                // Preserve existing results smoothly on transient pagination error
            }
        }
        loadMoreTask = task
        await task.value
    }

    func executeSearch(resetPage: Bool, preferredSource: MetadataSourceKind) async {
        searchGeneration += 1
        let capturedGeneration = searchGeneration
        let capturedFilters = filters

        if resetPage {
            currentPage = 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        }

        do {
            let response = try await mangaService.searchManga(
                filters: capturedFilters,
                preferredSource: preferredSource,
                enabledProviders: AppPreferences.shared.enabledProviders,
                page: 1,
                perPage: 24
            )
            guard !Task.isCancelled, searchGeneration == capturedGeneration else { return }
            results = response.items
            activeProviders = response.activeProviders
            currentPage = response.currentPage
            hasNextPage = response.hasNextPage
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, searchGeneration == capturedGeneration else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        if !Task.isCancelled && searchGeneration == capturedGeneration {
            isLoading = false
        }
    }
}
