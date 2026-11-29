import Foundation

/// Thread-safe, TTL-bounded cache + in-flight deduplicator for resolved chapter page lists (`[ChapterPage]`).
/// MangaDex At-Home tokens stay valid for 15 minutes; caching for 10 minutes makes chapter reopening
/// and preloaded chapter transitions instantaneous with zero redundant At-Home network calls.
final class ChapterPageListCache: @unchecked Sendable {
    private struct CacheEntry {
        let pages: [ChapterPage]
        let expiresAt: Date
    }

    private let lock = NSLock()
    private var entries: [String: CacheEntry] = [:]
    private let ttlSeconds: TimeInterval

    init(ttlSeconds: TimeInterval = 600) {
        self.ttlSeconds = ttlSeconds
    }

    func key(chapterId: String, useDataSaver: Bool) -> String {
        "\(chapterId)|\(useDataSaver ? "ds" : "orig")"
    }

    func get(chapterId: String, useDataSaver: Bool) -> [ChapterPage]? {
        let cacheKey = key(chapterId: chapterId, useDataSaver: useDataSaver)
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[cacheKey] else { return nil }
        if entry.expiresAt <= Date() {
            entries.removeValue(forKey: cacheKey)
            return nil
        }
        return entry.pages
    }

    func set(_ pages: [ChapterPage], chapterId: String, useDataSaver: Bool) {
        guard !pages.isEmpty else { return }
        let cacheKey = key(chapterId: chapterId, useDataSaver: useDataSaver)
        lock.lock()
        entries[cacheKey] = CacheEntry(pages: pages, expiresAt: Date().addingTimeInterval(ttlSeconds))
        if entries.count > 80 {
            let now = Date()
            entries = entries.filter { $0.value.expiresAt > now }
        }
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

private actor InFlightPageListDeduplicator {
    private var tasks: [String: Task<[ChapterPage], Error>] = [:]

    func run(key: String, operation: @escaping @Sendable () async throws -> [ChapterPage]) async throws -> [ChapterPage] {
        if let existing = tasks[key] {
            return try await existing.value
        }
        let task = Task<[ChapterPage], Error> {
            try await operation()
        }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }
}

protocol ReadingContentProvider {
    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage,
        forceRefresh: Bool,
        enabledProviders: Set<MetadataSourceKind>,
        onProgress: (@Sendable (_ loaded: Int, _ total: Int) -> Void)?
    ) async throws -> ChapterFeedLoadResult

    func loadChapterPages(
        for chapter: Chapter,
        useDataSaver: Bool
    ) async throws -> [ChapterPage]
}

final class ReadingCoordinatorService: ReadingContentProvider, @unchecked Sendable {
    private let mangaDexReader: MangaDexReadingService
    private let localStore: LocalChapterStore
    private let kitsuService: KitsuMetadataService
    private let mangaUpdatesService: MangaUpdatesService
    private let webtoonService: WebtoonOfficialRSSService
    private let pageCache: ChapterPageListCache
    private let pageDeduplicator = InFlightPageListDeduplicator()

    init(
        mangaDexReader: MangaDexReadingService = MangaDexReadingService(),
        localStore: LocalChapterStore = .shared,
        kitsuService: KitsuMetadataService = KitsuMetadataService(),
        mangaUpdatesService: MangaUpdatesService = MangaUpdatesService(),
        webtoonService: WebtoonOfficialRSSService = WebtoonOfficialRSSService(),
        pageCache: ChapterPageListCache = ChapterPageListCache()
    ) {
        self.mangaDexReader = mangaDexReader
        self.localStore = localStore
        self.kitsuService = kitsuService
        self.mangaUpdatesService = mangaUpdatesService
        self.webtoonService = webtoonService
        self.pageCache = pageCache
    }

    /// Synchronous fast-path check for cached chapter pages (eliminates loading spinner on chapter reopen / preloaded Next Chapter).
    func cachedChapterPages(for chapter: Chapter, useDataSaver: Bool) -> [ChapterPage]? {
        if chapter.deliveryKind == .localFiles {
            let local = localStore.loadPages(mangaId: chapter.mangaId, chapterId: chapter.id)
            return local.isEmpty ? nil : local
        }
        return pageCache.get(chapterId: chapter.id, useDataSaver: useDataSaver)
    }

