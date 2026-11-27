import Foundation

/// Multi-provider catalog orchestrator combining MangaDex (real Russian chapters + ratings),
/// Shikimori (official Russian titles, synopses, genres, authors & Russian licensors),
/// AniList (high-res banners, tags & international links), and Jikan/MAL (catalog completeness & scores).
final class CompositeMangaService {
    private let shikimoriService: ShikimoriMetadataService
    private let mangaDexService: MangaDexMetadataService
    private let aniListService: AniListMetadataService
    private let jikanService: JikanMetadataService

    init(
        shikimoriService: ShikimoriMetadataService = ShikimoriMetadataService(),
        mangaDexService: MangaDexMetadataService = MangaDexMetadataService(),
        aniListService: AniListMetadataService = AniListMetadataService(),
        jikanService: JikanMetadataService = JikanMetadataService()
    ) {
        self.shikimoriService = shikimoriService
        self.mangaDexService = mangaDexService
        self.aniListService = aniListService
        self.jikanService = jikanService
    }

    func fetchDiscoverySection(
        _ section: DiscoveryFeedSection,
        preferredSource: MetadataSourceKind,
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 16
    ) async throws -> PaginatedMangaResponse {
        // Fetch verified translated stream from MangaDex and batch-enrich with Shikimori Russian metadata
        do {
            let dexResponse = try await mangaDexService.fetchDiscoverySection(
                section,
                language: language,
                page: page,
                perPage: perPage
            )
            if !dexResponse.items.isEmpty {
                let enriched = await enrichItemsWithShikimori(dexResponse.items)
                return PaginatedMangaResponse(
                    items: enriched,
                    currentPage: dexResponse.currentPage,
                    hasNextPage: dexResponse.hasNextPage,
                    activeProviders: [.mangaDex, .shikimori]
                )
            }
        } catch let error as NetworkError where error.isOfflineError {
            throw error
        } catch {
            // Graceful fallback to Shikimori + Jikan
        }

        if let shiki = try? await shikimoriService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage),
           !shiki.items.isEmpty {
            return shiki
        }

        return try await jikanService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        preferredSource: MetadataSourceKind,
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        do {
            let dexItems = try await mangaDexService.fetchRecommendations(
                preferredGenres: preferredGenres,
                language: language,
                page: page,
                perPage: perPage
            )
            if !dexItems.isEmpty {
                return await enrichItemsWithShikimori(dexItems)
            }
        } catch let error as NetworkError where error.isOfflineError {
            throw error
        } catch {
            // Fall through
        }

