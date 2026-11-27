import Foundation

/// Official Kitsu JSON:API v2 provider (https://kitsu.io/api/edge).
/// Provides manga/manhwa/manhua search, rich cover/banner artwork, localized titles, and paginated chapter catalog metadata.
final class KitsuMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .kitsu
    private let httpClient: HTTPClientProtocol

    init(httpClient: HTTPClientProtocol = HTTPClient.shared) {
        self.httpClient = httpClient
    }

    func fetchDiscoverySection(
        _ section: DiscoveryFeedSection,
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 16
    ) async throws -> PaginatedMangaResponse {
        let limit = min(perPage, 20)
        let offset = max(0, (page - 1) * limit)
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page[limit]", value: String(limit)),
            URLQueryItem(name: "page[offset]", value: String(offset))
        ]

        switch section {
        case .trendingManga:
            queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manga"))
            queryItems.append(URLQueryItem(name: "sort", value: "popularityRank"))
        case .popularManhwa:
            queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manhwa"))
            queryItems.append(URLQueryItem(name: "sort", value: "popularityRank"))
        case .popularManhua:
            queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manhua"))
            queryItems.append(URLQueryItem(name: "sort", value: "popularityRank"))
        case .topRated:
            queryItems.append(URLQueryItem(name: "sort", value: "-averageRating"))
        case .recentlyUpdated:
            queryItems.append(URLQueryItem(name: "sort", value: "-updatedAt"))
        case .completedClassics:
            queryItems.append(URLQueryItem(name: "filter[status]", value: "finished"))
            queryItems.append(URLQueryItem(name: "sort", value: "-averageRating"))
        }

        return try await executeMangaList(queryItems: queryItems, page: page, perPage: limit)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        let limit = min(perPage, 20)
        let offset = max(0, (page - 1) * limit)
        var queryItems = [
            URLQueryItem(name: "page[limit]", value: String(limit)),
            URLQueryItem(name: "page[offset]", value: String(offset)),
            URLQueryItem(name: "sort", value: "-averageRating")
        ]
        if let first = preferredGenres.first {
            queryItems.append(URLQueryItem(name: "filter[categories]", value: RussianCatalogLocalization.englishQueryGenre(for: first)))
        }
        return try await executeMangaList(queryItems: queryItems, page: page, perPage: limit).items
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 20
    ) async throws -> PaginatedMangaResponse {
        let limit = min(perPage, 20)
        let offset = max(0, (page - 1) * limit)
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page[limit]", value: String(limit)),
            URLQueryItem(name: "page[offset]", value: String(offset))
        ]

        let trimmed = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            queryItems.append(URLQueryItem(name: "filter[text]", value: trimmed))
        }

        if let cat = filters.category {
            switch cat {
            case .manga: queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manga"))
            case .manhwa: queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manhwa"))
            case .manhua: queryItems.append(URLQueryItem(name: "filter[subtype]", value: "manhua"))
            }
        }

        if let status = filters.status {
            switch status {
            case .releasing: queryItems.append(URLQueryItem(name: "filter[status]", value: "current"))
            case .finished: queryItems.append(URLQueryItem(name: "filter[status]", value: "finished"))
            case .notYetReleased: queryItems.append(URLQueryItem(name: "filter[status]", value: "upcoming"))
            default: break
            }
        }

        if trimmed.isEmpty {
            switch filters.sortBy {
            case .rating: queryItems.append(URLQueryItem(name: "sort", value: "-averageRating"))
            case .latestUpdates: queryItems.append(URLQueryItem(name: "sort", value: "-updatedAt"))
            case .newestRelease: queryItems.append(URLQueryItem(name: "sort", value: "-startDate"))
            case .popularity, .trending: queryItems.append(URLQueryItem(name: "sort", value: "popularityRank"))
            }
        }

        return try await executeMangaList(queryItems: queryItems, page: page, perPage: limit)
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        if let kitsuId = manga.kitsuId, !kitsuId.isEmpty {
            let endpoint = Endpoint(
                host: "kitsu.io",
                path: "/api/edge/manga/\(kitsuId)",
                headers: ["Accept": "application/vnd.api+json"]
            )
            let single: KitsuSingleMangaEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
            return single.data.toDomainManga()
        }

        let term = manga.englishTitle ?? manga.romajiTitle ?? manga.originalTitle ?? manga.title
        let candidates = try await searchManga(
            filters: SearchFilters(query: term),
            page: 1,
            perPage: 5
        ).items

        let knownNorms = Set(manga.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { $0.count >= 3 })
        if let match = candidates.first(where: { cand in
            cand.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).contains(where: { knownNorms.contains($0) })
        }) {
            return match
        }
        return manga
    }

    /// Retrieves official paginated chapter catalog metadata from Kitsu (`/manga/{id}/chapters`).
    /// Used for verifying total chapter count and latest released chapter number across providers.
    func fetchChapterCatalogSummary(for manga: Manga) async -> (kitsuId: String?, chapterCount: Int, latestChapter: String?)? {
        var resolvedId = manga.kitsuId
        var knownCount = manga.totalChapters ?? 0

        if resolvedId == nil {
            let term = manga.englishTitle ?? manga.romajiTitle ?? manga.originalTitle ?? manga.title
            guard let found = try? await searchManga(filters: SearchFilters(query: term), page: 1, perPage: 5).items.first(where: { cand in
                let targetNorms = Set(manga.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { $0.count >= 3 })
                return cand.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).contains(where: { targetNorms.contains($0) })
            }) else {
                return nil
            }
            resolvedId = found.kitsuId
            knownCount = max(knownCount, found.totalChapters ?? 0)
        }

        guard let kitsuId = resolvedId else { return nil }

        // Query latest chapter sorted descending + total meta count in one fast paginated request
        let endpoint = Endpoint(
            host: "kitsu.io",
            path: "/api/edge/manga/\(kitsuId)/chapters",
            queryItems: [
                URLQueryItem(name: "page[limit]", value: "5"),
                URLQueryItem(name: "page[offset]", value: "0"),
                URLQueryItem(name: "sort", value: "-number")
            ],
            headers: ["Accept": "application/vnd.api+json"]
        )

        guard let envelope: KitsuChaptersEnvelope = try? await httpClient.send(endpoint, decoder: JSONDecoder()) else {
            return knownCount > 0 ? (kitsuId, knownCount, String(knownCount)) : nil
        }

        let metaCount = envelope.meta?.count ?? 0
        let highestNum = envelope.data.compactMap { $0.attributes.number }.max()
        let effectiveCount = max(knownCount, metaCount, highestNum ?? 0)
        let latestStr = highestNum.map(String.init) ?? (effectiveCount > 0 ? String(effectiveCount) : nil)
        return (kitsuId, effectiveCount, latestStr)
    }

    private func executeMangaList(
        queryItems: [URLQueryItem],
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse {
        let endpoint = Endpoint(
            host: "kitsu.io",
            path: "/api/edge/manga",
            queryItems: queryItems,
            headers: ["Accept": "application/vnd.api+json"]
        )
        let envelope: KitsuMangaListEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let items = envelope.data
            .filter { ($0.attributes.subtype ?? "").lowercased() != "novel" }
            .map { $0.toDomainManga() }
        let total = envelope.meta?.count ?? 0
        let hasNext = (page * perPage) < total
        return PaginatedMangaResponse(
            items: items,
            currentPage: page,
            hasNextPage: hasNext,
            activeProviders: [.kitsu]
        )
    }
}