    /// Background warm-up: resolves & caches chapter page metadata and immediately begins prefetching the first 2-3 images
    /// so opening or transitioning to this chapter feels instantaneous.
    func warmChapter(
        _ chapter: Chapter,
        useDataSaver: Bool,
        imageCache: ImageCacheService = .shared,
        prefetchFirstPages: Int = 3
    ) async {
        guard chapter.isDirectlyReadableInApp else { return }
        guard let pages = try? await loadChapterPages(for: chapter, useDataSaver: useDataSaver),
              !pages.isEmpty else {
            return
        }
        let firstURLs = pages.prefix(max(1, prefetchFirstPages)).compactMap { $0.localFileURL ?? $0.remoteURL }
        if !firstURLs.isEmpty {
            imageCache.updatePrefetchWindow(priorityURLs: firstURLs, backgroundURLs: [])
        }
    }

    func clearPageMetadataCache() {
        pageCache.removeAll()
    }

    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage = .russian,
        forceRefresh: Bool = false,
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        onProgress: (@Sendable (_ loaded: Int, _ total: Int) -> Void)? = nil
    ) async throws -> ChapterFeedLoadResult {
        let localChapters = localStore.listChapters(for: manga.id)

        if manga.source == .local {
            let localMeta = ChapterFeedMetadata(
                providerName: "Локальная библиотека",
                providerReportedReleaseCount: localChapters.count,
                fetchedReleaseCount: localChapters.count,
                pagesFetched: 1,
                failedPageCount: 0,
                isTruncatedByProviderLimit: false,
                unavailableRemovedCount: 0,
                fetchedAt: Date()
            )
            let localReport = MultiSourceAvailabilityReport(
                checkedAt: Date(),
                providerReports: [
                    ProviderAvailabilityReport(
                        providerId: "local",
                        providerName: "Локальная библиотека",
                        state: .readableInApp(uniqueChapters: localChapters.count, releaseCount: localChapters.count, language: "RU"),
                        requiresAuthentication: false
                    )
                ],
                otherAvailableLanguages: [],
                authorizedPlatforms: [],
                discoveredTotalChapters: localChapters.count,
                discoveredLatestChapter: localChapters.last?.numberText,
                discoveredGroups: []
            )
            if localChapters.isEmpty {
                return ChapterFeedLoadResult(
                    availability: .trackingOnly(
                        reason: "Для этого локального тайтла ещё не добавлены главы. Нажмите «Импорт», чтобы загрузить страницы на русском языке из файлов или папки.",
                        officialLinks: []
                    ),
                    resolvedMangaDexId: nil,
                    metadata: localMeta,
                    multiSourceReport: localReport
                )
            }
            return ChapterFeedLoadResult(
                availability: .available(chapters: localChapters, matchedMangaDexTitle: nil),
                resolvedMangaDexId: nil,
                metadata: localMeta,
                multiSourceReport: localReport
            )
        }

        // Launch secondary catalog/official-platform discovery in parallel with MangaDex chapter retrieval
        // (strictly fault-isolated: failures in Kitsu or MangaUpdates NEVER block or break MangaDex reading!)
        let shouldQueryKitsu = enabledProviders.contains(.kitsu)
        let shouldQueryMU = enabledProviders.contains(.mangaUpdates)

        async let kitsuCatalogTask = shouldQueryKitsu
            ? await kitsuService.fetchChapterCatalogSummary(for: manga)
            : nil
        async let muSummaryTask = shouldQueryMU
            ? await mangaUpdatesService.fetchSeriesReleaseSummary(for: manga)
            : nil

        // Primary remote reading provider: MangaDex
        var resolvedDex: ResolvedMangaDexEntry? = nil
        var dexFetchResult: MangaDexChapterFetchResult? = nil
        var dexError: Error? = nil
        var dexErrorMessage: String? = nil

        if enabledProviders.contains(.mangaDex) {
            do {
                resolvedDex = try await mangaDexReader.resolveMangaDexEntry(
                    for: manga,
                    preferredLanguage: preferredLanguage,
                    bypassCache: forceRefresh
                )
                if let resolved = resolvedDex {
                    dexFetchResult = try await mangaDexReader.fetchAllChaptersWithMetadata(
                        mangaId: manga.id,
                        mangaDexId: resolved.id,
                        language: preferredLanguage,
                        bypassCache: forceRefresh,
                        onProgress: onProgress
                    )
                }
            } catch let error as NetworkError where error.isOfflineError {
                if !localChapters.isEmpty {
                    let meta = ChapterFeedMetadata(
                        providerName: "Офлайн-импорт",
                        providerReportedReleaseCount: localChapters.count,
                        fetchedReleaseCount: localChapters.count,
                        pagesFetched: 1,
                        failedPageCount: 0,
                        isTruncatedByProviderLimit: false,
                        unavailableRemovedCount: 0,
                        fetchedAt: Date()
                    )
                    return ChapterFeedLoadResult(
                        availability: .available(chapters: localChapters, matchedMangaDexTitle: nil),
                        resolvedMangaDexId: manga.mangaDexId,
                        metadata: meta
                    )
                }
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                dexError = error
                dexErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        let (kitsuCatalog, muSummary) = await (kitsuCatalogTask, muSummaryTask)

        let authorizedPlatforms = OfficialPlatformsCatalogService.collectAuthorizedPlatforms(
            for: manga,
            additionalLinks: muSummary?.officialLinks ?? []
        )

        // Check official WEBTOON public RSS feed whenever verified official WEBTOON links exist
        // (100% legitimate official syndication feed: real episode numbers, dates, and official viewer URLs).
        let webtoonFeed = await webtoonService.fetchOfficialEpisodes(
            mangaId: manga.id,
            externalLinks: manga.externalLinks,
            authorizedPlatforms: authorizedPlatforms,
            preferredLanguage: preferredLanguage,
            bypassCache: forceRefresh
        )

        // Strict language integrity: merge WEBTOON official episodes into the active chapter feed ONLY
        // when their language matches `preferredLanguage` (never silently inject EN chapters into RU!).
        let matchingWebtoonChapters: [Chapter] = {
            guard let feed = webtoonFeed,
                  feed.languageCode.lowercased() == preferredLanguage.rawValue.lowercased() else {
                return []
            }
            return feed.chapters
        }()

        let remoteChapters = (dexFetchResult?.chapters ?? []) + matchingWebtoonChapters
        let combined = mergeChapters(local: localChapters, remote: remoteChapters)

        // Assemble transparent per-provider availability diagnostics
        var providerReports: [ProviderAvailabilityReport] = []
        if !localChapters.isEmpty {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "local",
                providerName: "Офлайн-импорт",
                state: .readableInApp(uniqueChapters: localChapters.count, releaseCount: localChapters.count, language: "RU"),
                requiresAuthentication: false
            ))
        }

        var otherLangs: [String] = []
        var otherLangCounts: [String: Int] = [:]
        var unavailableCount = 0

        if !enabledProviders.contains(.mangaDex) {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "mangadex",
                providerName: "MangaDex",
                state: .disabledByUser,
                requiresAuthentication: false
            ))
        } else if let dexErrorMessage {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "mangadex",
                providerName: "MangaDex",
                state: .error(message: dexErrorMessage),
                requiresAuthentication: false
            ))
        } else if let resolved = resolvedDex, let fetch = dexFetchResult {
            let dexGroups = ChapterDeduplicationEngine.buildChapterGroups(from: fetch.chapters, preferredLanguage: preferredLanguage)
            let readableCount = dexGroups.filter(\.isDirectlyReadableInApp).count
            let externalCount = dexGroups.count - readableCount

            if readableCount > 0 {
                providerReports.append(ProviderAvailabilityReport(
                    providerId: "mangadex",
                    providerName: "MangaDex",
                    state: .readableInApp(
                        uniqueChapters: readableCount,
                        releaseCount: fetch.providerReportedTotal,
                        language: preferredLanguage.shortBadge
                    ),
                    requiresAuthentication: false
                ))
            } else if externalCount > 0 {
                let firstPlatform = dexGroups.first?.selectedChapter.contentSource.displayName ?? "Официальный источник"
                providerReports.append(ProviderAvailabilityReport(
                    providerId: "mangadex",
                    providerName: firstPlatform,
                    state: .externalOfficialChapters(chapterCount: externalCount, platform: firstPlatform),
                    requiresAuthentication: true
                ))
            } else {
                async let openLangCountsTask = mangaDexReader.fetchOpenChapterCountsByLanguage(mangaDexId: resolved.id)
                async let unavailableCountTask: Int = mangaDexReader.fetchUnavailableChapterCount(
                    mangaDexId: resolved.id,
                    language: preferredLanguage
                )
                let (liveCounts, removed) = await (openLangCountsTask, unavailableCountTask)
                let reqCode = preferredLanguage.rawValue.lowercased()
                let filteredLiveCounts = liveCounts.filter { $0.key != reqCode && $0.value > 0 }
                otherLangCounts = filteredLiveCounts

                if !filteredLiveCounts.isEmpty {
                    // Prioritize English first if available, then highest open chapter count
                    otherLangs = filteredLiveCounts.keys.sorted { lhs, rhs in
                        if (lhs == "en") != (rhs == "en") { return lhs == "en" }
                        let lc = filteredLiveCounts[lhs] ?? 0
                        let rc = filteredLiveCounts[rhs] ?? 0
                        if lc != rc { return lc > rc }
                        return lhs < rhs
                    }
                } else {
                    let fallbackLangs = resolved.availableLanguages.isEmpty
                        ? await mangaDexReader.fetchAvailableLanguagesForManga(mangaDexId: resolved.id)
                        : resolved.availableLanguages
                    otherLangs = fallbackLangs.filter { $0.lowercased() != reqCode }.uniqued()
                }
                unavailableCount = removed

                providerReports.append(ProviderAvailabilityReport(
                    providerId: "mangadex",
                    providerName: "MangaDex",
                    state: .unavailableInRequestedLanguage(otherLanguages: otherLangs, removedCount: removed),
                    requiresAuthentication: false
                ))
            }
        } else {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "mangadex",
                providerName: "MangaDex",
                state: .unavailableInRequestedLanguage(otherLanguages: [], removedCount: 0),
                requiresAuthentication: false
            ))
        }

        if let webtoonFeed, !webtoonFeed.chapters.isEmpty {
            let langLabel = webtoonFeed.languageCode.uppercased()
            let latestTag = webtoonFeed.latestEpisodeNumber.map { ", до гл. \($0)" } ?? ""
            providerReports.append(ProviderAvailabilityReport(
                providerId: "webtoon-rss",
                providerName: "WEBTOON (\(langLabel))",
                state: .externalOfficialChapters(
                    chapterCount: webtoonFeed.chapters.count,
                    platform: "WEBTOON (\(langLabel)\(latestTag))"
                ),
                requiresAuthentication: true
            ))
            // Ensure English is surfaced as a switchable language when official EN WEBTOON episodes exist
            if webtoonFeed.languageCode.lowercased() != preferredLanguage.rawValue.lowercased(),
               !otherLangs.contains(where: { $0.lowercased() == webtoonFeed.languageCode.lowercased() }) {
                otherLangs.insert(webtoonFeed.languageCode.lowercased(), at: 0)
            }
        }

        if let kitsu = kitsuCatalog, kitsu.chapterCount > 0 {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "kitsu",
                providerName: "Kitsu",
                state: .metadataCatalogOnly(chapterCount: kitsu.chapterCount, latestChapter: kitsu.latestChapter, groups: []),
                requiresAuthentication: false
            ))
        }

        if let mu = muSummary, (mu.latestChapter ?? 0) > 0 || !mu.activeGroups.isEmpty || !mu.officialLinks.isEmpty {
            providerReports.append(ProviderAvailabilityReport(
                providerId: "mangaupdates",
                providerName: "MangaUpdates",
                state: .metadataCatalogOnly(
                    chapterCount: mu.latestChapter,
                    latestChapter: mu.latestChapter.map(String.init),
                    groups: Array(mu.activeGroups.prefix(6))
                ),
                requiresAuthentication: false
            ))
        }

        if !authorizedPlatforms.isEmpty || !manga.russianLicensors.isEmpty {
            let platformNames = (authorizedPlatforms.map(\.platformName) + manga.russianLicensors).uniqued()
            providerReports.append(ProviderAvailabilityReport(
                providerId: "official-platforms",
                providerName: "Официальные платформы",
                state: .officialPlatformOnly(platforms: Array(platformNames.prefix(5))),
                requiresAuthentication: true
            ))
        }

        let webtoonLatestInt = webtoonFeed?.latestEpisodeNumber.flatMap { Int($0) }
        let discoveredTotal = [manga.totalChapters, kitsuCatalog?.chapterCount, muSummary?.latestChapter, webtoonLatestInt]
            .compactMap { $0 }
            .filter { $0 > 0 }
            .max()
        let discoveredLatest: String? = {
            let candidates: [(Double, String)] = [
                webtoonFeed?.latestEpisodeNumber.flatMap { s in Double(s).map { ($0, s) } },
                muSummary?.latestChapter.map { (Double($0), String($0)) },
                kitsuCatalog?.latestChapter.flatMap { s in Double(s).map { ($0, s) } }
            ].compactMap { $0 }
            return candidates.max(by: { $0.0 < $1.0 })?.1
                ?? muSummary?.latestChapter.map(String.init)
                ?? kitsuCatalog?.latestChapter
                ?? webtoonFeed?.latestEpisodeNumber
        }()

        let multiSourceReport = MultiSourceAvailabilityReport(
            checkedAt: Date(),
            providerReports: providerReports,
            otherAvailableLanguages: otherLangs,
            otherLanguageChapterCounts: otherLangCounts,
            authorizedPlatforms: authorizedPlatforms,
            discoveredTotalChapters: discoveredTotal,
            discoveredLatestChapter: discoveredLatest,
            discoveredGroups: muSummary?.activeGroups ?? [],
            officialExternalEpisodes: webtoonFeed?.chapters ?? [],
            officialExternalLanguageCode: webtoonFeed?.languageCode
        )

        if combined.isEmpty {
            // CRITICAL RELIABILITY: Never show a misleading "No chapters available" message when the actual cause
            // was a network timeout, rate limit, HTTP 5xx error, or decoding error on the primary reading provider!
            if let dexError {
                throw dexError
            }

            let noTranslationReason: String
            let licensorSuffix = manga.russianLicensors.isEmpty
                ? ""
                : " Официальный издатель в РФ: \(manga.russianLicensors.joined(separator: ", "))."
            let webtoonSuffix: String = {
                guard let feed = webtoonFeed, let latest = feed.latestEpisodeNumber else { return "" }
                return " На официальном WEBTOON (\(feed.languageCode.uppercased())) доступны свежие главы вплоть до гл. \(latest)."
            }()

            if preferredLanguage == .russian {
                if unavailableCount > 0 {
                    noTranslationReason = "На MangaDex числятся \(unavailableCount) удалённых/недоступных глав на русском (ограничения правообладателя).\(licensorSuffix)\(webtoonSuffix) Другие языки автоматически не подставляются."
                } else if !authorizedPlatforms.isEmpty {
                    let names = authorizedPlatforms.prefix(3).map(\.platformName).joined(separator: ", ")
                    noTranslationReason = "Открытые главы на русском отсутствуют, но тайтл доступен на официальных платформах (\(names)).\(licensorSuffix)\(webtoonSuffix)"
                } else if !manga.russianLicensors.isEmpty {
                    noTranslationReason = "Главы на русском языке отсутствуют в открытом доступе.\(licensorSuffix)\(webtoonSuffix)"
                } else {
                    noTranslationReason = "Проверены все подключённые источники — открытые главы на русском языке сейчас отсутствуют.\(webtoonSuffix)"
                }
            } else if unavailableCount > 0 {
                noTranslationReason = "На MangaDex числятся \(unavailableCount) недоступных глав на языке «\(preferredLanguage.displayName)» (ограничения правообладателя).\(webtoonSuffix)"
            } else {
                noTranslationReason = "Проверены все подключённые источники — главы на языке «\(preferredLanguage.displayName)» отсутствуют.\(webtoonSuffix)"
            }

            let meta = ChapterFeedMetadata(
                providerName: "Мульти-проверка (\(providerReports.count) ист.)",
                providerReportedReleaseCount: 0,
                fetchedReleaseCount: 0,
                pagesFetched: dexFetchResult?.pagesFetched ?? 0,
                failedPageCount: dexFetchResult?.failedPageCount ?? 0,
                isTruncatedByProviderLimit: false,
                unavailableRemovedCount: unavailableCount,
                fetchedAt: Date()
            )

            return ChapterFeedLoadResult(
                availability: .unavailableInLanguage(
                    requestedLanguage: preferredLanguage,
                    reason: noTranslationReason,
                    otherLanguages: otherLangs,
                    officialLinks: manga.externalLinks
                ),
                resolvedMangaDexId: resolvedDex?.id,
                metadata: meta,
                multiSourceReport: multiSourceReport
            )
        }

        let providerLabel: String = {
            var parts: [String] = []
            if !(dexFetchResult?.chapters ?? []).isEmpty { parts.append("MangaDex") }
            if !matchingWebtoonChapters.isEmpty { parts.append("WEBTOON") }
            if !localChapters.isEmpty { parts.append("Офлайн") }
            return parts.isEmpty ? "MangaDex" : parts.joined(separator: " + ")
        }()
        let meta = ChapterFeedMetadata(
            providerName: providerLabel,
            providerReportedReleaseCount: (dexFetchResult?.providerReportedTotal ?? 0) + matchingWebtoonChapters.count + localChapters.count,
            fetchedReleaseCount: combined.count,
            pagesFetched: max(1, dexFetchResult?.pagesFetched ?? 1),
            failedPageCount: dexFetchResult?.failedPageCount ?? 0,
            isTruncatedByProviderLimit: dexFetchResult?.isTruncatedByProviderLimit ?? false,
            unavailableRemovedCount: 0,
            fetchedAt: Date()
        )

        let hasHostedOrLocal = combined.contains(where: \.isDirectlyReadableInApp)
        if hasHostedOrLocal {
            return ChapterFeedLoadResult(
                availability: .available(chapters: combined, matchedMangaDexTitle: resolvedDex?.matchedTitle),
                resolvedMangaDexId: resolvedDex?.id,
                metadata: meta,
                multiSourceReport: multiSourceReport
            )
        } else {
            return ChapterFeedLoadResult(
                availability: .externalOnly(chapters: combined, officialLinks: manga.externalLinks),
                resolvedMangaDexId: resolvedDex?.id,
                metadata: meta,
                multiSourceReport: multiSourceReport
            )
        }
    }

    func loadChapterPages(
        for chapter: Chapter,
        useDataSaver: Bool
    ) async throws -> [ChapterPage] {
        switch chapter.deliveryKind {
        case .localFiles:
            let pages = localStore.loadPages(mangaId: chapter.mangaId, chapterId: chapter.id)
            if pages.isEmpty {
                throw NetworkError.contentUnavailable("Локальные файлы страниц этой главы не найдены на устройстве.")
            }
            return pages
        case .hostedPages:
            // Instant cache hit (0 network round-trips when reopening or preloaded!)
            if let cached = pageCache.get(chapterId: chapter.id, useDataSaver: useDataSaver) {
                return cached
            }
            // Deduplicate concurrent At-Home requests (e.g. warmChapter + open reader simultaneously)
            let dedupKey = pageCache.key(chapterId: chapter.id, useDataSaver: useDataSaver)
            let pages = try await pageDeduplicator.run(key: dedupKey) { [mangaDexReader] in
                try await mangaDexReader.fetchChapterPages(
                    chapterId: chapter.providerId,
                    useDataSaver: useDataSaver
                )
            }
            pageCache.set(pages, chapterId: chapter.id, useDataSaver: useDataSaver)
            return pages
        case .externalOfficialURL:
            throw NetworkError.contentUnavailable("Эта глава доступна только на официальной платформе (\(chapter.contentSource.displayName)).")
        }
    }

    func buildFeedSummary(
        for manga: Manga,
        language: ContentLanguage,
        availability: ChapterFeedAvailability,
        metadata: ChapterFeedMetadata? = nil,
        multiSourceReport: MultiSourceAvailabilityReport? = nil
    ) -> ChapterFeedSummary {
        let meta = metadata ?? .empty
        let knownTotal = [manga.totalChapters, multiSourceReport?.discoveredTotalChapters]
            .compactMap { $0 }
            .filter { $0 > 0 }
            .max()

        switch availability {
        case .available(let chapters, _):
            let groups = ChapterDeduplicationEngine.buildChapterGroups(
                from: chapters,
                preferredLanguage: language
            )
            let coverage = ChapterDeduplicationEngine.analyzeCatalogCoverage(
                groups: groups,
                knownTotalChapters: knownTotal,
                failedPageCount: meta.failedPageCount,
                isTruncatedByProviderLimit: meta.isTruncatedByProviderLimit
            )
            let teams = ChapterDeduplicationEngine.extractTranslationTeams(from: chapters).map(\.displayName)
            let latestGroup = coverage.latestGroup
            let latestNumText: String? = {
                guard let latestGroup else { return nil }
                if !latestGroup.displayNumberText.isEmpty {
                    return latestGroup.displayNumberText
                }
                return latestGroup.selectedChapter.displayNumberLabel
            }()

            let isTrulyFullTranslation = manga.status == .finished
                && (knownTotal ?? 0) > 0
                && !coverage.isPartialCatalog
                && coverage.regularChapterCount >= (knownTotal ?? 0)
                && coverage.readableUniqueGroups > 0

            let isOngoingWithoutGaps = manga.status == .releasing
                && !coverage.isPartialCatalog
                && coverage.readableUniqueGroups > 0

            let status: RussianTranslationStatus
            if isTrulyFullTranslation {
                status = .fullTranslation(availableChapters: coverage.readableUniqueGroups)
            } else if isOngoingWithoutGaps {
                status = .ongoingTranslation(
                    availableChapters: coverage.readableUniqueGroups,
                    totalChapters: knownTotal
                )
            } else {
                status = .partialTranslation(
                    availableChapters: coverage.readableUniqueGroups,
                    totalChapters: knownTotal
                )
            }

            let reportedReleases = meta.providerReportedReleaseCount > 0
                ? meta.providerReportedReleaseCount
                : chapters.count

            return ChapterFeedSummary(
                language: language,
                totalUniqueChapters: coverage.totalUniqueGroups,
                readableUniqueChapters: coverage.readableUniqueGroups,
                externalOnlyUniqueChapters: coverage.externalOnlyUniqueGroups,
                providerReportedReleaseCount: reportedReleases,
                providerReportedTotalChapters: knownTotal,
                missingRegularChapterCount: coverage.missingRegularChapterCount,
                decimalAndSpecialCount: coverage.decimalAndSpecialCount,
                latestChapterNumberText: latestNumText,
                latestChapterSource: latestGroup?.selectedChapter.contentSource,
                latestChapterTeam: latestGroup?.selectedChapter.translationTeamDisplay,
                latestChapterPublishedAt: latestGroup?.latestPublishedAt,
                translationGroups: teams,
                contentSources: coverage.contentSources,
                pagesFetched: max(1, meta.pagesFetched),
                failedPageCount: meta.failedPageCount,
                isTruncatedByProviderLimit: meta.isTruncatedByProviderLimit,
                isPartialCatalog: coverage.isPartialCatalog,
                lastRefreshedAt: meta.fetchedAt,
                translationStatus: status
            )

        case .externalOnly(let chapters, _):
            let groups = ChapterDeduplicationEngine.buildChapterGroups(
                from: chapters,
                preferredLanguage: language
            )
            let coverage = ChapterDeduplicationEngine.analyzeCatalogCoverage(
                groups: groups,
                knownTotalChapters: knownTotal,
                failedPageCount: meta.failedPageCount,
                isTruncatedByProviderLimit: meta.isTruncatedByProviderLimit
            )
            let teams = ChapterDeduplicationEngine.extractTranslationTeams(from: chapters).map(\.displayName)
            let latestGroup = coverage.latestGroup
            let latestNumText = latestGroup?.displayNumberText.isEmpty == false
                ? latestGroup?.displayNumberText
                : latestGroup?.selectedChapter.displayNumberLabel

            return ChapterFeedSummary(
                language: language,
                totalUniqueChapters: coverage.totalUniqueGroups,
                readableUniqueChapters: 0,
                externalOnlyUniqueChapters: coverage.externalOnlyUniqueGroups,
                providerReportedReleaseCount: max(meta.providerReportedReleaseCount, chapters.count),
                providerReportedTotalChapters: knownTotal,
                missingRegularChapterCount: coverage.missingRegularChapterCount,
                decimalAndSpecialCount: coverage.decimalAndSpecialCount,
                latestChapterNumberText: latestNumText,
                latestChapterSource: latestGroup?.selectedChapter.contentSource,
                latestChapterTeam: latestGroup?.selectedChapter.translationTeamDisplay,
                latestChapterPublishedAt: latestGroup?.latestPublishedAt,
                translationGroups: teams,
                contentSources: coverage.contentSources,
                pagesFetched: max(1, meta.pagesFetched),
                failedPageCount: meta.failedPageCount,
                isTruncatedByProviderLimit: meta.isTruncatedByProviderLimit,
                isPartialCatalog: coverage.isPartialCatalog,
                lastRefreshedAt: meta.fetchedAt,
                translationStatus: .externalOfficialOnly(availableChapters: coverage.totalUniqueGroups)
            )

        case .unavailableInLanguage(_, _, let otherLangs, _):
            let status: RussianTranslationStatus = !manga.russianLicensors.isEmpty
                ? .licensedNoOpenFeed(licensors: manga.russianLicensors)
                : .unavailable(otherLanguages: otherLangs)
            return ChapterFeedSummary(
                language: language,
                totalUniqueChapters: 0,
                readableUniqueChapters: 0,
                providerReportedReleaseCount: 0,
                providerReportedTotalChapters: knownTotal,
                missingRegularChapterCount: knownTotal ?? 0,
                latestChapterNumberText: multiSourceReport?.discoveredLatestChapter,
                translationGroups: multiSourceReport?.discoveredGroups ?? [],
                pagesFetched: meta.pagesFetched,
                failedPageCount: meta.failedPageCount,
                isPartialCatalog: true,
                lastRefreshedAt: meta.fetchedAt,
                translationStatus: status
            )

        case .trackingOnly:
            let status: RussianTranslationStatus = !manga.russianLicensors.isEmpty
                ? .licensedNoOpenFeed(licensors: manga.russianLicensors)
                : .unavailable(otherLanguages: [])
            return ChapterFeedSummary(
                language: language,
                totalUniqueChapters: 0,
                readableUniqueChapters: 0,
                providerReportedReleaseCount: 0,
                providerReportedTotalChapters: knownTotal,
                missingRegularChapterCount: knownTotal ?? 0,
                latestChapterNumberText: multiSourceReport?.discoveredLatestChapter,
                translationGroups: [],
                pagesFetched: meta.pagesFetched,
                failedPageCount: meta.failedPageCount,
                isPartialCatalog: true,
                lastRefreshedAt: meta.fetchedAt,
                translationStatus: status
            )
        }
    }

    private func mergeChapters(local: [Chapter], remote: [Chapter]) -> [Chapter] {
        if local.isEmpty { return remote }
        var combined = local + remote
        combined.sort { lhs, rhs in
            switch (lhs.number, rhs.number) {
            case let (l?, r?) where l != r:
                return l < r
            default:
                return lhs.numberText.localizedStandardCompare(rhs.numberText) == .orderedAscending
            }
        }
        return combined
    }
}
