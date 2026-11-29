import Foundation

/// Short-lived TTL metadata cache for enriched multi-provider `Manga` details so reopening detail screens
/// avoids redundant 6-provider fan-out network calls while allowing pull-to-refresh bypass.
actor CompositeMetadataCache {
    private struct Entry {
        let manga: Manga
        let expiresAt: Date
    }

    private var byKey: [String: Entry] = [:]
    private let ttlSeconds: TimeInterval

    init(ttlSeconds: TimeInterval = 300) {
        self.ttlSeconds = ttlSeconds
    }

    func get(key: String) -> Manga? {
        guard let entry = byKey[key] else { return nil }
        if entry.expiresAt <= Date() {
            byKey.removeValue(forKey: key)
            return nil
        }
        return entry.manga
    }

    func set(key: String, manga: Manga) {
        byKey[key] = Entry(manga: manga, expiresAt: Date().addingTimeInterval(ttlSeconds))
        if byKey.count > 120 {
            let now = Date()
            byKey = byKey.filter { $0.value.expiresAt > now }
        }
    }

    func removeAll() {
        byKey.removeAll()
    }
}

/// Multi-provider catalog orchestrator combining 6 legitimate public APIs with independent fault isolation:
/// - Shikimori (authoritative Russian titles, synopses, genres, authors & Russian licensors)
/// - MangaDex (verified Russian/English chapters, external official links, Bayesian ratings)
/// - AniList (global catalog, high-res banners & official platform links: WEBTOON, Tapas, MANGA Plus)
/// - Jikan / MyAnimeList (catalog completeness, scores & MAL cross-IDs)
/// - Kitsu (JSON:API v2 catalog, banners & paginated chapter counts)
/// - MangaUpdates (series release tracking, publishers & verified official links: Tapas, Comikey, INKR, K MANGA)
final class CompositeMangaService {
    private let shikimoriService: ShikimoriMetadataService
    private let mangaDexService: MangaDexMetadataService
    private let aniListService: AniListMetadataService
    private let jikanService: JikanMetadataService
    private let kitsuService: KitsuMetadataService
    private let mangaUpdatesService: MangaUpdatesService
    private let metadataCache = CompositeMetadataCache()

    init(
        shikimoriService: ShikimoriMetadataService = ShikimoriMetadataService(),
        mangaDexService: MangaDexMetadataService = MangaDexMetadataService(),
        aniListService: AniListMetadataService = AniListMetadataService(),
        jikanService: JikanMetadataService = JikanMetadataService(),
        kitsuService: KitsuMetadataService = KitsuMetadataService(),
        mangaUpdatesService: MangaUpdatesService = MangaUpdatesService()
    ) {
        self.shikimoriService = shikimoriService
        self.mangaDexService = mangaDexService
        self.aniListService = aniListService
        self.jikanService = jikanService
        self.kitsuService = kitsuService
        self.mangaUpdatesService = mangaUpdatesService
    }

    func clearMetadataCache() async {
        await metadataCache.removeAll()
    }

    func fetchDiscoverySection(
        _ section: DiscoveryFeedSection,
        preferredSource: MetadataSourceKind,
        language: ContentLanguage = .russian,
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        page: Int = 1,
        perPage: Int = 16
    ) async throws -> PaginatedMangaResponse {
        // Primary: verified translated stream from MangaDex + Shikimori Russian metadata enrichment
        if enabledProviders.contains(.mangaDex) {
            do {
                let dexResponse = try await mangaDexService.fetchDiscoverySection(
                    section,
                    language: language,
                    page: page,
                    perPage: perPage
                )
                if !dexResponse.items.isEmpty {
                    let enriched = enabledProviders.contains(.shikimori)
                        ? await enrichItemsWithShikimori(dexResponse.items)
                        : dexResponse.items
                    return PaginatedMangaResponse(
                        items: enriched,
                        currentPage: dexResponse.currentPage,
                        hasNextPage: dexResponse.hasNextPage,
                        activeProviders: enabledProviders.contains(.shikimori) ? [.mangaDex, .shikimori] : [.mangaDex]
                    )
                }
            } catch let error as NetworkError where error.isOfflineError {
                throw error
            } catch {
                // Fault-isolated fallback to remaining enabled providers
            }
        }

        if enabledProviders.contains(.shikimori),
           let shiki = try? await shikimoriService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage),
           !shiki.items.isEmpty {
            return shiki
        }

