import Foundation

/// Public MyAnimeList metadata provider powered by Jikan API v4 (no authentication required).
/// Cross-links directly with Shikimori via `mal_id` for authoritative Russian metadata enrichment.
final class JikanMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .jikan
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
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(min(perPage, 25))),
            URLQueryItem(name: "sfw", value: "true")
        ]

        switch section {
        case .trendingManga:
            queryItems.append(URLQueryItem(name: "type", value: "manga"))
            queryItems.append(URLQueryItem(name: "status", value: "publishing"))
            queryItems.append(URLQueryItem(name: "order_by", value: "members"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .popularManhwa:
            queryItems.append(URLQueryItem(name: "type", value: "manhwa"))
            queryItems.append(URLQueryItem(name: "order_by", value: "members"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .popularManhua:
            queryItems.append(URLQueryItem(name: "type", value: "manhua"))
            queryItems.append(URLQueryItem(name: "order_by", value: "members"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .topRated:
            queryItems.append(URLQueryItem(name: "order_by", value: "score"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .recentlyUpdated:
            queryItems.append(URLQueryItem(name: "status", value: "publishing"))
            queryItems.append(URLQueryItem(name: "order_by", value: "popularity"))
            queryItems.append(URLQueryItem(name: "sort", value: "asc"))
        case .completedClassics:
            queryItems.append(URLQueryItem(name: "status", value: "complete"))
            queryItems.append(URLQueryItem(name: "order_by", value: "score"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        }

        return try await executeList(queryItems: queryItems, page: page)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        let queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(min(perPage, 20))),
            URLQueryItem(name: "order_by", value: "score"),
            URLQueryItem(name: "sort", value: "desc"),
            URLQueryItem(name: "sfw", value: "true")
        ]
        return try await executeList(queryItems: queryItems, page: page).items
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 20
    ) async throws -> PaginatedMangaResponse {
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(min(perPage, 25))),
            URLQueryItem(name: "sfw", value: "true")
        ]

        let trimmed = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: trimmed))
        }

        if let category = filters.category {
            queryItems.append(URLQueryItem(name: "type", value: category.jikanType))
        }

        if let status = filters.status {
            switch status {
            case .releasing: queryItems.append(URLQueryItem(name: "status", value: "publishing"))
            case .finished: queryItems.append(URLQueryItem(name: "status", value: "complete"))
            case .hiatus: queryItems.append(URLQueryItem(name: "status", value: "hiatus"))
            case .cancelled: queryItems.append(URLQueryItem(name: "status", value: "discontinued"))
            case .notYetReleased: queryItems.append(URLQueryItem(name: "status", value: "upcoming"))
            case .unknown: break
            }
        }

        if let minScore = filters.minimumRating, minScore > 0 {
            queryItems.append(URLQueryItem(name: "min_score", value: String(format: "%.1f", minScore)))
        }

        if let year = filters.releaseYear {
            queryItems.append(URLQueryItem(name: "start_date", value: "\(year)-01-01"))
            queryItems.append(URLQueryItem(name: "end_date", value: "\(year)-12-31"))
        }

        switch filters.sortBy {
        case .popularity, .trending:
            queryItems.append(URLQueryItem(name: "order_by", value: "members"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .rating:
            queryItems.append(URLQueryItem(name: "order_by", value: "score"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        case .latestUpdates, .newestRelease:
            queryItems.append(URLQueryItem(name: "order_by", value: "start_date"))
            queryItems.append(URLQueryItem(name: "sort", value: "desc"))
        }

        var response = try await executeList(queryItems: queryItems, page: page)

        if !filters.selectedGenres.isEmpty {
            let wanted = Set(filters.selectedGenres.map { $0.lowercased() })
            let filtered = response.items.filter { item in
                let itemGenres = Set((item.genres + item.tags).map { $0.lowercased() })
                return !wanted.isDisjoint(with: itemGenres)
            }
            response = PaginatedMangaResponse(
                items: filtered,
                currentPage: response.currentPage,
                hasNextPage: response.hasNextPage,
                activeProviders: [.jikan]
            )
        }

        return response
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        guard let malId = manga.malId ?? manga.shikimoriId else { return manga }
        let endpoint = Endpoint(
            host: "api.jikan.moe",
            path: "/v4/manga/\(malId)"
        )
        let single: JikanSingleMangaEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        return single.data.toDomainManga()
    }

    private func executeList(queryItems: [URLQueryItem], page: Int) async throws -> PaginatedMangaResponse {
        let endpoint = Endpoint(
            host: "api.jikan.moe",
            path: "/v4/manga",
            queryItems: queryItems
        )
        let envelope: JikanMangaListEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let items = envelope.data
            .filter { ($0.type ?? "").lowercased() != "light novel" && ($0.type ?? "").lowercased() != "novel" }
            .map { $0.toDomainManga() }
        return PaginatedMangaResponse(
            items: items,
            currentPage: page,
            hasNextPage: envelope.pagination?.has_next_page ?? false,
            activeProviders: [.jikan]
        )
    }
}

// MARK: - Jikan v4 DTOs

struct JikanMangaListEnvelope: Decodable {
    struct PaginationDTO: Decodable {
        let has_next_page: Bool?
    }
    let data: [JikanMangaDTO]
    let pagination: PaginationDTO?
}

struct JikanSingleMangaEnvelope: Decodable {
    let data: JikanMangaDTO
}

struct JikanMangaDTO: Decodable {
    struct ImagesDTO: Decodable {
        struct ImageSetDTO: Decodable {
            let large_image_url: String?
            let image_url: String?
        }
        let jpg: ImageSetDTO?
        let webp: ImageSetDTO?
    }

    struct NamedEntityDTO: Decodable {
        let name: String
    }

    struct PublishedDTO: Decodable {
        struct PropDTO: Decodable {
            struct DatePartDTO: Decodable {
                let year: Int?
            }
            let from: DatePartDTO?
        }
        let prop: PropDTO?
    }

    let mal_id: Int
    let url: String?
    let images: ImagesDTO?
    let title: String
    let title_english: String?
    let title_japanese: String?
    let title_synonyms: [String]?
    let type: String?
    let chapters: Int?
    let volumes: Int?
    let status: String?
    let score: Double?
    let members: Int?
    let synopsis: String?
    let authors: [NamedEntityDTO]?
    let genres: [NamedEntityDTO]?
    let themes: [NamedEntityDTO]?
    let demographics: [NamedEntityDTO]?
    let published: PublishedDTO?

    func toDomainManga() -> Manga {
        let synonyms = title_synonyms ?? []
        let resolvedTitles = TitleLocalizationEngine.resolveTitle(
            russianCandidates: synonyms.filter { TitleLocalizationEngine.isVerifiedRussianText($0) }.map(Optional.some),
            englishCandidates: [title_english] + synonyms.map(Optional.some),
            romajiTitle: title,
            originalFallback: title,
            nativeTitle: title_japanese
        )

        let category: MangaCategory
        switch type?.lowercased() {
        case "manhwa": category = .manhwa
        case "manhua": category = .manhua
        default: category = .manga
        }

        let mappedStatus: PublicationStatus
        switch status?.lowercased() {
        case "publishing": mappedStatus = .releasing
        case "finished": mappedStatus = .finished
        case "on hiatus": mappedStatus = .hiatus
        case "discontinued": mappedStatus = .cancelled
        case "not yet published": mappedStatus = .notYetReleased
        default: mappedStatus = .unknown
        }

        let coverString = images?.jpg?.large_image_url ?? images?.webp?.large_image_url ?? images?.jpg?.image_url
        let cleanedSynopsis = HTMLSanitizer.clean(synopsis)
        let isRuDesc = TitleLocalizationEngine.isVerifiedRussianText(cleanedSynopsis)
        let enDesc = isRuDesc ? nil : (cleanedSynopsis.isEmpty ? nil : cleanedSynopsis)

        let authorNames = (authors ?? []).map { raw -> String in
            let parts = raw.name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 {
                return "\(parts[1]) \(parts[0])"
            }
            return raw.name
        }

        var links: [ExternalMangaLink] = []
        if let url, url.hasPrefix("http") {
            links.append(ExternalMangaLink(siteName: "MyAnimeList", url: url, language: "en"))
        }

        return Manga(
            id: "mal-\(mal_id)",
            source: .jikan,
            contributingSources: [.jikan],
            shikimoriId: mal_id,
            malId: mal_id,
            title: resolvedTitles.displayTitle,
            russianTitle: resolvedTitles.russianTitle,
            englishTitle: resolvedTitles.englishTitle,
            originalTitle: resolvedTitles.originalTitle,
            romajiTitle: resolvedTitles.romajiTitle,
            nativeTitle: resolvedTitles.nativeTitle,
            alternativeTitles: ([title, title_english].compactMap { $0 } + synonyms).uniqued(),
            synopsis: isRuDesc ? cleanedSynopsis : "",
            englishSynopsis: enDesc,
            fallbackOriginalSynopsis: enDesc,
            hasRussianSynopsis: isRuDesc,
            availableTranslatedLanguages: [],
            coverURL: coverString.flatMap(URL.init(string:)),
            authors: authorNames,
            genres: (genres ?? []).map(\.name),
            tags: ((themes ?? []) + (demographics ?? [])).map(\.name),
            releaseYear: published?.prop?.from?.year,
            status: mappedStatus,
            category: category,
            averageRating: (score ?? 0) > 0 ? score : nil,
            popularityCount: members,
            totalChapters: chapters,
            totalVolumes: volumes,
            externalLinks: links
        )
    }
}
