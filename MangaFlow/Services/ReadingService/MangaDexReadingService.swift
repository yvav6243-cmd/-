import Foundation

struct ResolvedMangaDexEntry {
    let id: String
    let matchedTitle: String
    let availableLanguages: [String]
}

final class MangaDexReadingService {
    private let httpClient: HTTPClientProtocol

    init(httpClient: HTTPClientProtocol = HTTPClient.shared) {
        self.httpClient = httpClient
    }

    func resolveMangaDexEntry(
        for manga: Manga,
        preferredLanguage: ContentLanguage = .russian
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

        // Search using Russian title, original title, and Romaji title
        let searchTerms = [manga.russianTitle, manga.originalTitle, manga.romajiTitle, manga.title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let uniqueTerms = searchTerms.uniqued()

        let knownTitles = Set(
            manga.allSearchableTitles
                .map(RussianCatalogLocalization.normalizeForMatching)
                .filter { !$0.isEmpty }
        )

        var matchedCandidates: [(dto: MangaDexMangaDTO, hasPreferredLang: Bool)] = []

        for term in uniqueTerms.prefix(3) {
            let endpoint = Endpoint(
                host: "api.mangadex.org",
                path: "/manga",
                queryItems: [
                    URLQueryItem(name: "title", value: term),
                    URLQueryItem(name: "limit", value: "8"),
                    URLQueryItem(name: "contentRating[]", value: "safe"),
                    URLQueryItem(name: "contentRating[]", value: "suggestive")
                ]
            )

            let list: MangaDexListEnvelope = try await httpClient.send(endpoint, decoder: JSONDecoder())
            for candidate in list.data {
                let candidateDomain = candidate.toDomainManga()
                let candidateNorms = candidateDomain.allSearchableTitles
                    .map(RussianCatalogLocalization.normalizeForMatching)
                    .filter { !$0.isEmpty }

                let isExact = candidateNorms.contains(where: { knownTitles.contains($0) })
                let isFuzzy = !isExact && knownTitles.contains(where: { known in
                    known.count >= 6 && candidateNorms.contains(where: { $0.count >= 6 && ($0.hasPrefix(known) || known.hasPrefix($0)) })
                })

                if isExact || isFuzzy {
                    let langs = candidate.attributes.availableTranslatedLanguages ?? []
                    let hasTargetLang = langs.contains(where: { $0.lowercased() == preferredLanguage.rawValue })
                    matchedCandidates.append((candidate, hasTargetLang))
                }
            }

            if matchedCandidates.contains(where: \.hasPreferredLang) {
                break
            }
        }

        // Prioritize candidates that actually carry the requested language (e.g. Russian "ru")
        if let best = matchedCandidates.sorted(by: { $0.hasPreferredLang && !$1.hasPreferredLang }).first {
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

    /// Strictly fetches chapters ONLY in `language` (e.g. `ru`).
    /// Never substitutes English or any other language when Russian is requested.
    func fetchChapters(
        mangaId: String,
        mangaDexId: String,
        language: ContentLanguage
    ) async throws -> [Chapter] {
        let chapters = try await requestChapterFeed(
            mangaId: mangaId,
            mangaDexId: mangaDexId,
            languageCode: language.rawValue
        )
        // Strict verification: retain only chapters matching the requested language code
        let strictlyFiltered = chapters.filter {
            $0.languageCode.lowercased() == language.rawValue.lowercased()
        }
        return sortPreservingOrderAndTranslations(strictlyFiltered)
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

    private func requestChapterFeed(
        mangaId: String,
        mangaDexId: String,
        languageCode: String
    ) async throws -> [Chapter] {
        var allItems: [Chapter] = []
        var offset = 0
        let limit = 100
        var keepFetching = true

        while keepFetching && offset < 500 {
            let endpoint = Endpoint(
                host: "api.mangadex.org",
                path: "/manga/\(mangaDexId)/feed",
                queryItems: [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(offset)),
                    URLQueryItem(name: "translatedLanguage[]", value: languageCode),
                    URLQueryItem(name: "contentRating[]", value: "safe"),
                    URLQueryItem(name: "contentRating[]", value: "suggestive"),
                    URLQueryItem(name: "order[volume]", value: "asc"),
                    URLQueryItem(name: "order[chapter]", value: "asc"),
                    URLQueryItem(name: "includes[]", value: "scanlation_group")
                ]
            )

            let feed: MangaDexChapterFeedDTO = try await httpClient.send(endpoint, decoder: JSONDecoder())
            let batch = feed.data.map { $0.toDomainChapter(mangaId: mangaId) }
            allItems.append(contentsOf: batch)

            let total = feed.total ?? batch.count
            offset += limit
            keepFetching = offset < total && !batch.isEmpty
        }

        return allItems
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
            let chText = attributes.chapter ?? ""
            let numeric = Double(chText)

            let groupNames: [String] = (relationships ?? [])
                .filter { $0.type == "scanlation_group" }
                .compactMap { $0.attributes?.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let joinedGroups = groupNames.isEmpty ? nil : groupNames.joined(separator: " & ")

            let extURL = attributes.externalUrl.flatMap(URL.init(string:))

            let delivery: ChapterDeliveryKind
            if extURL != nil && (attributes.pages ?? 0) == 0 {
                delivery = .externalOfficialURL
            } else {
                delivery = .hostedPages
            }

            return Chapter(
                id: "mdch-\(id)",
                mangaId: mangaId,
                providerId: id,
                number: numeric,
                numberText: chText,
                volumeText: attributes.volume,
                title: attributes.title,
                languageCode: attributes.translatedLanguage ?? "ru",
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
