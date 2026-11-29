import Foundation
import Observation

@MainActor
@Observable
final class MangaDetailViewModel {
    var manga: Manga
    var selectedLanguage: ContentLanguage
    var preferredTeamKey: String? = nil
    var preferredTeamName: String? = nil
    var perChapterOverrides: [String: String] = [:]
    var chapterSortOrder: ChapterSortOrder = .newestFirst
    var chapterSearchQuery: String = ""

    var isLoadingMetadata = false
    var isLoadingChapters = false
    var isRefreshingChapters = false
    var loadedReleaseCount: Int = 0
    var expectedReleaseCount: Int = 0
    var lastRefreshNotice: String? = nil

    var chapterAvailability: ChapterFeedAvailability? = nil
    var chapterSummary: ChapterFeedSummary? = nil
    var chapterMetadata: ChapterFeedMetadata? = nil
    var multiSourceReport: MultiSourceAvailabilityReport? = nil
    var chapterErrorMessage: String? = nil
    var enabledProviders: Set<MetadataSourceKind>

    private let mangaService: CompositeMangaService
    private let readingService: ReadingCoordinatorService
    private var hasLoadedOnce = false
    private var chapterLoadGeneration: Int = 0

    init(
        manga: Manga,
        initialLanguage: ContentLanguage = .russian,
        savedPreferenceKey: String? = nil,
        savedPreferenceName: String? = nil,
        savedChapterOverrides: [String: String] = [:],
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        mangaService: CompositeMangaService,
        readingService: ReadingCoordinatorService
    ) {
        self.manga = manga
        self.selectedLanguage = initialLanguage
        self.preferredTeamKey = savedPreferenceKey
        self.preferredTeamName = savedPreferenceName
        self.perChapterOverrides = savedChapterOverrides
        self.enabledProviders = enabledProviders
        self.mangaService = mangaService
        self.readingService = readingService
    }

    private var allRawChapters: [Chapter] {
        switch chapterAvailability {
        case .available(let chapters, _), .externalOnly(let chapters, _):
            return chapters
        case .unavailableInLanguage, .trackingOnly, .none:
            return []
        }
    }

    /// Deduplicated, cleanly grouped chapters in ascending order (1 -> 2 -> 3 ...).
    /// Each entry represents ONE unique chapter with all available translation teams nested inside `translations`.
    var deduplicatedGroupsAscending: [ChapterGroup] {
        ChapterDeduplicationEngine.buildChapterGroups(
            from: allRawChapters,
            preferredLanguage: selectedLanguage,
            preferredGroupKey: preferredTeamKey,
            perChapterSelection: perChapterOverrides
        )
    }

    /// All distinct translation teams across all chapters of this manga, sorted by coverage.
    var availableTranslationTeams: [TranslationTeamOption] {
        ChapterDeduplicationEngine.extractTranslationTeams(from: allRawChapters)
    }

    /// Sequential deduplicated readable chapters (one per canonical chapter) for smooth Next/Prev navigation in the Reader.
    var orderedReadableChaptersAscending: [Chapter] {
        deduplicatedGroupsAscending.compactMap { group in
            if group.selectedChapter.isDirectlyReadableInApp {
                return group.selectedChapter
            }
            return group.translations.first(where: \.isDirectlyReadableInApp)
        }
    }

    func displayedGroups(
        progressLookup: (ChapterGroup) -> ResolvedChapterProgress
    ) -> [ChapterGroup] {
        ChapterDeduplicationEngine.filterAndSort(
            groups: deduplicatedGroupsAscending,
            searchQuery: chapterSearchQuery,
            sortOrder: chapterSortOrder,
            progressLookup: progressLookup
        )
    }

    func nextUnreadGroup(
        progressLookup: (ChapterGroup) -> ResolvedChapterProgress
    ) -> ChapterGroup? {
        ChapterDeduplicationEngine.nextUnreadGroup(
            in: deduplicatedGroupsAscending,
            progressLookup: progressLookup
        )
    }

    func selectTranslation(_ chapter: Chapter, for group: ChapterGroup) {
        perChapterOverrides[group.canonicalKey] = chapter.id
    }