        return try await shikimoriService.fetchRecommendations(
            preferredGenres: preferredGenres,
            language: language,
            page: page,
            perPage: perPage
        )
    }

    /// Searches across MangaDex, Shikimori, AniList, and Jikan (MAL) concurrently,
    /// cross-expanding Russian aliases into canonical original titles and unifying records without duplicates.
    func searchManga(
        filters: SearchFilters,
        preferredSource: MetadataSourceKind,
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        let trimmedQuery = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Browse mode without text query
        if trimmedQuery.isEmpty {
            if filters.availabilityFilter == .withTranslatedChapters {
                let dexResult = try await mangaDexService.searchManga(
                    filters: filters,
                    page: page,
                    perPage: perPage
                )
                let enriched = await enrichItemsWithShikimori(dexResult.items)
                return PaginatedMangaResponse(
                    items: enriched,
                    currentPage: dexResult.currentPage,
                    hasNextPage: dexResult.hasNextPage,
                    activeProviders: [.mangaDex, .shikimori]
                )
            } else if filters.availabilityFilter == .russianLicensed {
                let shikiResult = try await shikimoriService.searchManga(
                    filters: filters,
                    page: page,
                    perPage: 40
                )
                let licensedOnly = shikiResult.items.filter { !$0.russianLicensors.isEmpty }
                let verified = await crossCheckRussianAvailability(Array(licensedOnly.prefix(16)))
                return PaginatedMangaResponse(
                    items: verified,
                    currentPage: shikiResult.currentPage,
                    hasNextPage: shikiResult.hasNextPage,
                    activeProviders: [.shikimori, .mangaDex]
                )
            } else {
                // Full multi-catalog browse: merge MangaDex + Shikimori
                async let dexTask = try? await mangaDexService.searchManga(filters: filters, page: page, perPage: 16)
                async let shikiTask = try? await shikimoriService.searchManga(filters: filters, page: page, perPage: 16)
                let (dexRes, shikiRes) = await (dexTask, shikiTask)

                let dexEnriched = await enrichItemsWithShikimori(dexRes?.items ?? [])
                let merged = mergeMultiProviderResults(
                    primary: dexEnriched,
                    secondaryBatches: [shikiRes?.items ?? []],
                    availabilityFilter: filters.availabilityFilter,
                    language: filters.language
                )
                var providers: [MetadataSourceKind] = []
                if dexRes != nil { providers.append(.mangaDex) }
                if shikiRes != nil { providers.append(.shikimori) }
                return PaginatedMangaResponse(
                    items: merged,
                    currentPage: page,
                    hasNextPage: (dexRes?.hasNextPage ?? false) || (shikiRes?.hasNextPage ?? false),
                    activeProviders: providers
                )
            }
        }

        // Active text search across all 4 metadata providers in parallel!
        // Supports Russian, English, Japanese (Kana/Kanji), Korean (Hangul), Chinese (Hanzi), and transliterations.
        let isCyrillicQuery = RussianCatalogLocalization.containsCyrillic(trimmedQuery)
        let isNativeCJKOrHangulQuery = TitleLocalizationEngine.containsCJKOrHangul(trimmedQuery)

        async let dexTask: PaginatedMangaResponse? = try? await mangaDexService.searchManga(
            filters: filters,
            page: page,
            perPage: perPage
        )
        async let shikiTask: PaginatedMangaResponse? = try? await shikimoriService.searchManga(
            filters: filters,
            page: page,
            perPage: perPage
        )
        async let aniListTask: PaginatedMangaResponse? = isCyrillicQuery
            ? nil
            : (try? await aniListService.searchManga(filters: filters, page: page, perPage: 16))
        async let jikanTask: PaginatedMangaResponse? = isCyrillicQuery
            ? nil
            : (try? await jikanService.searchManga(filters: filters, page: page, perPage: 16))

        let (dexResult, shikiResult, aniResult, jikanResult) = await (dexTask, shikiTask, aniListTask, jikanTask)

        if dexResult == nil && shikiResult == nil && aniResult == nil && jikanResult == nil {
            return try await mangaDexService.searchManga(filters: filters, page: page, perPage: perPage)
        }

        var dexItems = dexResult?.items ?? []
        var shikiItems = shikiResult?.items ?? []
        var aniItems = aniResult?.items ?? []
        var jikanItems = jikanResult?.items ?? []

        // Cross-alias expansion:
        // 1) Russian query -> expand Shikimori's canonical English/Romaji title to MangaDex, AniList & MAL
        // 2) Japanese/Korean/Chinese query -> expand MangaDex/AniList's canonical English/Romaji title to Shikimori & MAL
        //    so returned cards always resolve into strict 1. Russian -> 2. English -> 3. Original display titles!
        if isCyrillicQuery, !shikiItems.isEmpty {
            let canonicalTerms = shikiItems.prefix(2)
                .compactMap { $0.englishTitle ?? $0.romajiTitle ?? $0.originalTitle }
                .filter { !RussianCatalogLocalization.containsCyrillic($0) }
                .uniqued()

            if let topCanonical = canonicalTerms.first {
                var draftFilters = filters
                draftFilters.query = topCanonical
                let expandedFilters = draftFilters

                async let extraDexTask = try? await mangaDexService.searchManga(filters: expandedFilters, page: 1, perPage: 12)
                async let extraAniTask = try? await aniListService.searchManga(filters: expandedFilters, page: 1, perPage: 8)
                async let extraJikanTask = try? await jikanService.searchManga(filters: expandedFilters, page: 1, perPage: 8)

                let (extraDex, extraAni, extraJikan) = await (extraDexTask, extraAniTask, extraJikanTask)
                if let extraDex { dexItems.append(contentsOf: extraDex.items) }
                if let extraAni { aniItems.append(contentsOf: extraAni.items) }
                if let extraJikan { jikanItems.append(contentsOf: extraJikan.items) }
            }
        } else if isNativeCJKOrHangulQuery {
            let seedItems = dexItems + aniItems
            let canonicalTerms = seedItems.prefix(2)
                .compactMap { $0.englishTitle ?? $0.romajiTitle }
                .filter { !TitleLocalizationEngine.containsCJKOrHangul($0) }
                .uniqued()

            if let topCanonical = canonicalTerms.first {
                var draftFilters = filters
                draftFilters.query = topCanonical
                let expandedFilters = draftFilters

                async let extraShikiTask = try? await shikimoriService.searchManga(filters: expandedFilters, page: 1, perPage: 10)
                async let extraJikanTask = try? await jikanService.searchManga(filters: expandedFilters, page: 1, perPage: 8)

                let (extraShiki, extraJikan) = await (extraShikiTask, extraJikanTask)
                if let extraShiki { shikiItems.append(contentsOf: extraShiki.items) }
                if let extraJikan { jikanItems.append(contentsOf: extraJikan.items) }
            }
        }

        // Batch-enrich MangaDex items via their MAL/Shikimori IDs (fast single GraphQL call!)
        let enrichedDex = await enrichItemsWithShikimori(dexItems)

        // Merge across all 4 providers with deduplication
        var merged = mergeMultiProviderResults(
            primary: enrichedDex,
            secondaryBatches: [shikiItems, aniItems, jikanItems],
            availabilityFilter: filters.availabilityFilter,
            language: filters.language
        )

        // For non-MangaDex items remaining in top results, cross-check MangaDex availability so badges are accurate
        if filters.availabilityFilter != .withTranslatedChapters {
            merged = await crossCheckRussianAvailability(merged)
        }

        var activeProviders: [MetadataSourceKind] = []
        if !dexItems.isEmpty { activeProviders.append(.mangaDex) }
        if !shikiItems.isEmpty { activeProviders.append(.shikimori) }
        if !aniItems.isEmpty { activeProviders.append(.aniList) }
        if !jikanItems.isEmpty { activeProviders.append(.jikan) }

        let hasMore = (dexResult?.hasNextPage ?? false)
            || (shikiResult?.hasNextPage ?? false)
            || (aniResult?.hasNextPage ?? false)

        return PaginatedMangaResponse(
            items: merged,
            currentPage: page,
            hasNextPage: hasMore,
            activeProviders: activeProviders
        )
    }

    /// Deep multi-provider detail merge: combines MangaDex stats/languages, Shikimori Russian prose/licensors,
    /// AniList high-res banners/tags, and Jikan/MAL scores.
    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        if manga.source == .local { return manga }

        let initial = manga
        var working = manga

        async let dexDetailTask: Manga? = initial.mangaDexId != nil
            ? (try? await mangaDexService.fetchMangaDetails(initial))
            : nil
        async let aniDetailTask: Manga? = initial.anilistId != nil
            ? (try? await aniListService.fetchMangaDetails(initial))
            : nil
        async let shikiDetailTask: Manga? = try? await shikimoriService.fetchMangaDetails(initial)
        async let jikanDetailTask: Manga? = (initial.malId ?? initial.shikimoriId) != nil
            ? (try? await jikanService.fetchMangaDetails(initial))
            : nil

        let (dexDetailed, aniDetailed, shikiDetailed, jikanDetailed) = await (
            dexDetailTask, aniDetailTask, shikiDetailTask, jikanDetailTask
        )

        if let dexDetailed {
            working = mergeTwoManga(primary: working, incoming: dexDetailed)
        }
        if let aniDetailed {
            working = mergeTwoManga(primary: working, incoming: aniDetailed)
        }
        if let jikanDetailed {
            working = mergeTwoManga(primary: working, incoming: jikanDetailed)
        }
        if let shikiDetailed {
            working = shikimoriService.mergeEnriched(base: working, shikimori: shikiDetailed)
        }

        return working
    }

    // MARK: - Private Enrichment & Deduplication

    private func enrichItemsWithShikimori(_ items: [Manga]) async -> [Manga] {
        guard !items.isEmpty else { return [] }

        // Step 1: Ultra-fast single GraphQL batch lookup for all MangaDex items that carry a MAL/Shikimori ID!
        let knownMalIds = items.compactMap { $0.shikimoriId ?? $0.malId }
        let batchById = await shikimoriService.fetchBatchByIds(knownMalIds)

        var intermediate: [Manga] = items.map { item in
            if let mid = item.shikimoriId ?? item.malId, let shiki = batchById[mid] {
                return shikimoriService.mergeEnriched(base: item, shikimori: shiki)
            }
            return item
        }

        // Step 2: Title-based enrichment for remaining top items lacking Russian title, English title, or Russian synopsis
        await withTaskGroup(of: (Int, Manga).self) { group in
            var lookupsScheduled = 0
            for (index, item) in intermediate.enumerated() {
                let needsLocalization = (!item.hasRussianTitle || !item.hasRussianSynopsis || item.isOriginalOnlyTitle)
                if needsLocalization && lookupsScheduled < 10 {
                    lookupsScheduled += 1
                    group.addTask { [shikimoriService] in
                        guard let match = try? await shikimoriService.findBestRussianMatch(for: item) else {
                            return (index, item)
                        }
                        return (index, shikimoriService.mergeEnriched(base: item, shikimori: match))
                    }
                }
            }

            for await (idx, enriched) in group {
                intermediate[idx] = enriched
            }
        }

        return intermediate
    }

    private func crossCheckRussianAvailability(_ items: [Manga]) async -> [Manga] {
        var output = items
        await withTaskGroup(of: (Int, Manga).self) { group in
            var checks = 0
            for (index, item) in output.enumerated() {
                if item.mangaDexId == nil && item.availableTranslatedLanguages.isEmpty && checks < 6 {
                    checks += 1
                    group.addTask { [mangaDexService] in
                        let lookupTerm = item.originalTitle ?? item.romajiTitle ?? item.title
                        let candidates = await mangaDexService.quickLookupByTitle(lookupTerm)
                        let itemNorms = Set(item.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { !$0.isEmpty })
                        if let match = candidates.first(where: { cand in
                            cand.allSearchableTitles
                                .map(RussianCatalogLocalization.normalizeForMatching)
                                .contains(where: { itemNorms.contains($0) })
                        }) {
                            return (index, self.mergeTwoManga(primary: item, incoming: match))
                        }
                        return (index, item)
                    }
                }
            }
            for await (idx, updated) in group {
                output[idx] = updated
            }
        }
        return output
    }

    private func mergeMultiProviderResults(
        primary: [Manga],
        secondaryBatches: [[Manga]],
        availabilityFilter: TranslationAvailabilityFilter,
        language: ContentLanguage
    ) -> [Manga] {
        var merged: [Manga] = []
        var normIndexMap: [String: Int] = [:]
        var translitIndexMap: [String: Int] = [:]
        var malIdIndexMap: [Int: Int] = [:]
        var dexIdIndexMap: [String: Int] = [:]

        func register(_ item: Manga) {
            // Check exact ID matches first (mangaDexId or malId/shikimoriId),
            // then exact normalized title, then transliteration-folded key ("Toukyou Ghoul" == "Tokyo Ghoul").
            var existingIdx: Int? = nil
            if let dexId = item.mangaDexId, let idx = dexIdIndexMap[dexId] {
                existingIdx = idx
            } else if let mid = item.malId ?? item.shikimoriId, let idx = malIdIndexMap[mid] {
                existingIdx = idx
            } else {
                let norms = item.allSearchableTitles
                    .map(RussianCatalogLocalization.normalizeForMatching)
                    .filter { $0.count >= 3 }
                for norm in norms {
                    if let idx = normIndexMap[norm] {
                        existingIdx = idx
                        break
                    }
                }
                if existingIdx == nil {
                    let translits = item.allSearchableTitles
                        .filter { !TitleLocalizationEngine.containsCJKOrHangul($0) }
                        .map(TitleLocalizationEngine.canonicalTransliterationKey)
                        .filter { $0.count >= 5 }
                    for key in translits {
                        if let idx = translitIndexMap[key] {
                            existingIdx = idx
                            break
                        }
                    }
                }
            }

            if let idx = existingIdx {
                let updated = mergeTwoManga(primary: merged[idx], incoming: item)
                merged[idx] = updated
                indexKeys(for: updated, at: idx)
            } else {
                let newIdx = merged.count
                merged.append(item)
                indexKeys(for: item, at: newIdx)
            }
        }

        func indexKeys(for item: Manga, at idx: Int) {
            if let dexId = item.mangaDexId { dexIdIndexMap[dexId] = idx }
            if let mid = item.malId ?? item.shikimoriId { malIdIndexMap[mid] = idx }
            for title in item.allSearchableTitles {
                let norm = RussianCatalogLocalization.normalizeForMatching(title)
                if norm.count >= 3 && normIndexMap[norm] == nil {
                    normIndexMap[norm] = idx
                }
                if !TitleLocalizationEngine.containsCJKOrHangul(title) {
                    let tKey = TitleLocalizationEngine.canonicalTransliterationKey(title)
                    if tKey.count >= 5 && translitIndexMap[tKey] == nil {
                        translitIndexMap[tKey] = idx
                    }
                }
            }
        }

        for item in primary { register(item) }
        for batch in secondaryBatches {
            for item in batch { register(item) }
        }

        // Apply translation availability filter accurately
        switch availabilityFilter {
        case .withTranslatedChapters:
            merged = merged.filter { item in
                item.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
                    || (language == .russian && item.hasVerifiedRussianChapters)
            }
        case .russianLicensed:
            merged = merged.filter { !$0.russianLicensors.isEmpty }
        case .allCatalog:
            break
        }

        // Rank: verified target language chapters first -> Russian title present -> higher rating -> popularity
        return merged.sorted { lhs, rhs in
            let lHasLang = lhs.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
            let rHasLang = rhs.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
            if lHasLang != rHasLang { return lHasLang && !rHasLang }
            if lhs.hasRussianTitle != rhs.hasRussianTitle { return lhs.hasRussianTitle && !rhs.hasRussianTitle }
            if lhs.contributingSources.count != rhs.contributingSources.count {
                return lhs.contributingSources.count > rhs.contributingSources.count
            }
            return (lhs.averageRating ?? 0) > (rhs.averageRating ?? 0)
        }
    }

    func mergeTwoManga(primary: Manga, incoming: Manga) -> Manga {
        let resolvedTitles = TitleLocalizationEngine.resolveTitle(
            russianCandidates: [primary.russianTitle, incoming.russianTitle],
            englishCandidates: [primary.englishTitle, incoming.englishTitle],
            romajiTitle: primary.romajiTitle ?? incoming.romajiTitle,
            originalFallback: primary.originalTitle ?? incoming.originalTitle,
            nativeTitle: primary.nativeTitle ?? incoming.nativeTitle
        )

        let bestRuSynopsis: String
        let hasRuSyn: Bool
        if primary.hasRussianSynopsis && !primary.synopsis.isEmpty {
            bestRuSynopsis = primary.synopsis
            hasRuSyn = true
        } else if incoming.hasRussianSynopsis && !incoming.synopsis.isEmpty {
            bestRuSynopsis = incoming.synopsis
            hasRuSyn = true
        } else {
            bestRuSynopsis = ""
            hasRuSyn = false
        }

        let bestEnSynopsis = primary.englishSynopsis ?? incoming.englishSynopsis
        let langs = (primary.availableTranslatedLanguages + incoming.availableTranslatedLanguages).uniqued()
        let licensors = (primary.russianLicensors + incoming.russianLicensors).uniqued()
        let sources = (primary.contributingSources + incoming.contributingSources).uniqued()

        return Manga(
            id: primary.mangaDexId != nil ? primary.id : (incoming.mangaDexId != nil ? incoming.id : primary.id),
            source: primary.source,
            contributingSources: sources,
            shikimoriId: primary.shikimoriId ?? incoming.shikimoriId,
            malId: primary.malId ?? incoming.malId,
            anilistId: primary.anilistId ?? incoming.anilistId,
            mangaDexId: primary.mangaDexId ?? incoming.mangaDexId,
            title: resolvedTitles.displayTitle,
            russianTitle: resolvedTitles.russianTitle,
            englishTitle: resolvedTitles.englishTitle,
            originalTitle: resolvedTitles.originalTitle,
            romajiTitle: resolvedTitles.romajiTitle,
            nativeTitle: resolvedTitles.nativeTitle,
            alternativeTitles: (primary.alternativeTitles + incoming.alternativeTitles).uniqued(),
            synopsis: bestRuSynopsis,
            englishSynopsis: bestEnSynopsis,
            fallbackOriginalSynopsis: bestEnSynopsis ?? primary.fallbackOriginalSynopsis ?? incoming.fallbackOriginalSynopsis,
            hasRussianSynopsis: hasRuSyn,
            availableTranslatedLanguages: langs,
            verifiedRussianChapterCount: primary.verifiedRussianChapterCount ?? incoming.verifiedRussianChapterCount,
            russianLicensors: licensors,
            coverURL: primary.coverURL ?? incoming.coverURL,
            bannerURL: primary.bannerURL ?? incoming.bannerURL,
            authors: TitleLocalizationEngine.preferLocalizedCreators(primary: primary.authors, secondary: incoming.authors),
            artists: TitleLocalizationEngine.preferLocalizedCreators(primary: primary.artists, secondary: incoming.artists),
            genres: (primary.genres + incoming.genres).uniqued(),
            tags: (primary.tags + incoming.tags).uniqued(),
            releaseYear: primary.releaseYear ?? incoming.releaseYear,
            status: primary.status != .unknown ? primary.status : incoming.status,
            category: primary.source == .mangaDex ? primary.category : incoming.category,
            averageRating: primary.averageRating ?? incoming.averageRating,
            popularityCount: max(primary.popularityCount ?? 0, incoming.popularityCount ?? 0) > 0
                ? max(primary.popularityCount ?? 0, incoming.popularityCount ?? 0)
                : nil,
            totalChapters: primary.totalChapters ?? incoming.totalChapters,
            totalVolumes: primary.totalVolumes ?? incoming.totalVolumes,
            externalLinks: (primary.externalLinks + incoming.externalLinks).uniqued(),
            updatedAt: primary.updatedAt ?? incoming.updatedAt
        )
    }
}
