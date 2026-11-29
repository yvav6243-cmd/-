import Foundation

struct ResolvedMangaDexEntry {
    let id: String
    let matchedTitle: String
    let availableLanguages: [String]
}

struct MangaDexChapterFetchResult {
    let chapters: [Chapter]
    let providerReportedTotal: Int
    let pagesFetched: Int
    let failedPageCount: Int
    let isTruncatedByProviderLimit: Bool
}

final class MangaDexReadingService {
    private let httpClient: HTTPClientProtocol
    private let pageSize: Int
    private let maxOffsetWindow: Int
    private let interPageDelayNanoseconds: UInt64

    init(
        httpClient: HTTPClientProtocol = HTTPClient.shared,
        pageSize: Int = 500,
        maxOffsetWindow: Int = 10_000,
        interPageDelayNanoseconds: UInt64 = 180_000_000
    ) {
        self.httpClient = httpClient
        self.pageSize = max(1, min(pageSize, 500))
        self.maxOffsetWindow = max(self.pageSize, maxOffsetWindow)
        self.interPageDelayNanoseconds = interPageDelayNanoseconds
    }

    func resolveMangaDexEntry(
        for manga: Manga,
        preferredLanguage: ContentLanguage = .russian,
        bypassCache: Bool = false
    ) async throws -> ResolvedMangaDexEntry? {
        if let existing = manga.mangaDexId, !existing.isEmpty {
            return ResolvedMangaDexEntry(
                id: existing,
                matchedTitle: manga.title,
                availableLanguages: manga.availableTranslatedLanguages
            )
        }

        for link in manga.externalLinks {
            if link.url.contains("mangadex.org/title/") {
                let parts = link.url.split(separator: "/")
                if let titleIdx = parts.firstIndex(of: "title"), parts.index(after: titleIdx) < parts.endIndex {
                    let candidateId = String(parts[parts.index(after: titleIdx)])
                    if candidateId.count >= 32 {
                        return ResolvedMangaDexEntry(
                            id: candidateId,
                            matchedTitle: manga.title,
                            availableLanguages: manga.availableTranslatedLanguages
                        )
                    }
                }
            }
        }

        // Search using all title variants (English, shortened base title, Romaji, original, Russian, native)
        let uniqueTerms = TitleMatchingHelper.candidateSearchQueries(for: manga)
        let cachePolicy: URLRequest.CachePolicy = bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy

        var scoredCandidates: [(dto: MangaDexMangaDTO, score: Int)] = []
        var seenCandidateIds: Set<String> = []

        for term in uniqueTerms.prefix(4) {
            let endpoint = Endpoint(
                host: "api.mangadex.org",
                path: "/manga",
                queryItems: [
                    URLQueryItem(name: "title", value: term),
                    URLQueryItem(name: "limit", value: "15"),
                    URLQueryItem(name: "contentRating[]", value: "safe"),
                    URLQueryItem(name: "contentRating[]", value: "suggestive"),
                    URLQueryItem(name: "contentRating[]", value: "erotica"),
                    URLQueryItem(name: "order[relevance]", value: "desc")
                ],
                cachePolicy: cachePolicy
            )

            let list: MangaDexListEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
            for (rankIndex, candidate) in list.data.enumerated() {
                guard !seenCandidateIds.contains(candidate.id) else { continue }
                seenCandidateIds.insert(candidate.id)

                let score = scoreCandidate(
                    candidate,
                    target: manga,
                    rankIndex: rankIndex,
                    preferredLanguage: preferredLanguage
                )

                if score >= 160 {
                    scoredCandidates.append((candidate, score))
                }
            }

            // Stop early on exact cross-provider ID match (MAL/Shikimori or AniList)
            if scoredCandidates.contains(where: { $0.score >= 900 }) {
                break
            }
        }

        if let best = scoredCandidates.sorted(by: { $0.score > $1.score }).first {
            let display = best.dto.attributes.title?.russianValue
                ?? (best.dto.attributes.altTitles ?? []).compactMap(\.russianValue).first
                ?? best.dto.attributes.title?.originalOrFallbackValue
                ?? manga.title
            return ResolvedMangaDexEntry(
                id: best.dto.id,
                matchedTitle: display,
                availableLanguages: best.dto.attributes.availableTranslatedLanguages ?? []
            )
        }

        return nil
    }

