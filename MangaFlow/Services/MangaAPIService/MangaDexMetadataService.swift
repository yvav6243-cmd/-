import Foundation

/// Safely decodes MangaDex localized string maps (which may occasionally arrive as `[]` when empty),
/// explicitly separating Russian (`ru`) values from original/fallback values so English is never passed off as Russian.
struct FlexibleLocalizedMap: Decodable {
    let values: [String: String]

    init(from decoder: Decoder) throws {
        if let dict = try? [String: String](from: decoder) {
            self.values = dict
        } else {
            self.values = [:]
        }
    }

    var russianValue: String? {
        if let ru = values["ru"]?.trimmingCharacters(in: .whitespacesAndNewlines), !ru.isEmpty {
            return ru
        }
        return values.values.first(where: { RussianCatalogLocalization.containsCyrillic($0) })
    }

    var originalOrFallbackValue: String? {
        for key in ["ja-ro", "ko-ro", "zh-ro", "en", "ja", "ko", "zh"] {
            if let text = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return values.values.first(where: { !$0.isEmpty })
    }

    var preferredRussianFirstValue: String? {
        russianValue ?? originalOrFallbackValue
    }
}

final class MangaDexMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .mangaDex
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
        var queryItems = baseQueryItems(
            page: page,
            perPage: perPage,
            language: language,
            requireChaptersInLanguage: true
        )

        switch section {
        case .trendingManga:
            queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "ja"))
            queryItems.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
        case .popularManhwa:
            queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "ko"))
            queryItems.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
        case .popularManhua:
            queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "zh"))
            queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "zh-hk"))
            queryItems.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
        case .topRated:
            queryItems.append(URLQueryItem(name: "order[rating]", value: "desc"))
        case .recentlyUpdated:
            queryItems.append(URLQueryItem(name: "order[latestUploadedChapter]", value: "desc"))
        }

        return try await executeListRequest(queryItems: queryItems, page: page, perPage: perPage)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        var queryItems = baseQueryItems(
            page: page,
            perPage: perPage,
            language: language,
            requireChaptersInLanguage: true
        )
        queryItems.append(URLQueryItem(name: "order[rating]", value: "desc"))
        let result = try await executeListRequest(queryItems: queryItems, page: page, perPage: perPage)
        return result.items
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        var queryItems = baseQueryItems(
            page: page,
            perPage: perPage,
            language: filters.language,
            requireChaptersInLanguage: filters.requireTranslatedChapters
        )

        let trimmed = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            queryItems.append(URLQueryItem(name: "title", value: trimmed))
        }

        if let category = filters.category {
            switch category {
            case .manga:
                queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "ja"))
            case .manhwa:
                queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "ko"))
            case .manhua:
                queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "zh"))
                queryItems.append(URLQueryItem(name: "originalLanguage[]", value: "zh-hk"))
            }
        }

        if let status = filters.status {
            switch status {
            case .releasing:
                queryItems.append(URLQueryItem(name: "status[]", value: "ongoing"))
            case .finished:
                queryItems.append(URLQueryItem(name: "status[]", value: "completed"))
            case .hiatus:
                queryItems.append(URLQueryItem(name: "status[]", value: "hiatus"))
            case .cancelled:
                queryItems.append(URLQueryItem(name: "status[]", value: "cancelled"))
            default:
                break
            }
        }

        if let year = filters.releaseYear {
            queryItems.append(URLQueryItem(name: "year", value: String(year)))
        }

        switch filters.sortBy {
        case .popularity, .trending:
            queryItems.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
        case .rating:
            queryItems.append(URLQueryItem(name: "order[rating]", value: "desc"))
        case .latestUpdates:
            queryItems.append(URLQueryItem(name: "order[latestUploadedChapter]", value: "desc"))
        case .newestRelease:
            queryItems.append(URLQueryItem(name: "order[createdAt]", value: "desc"))
        }

        var result = try await executeListRequest(queryItems: queryItems, page: page, perPage: perPage)

        if !filters.selectedGenres.isEmpty {
            let wanted = Set(filters.selectedGenres.map { $0.lowercased() })
            let filtered = result.items.filter { item in
                let itemGenres = Set((item.genres + item.tags).map { $0.lowercased() })
                return !wanted.isDisjoint(with: itemGenres)
            }
            result = PaginatedMangaResponse(items: filtered, currentPage: result.currentPage, hasNextPage: result.hasNextPage)
        }

        return result
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        guard let dexId = manga.mangaDexId else { return manga }
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga/\(dexId)",
            queryItems: [
                URLQueryItem(name: "includes[]", value: "cover_art"),
                URLQueryItem(name: "includes[]", value: "author"),
                URLQueryItem(name: "includes[]", value: "artist")
            ]
        )
        let single: MangaDexSingleMangaEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        return single.data.toDomainManga(
            existingShikimoriId: manga.shikimoriId,
            existingAniListId: manga.anilistId,
            fallbackRating: manga.averageRating
        )
    }

    private func baseQueryItems(
        page: Int,
        perPage: Int,
        language: ContentLanguage,
        requireChaptersInLanguage: Bool
    ) -> [URLQueryItem] {
        let offset = max(0, (page - 1) * perPage)
        var items = [
            URLQueryItem(name: "limit", value: String(min(perPage, 50))),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist")
        ]
        if requireChaptersInLanguage {
            items.append(URLQueryItem(name: "hasAvailableChapters", value: "true"))
            items.append(URLQueryItem(name: "availableTranslatedLanguage[]", value: language.rawValue))
        }
        return items
    }

    private func executeListRequest(
        queryItems: [URLQueryItem],
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse {
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga",
            queryItems: queryItems
        )
        let response: MangaDexListEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let items = response.data.map { $0.toDomainManga() }
        let total = response.total ?? 0
        let hasNext = (page * perPage) < total
        return PaginatedMangaResponse(items: items, currentPage: page, hasNextPage: hasNext)
    }
}

