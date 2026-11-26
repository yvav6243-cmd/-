import Foundation

final class ShikimoriMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .shikimori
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
            "limit": min(perPage, 50),
            "censored": true
        ]

        switch section {
        case .trendingManga:
            variables["kind"] = "manga"
            variables["order"] = "popularity"
            variables["status"] = "ongoing"
        case .popularManhwa:
            variables["kind"] = "manhwa"
            variables["order"] = "popularity"
        case .popularManhua:
            variables["kind"] = "manhua"
            variables["order"] = "popularity"
        case .topRated:
            variables["kind"] = "manga,manhwa,manhua"
            variables["order"] = "ranked"
        case .recentlyUpdated:
            variables["kind"] = "manga,manhwa,manhua"
            variables["order"] = "popularity"
            variables["status"] = "ongoing"
        }

        return try await executeGraphQLList(variables: variables, page: page, perPage: perPage)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        let variables: [String: Any] = [
            "page": page,
            "limit": min(perPage, 30),
            "kind": "manga,manhwa,manhua",
            "order": "ranked",
            "censored": true
        ]
        let response = try await executeGraphQLList(variables: variables, page: page, perPage: perPage)
        if preferredGenres.isEmpty {
            return response.items
        }
        let wanted = Set(preferredGenres.map { $0.lowercased() })
        let prioritized = response.items.sorted { lhs, rhs in
            let lHits = lhs.genres.filter { wanted.contains($0.lowercased()) }.count
            let rHits = rhs.genres.filter { wanted.contains($0.lowercased()) }.count
            return lHits > rHits
        }
        return prioritized
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 24
    ) async throws -> PaginatedMangaResponse {
        var variables: [String: Any] = [
            "page": page,
            "limit": min(perPage, 50),
            "censored": true
        ]

        let trimmedQuery = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            variables["search"] = trimmedQuery
        }

        if let cat = filters.category {
            variables["kind"] = cat.shikimoriKind
        } else {
            variables["kind"] = "manga,manhwa,manhua"
        }

        if let status = filters.status {
            switch status {
            case .releasing: variables["status"] = "ongoing"
            case .finished: variables["status"] = "released"
            case .hiatus: variables["status"] = "paused"
            case .cancelled: variables["status"] = "discontinued"
            case .notYetReleased: variables["status"] = "anons"
            case .unknown: break
            }
        }

        if let year = filters.releaseYear {
            variables["season"] = String(year)
        }

        if let minScore = filters.minimumRating, minScore >= 1 {
            variables["score"] = max(1, min(9, Int(minScore.rounded(.down))))
        }

        switch filters.sortBy {
        case .popularity, .trending, .latestUpdates:
            variables["order"] = "popularity"
        case .rating:
            variables["order"] = "ranked"
        case .newestRelease:
            variables["order"] = "aired_on"
        }

        var response = try await executeGraphQLList(variables: variables, page: page, perPage: perPage)

        if !filters.selectedGenres.isEmpty {
            let wanted = Set(filters.selectedGenres.map { $0.lowercased() })
            let filtered = response.items.filter { item in
                let itemGenres = Set(item.genres.map { $0.lowercased() })
                return !wanted.isDisjoint(with: itemGenres)
            }
            response = PaginatedMangaResponse(
                items: filtered,
                currentPage: response.currentPage,
                hasNextPage: response.hasNextPage
            )
        }

        return response
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        if let shikiId = manga.shikimoriId {
            let variables: [String: Any] = [
                "ids": String(shikiId),
                "limit": 1
            ]
            let result = try await executeGraphQLList(variables: variables, page: 1, perPage: 1)
            if let found = result.items.first {
                return mergeEnriched(base: manga, shikimori: found)
            }
        }

        if let matched = try await findBestRussianMatch(for: manga) {
            return mergeEnriched(base: manga, shikimori: matched)
        }

        return manga
    }

    func findBestRussianMatch(for manga: Manga) async throws -> Manga? {
        let queries = [manga.russianTitle, manga.originalTitle, manga.romajiTitle, manga.title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let knownNorms = Set(
            manga.allSearchableTitles
                .map(RussianCatalogLocalization.normalizeForMatching)
                .filter { !$0.isEmpty }
        )

        for term in queries.uniqued().prefix(2) {
            let variables: [String: Any] = [
                "search": term,
                "limit": 5,
                "kind": "manga,manhwa,manhua",
                "censored": true
            ]
            let candidates = (try? await executeGraphQLList(variables: variables, page: 1, perPage: 5).items) ?? []
            for candidate in candidates {
                let candidateNorms = candidate.allSearchableTitles
                    .map(RussianCatalogLocalization.normalizeForMatching)
                    .filter { !$0.isEmpty }

                if candidateNorms.contains(where: { knownNorms.contains($0) }) {
                    return candidate
                }

                for known in knownNorms where known.count >= 6 {
                    if candidateNorms.contains(where: { $0.count >= 6 && ($0.hasPrefix(known) || known.hasPrefix($0)) }) {
                        return candidate
                    }
                }
            }
        }
        return nil
    }

    func mergeEnriched(base: Manga, shikimori: Manga) -> Manga {
        let bestRuTitle = shikimori.russianTitle ?? base.russianTitle
        let bestRuSynopsis: String
        let hasRuSyn: Bool
        if shikimori.hasRussianSynopsis && !shikimori.synopsis.isEmpty {
            bestRuSynopsis = shikimori.synopsis
            hasRuSyn = true
        } else if base.hasRussianSynopsis && !base.synopsis.isEmpty {
            bestRuSynopsis = base.synopsis
            hasRuSyn = true
        } else {
            bestRuSynopsis = ""
            hasRuSyn = false
        }

        let combinedAlts = (shikimori.alternativeTitles + base.alternativeTitles).uniqued()
        let combinedLinks = (base.externalLinks + shikimori.externalLinks).uniqued()

        return Manga(
            id: base.id,
            source: base.source,
            shikimoriId: shikimori.shikimoriId ?? base.shikimoriId,
            anilistId: base.anilistId ?? shikimori.anilistId,
            mangaDexId: base.mangaDexId ?? shikimori.mangaDexId,
            title: bestRuTitle ?? base.title,
            russianTitle: bestRuTitle,
            originalTitle: base.originalTitle ?? shikimori.originalTitle,
            romajiTitle: shikimori.romajiTitle ?? base.romajiTitle,
            nativeTitle: shikimori.nativeTitle ?? base.nativeTitle,
            alternativeTitles: combinedAlts,
            synopsis: bestRuSynopsis,
            fallbackOriginalSynopsis: base.fallbackOriginalSynopsis ?? shikimori.fallbackOriginalSynopsis,
            hasRussianSynopsis: hasRuSyn,
            availableTranslatedLanguages: base.availableTranslatedLanguages.isEmpty
                ? shikimori.availableTranslatedLanguages
                : base.availableTranslatedLanguages,
            russianLicensors: shikimori.russianLicensors.isEmpty ? base.russianLicensors : shikimori.russianLicensors,
            coverURL: base.coverURL ?? shikimori.coverURL,
            bannerURL: base.bannerURL ?? shikimori.bannerURL,
            authors: !shikimori.authors.isEmpty ? shikimori.authors : base.authors,
            artists: !shikimori.artists.isEmpty ? shikimori.artists : base.artists,
            genres: !shikimori.genres.isEmpty ? shikimori.genres : base.genres,
            tags: base.tags,
            releaseYear: base.releaseYear ?? shikimori.releaseYear,
            status: base.status != .unknown ? base.status : shikimori.status,
            category: base.source == .mangaDex ? base.category : shikimori.category,
            averageRating: shikimori.averageRating ?? base.averageRating,
            popularityCount: base.popularityCount ?? shikimori.popularityCount,
            totalChapters: shikimori.totalChapters ?? base.totalChapters,
            totalVolumes: shikimori.totalVolumes ?? base.totalVolumes,
            externalLinks: combinedLinks,
            updatedAt: base.updatedAt ?? shikimori.updatedAt
        )
    }

    private func executeGraphQLList(
        variables: [String: Any],
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse {
        let payload: [String: Any] = [
            "query": Self.mangasGraphQLQuery,
            "variables": variables
        ]

        let body = try JSONSerialization.data(withJSONObject: payload)
        let endpoint = Endpoint(
            host: "shikimori.one",
            path: "/api/graphql",
            method: .post,
            headers: ["Content-Type": "application/json"],
            body: body
        )

        do {
            let envelope: ShikimoriGraphQLEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
            let dtos = envelope.data?.mangas ?? []
            let items = dtos.map { $0.toDomainManga() }
            return PaginatedMangaResponse(
                items: items,
                currentPage: page,
                hasNextPage: items.count >= perPage
            )
        } catch let error as NetworkError where !error.isOfflineError {
            return try await executeRESTFallback(variables: variables, page: page, perPage: perPage)
        }
    }

    private func executeRESTFallback(
        variables: [String: Any],
        page: Int,
        perPage: Int
    ) async throws -> PaginatedMangaResponse {
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(min(perPage, 50))),
            URLQueryItem(name: "censored", value: "true")
        ]
        for key in ["search", "kind", "order", "status", "season", "score"] {
            if let val = variables[key] {
                queryItems.append(URLQueryItem(name: key, value: "\(val)"))
            }
        }

        let endpoint = Endpoint(
            host: "shikimori.one",
            path: "/api/mangas",
            queryItems: queryItems
        )
        let list: [ShikimoriRESTMangaDTO] = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let items = list.map { $0.toDomainManga() }
        return PaginatedMangaResponse(
            items: items,
            currentPage: page,
            hasNextPage: items.count >= perPage
        )
    }

    private static let mangasGraphQLQuery = """
    query (
      $page: PositiveInt,
      $limit: PositiveInt,
      $search: String,
      $kind: MangaKindString,
      $order: OrderEnum,
      $status: MangaStatusString,
      $season: SeasonString,
      $score: Int,
      $censored: Boolean,
      $ids: String
    ) {
      mangas(
        page: $page,
        limit: $limit,
        search: $search,
        kind: $kind,
        order: $order,
        status: $status,
        season: $season,
        score: $score,
        censored: $censored,
        ids: $ids
      ) {
        id
        name
        russian
        licenseNameRu
        english
        japanese
        synonyms
        kind
        score
        status
        chapters
        volumes
        licensors
        description
        url
        airedOn {
          year
        }
        poster {
          originalUrl
          mainUrl
        }
        genres {
          name
          russian
          kind
        }
        personRoles {
          rolesEn
          rolesRu
          person {
            name
            russian
          }
        }
      }
    }
    """
}

