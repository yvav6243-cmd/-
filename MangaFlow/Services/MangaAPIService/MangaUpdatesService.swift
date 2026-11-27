import Foundation

struct MangaUpdatesReleaseSummary: Equatable {
    let seriesId: Int
    let latestChapter: Int?
    let totalTrackedReleases: Int
    let isLicensed: Bool
    let publishers: [String]
    let activeGroups: [String]
    let officialLinks: [AuthorizedPlatformLink]
}

/// Official MangaUpdates (Baka-Updates) REST API v1 provider (https://api.mangaupdates.com/v1).
/// Provides series search, detailed metadata, licensed publishers, verified official platform links
/// (WEBTOON, Tapas, MANGA Plus, Comikey, INKR, K MANGA, Manta, Tappytoon, VIZ), and release group tracking.
final class MangaUpdatesService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .mangaUpdates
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
        var payload: [String: Any] = [
            "page": page,
            "perpage": min(perPage, 25)
        ]

        switch section {
        case .trendingManga:
            payload["type"] = ["Manga"]
            payload["orderby"] = "rating"
        case .popularManhwa:
            payload["type"] = ["Manhwa"]
            payload["orderby"] = "rating"
        case .popularManhua:
            payload["type"] = ["Manhua"]
            payload["orderby"] = "rating"
        case .topRated:
            payload["orderby"] = "rating"
        case .recentlyUpdated:
            payload["orderby"] = "date_added"
        case .completedClassics:
            payload["orderby"] = "rating"
        }

        return try await executeSearch(payload: payload, page: page)
    }

    func fetchRecommendations(
        preferredGenres: [String],
        language: ContentLanguage = .russian,
        page: Int = 1,
        perPage: Int = 12
    ) async throws -> [Manga] {
        var payload: [String: Any] = [
            "page": page,
            "perpage": min(perPage, 20),
            "orderby": "rating"
        ]
        if !preferredGenres.isEmpty {
            payload["genre"] = Array(preferredGenres.prefix(2)).map(RussianCatalogLocalization.englishQueryGenre)
        }
        return try await executeSearch(payload: payload, page: page).items
    }

    func searchManga(
        filters: SearchFilters,
        page: Int = 1,
        perPage: Int = 20
    ) async throws -> PaginatedMangaResponse {
        var payload: [String: Any] = [
            "page": page,
            "perpage": min(perPage, 25)
        ]

        let trimmed = filters.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            payload["search"] = trimmed
        }

        if let category = filters.category {
            switch category {
            case .manga: payload["type"] = ["Manga"]
            case .manhwa: payload["type"] = ["Manhwa"]
            case .manhua: payload["type"] = ["Manhua"]
            }
        }

        if !filters.selectedGenres.isEmpty {
            payload["genre"] = filters.selectedGenres.map(RussianCatalogLocalization.englishQueryGenre)
        }

        if let year = filters.releaseYear {
            payload["year"] = String(year)
        }

        switch filters.sortBy {
        case .rating: payload["orderby"] = "rating"
        case .newestRelease, .latestUpdates: payload["orderby"] = "year"
        case .popularity, .trending: payload["orderby"] = trimmed.isEmpty ? "rating" : "score"
        }

        return try await executeSearch(payload: payload, page: page)
    }

    func fetchMangaDetails(_ manga: Manga) async throws -> Manga {
        if let seriesId = manga.mangaUpdatesId {
            let detail = try await fetchSeriesDetailDTO(seriesId: seriesId)
            return detail.toDomainManga()
        }

        let term = manga.englishTitle ?? manga.romajiTitle ?? manga.originalTitle ?? manga.title
        let candidates = try await searchManga(filters: SearchFilters(query: term), page: 1, perPage: 5).items
        let knownNorms = Set(manga.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { $0.count >= 3 })
        if let matched = candidates.first(where: { cand in
            cand.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).contains(where: { knownNorms.contains($0) })
        }), let sid = matched.mangaUpdatesId {
            if let detail = try? await fetchSeriesDetailDTO(seriesId: sid) {
                return detail.toDomainManga()
            }
            return matched
        }
        return manga
    }

    /// Queries MangaUpdates series details + release tracker to report official licensed platforms,
    /// latest published chapter, and active scanlation groups across platforms.
    func fetchSeriesReleaseSummary(for manga: Manga) async -> MangaUpdatesReleaseSummary? {
        var resolvedSeriesId = manga.mangaUpdatesId

        if resolvedSeriesId == nil {
            let term = manga.englishTitle ?? manga.romajiTitle ?? manga.originalTitle ?? manga.title
            if let results = try? await searchManga(filters: SearchFilters(query: term), page: 1, perPage: 5).items {
                let targetNorms = Set(manga.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).filter { $0.count >= 3 })
                let match = results.first(where: { cand in
                    cand.allSearchableTitles.map(RussianCatalogLocalization.normalizeForMatching).contains(where: { targetNorms.contains($0) })
                })
                resolvedSeriesId = match?.mangaUpdatesId
            }
        }

        guard let seriesId = resolvedSeriesId,
              let detail = try? await fetchSeriesDetailDTO(seriesId: seriesId) else {
            return nil
        }

        // Fetch latest tracked group releases (paginated endpoint, page 1 = 25 most recent releases)
        let releasePayload: [String: Any] = [
            "search": detail.title,
            "search_type": "series",
            "page": 1,
            "perpage": 25
        ]
        var trackedCount = 0
        var groups: [String] = []
        if let body = try? JSONSerialization.data(withJSONObject: releasePayload) {
            let relEndpoint = Endpoint(
                host: "api.mangaupdates.com",
                path: "/v1/releases/search",
                method: .post,
                headers: ["Content-Type": "application/json"],
                body: body
            )
            if let relResp: MangaUpdatesReleasesEnvelope = try? await httpClient.send(relEndpoint, decoder: JSONDecoder()) {
                trackedCount = relResp.total_hits ?? relResp.results.count
                let exactSeriesTitle = RussianCatalogLocalization.normalizeForMatching(detail.title)
                for item in relResp.results {
                    let recTitle = RussianCatalogLocalization.normalizeForMatching(item.record.title ?? "")
                    if recTitle == exactSeriesTitle || recTitle.contains(exactSeriesTitle) || exactSeriesTitle.contains(recTitle) {
                        for grp in item.record.groups ?? [] {
                            if let name = grp.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !name.isEmpty,
                               !groups.contains(name) {
                                groups.append(name)
                            }
                        }
                    }
                }
            }
        }

        let officialLinks = Self.extractOfficialLinks(fromMarkdown: detail.description)
        let publisherNames = (detail.publishers ?? []).compactMap { pub -> String? in
            guard let name = pub.publisher_name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
            if let type = pub.type, !type.isEmpty {
                return "\(name) (\(type))"
            }
            return name
        }.uniqued()

        return MangaUpdatesReleaseSummary(
            seriesId: seriesId,
            latestChapter: detail.latest_chapter,
            totalTrackedReleases: trackedCount,
            isLicensed: detail.licensed ?? false,
            publishers: publisherNames,
            activeGroups: groups,
            officialLinks: officialLinks
        )
    }

    private func fetchSeriesDetailDTO(seriesId: Int) async throws -> MangaUpdatesSeriesDetailDTO {
        let endpoint = Endpoint(
            host: "api.mangaupdates.com",
            path: "/v1/series/\(seriesId)"
        )
        return try await httpClient.send(endpoint, decoder: JSONDecoder())
    }

    private func executeSearch(payload: [String: Any], page: Int) async throws -> PaginatedMangaResponse {
        let body = try JSONSerialization.data(withJSONObject: payload)
        let endpoint = Endpoint(
            host: "api.mangaupdates.com",
            path: "/v1/series/search",
            method: .post,
            headers: ["Content-Type": "application/json"],
            body: body
        )
        let envelope: MangaUpdatesSearchEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
        let items = envelope.results
            .filter { ($0.record.type ?? "").lowercased() != "novel" }
            .map { $0.record.toDomainManga() }
        let total = envelope.total_hits ?? items.count
        let perPage = (payload["perpage"] as? Int) ?? 20
        return PaginatedMangaResponse(
            items: items,
            currentPage: page,
            hasNextPage: (page * perPage) < total,
            activeProviders: [.mangaUpdates]
        )
    }

    /// Extracts verified official publisher/platform links (`[Name](https://...)`) embedded in MangaUpdates series descriptions
    /// (e.g. Tapas, WEBTOON, MANGA Plus, Comikey, INKR, K MANGA, Manta, Tappytoon, VIZ, KakaoPage, Russian publishers).
    static func extractOfficialLinks(fromMarkdown text: String?) -> [AuthorizedPlatformLink] {
        guard let text, !text.isEmpty else { return [] }
        guard let regex = try? NSRegularExpression(pattern: "\\[([^\\]]{2,45})\\]\\((https?://[^\\s\\)]+)\\)", options: []) else {
            return []
        }

        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        var results: [AuthorizedPlatformLink] = []
        var seenURLs: Set<String> = []

        for match in matches {
            guard let labelRange = Range(match.range(at: 1), in: text),
                  let urlRange = Range(match.range(at: 2), in: text) else { continue }
            let rawLabel = String(text[labelRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawURL = String(text[urlRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seenURLs.contains(rawURL), let parsedURL = URL(string: rawURL) else { continue }
            seenURLs.insert(rawURL)

            let source = ChapterContentSource.from(externalURL: parsedURL)
            let host = parsedURL.host?.lowercased() ?? ""

            // Only retain recognized official legal platforms & publishers
            let knownOfficialHosts = [
                "mangaplus.shueisha", "webtoons.com", "tapas.io", "comikey.com", "inkr.com",
                "kmanga.kodansha", "kodansha.us", "manta.net", "tappytoon.com", "viz.com",
                "yenpress.com", "lezhin", "pocketcomics", "mangaplaza.com", "webnovel.com",
                "kakao.com", "naver.com", "litres.ru", "books.yandex", "azbooka.ru",
                "ast.ru", "xlm.ru", "istari.ru", "comic-walker", "shonenjumpplus"
            ]
            guard knownOfficialHosts.contains(where: { host.contains($0) }) else { continue }

            let displayName = source != .externalOfficial ? source.displayName : rawLabel
            let langBadge: String
            if host.contains(".ru") || rawLabel.lowercased().contains("rus") || rawLabel.lowercased().contains("русс") {
                langBadge = "RU"
            } else if host.contains("kakao.com") || host.contains("naver.com") {
                langBadge = "KO"
            } else if host.contains("shonenjumpplus") || host.contains("comic-walker") {
                langBadge = "JA"
            } else {
                langBadge = "EN"
            }

            results.append(AuthorizedPlatformLink(
                platformName: displayName,
                url: rawURL,
                languageBadge: langBadge,
                sourceKind: source,
                requiresOfficialAppOrAuth: true
            ))
        }

        return results
    }
}

// MARK: - MangaUpdates v1 DTOs

struct MangaUpdatesImageDTO: Decodable {
    struct ImageURLDTO: Decodable {
        let original: String?
        let thumb: String?
    }
    let url: ImageURLDTO?
}

struct MangaUpdatesGenreDTO: Decodable {
    let genre: String?
}

struct MangaUpdatesSearchEnvelope: Decodable {
    struct ResultItemDTO: Decodable {
        let record: MangaUpdatesSearchRecordDTO
    }
    let total_hits: Int?
    let results: [ResultItemDTO]
}

struct MangaUpdatesSearchRecordDTO: Decodable {
    let series_id: Int
    let title: String
    let url: String?
    let description: String?
    let image: MangaUpdatesImageDTO?
    let type: String?
    let year: String?
    let bayesian_rating: Double?
    let rating_votes: Int?
    let genres: [MangaUpdatesGenreDTO]?
    let latest_chapter: Int?

    func toDomainManga() -> Manga {
        let officialLinks = MangaUpdatesService.extractOfficialLinks(fromMarkdown: description)
        var links: [ExternalMangaLink] = officialLinks.map {
            ExternalMangaLink(siteName: $0.platformName, url: $0.url, language: $0.languageBadge.lowercased())
        }
        if let url, url.hasPrefix("http") {
            links.append(ExternalMangaLink(siteName: "MangaUpdates", url: url, language: "en"))
        }

        let category: MangaCategory
        switch type?.lowercased() {
        case "manhwa": category = .manhwa
        case "manhua": category = .manhua
        default: category = .manga
        }

        let cleanedDesc = HTMLSanitizer.clean(description)
        let isRuDesc = TitleLocalizationEngine.isVerifiedRussianText(cleanedDesc)
        let enDesc = isRuDesc ? nil : (cleanedDesc.isEmpty ? nil : cleanedDesc)

        let resolved = TitleLocalizationEngine.resolveTitle(
            russianCandidates: [],
            englishCandidates: [title],
            romajiTitle: nil,
            originalFallback: title,
            nativeTitle: nil
        )

        return Manga(
            id: "mu-\(series_id)",
            source: .mangaUpdates,
            contributingSources: [.mangaUpdates],
            mangaUpdatesId: series_id,
            title: resolved.displayTitle,
            russianTitle: resolved.russianTitle,
            englishTitle: resolved.englishTitle,
            originalTitle: resolved.originalTitle,
            synopsis: isRuDesc ? cleanedDesc : "",
            englishSynopsis: enDesc,
            fallbackOriginalSynopsis: enDesc,
            hasRussianSynopsis: isRuDesc,
            coverURL: (image?.url?.original ?? image?.url?.thumb).flatMap(URL.init(string:)),
            genres: (genres ?? []).compactMap(\.genre),
            releaseYear: year.flatMap { Int($0.prefix(4)) },
            status: .unknown,
            category: category,
            averageRating: (bayesian_rating ?? 0) > 0 ? bayesian_rating : nil,
            popularityCount: rating_votes,
            totalChapters: (latest_chapter ?? 0) > 0 ? latest_chapter : nil,
            externalLinks: links.uniqued()
        )
    }
}

struct MangaUpdatesSeriesDetailDTO: Decodable {
    struct AssociatedTitleDTO: Decodable {
        let title: String?
    }
    struct AuthorDTO: Decodable {
        let name: String?
        let type: String?
    }
    struct PublisherDTO: Decodable {
        let publisher_name: String?
        let type: String?
    }

    let series_id: Int
    let title: String
    let url: String?
    let associated: [AssociatedTitleDTO]?
    let description: String?
    let image: MangaUpdatesImageDTO?
    let type: String?
    let year: String?
    let genres: [MangaUpdatesGenreDTO]?
    let latest_chapter: Int?
    let completed: Bool?
    let licensed: Bool?
    let bayesian_rating: Double?
    let rating_votes: Int?
    let authors: [AuthorDTO]?
    let publishers: [PublisherDTO]?

    func toDomainManga() -> Manga {
        let assocTitles = (associated ?? []).compactMap(\.title)
        let ruCandidates = assocTitles.filter { TitleLocalizationEngine.isVerifiedRussianText($0) }.map(Optional.some)
        let resolved = TitleLocalizationEngine.resolveTitle(
            russianCandidates: ruCandidates,
            englishCandidates: [title] + assocTitles.map(Optional.some),
            romajiTitle: nil,
            originalFallback: title,
            nativeTitle: assocTitles.first(where: { TitleLocalizationEngine.containsCJKOrHangul($0) })
        )

        var authorNames: [String] = []
        var artistNames: [String] = []
        for person in authors ?? [] {
            guard let name = person.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            if (person.type ?? "").lowercased().contains("art") {
                if !artistNames.contains(name) { artistNames.append(name) }
            } else {
                if !authorNames.contains(name) { authorNames.append(name) }
            }
        }

        let officialLinks = MangaUpdatesService.extractOfficialLinks(fromMarkdown: description)
        var links: [ExternalMangaLink] = officialLinks.map {
            ExternalMangaLink(siteName: $0.platformName, url: $0.url, language: $0.languageBadge.lowercased())
        }
        if let url, url.hasPrefix("http") {
            links.append(ExternalMangaLink(siteName: "MangaUpdates", url: url, language: "en"))
        }

        let ruLicensors = (publishers ?? [])
            .filter { ($0.type ?? "").lowercased().contains("russ") }
            .compactMap(\.publisher_name)

        let category: MangaCategory
        switch type?.lowercased() {
        case "manhwa": category = .manhwa
        case "manhua": category = .manhua
        default: category = .manga
        }

        let cleanedDesc = HTMLSanitizer.clean(description)
        let isRuDesc = TitleLocalizationEngine.isVerifiedRussianText(cleanedDesc)
        let enDesc = isRuDesc ? nil : (cleanedDesc.isEmpty ? nil : cleanedDesc)

        return Manga(
            id: "mu-\(series_id)",
            source: .mangaUpdates,
            contributingSources: [.mangaUpdates],
            mangaUpdatesId: series_id,
            title: resolved.displayTitle,
            russianTitle: resolved.russianTitle,
            englishTitle: resolved.englishTitle,
            originalTitle: resolved.originalTitle,
            romajiTitle: resolved.romajiTitle,
            nativeTitle: resolved.nativeTitle,
            alternativeTitles: ([title] + assocTitles).uniqued(),
            synopsis: isRuDesc ? cleanedDesc : "",
            englishSynopsis: enDesc,
            fallbackOriginalSynopsis: enDesc,
            hasRussianSynopsis: isRuDesc,
            russianLicensors: ruLicensors,
            coverURL: (image?.url?.original ?? image?.url?.thumb).flatMap(URL.init(string:)),
            authors: authorNames,
            artists: artistNames,
            genres: (genres ?? []).compactMap(\.genre),
            releaseYear: year.flatMap { Int($0.prefix(4)) },
            status: (completed == true) ? .finished : .releasing,
            category: category,
            averageRating: (bayesian_rating ?? 0) > 0 ? bayesian_rating : nil,
            popularityCount: rating_votes,
            totalChapters: (latest_chapter ?? 0) > 0 ? latest_chapter : nil,
            externalLinks: links.uniqued()
        )
    }
}

struct MangaUpdatesReleasesEnvelope: Decodable {
    struct ReleaseResultItemDTO: Decodable {
        struct RecordDTO: Decodable {
            struct GroupDTO: Decodable {
                let name: String?
            }
            let id: Int?
            let title: String?
            let volume: String?
            let chapter: String?
            let groups: [GroupDTO]?
            let release_date: String?
        }
        let record: RecordDTO
    }
    let total_hits: Int?
    let results: [ReleaseResultItemDTO]
}