// MARK: - MangaDex DTOs

struct MangaDexListEnvelope: Decodable {
    let data: [MangaDexMangaDTO]
    let limit: Int?
    let offset: Int?
    let total: Int?
}

struct MangaDexSingleMangaEnvelope: Decodable {
    let data: MangaDexMangaDTO
}

struct MangaDexMangaDTO: Decodable {
    struct AttributesDTO: Decodable {
        struct TagItemDTO: Decodable {
            struct TagAttributesDTO: Decodable {
                let name: FlexibleLocalizedMap?
                let group: String?
            }
            let attributes: TagAttributesDTO?
        }

        let title: FlexibleLocalizedMap?
        let altTitles: [FlexibleLocalizedMap]?
        let description: FlexibleLocalizedMap?
        let originalLanguage: String?
        let availableTranslatedLanguages: [String]?
        let lastChapter: String?
        let lastVolume: String?
        let status: String?
        let year: Int?
        let tags: [TagItemDTO]?
        let updatedAt: String?
    }

    struct RelationshipDTO: Decodable {
        struct RelAttributesDTO: Decodable {
            let fileName: String?
            let name: String?
        }
        let id: String
        let type: String
        let attributes: RelAttributesDTO?
    }

    let id: String
    let attributes: AttributesDTO
    let relationships: [RelationshipDTO]?