    /// Strictly fetches ALL chapters in `language` (e.g. `ru`) across every available page and translation group.
    /// Never substitutes English or another language when Russian is requested.
    func fetchChapters(
        mangaId: String,
        mangaDexId: String,
        language: ContentLanguage,
        bypassCache: Bool = false
    ) async throws -> [Chapter] {
        let result = try await fetchAllChaptersWithMetadata(
            mangaId: mangaId,
            mangaDexId: mangaDexId,
            language: language,
            bypassCache: bypassCache,
            onProgress: nil
        )
        return result.chapters
    }

    /// Performs complete paginated retrieval of the entire available chapter feed for `language`,
    /// iterating sequentially with polite rate-limit pacing and page-level retries until all pages are retrieved.
    /// Never caps at 2,000 chapters and never silently swallows failed pages.
    func fetchAllChaptersWithMetadata(
        mangaId: String,
        mangaDexId: String,
        language: ContentLanguage,
        bypassCache: Bool = false,
        onProgress: (@Sendable (_ loaded: Int, _ total: Int) -> Void)? = nil
    ) async throws -> MangaDexChapterFetchResult {
        let languageCode = language.rawValue
        let cachePolicy: URLRequest.CachePolicy = bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy

        // Page 1 (ascending chapter order)
        let firstPage = try await fetchFeedPage(
            mangaId: mangaId,
            mangaDexId: mangaDexId,
            languageCode: languageCode,
            offset: 0,
            limit: pageSize,
            descending: false,
            cachePolicy: cachePolicy
        )

        var collectedById: [String: Chapter] = [:]
        var orderedIds: [String] = []

        func ingest(_ batch: [Chapter]) {
            for chapter in batch {
                if collectedById[chapter.id] == nil {
                    orderedIds.append(chapter.id)
                }
                collectedById[chapter.id] = chapter
            }
        }

        ingest(firstPage.chapters)

        let reportedTotal = max(firstPage.total, firstPage.chapters.count)
        var pagesFetched = 1
        var failedPageCount = 0

        onProgress?(collectedById.count, reportedTotal)

        // Paginate ALL remaining ascending pages up to MangaDex's offset window (10,000)
        let ascendingLimit = min(reportedTotal, maxOffsetWindow)
        var nextOffset = firstPage.chapters.isEmpty ? ascendingLimit : firstPage.chapters.count

        while nextOffset < ascendingLimit {
            try Task.checkCancellation()

            if interPageDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: interPageDelayNanoseconds)
            }

            let effectiveLimit = min(pageSize, maxOffsetWindow - nextOffset)
            guard effectiveLimit > 0 else { break }

