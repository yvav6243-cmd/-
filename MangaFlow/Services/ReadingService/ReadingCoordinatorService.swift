import Foundation

protocol ReadingContentProvider {
    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage,
        forceRefresh: Bool,
        onProgress: (@Sendable (_ loaded: Int, _ total: Int) -> Void)?
    ) async throws -> ChapterFeedLoadResult

    func loadChapterPages(
        for chapter: Chapter,
        useDataSaver: Bool
    ) async throws -> [ChapterPage]
}

final class ReadingCoordinatorService: ReadingContentProvider {
    private let mangaDexReader: MangaDexReadingService
    private let localStore: LocalChapterStore

    init(
        mangaDexReader: MangaDexReadingService = MangaDexReadingService(),
        localStore: LocalChapterStore = .shared
    ) {
        self.mangaDexReader = mangaDexReader
        self.localStore = localStore
    }

    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage = .russian,
        forceRefresh: Bool = false,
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
            if localChapters.isEmpty {
                return ChapterFeedLoadResult(
                    availability: .trackingOnly(
                        reason: "Для этого локального тайтла ещё не добавлены главы. Нажмите «Импорт», чтобы загрузить страницы на русском языке из файлов или папки.",
                        officialLinks: []
                    ),
                    resolvedMangaDexId: nil,
                    metadata: localMeta
                )
            }
            return ChapterFeedLoadResult(
                availability: .available(chapters: localChapters, matchedMangaDexTitle: nil),
                resolvedMangaDexId: nil,
                metadata: localMeta
            )
        }

        do {
            guard let resolved = try await mangaDexReader.resolveMangaDexEntry(
                for: manga,
                preferredLanguage: preferredLanguage,
                bypassCache: forceRefresh
            ) else {
                if !localChapters.isEmpty {
                    let meta = ChapterFeedMetadata(
                        providerName: "Локальный импорт",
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
                        resolvedMangaDexId: nil,
                        metadata: meta
                    )
                }
                let reasonText: String
                if preferredLanguage == .russian {
                    if !manga.russianLicensors.isEmpty {
                        reasonText = "Главы на русском языке не размещены в открытом каталоге MangaDex (официальный издатель в РФ: \(manga.russianLicensors.joined(separator: ", "))). Вы можете отслеживать прогресс чтения или импортировать собственные офлайн-главы."
                    } else {
                        reasonText = "Перевод на русский язык не найден в открытых авторизованных источниках. Английские главы автоматически не подставляются."
                    }
                } else {
                    reasonText = "Главы на выбранном языке (\(preferredLanguage.displayName)) не найдены в открытых источниках."
                }
                return ChapterFeedLoadResult(
                    availability: .unavailableInLanguage(
                        requestedLanguage: preferredLanguage,
                        reason: reasonText,
                        otherLanguages: [],
                        officialLinks: manga.externalLinks
                    ),
                    resolvedMangaDexId: nil,
                    metadata: .empty
                )
            }

            let fetchResult = try await mangaDexReader.fetchAllChaptersWithMetadata(
                mangaId: manga.id,
                mangaDexId: resolved.id,
                language: preferredLanguage,
                bypassCache: forceRefresh,
                onProgress: onProgress
            )

            let combined = mergeChapters(local: localChapters, remote: fetchResult.chapters)
            let providerLabel = localChapters.isEmpty ? "MangaDex" : "MangaDex + Офлайн"

            if combined.isEmpty {
                async let allLangsTask: [String] = resolved.availableLanguages.isEmpty
                    ? await mangaDexReader.fetchAvailableLanguagesForManga(mangaDexId: resolved.id)
                    : resolved.availableLanguages
                async let unavailableCountTask: Int = mangaDexReader.fetchUnavailableChapterCount(
                    mangaDexId: resolved.id,
                    language: preferredLanguage
                )

                let (allLangs, unavailableCount) = await (allLangsTask, unavailableCountTask)
                let otherLangs = allLangs.filter { $0.lowercased() != preferredLanguage.rawValue.lowercased() }

                let noTranslationReason: String
                if preferredLanguage == .russian {
                    if unavailableCount > 0 {
                        noTranslationReason = "На MangaDex числятся \(unavailableCount) недоступных/скрытых глав на русском (удалены по запросу правообладателя). Открытые страницы для чтения сейчас отсутствуют; другие языки не подставляются."
                    } else if !manga.russianLicensors.isEmpty {
                        noTranslationReason = "Главы на русском языке отсутствуют на MangaDex (лицензиар в РФ: \(manga.russianLicensors.joined(separator: ", "))). Другие языки автоматически не подставляются."
                    } else {
                        noTranslationReason = "Для этого тайтла на MangaDex сейчас нет загруженных глав на русском языке. Английские главы не подставляются."
                    }
                } else if unavailableCount > 0 {
                    noTranslationReason = "На MangaDex числятся \(unavailableCount) недоступных глав на языке «\(preferredLanguage.displayName)» (ограничения правообладателя)."
                } else {
                    noTranslationReason = "Главы на языке «\(preferredLanguage.displayName)» отсутствуют на MangaDex."
                }

                let meta = ChapterFeedMetadata(
                    providerName: "MangaDex",
                    providerReportedReleaseCount: 0,
                    fetchedReleaseCount: 0,
                    pagesFetched: fetchResult.pagesFetched,
                    failedPageCount: fetchResult.failedPageCount,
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
                    resolvedMangaDexId: resolved.id,
                    metadata: meta
                )
            }

            let meta = ChapterFeedMetadata(
                providerName: providerLabel,
                providerReportedReleaseCount: fetchResult.providerReportedTotal + localChapters.count,
                fetchedReleaseCount: combined.count,
                pagesFetched: fetchResult.pagesFetched,
                failedPageCount: fetchResult.failedPageCount,
                isTruncatedByProviderLimit: fetchResult.isTruncatedByProviderLimit,
                unavailableRemovedCount: 0,
                fetchedAt: Date()
            )

            let hasHostedOrLocal = combined.contains(where: \.isDirectlyReadableInApp)
            if hasHostedOrLocal {
                return ChapterFeedLoadResult(
                    availability: .available(chapters: combined, matchedMangaDexTitle: resolved.matchedTitle),
                    resolvedMangaDexId: resolved.id,
                    metadata: meta
                )
            } else {
                return ChapterFeedLoadResult(
                    availability: .externalOnly(chapters: combined, officialLinks: manga.externalLinks),
                    resolvedMangaDexId: resolved.id,
                    metadata: meta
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
            return try await mangaDexReader.fetchChapterPages(
                chapterId: chapter.providerId,
                useDataSaver: useDataSaver
            )
        case .externalOfficialURL:
            throw NetworkError.contentUnavailable("Эта глава доступна только по внешней ссылке на сайте официального издателя.")
        }
    }

    func buildFeedSummary(
        for manga: Manga,
        language: ContentLanguage,
        availability: ChapterFeedAvailability,
        metadata: ChapterFeedMetadata? = nil
    ) -> ChapterFeedSummary {
        let meta = metadata ?? .empty

        switch availability {
        case .available(let chapters, _):
            let groups = ChapterDeduplicationEngine.buildChapterGroups(
                from: chapters,
                preferredLanguage: language
            )
            let coverage = ChapterDeduplicationEngine.analyzeCatalogCoverage(
                groups: groups,
                knownTotalChapters: manga.totalChapters,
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

            // NEVER claim full translation if regular chapters are missing, incomplete, or pages failed
            let isTrulyFullTranslation = manga.status == .finished
                && (manga.totalChapters ?? 0) > 0
                && !coverage.isPartialCatalog
                && coverage.regularChapterCount >= (manga.totalChapters ?? 0)
                && coverage.readableUniqueGroups > 0

            let status: RussianTranslationStatus = isTrulyFullTranslation
                ? .fullTranslation(availableChapters: coverage.readableUniqueGroups)
                : .partialTranslation(
                    availableChapters: coverage.readableUniqueGroups,
                    totalChapters: manga.totalChapters
                )

            let reportedReleases = meta.providerReportedReleaseCount > 0
                ? meta.providerReportedReleaseCount
                : chapters.count

            return ChapterFeedSummary(
                language: language,
                totalUniqueChapters: coverage.totalUniqueGroups,
                readableUniqueChapters: coverage.readableUniqueGroups,
                externalOnlyUniqueChapters: coverage.externalOnlyUniqueGroups,
                providerReportedReleaseCount: reportedReleases,
                providerReportedTotalChapters: manga.totalChapters,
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
                knownTotalChapters: manga.totalChapters,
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
                providerReportedTotalChapters: manga.totalChapters,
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
                providerReportedTotalChapters: manga.totalChapters,
                missingRegularChapterCount: manga.totalChapters ?? 0,
                latestChapterNumberText: nil,
                translationGroups: [],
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
                providerReportedTotalChapters: manga.totalChapters,
                missingRegularChapterCount: manga.totalChapters ?? 0,
                latestChapterNumberText: nil,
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