    func toDomainManga(
        existingShikimoriId: Int? = nil,
        existingAniListId: Int? = nil,
        fallbackRating: Double? = nil
    ) -> Manga {
        // Extract Russian title from primary title map OR altTitles["ru"]
        let directRuTitle = attributes.title?.russianValue
        let altRuTitles = (attributes.altTitles ?? []).compactMap(\.russianValue)
        let resolvedRussianTitle = directRuTitle ?? altRuTitles.first

        let originalTitle = attributes.title?.originalOrFallbackValue
            ?? (attributes.altTitles ?? []).compactMap(\.originalOrFallbackValue).first
            ?? "Без названия"

        var allAlts: [String] = []
        for ruAlt in altRuTitles where !allAlts.contains(ruAlt) {
            allAlts.append(ruAlt)
        }
        for map in attributes.altTitles ?? [] {
            for val in map.values.values where !val.isEmpty && !allAlts.contains(val) {
                allAlts.append(val)
            }
        }

        // Keep Russian description strictly separate from non-Russian description
        let ruDescription = HTMLSanitizer.clean(attributes.description?.russianValue)
        let fallbackDescription = HTMLSanitizer.clean(attributes.description?.originalOrFallbackValue)
        let hasRuDescription = !ruDescription.isEmpty

        var coverFileName: String?
        var authors: [String] = []
        var artists: [String] = []

        for rel in relationships ?? [] {
            switch rel.type {
            case "cover_art":
                if let file = rel.attributes?.fileName {
                    coverFileName = file
                }
            case "author":
                if let name = rel.attributes?.name, !authors.contains(name) {
                    authors.append(name)
                }
            case "artist":
                if let name = rel.attributes?.name, !artists.contains(name) {
                    artists.append(name)
                }
            default:
                break
            }
        }

        let coverURL: URL? = coverFileName.flatMap {
            URL(string: "https://uploads.mangadex.org/covers/\(id)/\($0).512.jpg")
        }

        var genres: [String] = []
        var tags: [String] = []
        for tag in attributes.tags ?? [] {
            guard let label = tag.attributes?.name?.preferredRussianFirstValue else { continue }
            let localized = RussianCatalogLocalization.localizeGenreOrTag(label)
            if tag.attributes?.group == "genre" {
                genres.append(localized)
            } else {
                tags.append(localized)
            }
        }

        let category: MangaCategory
        switch attributes.originalLanguage?.lowercased() {
        case "ko": category = .manhwa
        case "zh", "zh-hk": category = .manhua
        default: category = .manga
        }

        let mappedStatus: PublicationStatus
        switch attributes.status?.lowercased() {
        case "ongoing": mappedStatus = .releasing
        case "completed": mappedStatus = .finished
        case "hiatus": mappedStatus = .hiatus
        case "cancelled": mappedStatus = .cancelled
        default: mappedStatus = .unknown
        }

        let chapterCount = attributes.lastChapter.flatMap(Int.init)
        let volumeCount = attributes.lastVolume.flatMap(Int.init)
        let availableLangs = (attributes.availableTranslatedLanguages ?? []).compactMap { $0 }

        let officialDexLink = ExternalMangaLink(
            siteName: "MangaDex",
            url: "https://mangadex.org/title/\(id)",
            language: "ru"
        )

        return Manga(
            id: "mangadex-\(id)",
            source: .mangaDex,
            shikimoriId: existingShikimoriId,
            anilistId: existingAniListId,
            mangaDexId: id,
            title: resolvedRussianTitle ?? originalTitle,
            russianTitle: resolvedRussianTitle,
            originalTitle: originalTitle,
            romajiTitle: originalTitle,
            nativeTitle: nil,
            alternativeTitles: allAlts,
            synopsis: hasRuDescription ? ruDescription : "",
            fallbackOriginalSynopsis: fallbackDescription.isEmpty ? nil : fallbackDescription,
            hasRussianSynopsis: hasRuDescription,
            availableTranslatedLanguages: availableLangs,
            russianLicensors: [],
            coverURL: coverURL,
            bannerURL: nil,
            authors: authors,
            artists: artists,
            genres: genres,
            tags: tags,
            releaseYear: attributes.year,
            status: mappedStatus,
            category: category,
            averageRating: fallbackRating,
            popularityCount: nil,
            totalChapters: chapterCount,
            totalVolumes: volumeCount,
            externalLinks: [officialDexLink],
            updatedAt: DateFormatters.parseISO8601(attributes.updatedAt)
        )
    }
}