// MARK: - Kitsu JSON:API v2 DTOs

struct KitsuMetaDTO: Decodable {
    let count: Int?
}

struct KitsuMangaListEnvelope: Decodable {
    let data: [KitsuMangaResourceDTO]
    let meta: KitsuMetaDTO?
}

struct KitsuSingleMangaEnvelope: Decodable {
    let data: KitsuMangaResourceDTO
}

struct KitsuChaptersEnvelope: Decodable {
    struct ChapterResourceDTO: Decodable {
        struct AttributesDTO: Decodable {
            let canonicalTitle: String?
            let volumeNumber: Int?
            let number: Int?
            let published: String?
            let length: Int?
        }
        let id: String
        let attributes: AttributesDTO
    }
    let data: [ChapterResourceDTO]
    let meta: KitsuMetaDTO?
}

struct KitsuMangaResourceDTO: Decodable {
    struct ImageSetDTO: Decodable {
        let large: String?
        let medium: String?
        let original: String?
        let small: String?
    }

    struct AttributesDTO: Decodable {
        let slug: String?
        let synopsis: String?
        let description: String?
        let titles: [String: String]?
        let canonicalTitle: String?
        let abbreviatedTitles: [String]?
        let averageRating: String?
        let userCount: Int?
        let startDate: String?
        let status: String?
        let subtype: String?
        let chapterCount: Int?
        let volumeCount: Int?
        let posterImage: ImageSetDTO?
        let coverImage: ImageSetDTO?
        let updatedAt: String?
    }