    func setDefaultTeam(_ team: TranslationTeamOption?) {
        preferredTeamKey = team?.groupKey
        preferredTeamName = team?.displayName
        perChapterOverrides.removeAll()
    }

    func setDefaultTeam(from chapter: Chapter) {
        preferredTeamKey = chapter.normalizedTranslationGroupKey
        preferredTeamName = chapter.translationTeamDisplay
        perChapterOverrides.removeAll()
    }

    func loadAllIfNeeded() async -> String? {
        guard !hasLoadedOnce else { return manga.mangaDexId }
        hasLoadedOnce = true
        return await reload(forceRefresh: false)
    }

    func changeLanguage(_ newLanguage: ContentLanguage) async {
        guard selectedLanguage != newLanguage else { return }
        selectedLanguage = newLanguage
        perChapterOverrides.removeAll()
        lastRefreshNotice = nil
        _ = await reloadChaptersOnly(forceRefresh: false)
    }

    func reload(forceRefresh: Bool = false) async -> String? {
        isLoadingMetadata = true
        isLoadingChapters = chapterAvailability == nil
        isRefreshingChapters = forceRefresh
        chapterErrorMessage = nil

        if let detailed = try? await mangaService.fetchMangaDetails(
            manga,
            enabledProviders: enabledProviders,
            forceRefresh: forceRefresh
        ) {
            self.manga = detailed
        }
        isLoadingMetadata = false

        return await reloadChaptersOnly(forceRefresh: forceRefresh)
    }

    /// Explicit user-initiated refresh that bypasses HTTP cache to check for newly released chapters.
    func refreshChapters() async -> String? {
        let previousCount = deduplicatedGroupsAscending.count
        isRefreshingChapters = true
        lastRefreshNotice = nil

        let resolved = await reloadChaptersOnly(forceRefresh: true)

        if chapterErrorMessage == nil {
            let newCount = deduplicatedGroupsAscending.count
            let diff = newCount - previousCount
            if diff > 0 {
                lastRefreshNotice = "Найдено новых глав: +\(diff)"
            } else if newCount > 0 {
                lastRefreshNotice = "Каталог проверен — новых глав пока нет"
            } else {
                lastRefreshNotice = "Проверка завершена"
            }
        }
        isRefreshingChapters = false
        return resolved
    }

    func reloadChaptersOnly(forceRefresh: Bool = false) async -> String? {
        chapterLoadGeneration += 1
        let capturedGeneration = chapterLoadGeneration
        let requestedLanguage = selectedLanguage
        let isInitialLoad = (chapterAvailability == nil)
        if isInitialLoad {
            isLoadingChapters = true
        } else {
            isRefreshingChapters = true
        }
        chapterErrorMessage = nil
        loadedReleaseCount = 0
        expectedReleaseCount = 0
        var resolvedDexId: String? = manga.mangaDexId

        do {
            let result = try await readingService.loadChapterFeed(
                for: manga,
                preferredLanguage: requestedLanguage,
                forceRefresh: forceRefresh,
                enabledProviders: enabledProviders,
                onProgress: { [weak self] loaded, total in
                    Task { @MainActor [weak self] in
                        guard let self, self.chapterLoadGeneration == capturedGeneration else { return }
                        self.loadedReleaseCount = loaded
                        self.expectedReleaseCount = total
                    }
                }
            )
            guard !Task.isCancelled, chapterLoadGeneration == capturedGeneration else {
                return resolvedDexId
            }
            self.chapterAvailability = result.availability
            self.chapterMetadata = result.metadata
            self.multiSourceReport = result.multiSourceReport
            self.chapterSummary = readingService.buildFeedSummary(
                for: manga,
                language: requestedLanguage,
                availability: result.availability,
                metadata: result.metadata,
                multiSourceReport: result.multiSourceReport
            )
            resolvedDexId = result.resolvedMangaDexId ?? manga.mangaDexId
        } catch is CancellationError {
            return resolvedDexId
        } catch {
            guard !Task.isCancelled, chapterLoadGeneration == capturedGeneration else {
                return resolvedDexId
            }
            self.chapterErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        if chapterLoadGeneration == capturedGeneration {
            isLoadingChapters = false
            isRefreshingChapters = false
        }
        return resolvedDexId
    }
}
