import Foundation

final class AniListMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .aniList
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
        var variables: [String: Any] = [
            "page": page,
            "perPage": perPage
        ]

        switch section {
        case .trendingManga:
            variables["sort"] = ["TRENDING_DESC", "POPULARITY_DESC"]
            variables["countryOfOrigin"] = "JP"
        case .popularManhwa:
            variables["sort"] = ["POPULARITY_DESC"]
            variables["countryOfOrigin"] = "KR"
        case .popularManhua:
            variables["sort"] = ["POPULARITY_DESC"]
            variables["countryOfOrigin"] = "CN"
        case .topRated:
            variables["sort"] = ["SCORE_DESC", "POPULARITY_DESC"]
        case .recentlyUpdated:
            variables["sort"] = ["UPDATED_AT_DESC"]
        case .completedClassics:
            variables["status"] = "FINISHED"
            variables["sort"] = ["SCORE_DESC", "POPULARITY_DESC"]
        }

        return try await executePageQuery(variables: variables)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        var variables: [String: Any] = [
            "page": page,
            "perPage": perPage,
            "sort": ["SCORE_DESC", "TRENDING_DESC"]
        ]
        if !preferredGenres.isEmpty {
            variables["genres"] = Array(preferredGenres.prefix(2)).map(RussianCatalogLocalization.englishQueryGenre)
        }
        let response = try await executePageQuery(variables: variables)
        return response.items
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        var variables: [String: Any] = [
            "page": page,
            "perPage": perPage,
            "sort": [filters.sortBy.rawValue]
        ]

        let trimmedQuery = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            variables["search"] = trimmedQuery
        }

        if !filters.selectedGenres.isEmpty {
            variables["genres"] = filters.selectedGenres
                .map(RussianCatalogLocalization.englishQueryGenre)
                .sorted()
        }

        if let category = filters.category {
            variables["countryOfOrigin"] = category.countryCode
        }

        if let status = filters.status, status != .unknown {
            variables["status"] = status.rawValue
        }

        if let year = filters.releaseYear {
            variables["startDateGreater"] = year * 10000
            variables["startDateLesser"] = year * 10000 + 1232
        }

        if let minRating = filters.minimumRating, minRating > 0 {
            variables["minimumScore"] = max(1, Int((minRating * 10.0).rounded()) - 1)
        }

        return try await executePageQuery(variables: variables)
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        guard let anilistId = manga.anilistId else {
            return manga
        }

        let payload: [String: Any] = [
            "query": Self.detailGraphQLQuery,
            "variables": ["id": anilistId]
        ]

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let endpoint = Endpoint(
            host: "graphql.anilist.co",
            path: "/",
            method: .post,
            headers: ["Content-Type": "application/json"],
            body: bodyData
        )

        let response: AniListSingleEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        guard let media = response.data?.Media else {
            return manga
        }
        return media.toDomainManga(
            preservingShikimoriId: manga.shikimoriId,
            preservingMangaDexId: manga.mangaDexId
        )
    }

    private func executePageQuery(variables: [String: Any]) async throws -> PaginatedMangaResponse {
        let payload: [String: Any] = [
            "query": Self.pageGraphQLQuery,
            "variables": variables
        ]

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let endpoint = Endpoint(
            host: "graphql.anilist.co",
            path: "/",
            method: .post,
            headers: ["Content-Type": "application/json"],
            body: bodyData
        )

        let response: AniListPageEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let mediaItems = response.data?.Page?.media ?? []
        let pageInfo = response.data?.Page?.pageInfo

        return PaginatedMangaResponse(
            items: mediaItems.map { $0.toDomainManga() },
            currentPage: pageInfo?.currentPage ?? 1,
            hasNextPage: pageInfo?.hasNextPage ?? false
        )
    }

    private static let mediaFieldsFragment = """
    id
    title {
      romaji
      english
      native
    }
    synonyms
    description(asHtml: false)
    status
    countryOfOrigin
    chapters
    volumes
    averageScore
    popularity
    updatedAt
    startDate {
      year
    }
    coverImage {
      extraLarge
      large
    }
    bannerImage
    genres
    tags {
      name
      isMediaSpoiler
    }
    staff(perPage: 8) {
      edges {
        role
        node {
          name {
            full
          }
        }
      }
    }
    externalLinks {
      site
      url
      language
    }
    """

    private static let pageGraphQLQuery = """
    query (
      $page: Int,
      $perPage: Int,
      $search: String,
      $genres: [String],
      $countryOfOrigin: CountryCode,
      $status: MediaStatus,
      $startDateGreater: FuzzyDateInt,
      $startDateLesser: FuzzyDateInt,
      $minimumScore: Int,
      $sort: [MediaSort]
    ) {
      Page(page: $page, perPage: $perPage) {
        pageInfo {
          currentPage
          hasNextPage
        }
        media(
          type: MANGA,
          isAdult: false,
          search: $search,
          genre_in: $genres,
          countryOfOrigin: $countryOfOrigin,
          status: $status,
          startDate_greater: $startDateGreater,
          startDate_lesser: $startDateLesser,
          averageScore_greater: $minimumScore,
          sort: $sort
        ) {
          \(mediaFieldsFragment)
        }
      }
    }
    """

    private static let detailGraphQLQuery = """
    query ($id: Int) {
      Media(id: $id, type: MANGA) {
        \(mediaFieldsFragment)
      }
    }
    """
}

// MARK: - AniList DTOs