// MARK: - Shikimori GraphQL & REST DTOs

struct ShikimoriGraphQLEnvelope: Decodable {
    struct DataContainer: Decodable {
        let mangas: [ShikimoriGraphQLMangaDTO]?
    }
    let data: DataContainer?
}

struct ShikimoriGraphQLMangaDTO: Decodable {
    struct AiredOnDTO: Decodable {
        let year: Int?
    }

    struct PosterDTO: Decodable {
        let originalUrl: String?
        let mainUrl: String?
    }

    struct GenreDTO: Decodable {
        let name: String?
        let russian: String?
        let kind: String?
    }

    struct PersonRoleDTO: Decodable {
        struct PersonDTO: Decodable {
            let name: String?
            let russian: String?
        }
        let rolesEn: [String]?
        let rolesRu: [String]?
        let person: PersonDTO?
    }

    let id: String
    let name: String
    let russian: String?
    let licenseNameRu: String?
    let english: String?
    let japanese: String?
    let synonyms: [String]?
    let kind: String?
    let score: Double?
    let status: String?
    let chapters: Int?
    let volumes: Int?
    let licensors: [String]?
    let description: String?
    let url: String?
    let airedOn: AiredOnDTO?
    let poster: PosterDTO?
    let genres: [GenreDTO]?
    let personRoles: [PersonRoleDTO]?

