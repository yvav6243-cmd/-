import Foundation

/// Safely decodes MangaDex localized string maps (which may occasionally arrive as `[]` when empty),
/// strictly honoring language keys: 1. Russian ("ru") -> 2. English ("en") -> 3. Original (romaji/native).
/// Never picks random dictionary keys or confuses Ukrainian/Bulgarian/Belarusian Cyrillic with Russian.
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
        if let ru = values["ru"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ru.isEmpty,
           TitleLocalizationEngine.isVerifiedRussianText(ru) {
            return ru
        }
        return nil
    }

    var englishValue: String? {
        if let en = values["en"]?.trimmingCharacters(in: .whitespacesAndNewlines), !en.isEmpty {
            return en
        }
        return nil
    }

    var romajiValue: String? {
        for key in ["ja-ro", "ko-ro", "zh-ro"] {
            if let text = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    func nativeOriginalValue(for originalLanguage: String?) -> String? {
        var keys: [String] = []
        if let orig = originalLanguage?.lowercased(), !orig.isEmpty {
            keys.append(orig)
        }
        for fallback in ["ja", "ko", "zh", "zh-hk"] where !keys.contains(fallback) {
            keys.append(fallback)
        }
        for key in keys {
            if let text = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    func originalFallbackValue(originalLanguage: String? = nil) -> String? {
        if let romaji = romajiValue { return romaji }
        if let native = nativeOriginalValue(for: originalLanguage) { return native }
        if let en = englishValue { return en }
        for key in values.keys.sorted() {
            if let text = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    var originalOrFallbackValue: String? {
        englishValue ?? romajiValue ?? nativeOriginalValue(for: nil)
    }

    var preferredRussianFirstValue: String? {
        russianValue ?? englishValue ?? originalFallbackValue(originalLanguage: nil)
    }
}

final class MangaDexMetadataService: MangaMetadataProvider {
    let sourceKind: MetadataSourceKind = .mangaDex
    private let httpClient: HTTPClientProtocol

    /// Official MangaDex v5 genre/theme tag UUIDs for true server-side filtering.
    private static let tagUUIDByLocalizedGenre: [String: String] = [
        "экшен": "391b0423-d847-456f-aff0-8b0cfc03066b",
        "action": "391b0423-d847-456f-aff0-8b0cfc03066b",
        "приключения": "87cc87cd-a395-47af-b27a-93258283bbc6",
        "adventure": "87cc87cd-a395-47af-b27a-93258283bbc6",
        "комедия": "4d32cc48-9f00-4cca-9b5a-a839f0764984",
        "comedy": "4d32cc48-9f00-4cca-9b5a-a839f0764984",
        "драма": "b9af3a63-f058-46de-a9a0-e0c13906197a",
        "drama": "b9af3a63-f058-46de-a9a0-e0c13906197a",
        "фэнтези": "cdc58593-87dd-415e-bbc0-2ec27bf404cc",
        "fantasy": "cdc58593-87dd-415e-bbc0-2ec27bf404cc",
        "ужасы": "cdad7e68-1419-41dd-bdce-27753074a640",
        "horror": "cdad7e68-1419-41dd-bdce-27753074a640",
        "детектив": "ee968100-4191-4968-93d3-f82d72be7e46",
        "mystery": "ee968100-4191-4968-93d3-f82d72be7e46",
        "психология": "3b60b75c-a2d7-4860-ab56-05f391bb889c",
        "psychological": "3b60b75c-a2d7-4860-ab56-05f391bb889c",
        "романтика": "423e2eae-a7a2-4a8b-ac03-a8351462d71d",
        "romance": "423e2eae-a7a2-4a8b-ac03-a8351462d71d",
        "фантастика": "256c8bd9-4904-4360-bf4f-508a76d67183",
        "sci-fi": "256c8bd9-4904-4360-bf4f-508a76d67183",
        "повседневность": "e5301a23-ebd9-49dd-a0cb-2add944c7fe9",
        "slice of life": "e5301a23-ebd9-49dd-a0cb-2add944c7fe9",
        "спорт": "69964a64-2f90-4d33-beeb-f3ed2875eb4c",
        "sports": "69964a64-2f90-4d33-beeb-f3ed2875eb4c",
        "сверхъестественное": "eabc5b4c-6aff-42f3-b657-3e90cbd00b75",
        "supernatural": "eabc5b4c-6aff-42f3-b657-3e90cbd00b75",
        "триллер": "07251805-a27e-4d59-b488-f0bfbec15168",
        "thriller": "07251805-a27e-4d59-b488-f0bfbec15168",
        "исекай": "ace04997-f6bd-436e-b261-779182193d3d",
        "isekai": "ace04997-f6bd-436e-b261-779182193d3d",
        "боевые искусства": "799c202e-7daa-44eb-9cf7-8a3c0441531e",
        "martial arts": "799c202e-7daa-44eb-9cf7-8a3c0441531e",
        "история": "33771934-028e-4cb3-8744-691e866a923e",
        "historical": "33771934-028e-4cb3-8744-691e866a923e",
        "школа": "caaa44eb-cd40-4177-b930-79d3ef2afe87",
        "school life": "caaa44eb-cd40-4177-b930-79d3ef2afe87"
    ]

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
        case .completedClassics:
            queryItems.append(URLQueryItem(name: "status[]", value: "completed"))
            queryItems.append(URLQueryItem(name: "order[rating]", value: "desc"))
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
        let tagIds = preferredGenres.compactMap { Self.tagUUIDByLocalizedGenre[$0.lowercased()] }
        if !tagIds.isEmpty {
            for tagId in tagIds.prefix(2) {
                queryItems.append(URLQueryItem(name: "includedTags[]", value: tagId))
            }
            queryItems.append(URLQueryItem(name: "includedTagsMode", value: "OR"))
        }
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

        // Apply server-side MangaDex genre UUID tags so full pages of matching Russian titles return
        let mappedTagUUIDs = filters.selectedGenres.compactMap { Self.tagUUIDByLocalizedGenre[$0.lowercased()] }
        for uuid in mappedTagUUIDs {
            queryItems.append(URLQueryItem(name: "includedTags[]", value: uuid))
        }
        if !mappedTagUUIDs.isEmpty {
            queryItems.append(URLQueryItem(name: "includedTagsMode", value: "AND"))
        }

        switch filters.sortBy {
        case .popularity, .trending:
            // CRITICAL: When searching by title on MangaDex v5, `order[followedCount]=desc` overrides text relevance
            // and buries exact matches (like "The Beginning After the End" or "The World After the Fall") under unrelated hits!
            if !trimmed.isEmpty {
                queryItems.append(URLQueryItem(name: "order[relevance]", value: "desc"))
            } else {
                queryItems.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
            }
        case .rating:
            queryItems.append(URLQueryItem(name: "order[rating]", value: "desc"))
        case .latestUpdates:
            queryItems.append(URLQueryItem(name: "order[latestUploadedChapter]", value: "desc"))
        case .newestRelease:
            queryItems.append(URLQueryItem(name: "order[createdAt]", value: "desc"))
        }

        var result = try await executeListRequest(queryItems: queryItems, page: page, perPage: perPage)

        // Apply minimum rating threshold using fetched MangaDex Bayesian ratings
        if let minRating = filters.minimumRating, minRating > 0 {
            let filtered = result.items.filter { ($0.averageRating ?? 0) >= minRating }
            result = PaginatedMangaResponse(
                items: filtered,
                currentPage: result.currentPage,
                hasNextPage: result.hasNextPage,
                activeProviders: [.mangaDex]
            )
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
        async let singleTask: MangaDexSingleMangaEnvelope = httpClient.send(endpoint, decoder: JSONDecoder())
        async let statsTask = fetchBatchStatistics(ids: [dexId])

        let (single, statsMap) = try await (singleTask, statsTask)
        let stat = statsMap[dexId]
        return single.data.toDomainManga(
            existingShikimoriId: manga.shikimoriId,
            existingAniListId: manga.anilistId,
            ratingOverride: stat?.bayesianRating ?? manga.averageRating,
            followsOverride: stat?.follows ?? manga.popularityCount
        )
    }

    func fetchBatchStatistics(ids: [String]) async -> [String: (bayesianRating: Double?, follows: Int?)] {
        guard !ids.isEmpty else { return [:] }
        let limited = Array(ids.prefix(50))
        let queryItems = limited.map { URLQueryItem(name: "manga[]", value: $0) }
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/statistics/manga",
            queryItems: queryItems
        )
        guard let envelope: MangaDexStatisticsEnvelope = try? await httpClient.send(endpoint, decoder: JSONDecoder()) else {
            return [:]
        }
        var output: [String: (Double?, Int?)] = [:]
        for (mangaId, entry) in envelope.statistics {
            let rating = entry.rating?.bayesian ?? entry.rating?.average
            output[mangaId] = (rating, entry.follows)
        }
        return output
    }

    /// Lightweight title-based availability lookup to populate accurate Russian translation availability on Shikimori/AniList/MAL results.
    func quickLookupByTitle(_ title: String) async -> [Manga] {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let endpoint = Endpoint(
            host: "api.mangadex.org",
            path: "/manga",
            queryItems: [
                URLQueryItem(name: "title", value: trimmed),
                URLQueryItem(name: "limit", value: "10"),
                URLQueryItem(name: "contentRating[]", value: "safe"),
                URLQueryItem(name: "contentRating[]", value: "suggestive"),
                URLQueryItem(name: "contentRating[]", value: "erotica"),
                URLQueryItem(name: "order[relevance]", value: "desc")
            ]
        )
        guard let envelope: MangaDexListEnvelope = try? await httpClient.send(endpoint, decoder: JSONDecoder()) else {
            return []
        }
        return envelope.data.map { $0.toDomainManga() }
    }

    /// Decodes MangaDex `attributes.links["mu"]` into MangaUpdates REST v1 integer `series_id`.
    /// Supports both legacy base-10 numeric IDs (e.g. "12345") and modern 7-character base-36 slugs (e.g. "n50wl4o" -> 50369844984).
    static func parseMangaUpdatesLinkId(_ raw: String?) -> Int? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard let value = Int(trimmed), value > 0 else { return nil }
            return value
        }
        if (4...12).contains(trimmed.count), trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            guard let value = Int(trimmed, radix: 36), value > 0 else { return nil }
            return value
        }
        return nil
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
            URLQueryItem(name: "contentRating[]", value: "erotica"),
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
        let statsMap = await fetchBatchStatistics(ids: response.data.map(\.id))

        let items = response.data.map { dto -> Manga in
            let stat = statsMap[dto.id]
            return dto.toDomainManga(
                ratingOverride: stat?.bayesianRating,
                followsOverride: stat?.follows
            )
        }
        let total = response.total ?? 0
        let hasNext = (page * perPage) < total
        return PaginatedMangaResponse(
            items: items,
            currentPage: page,
            hasNextPage: hasNext,
            activeProviders: [.mangaDex]
        )
    }
}

// MARK: - MangaDex DTOs

struct MangaDexStatisticsEnvelope: Decodable {
    struct StatItemDTO: Decodable {
        struct RatingDTO: Decodable {
            let average: Double?
            let bayesian: Double?
        }
        let rating: RatingDTO?
        let follows: Int?
    }
    let statistics: [String: StatItemDTO]
}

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
        let links: FlexibleLocalizedMap?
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
        ratingOverride: Double? = nil,
        followsOverride: Int? = nil
    ) -> Manga {
        // Extract explicit language-tagged titles across `title` and `altTitles`:
        // 1. Russian ("ru") -> 2. English ("en") -> 3. Original (romaji / native)
        let origLang = attributes.originalLanguage?.lowercased()
        let altMaps = attributes.altTitles ?? []

        let ruCandidates: [String] = ([attributes.title?.russianValue] + altMaps.map(\.russianValue))
            .compactMap { $0 }
            .uniqued()
        var enCandidates: [String] = ([attributes.title?.englishValue] + altMaps.map(\.englishValue))
            .compactMap { $0 }
            .uniqued()

        let romajiTitle: String? = attributes.title?.romajiValue
            ?? altMaps.compactMap(\.romajiValue).first
        // Some Korean manhwa on MangaDex store their official English title under `ko-ro` (e.g. "Return of the Blossoming Blade").
        // Safely promote it ONLY when it contains explicit English title markers and is NOT romanized Korean/Japanese/Chinese.
        if enCandidates.isEmpty,
           let koRo = attributes.title?.values["ko-ro"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           TitleLocalizationEngine.isVerifiedEnglishTitle(koRo) {
            let low = " " + koRo.lowercased() + " "
            let englishMarkers = [" of ", " the ", " after ", " and ", " with ", " from ", " return ", " blade", " reader", " hunter", " leveling", " tower", " world", " sect"]
            if englishMarkers.contains(where: { low.contains($0) }) {
                enCandidates.append(koRo)
            }
        }
        let nativeTitle: String? = attributes.title?.nativeOriginalValue(for: origLang)
            ?? altMaps.compactMap { $0.nativeOriginalValue(for: origLang) }.first
        let rawOriginalFallback: String? = romajiTitle
            ?? nativeTitle
            ?? attributes.title?.originalFallbackValue(originalLanguage: origLang)

        let resolvedTitleSet = TitleLocalizationEngine.resolveTitle(
            russianCandidates: ruCandidates.map(Optional.some),
            englishCandidates: enCandidates.map(Optional.some),
            romajiTitle: romajiTitle,
            originalFallback: rawOriginalFallback,
            nativeTitle: nativeTitle
        )

        // Retain relevant Russian, English, Romanized, and Native aliases for search & clean display
        // (excludes random unrelated third-party scripts such as Arabic, Thai, Vietnamese, French, Spanish, etc.)
        let allowedAltKeys: Set<String> = Set(["ru", "en", "ja-ro", "ko-ro", "zh-ro", "ja", "ko", "zh", "zh-hk"] + (origLang.map { [$0] } ?? []))
        var allAlts: [String] = []
        for ruAlt in ruCandidates where !allAlts.contains(ruAlt) {
            allAlts.append(ruAlt)
        }
        for enAlt in enCandidates where !allAlts.contains(enAlt) {
            allAlts.append(enAlt)
        }
        if let romajiTitle, !allAlts.contains(romajiTitle) { allAlts.append(romajiTitle) }
        if let nativeTitle, !allAlts.contains(nativeTitle) { allAlts.append(nativeTitle) }
        for map in altMaps {
            for key in map.values.keys.sorted() where allowedAltKeys.contains(key.lowercased()) {
                if let val = map.values[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !val.isEmpty,
                   !allAlts.contains(val) {
                    allAlts.append(val)
                }
            }
        }

        // Cross-reference MAL, AniList, Kitsu & MangaUpdates (legacy numeric + base-36 slug) IDs natively supplied by MangaDex!
        let parsedMalId = attributes.links?.values["mal"].flatMap(Int.init)
        let parsedAniListId = attributes.links?.values["al"].flatMap(Int.init)
        let parsedKitsuId = attributes.links?.values["kt"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedMuId = MangaDexMetadataService.parseMangaUpdatesLinkId(attributes.links?.values["mu"])

        // Descriptions strictly obey 1. Russian -> 2. English -> 3. Original (never random third language)
        let ruDescription = HTMLSanitizer.clean(attributes.description?.russianValue)
        let enDescription = HTMLSanitizer.clean(attributes.description?.englishValue)
        let origDescription = HTMLSanitizer.clean(attributes.description?.originalFallbackValue(originalLanguage: origLang))
        let hasRuDescription = !ruDescription.isEmpty && TitleLocalizationEngine.isVerifiedRussianText(ruDescription)
        let cleanEnDescription = enDescription.isEmpty ? nil : enDescription
        let fallbackDescription = cleanEnDescription ?? (origDescription.isEmpty ? nil : origDescription)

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
            guard let label = tag.attributes?.name?.russianValue ?? tag.attributes?.name?.englishValue else { continue }
            let localized = RussianCatalogLocalization.localizeGenreOrTag(label)
            if tag.attributes?.group == "genre" {
                genres.append(localized)
            } else {
                tags.append(localized)
            }
        }

        let category: MangaCategory
        switch origLang {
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

        let chapterCount: Int? = attributes.lastChapter.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = Int(trimmed), exact > 0 { return exact }
            if let dbl = Double(trimmed.replacingOccurrences(of: ",", with: ".")), dbl >= 1 {
                return Int(dbl.rounded(.down))
            }
            return nil
        }
        let volumeCount = attributes.lastVolume.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let availableLangs = (attributes.availableTranslatedLanguages ?? []).compactMap { $0 }

        var links: [ExternalMangaLink] = [
            ExternalMangaLink(
                siteName: "MangaDex",
                url: "https://mangadex.org/title/\(id)",
                language: "ru"
            )
        ]
        if let rawURL = attributes.links?.values["raw"], rawURL.hasPrefix("http") {
            links.append(ExternalMangaLink(siteName: "Оригинал", url: rawURL, language: attributes.originalLanguage))
        }
        if let engOfficial = attributes.links?.values["engtl"], engOfficial.hasPrefix("http") {
            links.append(ExternalMangaLink(siteName: "Офиц. издание", url: engOfficial, language: "en"))
        }

        return Manga(
            id: "mangadex-\(id)",
            source: .mangaDex,
            contributingSources: [.mangaDex],
            shikimoriId: existingShikimoriId ?? parsedMalId,
            malId: parsedMalId ?? existingShikimoriId,
            anilistId: existingAniListId ?? parsedAniListId,
            mangaDexId: id,
            kitsuId: (parsedKitsuId?.isEmpty == false) ? parsedKitsuId : nil,
            mangaUpdatesId: parsedMuId,
            title: resolvedTitleSet.displayTitle,
            russianTitle: resolvedTitleSet.russianTitle,
            englishTitle: resolvedTitleSet.englishTitle,
            originalTitle: resolvedTitleSet.originalTitle,
            romajiTitle: resolvedTitleSet.romajiTitle,
            nativeTitle: resolvedTitleSet.nativeTitle,
            alternativeTitles: allAlts,
            synopsis: hasRuDescription ? ruDescription : "",
            englishSynopsis: cleanEnDescription,
            fallbackOriginalSynopsis: fallbackDescription,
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
            averageRating: ratingOverride,
            popularityCount: followsOverride,
            totalChapters: chapterCount,
            totalVolumes: volumeCount,
            externalLinks: links,
            updatedAt: DateFormatters.parseISO8601(attributes.updatedAt)
        )
    }
}