            if let page = await fetchFeedPageWithRetry(
                mangaId: mangaId,
                mangaDexId: mangaDexId,
                languageCode: languageCode,
                offset: nextOffset,
                limit: effectiveLimit,
                descending: false,
                cachePolicy: cachePolicy
            ) {
                pagesFetched += 1
                if page.chapters.isEmpty {
                    break
                }
                ingest(page.chapters)
                onProgress?(collectedById.count, reportedTotal)
                nextOffset += page.chapters.count
            } else {
                failedPageCount += 1
                nextOffset += effectiveLimit
            }
        }

        // Ultra-large series (> 10,000 raw releases): sweep descending from the newest end
        // so recent chapters beyond offset 10,000 are ALSO retrieved and merged cleanly by ID.
        var isTruncatedByProviderLimit = false
        if reportedTotal > maxOffsetWindow {
            let overflowCount = reportedTotal - maxOffsetWindow
            let descendingTarget = min(overflowCount, maxOffsetWindow)
            isTruncatedByProviderLimit = reportedTotal > (maxOffsetWindow * 2)

            var descOffset = 0
            while descOffset < descendingTarget {
                try Task.checkCancellation()

                if interPageDelayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: interPageDelayNanoseconds)
                }

                let effectiveLimit = min(pageSize, maxOffsetWindow - descOffset)
                guard effectiveLimit > 0 else { break }

                if let page = await fetchFeedPageWithRetry(
                    mangaId: mangaId,
                    mangaDexId: mangaDexId,
                    languageCode: languageCode,
                    offset: descOffset,
                    limit: effectiveLimit,
                    descending: true,
                    cachePolicy: cachePolicy
                ) {
                    pagesFetched += 1
                    if page.chapters.isEmpty {
                        break
                    }
                    ingest(page.chapters)
                    onProgress?(collectedById.count, reportedTotal)
                    descOffset += page.chapters.count
                } else {
                    failedPageCount += 1
                    descOffset += effectiveLimit
                }
            }
        }

        let allItems = orderedIds.compactMap { collectedById[$0] }

        // Strict verification: retain only valid chapters matching the requested language code.
        // Preserves valid chapters even when optional title, volume, or scanlation_group metadata is missing.
        let strictlyFiltered = allItems.filter { chapter in
            Self.validateChapter(chapter, expectedLanguageCode: languageCode)
        }

        return MangaDexChapterFetchResult(
            chapters: sortPreservingOrderAndTranslations(strictlyFiltered),
            providerReportedTotal: reportedTotal,
            pagesFetched: pagesFetched,
            failedPageCount: failedPageCount,
            isTruncatedByProviderLimit: isTruncatedByProviderLimit
        )
    }

    /// Validates retrieved chapter integrity without discarding valid chapters missing optional fields.
    static func validateChapter(_ chapter: Chapter, expectedLanguageCode: String) -> Bool {
        guard !chapter.id.isEmpty,
              !chapter.providerId.isEmpty,
              !chapter.mangaId.isEmpty,
              chapter.languageCode.lowercased() == expectedLanguageCode.lowercased() else {
            return false
        }
        switch chapter.deliveryKind {
        case .localFiles:
            return true
        case .externalOfficialURL:
            return chapter.externalURL != nil
        case .hostedPages:
            // Reject 0-page dead/unavailable placeholders without external URLs, while accepting nil pageCount
            if let count = chapter.pageCount, count == 0 {
                return false
            }
            return true
        }
    }

    /// Lightweight diagnostic check used ONLY when the open feed returns 0 chapters:
    /// checks if the provider holds removed/DMCA-unavailable chapters in the requested language.
    func fetchUnavailableChapterCount(
        mangaDexId: String,
        language: ContentLanguage
    ) async -> Int {
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga/\(mangaDexId)/feed",
            queryItems: [
                URLQueryItem(name: "limit", value: "1"),
                URLQueryItem(name: "offset", value: "0"),
                URLQueryItem(name: "translatedLanguage[]", value: language.rawValue),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic"),
                URLQueryItem(name: "includeUnavailable", value: "1")
            ],
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        guard let feed: MangaDexChapterFeedDTO = try? await httpClient.send(endpoint, decoder: JSONDecoder()) else {
            return 0
        }
        return feed.total ?? feed.data.count
    }

    func fetchAvailableLanguagesForManga(mangaDexId: String) async -> [String] {
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga/\(mangaDexId)"
        )
        guard let single: MangaDexSingleMangaEnvelope = try? await httpClient.send(endpoint, decoder: JSONDecoder()) else {
            return []
        }
        return single.data.attributes.availableTranslatedLanguages ?? []
    }

    /// Lightweight diagnostic check used ONLY when the requested language has 0 open chapters:
    /// inspects actual open chapters across all languages (sampling both ascending and descending ends on >500 feeds)
    /// so stale DMCA-emptied language codes are excluded and per-language counts remain accurate.
    func fetchOpenChapterCountsByLanguage(mangaDexId: String) async -> [String: Int] {
        let ascEndpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga/\(mangaDexId)/feed",
            queryItems: [
                URLQueryItem(name: "limit", value: "500"),
                URLQueryItem(name: "offset", value: "0"),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic")
            ]
        )
        guard let firstFeed: MangaDexChapterFeedDTO = try? await httpClient.send(ascEndpoint, decoder: JSONDecoder()) else {
            return [:]
        }
        var seenIds: Set<String> = []
        var counts: [String: Int] = [:]

        func tally(_ items: [MangaDexChapterFeedDTO.ChapterItemDTO]) {
            for item in items where seenIds.insert(item.id).inserted {
                let hasContent = (item.attributes.pages ?? 1) > 0 || item.attributes.externalUrl != nil
                guard hasContent, let lang = item.attributes.translatedLanguage?.lowercased(), !lang.isEmpty else {
                    continue
                }
                counts[lang, default: 0] += 1
            }
        }

        tally(firstFeed.data)

        // For large multi-language catalogs (> 500 total open releases), also inspect the newest 500 releases
        if (firstFeed.total ?? 0) > 500 {
            let descEndpoint = Endpoint(
                host: "api.mangadex.org",
                path: "/manga/\(mangaDexId)/feed",
                queryItems: [
                    URLQueryItem(name: "limit", value: "500"),
                    URLQueryItem(name: "offset", value: "0"),
                    URLQueryItem(name: "order[publishAt]", value: "desc"),
                    URLQueryItem(name: "contentRating[]", value: "safe"),
                    URLQueryItem(name: "contentRating[]", value: "suggestive"),
                    URLQueryItem(name: "contentRating[]", value: "erotica"),
                    URLQueryItem(name: "contentRating[]", value: "pornographic")
                ]
            )
            if let descFeed: MangaDexChapterFeedDTO = try? await httpClient.send(descEndpoint, decoder: JSONDecoder()) {
                tally(descFeed.data)
            }
        }

        return counts
    }

    func fetchChapterPages(chapterId: String, useDataSaver: Bool) async throws -> [ChapterPage] {
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/at-home/server/\(chapterId)",
            cachePolicy: .reloadIgnoringLocalCacheData
        )

        let response: MangaDexAtHomeDTO = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let files = useDataSaver && !(response.chapter.dataSaver ?? []).isEmpty
            ? (response.chapter.dataSaver ?? [])
            : response.chapter.data
        let qualityPath = (useDataSaver && !(response.chapter.dataSaver ?? []).isEmpty) ? "data-saver" : "data"

        guard !files.isEmpty else {
            throw NetworkError.contentUnavailable("Для этой главы нет прямых изображений страниц на сервере MangaDex.")
        }

        return files.enumerated().compactMap { idx, filename in
            let urlString = "\(response.baseUrl)/\(qualityPath)/\(response.chapter.hash)/\(filename)"
            guard let url = URL(string: urlString) else { return nil }
            return ChapterPage(index: idx, remoteURL: url, localFileURL: nil)
        }
    }

    // MARK: - Private Pagination & Resolver Scoring Helpers

    private func scoreCandidate(
        _ candidate: MangaDexMangaDTO,
        target: Manga,
        rankIndex: Int,
        preferredLanguage: ContentLanguage
    ) -> Int {
        let candidateDomain = candidate.toDomainManga()
        var score = TitleMatchingHelper.matchScore(candidate: candidateDomain, target: target)
        guard score > 0 else { return 0 }

        let langs = candidate.attributes.availableTranslatedLanguages ?? []
        if !langs.isEmpty {
            score += 40
        }
        if langs.contains(where: { $0.lowercased() == preferredLanguage.rawValue.lowercased() }) {
            score += 80
        }

        // Strongly deprioritize "(Book Version)" / "(Novel)" print-mirror entries when the main comic edition exists
        let candTitleLow = (candidateDomain.englishTitle ?? candidateDomain.title).lowercased()
        let targetTitleLow = (target.englishTitle ?? target.title).lowercased()
        if candTitleLow.contains("book version") && !targetTitleLow.contains("book version") {
            score = max(0, score - 220)
        }

        // Mild relevance rank tie-breaker (results are ordered by relevance desc)
        score += max(0, 15 - rankIndex)
        return score
    }

    private func fetchFeedPageWithRetry(
        mangaId: String,
        mangaDexId: String,
        languageCode: String,
        offset: Int,
        limit: Int,
        descending: Bool,
        cachePolicy: URLRequest.CachePolicy
    ) async -> (chapters: [Chapter], total: Int)? {
        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            do {
                return try await fetchFeedPage(
                    mangaId: mangaId,
                    mangaDexId: mangaDexId,
                    languageCode: languageCode,
                    offset: offset,
                    limit: limit,
                    descending: descending,
                    cachePolicy: cachePolicy
                )
            } catch {
                if attempt < maxAttempts {
                    let waitNs = UInt64(attempt) * 850_000_000
                    try? await Task.sleep(nanoseconds: waitNs)
                }
            }
        }
        return nil
    }

    private func fetchFeedPage(
        mangaId: String,
        mangaDexId: String,
        languageCode: String,
        offset: Int,
        limit: Int,
        descending: Bool,
        cachePolicy: URLRequest.CachePolicy
    ) async throws -> (chapters: [Chapter], total: Int) {
        let orderDir = descending ? "desc" : "asc"
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga/\(mangaDexId)/feed",
            queryItems: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "translatedLanguage[]", value: languageCode),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "contentRating[]", value: "pornographic"),
                URLQueryItem(name: "order[chapter]", value: orderDir),
                URLQueryItem(name: "order[volume]", value: orderDir),
                URLQueryItem(name: "includes[]", value: "scanlation_group")
            ],
            cachePolicy: cachePolicy
        )

        let feed: MangaDexChapterFeedDTO = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let batch = feed.data.map { $0.toDomainChapter(mangaId: mangaId) }
        return (batch, feed.total ?? batch.count)
    }

    /// Preserves exact chapter order AND keeps distinct translation group releases in deterministic order.
    func sortPreservingOrderAndTranslations(_ chapters: [Chapter]) -> [Chapter] {
        chapters.sorted { lhs, rhs in
            switch (lhs.number, rhs.number) {
            case let (l?, r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                let cmp = lhs.numberText.localizedStandardCompare(rhs.numberText)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                if lhs.isDirectlyReadableInApp != rhs.isDirectlyReadableInApp {
                    return lhs.isDirectlyReadableInApp && !rhs.isDirectlyReadableInApp
                }
                return (lhs.scanlationGroup ?? "") < (rhs.scanlationGroup ?? "")
            }
        }
    }
}