    func toDomainManga() -> Manga {
        let intId = Int(id)
        let ruTitle = [licenseNameRu, russian]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        var alts: [String] = []
        if let licenseNameRu, !licenseNameRu.isEmpty { alts.append(licenseNameRu) }
        if let russian, !russian.isEmpty, russian != licenseNameRu { alts.append(russian) }
        if let english, !english.isEmpty { alts.append(english) }
        alts.append(contentsOf: synonyms ?? [])

        let cleanedDesc = HTMLSanitizer.clean(description)
        let hasRuDesc = !cleanedDesc.isEmpty && RussianCatalogLocalization.containsCyrillic(cleanedDesc)

        var authors: [String] = []
        var artists: [String] = []
        for role in personRoles ?? [] {
            let displayPerson = (role.person?.russian?.isEmpty == false ? role.person?.russian : role.person?.name) ?? ""
            guard !displayPerson.isEmpty else { continue }
            let joinedRoles = ((role.rolesEn ?? []) + (role.rolesRu ?? [])).joined(separator: " ").lowercased()
            if joinedRoles.contains("story") || joinedRoles.contains("сюжет") || joinedRoles.contains("автор") {
                if !authors.contains(displayPerson) { authors.append(displayPerson) }
            }
            if joinedRoles.contains("art") || joinedRoles.contains("рисовка") || joinedRoles.contains("художник") {
                if !artists.contains(displayPerson) { artists.append(displayPerson) }
            }
        }

        let ruGenres = (genres ?? []).compactMap { g -> String? in
            if let ru = g.russian, !ru.isEmpty { return ru }
            if let en = g.name, !en.isEmpty { return RussianCatalogLocalization.localizeGenreOrTag(en) }
            return nil
        }

        let mappedStatus: PublicationStatus
        switch status?.lowercased() {
        case "ongoing": mappedStatus = .releasing
        case "released": mappedStatus = .finished
        case "paused": mappedStatus = .hiatus
        case "discontinued": mappedStatus = .cancelled
        case "anons": mappedStatus = .notYetReleased
        default: mappedStatus = .unknown
        }

        let posterString = poster?.originalUrl ?? poster?.mainUrl
        let resolvedCover: URL? = posterString.flatMap { raw in
            if raw.hasPrefix("http") { return URL(string: raw) }
            return URL(string: "https://shikimori.one\(raw)")
        }

        var links: [ExternalMangaLink] = []
        if let url, !url.isEmpty {
            let full = url.hasPrefix("http") ? url : "https://shikimori.one\(url)"
            links.append(ExternalMangaLink(siteName: "Shikimori (RU)", url: full, language: "ru"))
        }

        return Manga(
            id: "shikimori-\(id)",
            source: .shikimori,
            shikimoriId: intId,
            anilistId: nil,
            mangaDexId: nil,
            title: ruTitle ?? name,
            russianTitle: ruTitle,
            originalTitle: english ?? name,
            romajiTitle: name,
            nativeTitle: japanese,
            alternativeTitles: alts,
            synopsis: hasRuDesc ? cleanedDesc : "",
            fallbackOriginalSynopsis: hasRuDesc ? nil : (cleanedDesc.isEmpty ? nil : cleanedDesc),
            hasRussianSynopsis: hasRuDesc,
            availableTranslatedLanguages: [],
            russianLicensors: licensors ?? [],
            coverURL: resolvedCover,
            bannerURL: nil,
            authors: authors,
            artists: artists,
            genres: ruGenres,
            tags: [],
            releaseYear: airedOn?.year,
            status: mappedStatus,
            category: MangaCategory.fromShikimoriKind(kind),
            averageRating: (score ?? 0) > 0 ? score : nil,
            popularityCount: nil,
            totalChapters: (chapters ?? 0) > 0 ? chapters : nil,
            totalVolumes: (volumes ?? 0) > 0 ? volumes : nil,
            externalLinks: links,
            updatedAt: nil
        )
    }
}