        if enabledProviders.contains(.aniList),
           let ani = try? await aniListService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage),
           !ani.items.isEmpty {
            return ani
        }

        if enabledProviders.contains(.kitsu),
           let kitsu = try? await kitsuService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage),
           !kitsu.items.isEmpty {
            return kitsu
        }

        if enabledProviders.contains(.mangaUpdates),
           let mu = try? await mangaUpdatesService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage),
           !mu.items.isEmpty {
            return mu
        }

        return try await jikanService.fetchDiscoverySection(section, language: language, page: page, perPage: perPage)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        preferredSource: MetadataSourceKind,
        language: ContentLanguage = .russian,
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        if enabledProviders.contains(.mangaDex) {
            do {
                let dexItems = try await mangaDexService.fetchRecommendations(
                    preferredGenres: preferredGenres,
                    language: language,
                    page: page,
                    perPage: perPage
                )
                if !dexItems.isEmpty {
                    return enabledProviders.contains(.shikimori)
                        ? await enrichItemsWithShikimori(dexItems)
                        : dexItems
                }
            } catch let error as NetworkError where error.isOfflineError {
                throw error
            } catch {
                // Independent fallback
            }
        }

        if enabledProviders.contains(.shikimori),
           let shiki = try? await shikimoriService.fetchRecommendations(
            preferredGenres: preferredGenres,
            language: language,
            page: page,
            perPage: perPage
           ), !shiki.isEmpty {
            return shiki
        }

        if enabledProviders.contains(.kitsu),
           let kitsu = try? await kitsuService.fetchRecommendations(
            preferredGenres: preferredGenres,
            language: language,
            page: page,
            perPage: perPage
           ), !kitsu.isEmpty {
            return kitsu
        }

        return try await aniListService.fetchRecommendations(
            preferredGenres: preferredGenres,
            language: language,
            page: page,
            perPage: perPage
        )
    }

    /// Searches across all enabled legitimate providers concurrently (up to 6: MangaDex, Shikimori, AniList,
    /// Jikan/MAL, Kitsu, MangaUpdates) with independent error isolation and cross-script alias expansion.
    func searchManga(
        filters: SearchFilters,
        preferredSource: MetadataSourceKind,
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        let trimmedQuery = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Browse mode without text query
        if trimmedQuery.isEmpty {
            if filters.availabilityFilter == .withTranslatedChapters && enabledProviders.contains(.mangaDex) {
                let dexResult = try await mangaDexService.searchManga(
                    filters: filters,
                    page: page,
                    perPage: perPage
                )
                let enriched = enabledProviders.contains(.shikimori)
                    ? await enrichItemsWithShikimori(dexResult.items)
                    : dexResult.items
                return PaginatedMangaResponse(
                    items: enriched,
                    currentPage: dexResult.currentPage,
                    hasNextPage: dexResult.hasNextPage,
                    activeProviders: enabledProviders.contains(.shikimori) ? [.mangaDex, .shikimori] : [.mangaDex]
                )
            } else if filters.availabilityFilter == .russianLicensed && enabledProviders.contains(.shikimori) {
                let shikiResult = try await shikimoriService.searchManga(
                    filters: filters,
                    page: page,
                    perPage: 40
                )
                let licensedOnly = shikiResult.items.filter { !$0.russianLicensors.isEmpty }
                let verified = enabledProviders.contains(.mangaDex)
                    ? await crossCheckRussianAvailability(Array(licensedOnly.prefix(16)))
                    : Array(licensedOnly.prefix(16))
                return PaginatedMangaResponse(
                    items: verified,
                    currentPage: shikiResult.currentPage,
                    hasNextPage: shikiResult.hasNextPage,
                    activeProviders: [.shikimori, .mangaDex]
                )
            } else {
                // Multi-catalog browse across enabled sources with fault isolation
                async let dexTask = enabledProviders.contains(.mangaDex)
                    ? (try? await mangaDexService.searchManga(filters: filters, page: page, perPage: 16)) : nil
                async let shikiTask = enabledProviders.contains(.shikimori)
                    ? (try? await shikimoriService.searchManga(filters: filters, page: page, perPage: 16)) : nil
                async let kitsuTask = enabledProviders.contains(.kitsu)
                    ? (try? await kitsuService.searchManga(filters: filters, page: page, perPage: 12)) : nil
                let (dexRes, shikiRes, kitsuRes) = await (dexTask, shikiTask, kitsuTask)

                let dexEnriched = enabledProviders.contains(.shikimori)
                    ? await enrichItemsWithShikimori(dexRes?.items ?? [])
                    : (dexRes?.items ?? [])
                let merged = mergeMultiProviderResults(
                    primary: dexEnriched,
                    secondaryBatches: [shikiRes?.items ?? [], kitsuRes?.items ?? []],
                    availabilityFilter: filters.availabilityFilter,
                    language: filters.language
                )
                var providers: [MetadataSourceKind] = []
                if dexRes != nil { providers.append(.mangaDex) }
                if shikiRes != nil { providers.append(.shikimori) }
                if kitsuRes != nil { providers.append(.kitsu) }
                return PaginatedMangaResponse(
                    items: merged,
                    currentPage: page,
                    hasNextPage: (dexRes?.hasNextPage ?? false) || (shikiRes?.hasNextPage ?? false) || (kitsuRes?.hasNextPage ?? false),
                    activeProviders: providers
                )
            }
        }

        // Active text search across ALL enabled metadata providers concurrently!
        // Supports Russian, English, Japanese (Kana/Kanji), Korean (Hangul), Chinese (Hanzi), acronyms (e.g. "ORV"), and transliterations.
        let isCyrillicQuery = RussianCatalogLocalization.containsCyrillic(trimmedQuery)
        let isNativeCJKOrHangulQuery = TitleLocalizationEngine.containsCJKOrHangul(trimmedQuery)

        // When the user searches explicitly by title, query MangaDex across its FULL catalog (not restricted to
        // `hasAvailableChapters=true`) so DMCA-affected or licensed manhwa (e.g. Omniscient Reader, Solo Leveling)
        // are NEVER silently hidden from search results.
        var dexSearchFiltersDraft = filters
        dexSearchFiltersDraft.availabilityFilter = .allCatalog
        let dexSearchFilters = dexSearchFiltersDraft

        async let dexTask: PaginatedMangaResponse? = enabledProviders.contains(.mangaDex)
            ? (try? await mangaDexService.searchManga(filters: dexSearchFilters, page: page, perPage: perPage)) : nil
        async let shikiTask: PaginatedMangaResponse? = enabledProviders.contains(.shikimori)
            ? (try? await shikimoriService.searchManga(filters: filters, page: page, perPage: perPage)) : nil
        async let aniListTask: PaginatedMangaResponse? = (!isCyrillicQuery && enabledProviders.contains(.aniList))
            ? (try? await aniListService.searchManga(filters: filters, page: page, perPage: 16)) : nil
        async let jikanTask: PaginatedMangaResponse? = (!isCyrillicQuery && enabledProviders.contains(.jikan))
            ? (try? await jikanService.searchManga(filters: filters, page: page, perPage: 14)) : nil
        async let kitsuTask: PaginatedMangaResponse? = (!isCyrillicQuery && enabledProviders.contains(.kitsu))
            ? (try? await kitsuService.searchManga(filters: filters, page: page, perPage: 12)) : nil
        async let muTask: PaginatedMangaResponse? = (!isCyrillicQuery && enabledProviders.contains(.mangaUpdates))
            ? (try? await mangaUpdatesService.searchManga(filters: filters, page: page, perPage: 12)) : nil

        let (dexResult, shikiResult, aniResult, jikanResult, kitsuResult, muResult) = await (
            dexTask, shikiTask, aniListTask, jikanTask, kitsuTask, muTask
        )

        if dexResult == nil && shikiResult == nil && aniResult == nil
            && jikanResult == nil && kitsuResult == nil && muResult == nil {
            return try await mangaDexService.searchManga(filters: dexSearchFilters, page: page, perPage: perPage)
        }

        var dexItems = dexResult?.items ?? []
        var shikiItems = shikiResult?.items ?? []
        var aniItems = aniResult?.items ?? []
        var jikanItems = jikanResult?.items ?? []
        var kitsuItems = kitsuResult?.items ?? []
        var muItems = muResult?.items ?? []

        // Cross-alias expansion runs on page 1 ONLY (so infinite scroll pagination on page 2+ doesn't re-fetch page 1):
        // 1) Russian query -> expand Shikimori/MangaDex canonical English/Romaji title to all other enabled providers
        // 2) Japanese/Korean/Chinese query -> expand MangaDex/AniList/Kitsu canonical title to Shikimori, MAL, MangaUpdates & Kitsu
        // 3) Short acronym or partial Latin query (e.g. "ORV") -> expand top matched canonical English title to sparse providers
        if page == 1 && isCyrillicQuery {
            let cyrSeeds = shikiItems + dexItems
            let canonicalTerms = cyrSeeds.prefix(3)
                .compactMap { $0.englishTitle ?? $0.romajiTitle ?? $0.originalTitle }
                .filter { !RussianCatalogLocalization.containsCyrillic($0) }
                .uniqued()

            if let topCanonical = canonicalTerms.first {
                var draftFilters = dexSearchFilters
                draftFilters.query = topCanonical
                let expandedFilters = draftFilters
                let shouldExpandShiki = enabledProviders.contains(.shikimori) && shikiItems.isEmpty

                async let extraDexTask = enabledProviders.contains(.mangaDex)
                    ? (try? await mangaDexService.searchManga(filters: expandedFilters, page: 1, perPage: 12)) : nil
                async let extraShikiTask = shouldExpandShiki
                    ? (try? await shikimoriService.searchManga(filters: expandedFilters, page: 1, perPage: 8)) : nil
                async let extraAniTask = enabledProviders.contains(.aniList)
                    ? (try? await aniListService.searchManga(filters: expandedFilters, page: 1, perPage: 8)) : nil
                async let extraJikanTask = enabledProviders.contains(.jikan)
                    ? (try? await jikanService.searchManga(filters: expandedFilters, page: 1, perPage: 8)) : nil
                async let extraKitsuTask = enabledProviders.contains(.kitsu)
                    ? (try? await kitsuService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil
                async let extraMuTask = enabledProviders.contains(.mangaUpdates)
                    ? (try? await mangaUpdatesService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil

                let (extraDex, extraShiki, extraAni, extraJikan, extraKitsu, extraMu) = await (
                    extraDexTask, extraShikiTask, extraAniTask, extraJikanTask, extraKitsuTask, extraMuTask
                )
                if let extraDex { dexItems.append(contentsOf: extraDex.items) }
                if let extraShiki { shikiItems.append(contentsOf: extraShiki.items) }
                if let extraAni { aniItems.append(contentsOf: extraAni.items) }
                if let extraJikan { jikanItems.append(contentsOf: extraJikan.items) }
                if let extraKitsu { kitsuItems.append(contentsOf: extraKitsu.items) }
                if let extraMu { muItems.append(contentsOf: extraMu.items) }
            }
        } else if page == 1 && isNativeCJKOrHangulQuery {
            let seedItems = dexItems + aniItems + kitsuItems
            let canonicalTerms = seedItems.prefix(3)
                .compactMap { $0.englishTitle ?? $0.romajiTitle }
                .filter { !TitleLocalizationEngine.containsCJKOrHangul($0) }
                .uniqued()

            if let topCanonical = canonicalTerms.first {
                var draftFilters = dexSearchFilters
                draftFilters.query = topCanonical
                let expandedFilters = draftFilters
                let shouldExpandDex = enabledProviders.contains(.mangaDex) && dexItems.isEmpty
                let shouldExpandKitsu = enabledProviders.contains(.kitsu) && kitsuItems.isEmpty

                async let extraDexTask = shouldExpandDex
                    ? (try? await mangaDexService.searchManga(filters: expandedFilters, page: 1, perPage: 10)) : nil
                async let extraShikiTask = enabledProviders.contains(.shikimori)
                    ? (try? await shikimoriService.searchManga(filters: expandedFilters, page: 1, perPage: 10)) : nil
                async let extraJikanTask = enabledProviders.contains(.jikan)
                    ? (try? await jikanService.searchManga(filters: expandedFilters, page: 1, perPage: 8)) : nil
                async let extraKitsuTask = shouldExpandKitsu
                    ? (try? await kitsuService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil
                async let extraMuTask = enabledProviders.contains(.mangaUpdates)
                    ? (try? await mangaUpdatesService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil

                let (extraDex, extraShiki, extraJikan, extraKitsu, extraMu) = await (
                    extraDexTask, extraShikiTask, extraJikanTask, extraKitsuTask, extraMuTask
                )
                if let extraDex { dexItems.append(contentsOf: extraDex.items) }
                if let extraShiki { shikiItems.append(contentsOf: extraShiki.items) }
                if let extraJikan { jikanItems.append(contentsOf: extraJikan.items) }
                if let extraKitsu { kitsuItems.append(contentsOf: extraKitsu.items) }
                if let extraMu { muItems.append(contentsOf: extraMu.items) }
            }
        } else if page == 1 {
            // Acronym / short Latin alias expansion (e.g. "ORV" -> "Omniscient Reader's Viewpoint"):
            // If top-ranked seed has a fuller canonical English title that differs from the query, expand to sparse providers.
            let allInitial = aniItems + dexItems + shikiItems + kitsuItems + muItems + jikanItems
            let normQuery = RussianCatalogLocalization.normalizeForMatching(trimmedQuery)
            if let topSeed = allInitial.max(by: {
                TitleMatchingHelper.queryRelevanceScore(manga: $0, query: trimmedQuery)
                    < TitleMatchingHelper.queryRelevanceScore(manga: $1, query: trimmedQuery)
            }),
               TitleMatchingHelper.queryRelevanceScore(manga: topSeed, query: trimmedQuery) >= 300,
               let canonical = topSeed.englishTitle ?? topSeed.romajiTitle,
               RussianCatalogLocalization.normalizeForMatching(canonical) != normQuery,
               normQuery.count <= 6 || shikiItems.isEmpty || muItems.isEmpty {
                var draftFilters = dexSearchFilters
                draftFilters.query = canonical
                let expandedFilters = draftFilters

                let needShiki = enabledProviders.contains(.shikimori) && !shikiItems.contains(where: { TitleMatchingHelper.matchScore(candidate: $0, target: topSeed) >= 160 })
                let needDex = enabledProviders.contains(.mangaDex) && !dexItems.contains(where: { TitleMatchingHelper.matchScore(candidate: $0, target: topSeed) >= 160 })
                let needMu = enabledProviders.contains(.mangaUpdates) && !muItems.contains(where: { TitleMatchingHelper.matchScore(candidate: $0, target: topSeed) >= 160 })
                let needKitsu = enabledProviders.contains(.kitsu) && !kitsuItems.contains(where: { TitleMatchingHelper.matchScore(candidate: $0, target: topSeed) >= 160 })

                if needShiki || needDex || needMu || needKitsu {
                    async let extraShikiTask = needShiki
                        ? (try? await shikimoriService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil
                    async let extraDexTask = needDex
                        ? (try? await mangaDexService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil
                    async let extraMuTask = needMu
                        ? (try? await mangaUpdatesService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil
                    async let extraKitsuTask = needKitsu
                        ? (try? await kitsuService.searchManga(filters: expandedFilters, page: 1, perPage: 6)) : nil

                    let (extraShiki, extraDex, extraMu, extraKitsu) = await (
                        extraShikiTask, extraDexTask, extraMuTask, extraKitsuTask
                    )
                    if let extraShiki { shikiItems.append(contentsOf: extraShiki.items) }
                    if let extraDex { dexItems.append(contentsOf: extraDex.items) }
                    if let extraMu { muItems.append(contentsOf: extraMu.items) }
                    if let extraKitsu { kitsuItems.append(contentsOf: extraKitsu.items) }
                }
            }
        }

        // Unify across all 6 providers with cross-ID, normalized, transliteration & safe prefix/token matching
        var merged = mergeMultiProviderResults(
            primary: dexItems,
            secondaryBatches: [shikiItems, aniItems, jikanItems, kitsuItems, muItems],
            availabilityFilter: filters.availabilityFilter,
            language: filters.language,
            activeSearchQuery: trimmedQuery
        )

        // Post-merge Shikimori batch enrichment: ensures items originating from AniList/Jikan/Kitsu/MU/MangaDex
        // all receive verified Russian titles, descriptions, genres, and Russian licensors!
        if enabledProviders.contains(.shikimori) && !merged.isEmpty {
            merged = await enrichItemsWithShikimori(merged)
        }

        if enabledProviders.contains(.mangaDex) {
            merged = await crossCheckRussianAvailability(merged)
        }

        var activeProviders: [MetadataSourceKind] = []
        if !dexItems.isEmpty { activeProviders.append(.mangaDex) }
        if !shikiItems.isEmpty { activeProviders.append(.shikimori) }
        if !aniItems.isEmpty { activeProviders.append(.aniList) }
        if !jikanItems.isEmpty { activeProviders.append(.jikan) }
        if !kitsuItems.isEmpty { activeProviders.append(.kitsu) }
        if !muItems.isEmpty { activeProviders.append(.mangaUpdates) }

        let hasMore = (dexResult?.hasNextPage ?? false)
            || (shikiResult?.hasNextPage ?? false)
            || (aniResult?.hasNextPage ?? false)
            || (kitsuResult?.hasNextPage ?? false)
            || (muResult?.hasNextPage ?? false)

        return PaginatedMangaResponse(
            items: merged,
            currentPage: page,
            hasNextPage: hasMore,
            activeProviders: activeProviders
        )
    }

    /// Deep multi-provider detail merge across all enabled providers:
    /// combines MangaDex languages/stats, Shikimori Russian prose/licensors, AniList banners/official links (by AniList ID, MAL ID, or title),
    /// Jikan/MAL scores, Kitsu banners/chapter counts, and MangaUpdates official platform links & publishers.
    func fetchMangaDetails(
        _ manga: Manga,
        enabledProviders: Set<MetadataSourceKind> = Set(MetadataSourceKind.remoteProviders),
        forceRefresh: Bool = false
    ) async throws -> Manga {
        if manga.source == .local { return manga }

        let providerSig = enabledProviders.map(\.rawValue).sorted().joined(separator: ",")
        let cacheKey = "\(manga.id)|\(providerSig)"
        if !forceRefresh, let cached = await metadataCache.get(key: cacheKey) {
            return cached
        }

        let initial = manga
        var working = manga

        async let dexDetailTask: Manga? = enabledProviders.contains(.mangaDex)
            ? await fetchOrResolveMangaDexDetail(initial)
            : nil
        async let aniDetailTask: Manga? = enabledProviders.contains(.aniList)
            ? (try? await aniListService.fetchMangaDetails(initial))
            : nil
        async let shikiDetailTask: Manga? = enabledProviders.contains(.shikimori)
            ? (try? await shikimoriService.fetchMangaDetails(initial))
            : nil
        async let jikanDetailTask: Manga? = (enabledProviders.contains(.jikan) && (initial.malId ?? initial.shikimoriId) != nil)
            ? (try? await jikanService.fetchMangaDetails(initial))
            : nil
        async let kitsuDetailTask: Manga? = enabledProviders.contains(.kitsu)
            ? (try? await kitsuService.fetchMangaDetails(initial))
            : nil
        async let muDetailTask: Manga? = enabledProviders.contains(.mangaUpdates)
            ? (try? await mangaUpdatesService.fetchMangaDetails(initial))
            : nil

        let (dexDetailed, aniDetailed, shikiDetailed, jikanDetailed, kitsuDetailed, muDetailed) = await (
            dexDetailTask, aniDetailTask, shikiDetailTask, jikanDetailTask, kitsuDetailTask, muDetailTask
        )

        if let dexDetailed { working = mergeTwoManga(primary: working, incoming: dexDetailed) }
        if let aniDetailed { working = mergeTwoManga(primary: working, incoming: aniDetailed) }
        if let jikanDetailed { working = mergeTwoManga(primary: working, incoming: jikanDetailed) }
        if let kitsuDetailed { working = mergeTwoManga(primary: working, incoming: kitsuDetailed) }
        if let muDetailed { working = mergeTwoManga(primary: working, incoming: muDetailed) }
        if let shikiDetailed { working = shikimoriService.mergeEnriched(base: working, shikimori: shikiDetailed) }

        // Second-pass cross-ID enrichment: if first round discovered a MAL/Shikimori ID or AniList ID that wasn't on `initial`,
        // immediately pull missing Russian metadata (Shikimori) or official platform links (AniList)!
        let newlyFoundMal = (initial.malId ?? initial.shikimoriId) == nil && (working.malId ?? working.shikimoriId) != nil
        let missingShikiRu = enabledProviders.contains(.shikimori) && (!working.hasRussianTitle || working.russianLicensors.isEmpty) && newlyFoundMal
        let missingAniLinks = enabledProviders.contains(.aniList) && working.anilistId == nil && (working.malId ?? working.shikimoriId) != nil

        if missingShikiRu || missingAniLinks {
            let snapshot = working
            async let secondShiki = missingShikiRu ? (try? await shikimoriService.fetchMangaDetails(snapshot)) : nil
            async let secondAni = missingAniLinks ? (try? await aniListService.fetchMangaDetails(snapshot)) : nil
            let (s2, a2) = await (secondShiki, secondAni)
            if let a2 { working = mergeTwoManga(primary: working, incoming: a2) }
            if let s2 { working = shikimoriService.mergeEnriched(base: working, shikimori: s2) }
        }

        await metadataCache.set(key: cacheKey, manga: working)
        return working
    }

    // MARK: - Private Enrichment & Deduplication

    private func fetchOrResolveMangaDexDetail(_ manga: Manga) async -> Manga? {
        if manga.mangaDexId != nil {
            return try? await mangaDexService.fetchMangaDetails(manga)
        }
        let queries = TitleMatchingHelper.candidateSearchQueries(for: manga)
        var best: (manga: Manga, score: Int)? = nil
        for term in queries.prefix(2) {
            let candidates = await mangaDexService.quickLookupByTitle(term)
            for cand in candidates {
                let score = TitleMatchingHelper.matchScore(candidate: cand, target: manga)
                if score >= 160, score > (best?.score ?? 0) {
                    best = (cand, score)
                }
            }
            if (best?.score ?? 0) >= 300 { break }
        }
        if let matched = best?.manga, matched.mangaDexId != nil {
            return (try? await mangaDexService.fetchMangaDetails(matched)) ?? matched
        }
        return nil
    }

    private func enrichItemsWithShikimori(_ items: [Manga]) async -> [Manga] {
        guard !items.isEmpty else { return [] }

        let knownMalIds = items.compactMap { $0.shikimoriId ?? $0.malId }
        let batchById = await shikimoriService.fetchBatchByIds(knownMalIds)

        var intermediate: [Manga] = items.map { item in
            if let mid = item.shikimoriId ?? item.malId, let shiki = batchById[mid] {
                return shikimoriService.mergeEnriched(base: item, shikimori: shiki)
            }
            return item
        }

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
                        let lookupTerm = TitleMatchingHelper.candidateSearchQueries(for: item).first ?? item.title
                        let candidates = await mangaDexService.quickLookupByTitle(lookupTerm)
                        if let match = candidates
                            .map({ ($0, TitleMatchingHelper.matchScore(candidate: $0, target: item)) })
                            .filter({ $0.1 >= 160 })
                            .max(by: { $0.1 < $1.1 })?.0 {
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

    func mergeMultiProviderResults(
        primary: [Manga],
        secondaryBatches: [[Manga]],
        availabilityFilter: TranslationAvailabilityFilter,
        language: ContentLanguage,
        activeSearchQuery: String = ""
    ) -> [Manga] {
        var merged: [Manga] = []
        var normIndexMap: [String: Int] = [:]
        var translitIndexMap: [String: Int] = [:]
        var malIdIndexMap: [Int: Int] = [:]
        var anilistIdIndexMap: [Int: Int] = [:]
        var dexIdIndexMap: [String: Int] = [:]
        var kitsuIdIndexMap: [String: Int] = [:]
        var muIdIndexMap: [Int: Int] = [:]

        func register(_ item: Manga) {
            var existingIdx: Int? = nil
            if let dexId = item.mangaDexId, let idx = dexIdIndexMap[dexId] {
                existingIdx = idx
            } else if let mid = item.malId ?? item.shikimoriId, let idx = malIdIndexMap[mid] {
                existingIdx = idx
            } else if let aid = item.anilistId, let idx = anilistIdIndexMap[aid] {
                existingIdx = idx
            } else if let kid = item.kitsuId, let idx = kitsuIdIndexMap[kid] {
                existingIdx = idx
            } else if let muid = item.mangaUpdatesId, let idx = muIdIndexMap[muid] {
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
                // Safe prefix / possessive-stripped word-subset unification across providers
                // (e.g. "Omniscient Reader" <-> "Omniscient Reader's Viewpoint" <-> "Omniscient Reader's Point of View")
                if existingIdx == nil {
                    var bestIdx: Int? = nil
                    var bestScore = 159
                    for (idx, existing) in merged.enumerated() {
                        let score = TitleMatchingHelper.matchScore(candidate: item, target: existing)
                        if score > bestScore {
                            bestScore = score
                            bestIdx = idx
                        }
                    }
                    existingIdx = bestIdx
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
            if let aid = item.anilistId { anilistIdIndexMap[aid] = idx }
            if let kid = item.kitsuId { kitsuIdIndexMap[kid] = idx }
            if let muid = item.mangaUpdatesId { muIdIndexMap[muid] = idx }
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

        let trimmedQuery = activeSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        switch availabilityFilter {
        case .withTranslatedChapters:
            if trimmedQuery.isEmpty {
                merged = merged.filter { item in
                    item.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
                        || (language == .russian && item.hasVerifiedRussianChapters)
                }
            } else {
                // During an explicit title search, keep titles with translated chapters PLUS strong direct matches
                // to the user's query so DMCA-affected or officially licensed manhwa remain discoverable with honest status badges.
                merged = merged.filter { item in
                    item.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
                        || (language == .russian && item.hasVerifiedRussianChapters)
                        || TitleMatchingHelper.queryRelevanceScore(manga: item, query: trimmedQuery) >= 200
                }
            }
        case .russianLicensed:
            merged = merged.filter { !$0.russianLicensors.isEmpty }
        case .allCatalog:
            break
        }

        return merged.sorted { lhs, rhs in
            if !trimmedQuery.isEmpty {
                let lRel = TitleMatchingHelper.queryRelevanceScore(manga: lhs, query: trimmedQuery)
                let rRel = TitleMatchingHelper.queryRelevanceScore(manga: rhs, query: trimmedQuery)
                let lTier = lRel >= 400 ? 3 : (lRel >= 250 ? 2 : (lRel >= 120 ? 1 : 0))
                let rTier = rRel >= 400 ? 3 : (rRel >= 250 ? 2 : (rRel >= 120 ? 1 : 0))
                if lTier != rTier { return lTier > rTier }
                if lhs.contributingSources.count != rhs.contributingSources.count {
                    return lhs.contributingSources.count > rhs.contributingSources.count
                }
                if lRel != rRel { return lRel > rRel }
            }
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

        let mergedChapters: Int? = {
            switch (primary.totalChapters, incoming.totalChapters) {
            case let (a?, b?): return max(a, b)
            case let (a?, nil): return a
            case let (nil, b?): return b
            case (nil, nil): return nil
            }
        }()

        let resolvedCategory: MangaCategory = {
            if primary.category != .manga { return primary.category }
            if incoming.category != .manga { return incoming.category }
            return primary.category
        }()

        return Manga(
            id: primary.mangaDexId != nil ? primary.id : (incoming.mangaDexId != nil ? incoming.id : primary.id),
            source: primary.source,
            contributingSources: sources,
            shikimoriId: primary.shikimoriId ?? incoming.shikimoriId,
            malId: primary.malId ?? incoming.malId,
            anilistId: primary.anilistId ?? incoming.anilistId,
            mangaDexId: primary.mangaDexId ?? incoming.mangaDexId,
            kitsuId: primary.kitsuId ?? incoming.kitsuId,
            mangaUpdatesId: primary.mangaUpdatesId ?? incoming.mangaUpdatesId,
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
            category: resolvedCategory,
            averageRating: primary.averageRating ?? incoming.averageRating,
            popularityCount: max(primary.popularityCount ?? 0, incoming.popularityCount ?? 0) > 0
                ? max(primary.popularityCount ?? 0, incoming.popularityCount ?? 0)
                : nil,
            totalChapters: mergedChapters,
            totalVolumes: primary.totalVolumes ?? incoming.totalVolumes,
            externalLinks: (primary.externalLinks + incoming.externalLinks).uniqued(),
            updatedAt: primary.updatedAt ?? incoming.updatedAt
        )
    }
}