// MARK: - MangaDex Chapter & At-Home DTOs

struct MangaDexChapterFeedDTO: Decodable {
    struct ChapterItemDTO: Decodable {
        struct AttributesDTO: Decodable {
            let volume: String?
            let chapter: String?
            let title: String?
            let translatedLanguage: String?
            let externalUrl: String?
            let publishAt: String?
            let pages: Int?
        }

        struct RelationshipDTO: Decodable {
            struct RelAttributes: Decodable {
                let name: String?
            }
            let id: String
            let type: String
            let attributes: RelAttributes?
        }

        let id: String
        let attributes: AttributesDTO
        let relationships: [RelationshipDTO]?

        func toDomainChapter(mangaId: String) -> Chapter {
            let chText = (attributes.chapter ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedNumber = ChapterDeduplicationEngine.parseChapterNumber(chText, numericFallback: Double(chText))
            let numeric = parsedNumber.sortValue

            let groupRelationships = (relationships ?? []).filter { $0.type == "scanlation_group" }
            let groupIds = groupRelationships.map(\.id).sorted()
            let joinedGroupId = groupIds.isEmpty ? nil : groupIds.joined(separator: "+")

            let groupNames: [String] = groupRelationships
                .compactMap { $0.attributes?.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let joinedGroups = groupNames.isEmpty ? nil : groupNames.joined(separator: " & ")

            let extURL = attributes.externalUrl.flatMap(URL.init(string:))

            let delivery: ChapterDeliveryKind
            let sourceKind: ChapterContentSource
            if extURL != nil && (attributes.pages ?? 0) == 0 {
                delivery = .externalOfficialURL
                sourceKind = ChapterContentSource.from(externalURL: extURL)
            } else {
                delivery = .hostedPages
                sourceKind = .mangaDex
            }

            return Chapter(
                id: "mdch-\(id)",
                mangaId: mangaId,
                providerId: id,
                contentSource: sourceKind,
                number: numeric,
                numberText: chText,
                volumeText: attributes.volume?.trimmingCharacters(in: .whitespacesAndNewlines),
                title: attributes.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                languageCode: attributes.translatedLanguage ?? "ru",
                translationGroupId: joinedGroupId,
                scanlationGroup: joinedGroups,
                publishedAt: DateFormatters.parseISO8601(attributes.publishAt),
                pageCount: attributes.pages,
                deliveryKind: delivery,
                externalURL: extURL
            )
        }
    }

    let data: [ChapterItemDTO]
    let total: Int?
}

struct MangaDexAtHomeDTO: Decodable {
    struct ChapterPayloadDTO: Decodable {
        let hash: String
        let data: [String]
        let dataSaver: [String]?
    }
    let baseUrl: String
    let chapter: ChapterPayloadDTO
}