struct ShikimoriRESTMangaDTO: Decodable {
    struct ImageDTO: Decodable {
        let original: String?
        let preview: String?
    }

    let id: Int
    let name: String
    let russian: String?
    let image: ImageDTO?
    let url: String?
    let kind: String?
    let score: String?
    let status: String?
    let volumes: Int?
    let chapters: Int?
    let aired_on: String?

    func toDomainManga() -> Manga {
        let ruTitle = russian?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRu = (ruTitle?.isEmpty == false) ? ruTitle : nil

        let coverPath = image?.original ?? image?.preview
        let coverURL = coverPath.flatMap { path -> URL? in
            if path.hasPrefix("http") { return URL(string: path) }
            return URL(string: "https://shikimori.one\(path)")
        }

        let year: Int? = aired_on.flatMap { str in
            guard str.count >= 4 else { return nil }
            return Int(str.prefix(4))
        }

        let parsedScore = score.flatMap(Double.init)

        let mappedStatus: PublicationStatus
        switch status?.lowercased() {
        case "ongoing": mappedStatus = .releasing
        case "released": mappedStatus = .finished
        case "paused": mappedStatus = .hiatus
        case "discontinued": mappedStatus = .cancelled
        case "anons": mappedStatus = .notYetReleased
        default: mappedStatus = .unknown
        }

        var links: [ExternalMangaLink] = []
        if let url, !url.isEmpty {
            let full = url.hasPrefix("http") ? url : "https://shikimori.one\(url)"
            links.append(ExternalMangaLink(siteName: "Shikimori (RU)", url: full, language: "ru"))
        }

        return Manga(
            id: "shikimori-\(id)",
            source: .shikimori,
            shikimoriId: id,
            title: cleanRu ?? name,
            russianTitle: cleanRu,
            originalTitle: name,
            romajiTitle: name,
            coverURL: coverURL,
            releaseYear: year,
            status: mappedStatus,
            category: MangaCategory.fromShikimoriKind(kind),
            averageRating: (parsedScore ?? 0) > 0 ? parsedScore : nil,
            totalChapters: (chapters ?? 0) > 0 ? chapters : nil,
            totalVolumes: (volumes ?? 0) > 0 ? volumes : nil,
            externalLinks: links
        )
    }
}
