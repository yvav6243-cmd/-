import Foundation

final class CompositeMangaService {
    private let shikimoriService: ShikimoriMetadataService
    private let mangaDexService: MangaDexMetadataService
    private let aniListService: AniListMetadataService

    init(
        shikimoriService: ShikimoriMetadataService = ShikimoriMetadataService(),
        mangaDexService: MangaDexMetadataService = MangaDexMetadataService(),
        aniListService: AniListMetadataService = AniListMetadataService()
    ) {
        self.shikimoriService = shikimoriService
        self.mangaDexService = mangaDexService
        self.aniListService = aniListService
    }

    func fetchDiscoverySection(
        _ section: DiscoveryFeedSection,
        preferredSource: MetadataSourceKind,
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 16
    ) async throws -> PaginatedMangaResponse {
        // When Russian is requested, fetch titles verified to have Russian chapters on MangaDex
        // and enrich them with Shikimori's curated Russian titles, synopses, and genres.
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
                    hasNextPage: dexResponse.hasNextPage
                )
            }
        } catch let error as NetworkError where error.isOfflineError {
            throw error
        } catch {
            // Fall through to Shikimori Russian catalog
        }

        return try await shikimoriService.fetchDiscoverySection(
            section,
            language: language,
            page: page,
            perPage: perPage
        )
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
            // Fall through to Shikimori recommendations
        }

        return try await shikimoriService.fetchRecommendations(
            preferredGenres: preferredGenres,
            language: language,
            page: page,
            perPage: perPage
        )
    }

    func searchManga(
        filters: SearchFilters,
        preferredSource: MetadataSourceKind,
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        let trimmedQuery = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Browse without text query: prioritize MangaDex stream with chapters in selected language + Shikimori Russian metadata
        if trimmedQuery.isEmpty && filters.requireTranslatedChapters {
            let dexResult = try await mangaDexService.searchManga(
                filters: filters,
                page: page,
                perPage: perPage
            )
            let enriched = await enrichItemsWithShikimori(dexResult.items)
            return PaginatedMangaResponse(
                items: enriched,
                currentPage: dexResult.currentPage,
                hasNextPage: dexResult.hasNextPage
            )
        }

        // Parallel search across Shikimori (Russian/Romaji/Alternative titles) and MangaDex (Russian/Original titles & chapter availability)
        async let shikiTask: PaginatedMangaResponse? = try? await shikimoriService.searchManga(
            filters: filters,
            page: page,
            perPage: perPage
        )
        async let dexTask: PaginatedMangaResponse? = try? await mangaDexService.searchManga(
            filters: filters,
            page: page,
            perPage: perPage
        )

        let (shikiResult, dexResult) = await (shikiTask, dexTask)

        if shikiResult == nil && dexResult == nil {
            // Surface real network error if both failed
            return try await mangaDexService.searchManga(filters: filters, page: page, perPage: perPage)
        }

        var dexItems = dexResult?.items ?? []
        let shikiItems = shikiResult?.items ?? []

        // If user searched by a Russian alias recognized by Shikimori (e.g. "Истребитель демонов"),
        // also query MangaDex using Shikimori's canonical original title so Russian chapters are found!
        if !trimmedQuery.isEmpty, dexItems.isEmpty, let topShiki = shikiItems.first,
           let canonical = topShiki.romajiTitle ?? topShiki.originalTitle {
            var aliasFilters = filters
            aliasFilters.query = canonical
            if let extraDex = try? await mangaDexService.searchManga(filters: aliasFilters, page: 1, perPage: 12) {
                dexItems.append(contentsOf: extraDex.items)
            }
        }

        let merged = mergeSearchLists(
            mangaDexItems: dexItems,
            shikimoriItems: shikiItems,
            requireChaptersInLanguage: filters.requireTranslatedChapters,
            language: filters.language
        )

        let hasMore = (dexResult?.hasNextPage ?? false) || (shikiResult?.hasNextPage ?? false)
        return PaginatedMangaResponse(items: merged, currentPage: page, hasNextPage: hasMore)
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        if manga.source == .local { return manga }

        var working = manga

        if working.mangaDexId != nil {
            if let dexDetailed = try? await mangaDexService.fetchMangaDetails(working) {
                working = dexDetailed
            }
        }

        if working.anilistId != nil {
            if let aniDetailed = try? await aniListService.fetchMangaDetails(working) {
                working = aniDetailed
            }
        }

        // Always enrich with Shikimori so Russian title, Russian description, Russian genres & licensors are populated
        if let shikiDetailed = try? await shikimoriService.fetchMangaDetails(working) {
            working = shikiDetailed
        }

        return working
    }

    private func enrichItemsWithShikimori(_ items: [Manga]) async -> [Manga] {
        await withTaskGroup(of: (Int, Manga).self) { group in
            for (index, item) in items.enumerated() {
                // Only hit Shikimori if item is missing a Russian title or Russian synopsis, capped to keep requests fast
                let needsEnrichment = (!item.hasRussianTitle || !item.hasRussianSynopsis) && index < 10
                group.addTask { [shikimoriService] in
                    guard needsEnrichment,
                          let match = try? await shikimoriService.findBestRussianMatch(for: item) else {
                        return (index, item)
                    }
                    return (index, shikimoriService.mergeEnriched(base: item, shikimori: match))
                }
            }

            var ordered = Array<Manga?>(repeating: nil, count: items.count)
            for await (idx, enrichedManga) in group {
                ordered[idx] = enrichedManga
            }
            return ordered.compactMap { $0 }
        }
    }

    private func mergeSearchLists(
        mangaDexItems: [Manga],
        shikimoriItems: [Manga],
        requireChaptersInLanguage: Bool,
        language: ContentLanguage
    ) -> [Manga] {
        var combined: [Manga] = []
        var matchedShikiIndices: Set<Int> = []

        for dexItem in mangaDexItems {
            let dexNorms = Set(dexItem.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { !$0.isEmpty })

            if let matchIdx = shikimoriItems.indices.first(where: { idx in
                guard !matchedShikiIndices.contains(idx) else { return false }
                let shikiNorms = shikimoriItems[idx].allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching)
                return shikiNorms.contains(where: { dexNorms.contains($0) })
            }) {
                matchedShikiIndices.insert(matchIdx)
                combined.append(shikimoriService.mergeEnriched(base: dexItem, shikimori: shikimoriItems[matchIdx]))
            } else {
                combined.append(dexItem)
            }
        }

        if !requireChaptersInLanguage {
            for (idx, shikiItem) in shikimoriItems.enumerated() where !matchedShikiIndices.contains(idx) {
                combined.append(shikiItem)
            }
        } else if combined.isEmpty {
            // If MangaDex returned nothing (e.g. title has no hosted chapters), only include items if user didn't strictly restrict
            // When requireChaptersInLanguage is true, keep empty so user gets honest "no Russian chapters matching query" feedback
            // unless language filter is relaxed.
        }

        // Prioritize titles that have both a Russian title AND verified chapters in target language
        return combined.sorted { lhs, rhs in
            let lHasLang = lhs.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
            let rHasLang = rhs.availableTranslatedLanguages.contains(where: { $0.lowercased() == language.rawValue })
            if lHasLang != rHasLang { return lHasLang && !rHasLang }
            if lhs.hasRussianTitle != rhs.hasRussianTitle { return lhs.hasRussianTitle && !rhs.hasRussianTitle }
            return false
        }
    }
}