    let id: String
    let attributes: AttributesDTO

    func toDomainManga() -> Manga {
        let titleMap = attributes.titles ?? [:]
        let abbrevs = attributes.abbreviatedTitles ?? []

        let ruCandidates: [String?] = [titleMap["ru"]]
            + abbrevs.filter { TitleLocalizationEngine.isVerifiedRussianText($0) }.map(Optional.some)
        let enCandidates: [String?] = [titleMap["en_us"], titleMap["en"], attributes.canonicalTitle]
            + abbrevs.map(Optional.some)

        let romaji = titleMap["en_jp"] ?? titleMap["en_kr"] ?? titleMap["en_cn"]
        let native = titleMap["ja_jp"] ?? titleMap["ko_kr"] ?? titleMap["zh_cn"]

        let resolved = TitleLocalizationEngine.resolveTitle(
            russianCandidates: ruCandidates,
            englishCandidates: enCandidates,
            romajiTitle: romaji,
            originalFallback: attributes.canonicalTitle ?? romaji ?? native,
            nativeTitle: native
        )

        var alts: [String] = []
        for val in titleMap.values where !val.isEmpty { alts.append(val) }
        alts.append(contentsOf: abbrevs)

        let category: MangaCategory
        switch attributes.subtype?.lowercased() {
        case "manhwa": category = .manhwa
        case "manhua": category = .manhua
        default: category = .manga
        }

        let mappedStatus: PublicationStatus
        switch attributes.status?.lowercased() {
        case "current": mappedStatus = .releasing
        case "finished": mappedStatus = .finished
        case "upcoming", "tba", "unreleased": mappedStatus = .notYetReleased
        default: mappedStatus = .unknown
        }

        let cleanedDesc = HTMLSanitizer.clean(attributes.synopsis ?? attributes.description)
        let isRuDesc = TitleLocalizationEngine.isVerifiedRussianText(cleanedDesc)
        let enDesc = isRuDesc ? nil : (cleanedDesc.isEmpty ? nil : cleanedDesc)

        let rating10: Double? = attributes.averageRating
            .flatMap(Double.init)
            .map { $0 / 10.0 }

        let releaseYear: Int? = attributes.startDate.flatMap { str in
            str.count >= 4 ? Int(str.prefix(4)) : nil
        }

        let coverString = attributes.posterImage?.large ?? attributes.posterImage?.medium ?? attributes.posterImage?.original
        let bannerString = attributes.coverImage?.large ?? attributes.coverImage?.original

        var links: [ExternalMangaLink] = []
        if let slug = attributes.slug, !slug.isEmpty {
            links.append(ExternalMangaLink(siteName: "Kitsu", url: "https://kitsu.app/manga/\(slug)", language: "en"))
        }

        return Manga(
            id: "kitsu-\(id)",
            source: .kitsu,
            contributingSources: [.kitsu],
            kitsuId: id,
            title: resolved.displayTitle,
            russianTitle: resolved.russianTitle,
            englishTitle: resolved.englishTitle,
            originalTitle: resolved.originalTitle,
            romajiTitle: resolved.romajiTitle,
            nativeTitle: resolved.nativeTitle,
            alternativeTitles: alts.uniqued(),
            synopsis: isRuDesc ? cleanedDesc : "",
            englishSynopsis: enDesc,
            fallbackOriginalSynopsis: enDesc,
            hasRussianSynopsis: isRuDesc,
            coverURL: coverString.flatMap(URL.init(string:)),
            bannerURL: bannerString.flatMap(URL.init(string:)),
            releaseYear: releaseYear,
            status: mappedStatus,
            category: category,
            averageRating: rating10,
            popularityCount: attributes.userCount,
            totalChapters: (attributes.chapterCount ?? 0) > 0 ? attributes.chapterCount : nil,
            totalVolumes: (attributes.volumeCount ?? 0) > 0 ? attributes.volumeCount : nil,
            externalLinks: links,
            updatedAt: DateFormatters.parseISO8601(attributes.updatedAt)
        )
    }
}