struct AniListPageEnvelope: Decodable {
    struct DataContainer: Decodable {
        struct PageContainer: Decodable {
            struct PageInfo: Decodable {
                let currentPage: Int?
                let hasNextPage: Bool?
            }
            let pageInfo: PageInfo?
            let media: [AniListMediaDTO]?
        }
        let Page: PageContainer?
    }
    let data: DataContainer?
}

struct AniListSingleEnvelope: Decodable {
    struct DataContainer: Decodable {
        let Media: AniListMediaDTO?
    }
    let data: DataContainer?
}

struct AniListMediaDTO: Decodable {
    struct TitleDTO: Decodable {
        let romaji: String?
        let english: String?
        let native: String?
    }

    struct FuzzyDateDTO: Decodable {
        let year: Int?
    }

    struct CoverImageDTO: Decodable {
        let extraLarge: String?
        let large: String?
    }

    struct TagDTO: Decodable {
        let name: String
        let isMediaSpoiler: Bool?
    }

    struct StaffConnectionDTO: Decodable {
        struct StaffEdgeDTO: Decodable {
            struct StaffNodeDTO: Decodable {
                struct StaffNameDTO: Decodable {
                    let full: String?
                }
                let name: StaffNameDTO?
            }
            let role: String?
            let node: StaffNodeDTO?
        }
        let edges: [StaffEdgeDTO]?
    }

    struct ExternalLinkDTO: Decodable {
        let site: String?
        let url: String?
        let language: String?
    }

    let id: Int
    let title: TitleDTO?
    let synonyms: [String]?
    let description: String?
    let status: String?
    let countryOfOrigin: String?
    let chapters: Int?
    let volumes: Int?
    let averageScore: Int?
    let popularity: Int?
    let updatedAt: Int?
    let startDate: FuzzyDateDTO?
    let coverImage: CoverImageDTO?
    let bannerImage: String?
    let genres: [String]?
    let tags: [TagDTO]?
    let staff: StaffConnectionDTO?
    let externalLinks: [ExternalLinkDTO]?

    func toDomainManga(
        preservingShikimoriId: Int? = nil,
        preservingMangaDexId: String? = nil
    ) -> Manga {
        let syms = synonyms ?? []
        let resolvedTitles = TitleLocalizationEngine.resolveTitle(
            russianCandidates: syms.filter { TitleLocalizationEngine.isVerifiedRussianText($0) }.map(Optional.some),
            englishCandidates: [title?.english] + syms.map(Optional.some),
            romajiTitle: title?.romaji,
            originalFallback: title?.romaji ?? title?.native,
            nativeTitle: title?.native
        )

        var authors: [String] = []
        var artists: [String] = []

        for edge in staff?.edges ?? [] {
            guard let fullName = edge.node?.name?.full, !fullName.isEmpty else { continue }
            let role = (edge.role ?? "").lowercased()
            if role.contains("story") || role.contains("original") || role.contains("author") {
                if !authors.contains(fullName) { authors.append(fullName) }
            }
            if role.contains("art") || role.contains("illustrat") {
                if !artists.contains(fullName) { artists.append(fullName) }
            }
            if authors.isEmpty && artists.isEmpty {
                authors.append(fullName)
            }
        }

        let cleanTags = (tags ?? [])
            .filter { ($0.isMediaSpoiler ?? false) == false }
            .map(\.name)
            .prefix(12)

        let links: [ExternalMangaLink] = (externalLinks ?? []).compactMap { link in
            guard let site = link.site, let url = link.url, url.hasPrefix("http") else { return nil }
            return ExternalMangaLink(siteName: site, url: url, language: link.language)
        }

        let coverString = coverImage?.extraLarge ?? coverImage?.large
        let normalizedScore = averageScore.map { Double($0) / 10.0 }
        let updatedDate = updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let cleanedDesc = HTMLSanitizer.clean(description)
        let isRuDesc = TitleLocalizationEngine.isVerifiedRussianText(cleanedDesc)
        let enDesc = isRuDesc ? nil : (cleanedDesc.isEmpty ? nil : cleanedDesc)

        return Manga(
            id: "anilist-\(id)",
            source: .aniList,
            shikimoriId: preservingShikimoriId,
            anilistId: id,
            mangaDexId: preservingMangaDexId,
            title: resolvedTitles.displayTitle,
            russianTitle: resolvedTitles.russianTitle,
            englishTitle: resolvedTitles.englishTitle,
            originalTitle: resolvedTitles.originalTitle,
            romajiTitle: resolvedTitles.romajiTitle,
            nativeTitle: resolvedTitles.nativeTitle,
            alternativeTitles: syms,
            synopsis: isRuDesc ? cleanedDesc : "",
            englishSynopsis: enDesc,
            fallbackOriginalSynopsis: enDesc,
            hasRussianSynopsis: isRuDesc,
            availableTranslatedLanguages: [],
            russianLicensors: [],
            coverURL: coverString.flatMap(URL.init(string:)),
            bannerURL: bannerImage.flatMap(URL.init(string:)),
            authors: authors,
            artists: artists,
            genres: (genres ?? []).map(RussianCatalogLocalization.localizeGenreOrTag),
            tags: Array(cleanTags).map(RussianCatalogLocalization.localizeGenreOrTag),
            releaseYear: startDate?.year,
            status: PublicationStatus(rawValue: status ?? "") ?? .unknown,
            category: MangaCategory.fromCountryCode(countryOfOrigin),
            averageRating: normalizedScore,
            popularityCount: popularity,
            totalChapters: chapters,
            totalVolumes: volumes,
            externalLinks: links,
            updatedAt: updatedDate
        )
    }
}
