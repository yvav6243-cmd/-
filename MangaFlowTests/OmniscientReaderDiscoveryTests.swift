import XCTest
@testable import MangaFlow

private final class DiscoveryMockHTTPClient: HTTPClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    var routes: [(match: (Endpoint) -> Bool, data: Data)] = []
    var urlData: [String: Data] = [:]

    private func lookupRouteData(for endpoint: Endpoint) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return routes.first(where: { $0.match(endpoint) })?.data
    }

    private func lookupURLData(for url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return urlData.first(where: { url.absoluteString.contains($0.key) })?.value
    }

    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
        guard let data = lookupRouteData(for: endpoint) else {
            throw NetworkError.emptyResponse
        }
        return try decoder.decode(T.self, from: data)
    }

    func fetchData(from url: URL, useCache: Bool) async throws -> Data {
        guard let hit = lookupURLData(for: url) else {
            throw NetworkError.emptyResponse
        }
        return hit
    }
}

final class OmniscientReaderDiscoveryTests: XCTestCase {

    // MARK: - 1. Multi-Provider Cross-ID & Title Variant Unification

    func testAllFiveORVTitleVariationsUnifyIntoSingleRussianLocalizedEntry() throws {
        // Realistic payloads from all 6 providers with different English title phrasings
        let shikimori = Manga(
            id: "shikimori-132214",
            source: .shikimori,
            shikimoriId: 132214,
            malId: 132214,
            title: "Всеведущий читатель",
            russianTitle: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            originalTitle: "Omniscient Reader's Viewpoint",
            alternativeTitles: ["Точка зрения Всеведущего читателя"],
            synopsis: "Ким Докча — единственный читатель веб-романа, который становится реальностью.",
            hasRussianSynopsis: true,
            russianLicensors: ["МИФ"],
            releaseYear: 2020,
            status: .releasing,
            category: .manhwa,
            averageRating: 8.76
        )

        let anilist = Manga(
            id: "anilist-119257",
            source: .aniList,
            shikimoriId: 132214,
            malId: 132214,
            anilistId: 119257,
            title: "Omniscient Reader",
            englishTitle: "Omniscient Reader",
            romajiTitle: "Jeonjijeok Dokja Sijeom",
            nativeTitle: "전지적 독자 시점",
            alternativeTitles: ["ORV", "Omniscient Reader's Viewpoint"],
            releaseYear: 2020,
            status: .releasing,
            category: .manhwa,
            externalLinks: [
                ExternalMangaLink(
                    siteName: "WEBTOON",
                    url: "https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154",
                    language: "English"
                )
            ]
        )

        let mangadex = Manga(
            id: "mangadex-9a414441-bbad-43f1-a3a7-dc262ca790a3",
            source: .mangaDex,
            shikimoriId: 132214,
            malId: 132214,
            anilistId: 119257,
            mangaDexId: "9a414441-bbad-43f1-a3a7-dc262ca790a3",
            title: "Всеведущий читатель",
            russianTitle: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            romajiTitle: "Jeonjijeok Dokja Sijeom",
            nativeTitle: "전지적 독자 시점",
            alternativeTitles: ["ORV", "Всеведущий читатель"],
            availableTranslatedLanguages: ["en", "pt-br", "pl", "fr"],
            releaseYear: 2020,
            status: .releasing,
            category: .manhwa
        )

        let kitsu = Manga(
            id: "kitsu-56452",
            source: .kitsu,
            kitsuId: "56452",
            title: "Omniscient Reader's Point of View",
            englishTitle: "Omniscient Reader's Point of View",
            alternativeTitles: ["Omniscient Reader's Viewpoint", "Всеведущий читатель"],
            releaseYear: 2020,
            category: .manhwa
        )

        let mangaUpdates = Manga(
            id: "mu-50369844984",
            source: .mangaUpdates,
            mangaUpdatesId: 50369844984,
            title: "Omniscient Reader",
            englishTitle: "Omniscient Reader",
            releaseYear: 2020,
            category: .manhwa,
            totalChapters: 312
        )

        let jikan = Manga(
            id: "mal-132214",
            source: .jikan,
            shikimoriId: 132214,
            malId: 132214,
            title: "Omniscient Reader's Viewpoint",
            englishTitle: "Omniscient Reader's Viewpoint",
            releaseYear: 2020,
            category: .manhwa
        )

        let composite = CompositeMangaService()
        let merged = composite.mergeMultiProviderResults(
            primary: [mangadex],
            secondaryBatches: [[shikimori], [anilist], [jikan], [kitsu], [mangaUpdates]],
            availabilityFilter: .allCatalog,
            language: .russian,
            activeSearchQuery: "Всеведущий читатель"
        )

        XCTAssertEqual(merged.count, 1, "All 6 providers must collapse into 1 unified entry")
        let unified = try XCTUnwrap(merged.first)
        XCTAssertEqual(unified.title, "Всеведущий читатель")
        XCTAssertEqual(unified.englishTitle, "Omniscient Reader's Viewpoint")
        XCTAssertEqual(unified.russianLicensors, ["МИФ"])
        XCTAssertEqual(unified.contributingSources.count, 6)
        XCTAssertEqual(unified.totalChapters, 312)
        XCTAssertEqual(unified.category, .manhwa)
        XCTAssertEqual(unified.anilistId, 119257)
        XCTAssertEqual(unified.malId, 132214)
        XCTAssertEqual(unified.kitsuId, "56452")
        XCTAssertEqual(unified.mangaUpdatesId, 50369844984)

        // All 5 query variations must strongly match the unified record
        for query in [
            "Всеведущий читатель",
            "Omniscient Reader",
            "Omniscient Reader's Viewpoint",
            "ORV",
            "전지적 독자 시점"
        ] {
            let relevance = TitleMatchingHelper.queryRelevanceScore(manga: unified, query: query)
            XCTAssertGreaterThanOrEqual(relevance, 300, "Query '\(query)' must score >= 300 (got \(relevance))")
        }
    }

    func testActiveTextSearchWithDefaultFilterDoesNotHideDMCAOrLicensedManhwa() {
        let orvWithoutOpenRu = Manga(
            id: "mangadex-orv",
            source: .mangaDex,
            malId: 132214,
            anilistId: 119257,
            mangaDexId: "9a414441-bbad-43f1-a3a7-dc262ca790a3",
            title: "Всеведущий читатель",
            russianTitle: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            nativeTitle: "전지적 독자 시점",
            alternativeTitles: ["ORV"],
            availableTranslatedLanguages: ["en", "pt-br", "pl", "fr"],
            russianLicensors: ["МИФ"],
            category: .manhwa
        )

        let composite = CompositeMangaService()

        // Active text search (even under default .withTranslatedChapters filter) MUST surface ORV for all 5 variants
        for query in ["Всеведущий читатель", "Omniscient Reader", "ORV", "전지적 독자 시점"] {
            let searchResults = composite.mergeMultiProviderResults(
                primary: [orvWithoutOpenRu],
                secondaryBatches: [],
                availabilityFilter: .withTranslatedChapters,
                language: .russian,
                activeSearchQuery: query
            )
            XCTAssertEqual(searchResults.count, 1, "Explicit text search '\(query)' must NOT hide DMCA/licensed manhwa")
        }

        // Empty-query browse mode MUST still respect .withTranslatedChapters strictly
        let browseResults = composite.mergeMultiProviderResults(
            primary: [orvWithoutOpenRu],
            secondaryBatches: [],
            availabilityFilter: .withTranslatedChapters,
            language: .russian,
            activeSearchQuery: ""
        )
        XCTAssertTrue(browseResults.isEmpty)
    }

    func testTitleMatchingHelperUnifiesPublisherVariantsWithoutMergingSequelsOrDoujinshi() {
        let muShort = Manga(
            id: "mu-1", source: .mangaUpdates, title: "Omniscient Reader",
            englishTitle: "Omniscient Reader", releaseYear: 2020, category: .manhwa
        )
        let shikiFull = Manga(
            id: "shiki-1", source: .shikimori, title: "Omniscient Reader's Viewpoint",
            englishTitle: "Omniscient Reader's Viewpoint", releaseYear: 2020, category: .manhwa
        )
        let kitsuVariant = Manga(
            id: "kitsu-1", source: .kitsu, title: "Omniscient Reader's Point of View",
            englishTitle: "Omniscient Reader's Point of View", releaseYear: 2020, category: .manhwa
        )
        let doujinshi = Manga(
            id: "mu-dj", source: .mangaUpdates, title: "Omniscient Reader's Viewpoint dj - Blind",
            englishTitle: "Omniscient Reader's Viewpoint dj - Blind", releaseYear: 2021, category: .manga
        )
        let novel = Manga(
            id: "mu-nov", source: .mangaUpdates, title: "Omniscient Reader's Viewpoint (Novel)",
            englishTitle: "Omniscient Reader's Viewpoint (Novel)", releaseYear: 2018, category: .manhwa
        )
        let soloMain = Manga(
            id: "sl-1", source: .aniList, title: "Solo Leveling",
            englishTitle: "Solo Leveling", releaseYear: 2018, category: .manhwa
        )
        let soloSequel = Manga(
            id: "sl-2", source: .aniList, title: "Solo Leveling: Ragnarok",
            englishTitle: "Solo Leveling: Ragnarok", releaseYear: 2024, category: .manhwa
        )
        let togMain = Manga(
            id: "tog-1", source: .aniList, title: "Tower of God",
            englishTitle: "Tower of God", releaseYear: 2010, category: .manhwa
        )
        let togSpinoff = Manga(
            id: "tog-2", source: .aniList, title: "Tower of God: Urek Mazino",
            englishTitle: "Tower of God: Urek Mazino", releaseYear: 2025, category: .manhwa
        )

        XCTAssertGreaterThanOrEqual(TitleMatchingHelper.matchScore(candidate: muShort, target: shikiFull), 160)
        XCTAssertGreaterThanOrEqual(TitleMatchingHelper.matchScore(candidate: kitsuVariant, target: muShort), 160)
        XCTAssertEqual(TitleMatchingHelper.matchScore(candidate: doujinshi, target: shikiFull), 0)
        XCTAssertEqual(TitleMatchingHelper.matchScore(candidate: novel, target: shikiFull), 0)
        XCTAssertEqual(TitleMatchingHelper.matchScore(candidate: soloSequel, target: soloMain), 0)
        XCTAssertEqual(TitleMatchingHelper.matchScore(candidate: togSpinoff, target: togMain), 0)
    }

    // MARK: - 2. Shikimori Domain Migration & Cross-ID Preservation

    func testShikimoriUsesShikimoriIODomainAndPreservesKitsuAndMangaUpdatesIDs() throws {
        let json = """
        {
          "data": {
            "mangas": [
              {
                "id": "132214",
                "name": "Omniscient Reader's Viewpoint",
                "russian": "Всеведущий читатель",
                "licenseNameRu": "Точка зрения Всеведущего читателя",
                "english": "Omniscient Reader's Viewpoint",
                "japanese": "전지적 독자 시점",
                "kind": "manhwa",
                "score": 8.76,
                "status": "ongoing",
                "licensors": ["МИФ"],
                "url": "/mangas/132214-omniscient-reader",
                "poster": { "originalUrl": "/system/mangas/original/132214.jpg" }
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let dto = try XCTUnwrap(JSONDecoder().decode(ShikimoriGraphQLEnvelope.self, from: json).data?.mangas?.first)
        let shikiManga = dto.toDomainManga()

        XCTAssertEqual(shikiManga.coverURL?.host, "shikimori.io")
        XCTAssertTrue(shikiManga.externalLinks.first?.url.hasPrefix("https://shikimori.io/") == true)
        XCTAssertEqual(shikiManga.russianLicensors, ["МИФ"])

        let baseWithIds = Manga(
            id: "mangadex-1",
            source: .mangaDex,
            anilistId: 119257,
            mangaDexId: "9a414441-bbad-43f1-a3a7-dc262ca790a3",
            kitsuId: "56452",
            mangaUpdatesId: 50369844984,
            title: "Omniscient Reader",
            category: .manhwa,
            totalChapters: 312
        )
        let merged = ShikimoriMetadataService().mergeEnriched(base: baseWithIds, shikimori: shikiManga)
        XCTAssertEqual(merged.kitsuId, "56452", "Shikimori mergeEnriched must preserve kitsuId")
        XCTAssertEqual(merged.mangaUpdatesId, 50369844984, "Shikimori mergeEnriched must preserve mangaUpdatesId")
        XCTAssertEqual(merged.totalChapters, 312)
        XCTAssertEqual(merged.russianLicensors, ["МИФ"])
    }

    // MARK: - 3. AniList idMal Cross-Lookup

    func testAniListDecodesMalIdAndFetchesOfficialWebtoonLinksByMalId() async throws {
        let mockHTTP = DiscoveryMockHTTPClient()
        mockHTTP.routes = [
            (
                { $0.host == "graphql.anilist.co" },
                """
                {
                  "data": {
                    "Media": {
                      "id": 119257,
                      "idMal": 132214,
                      "title": {
                        "romaji": "Jeonjijeok Dokja Sijeom",
                        "english": "Omniscient Reader",
                        "native": "전지적 독자 시점"
                      },
                      "countryOfOrigin": "KR",
                      "status": "RELEASING",
                      "externalLinks": [
                        { "site": "WEBTOON", "url": "https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154", "language": "English" }
                      ]
                    }
                  }
                }
                """.data(using: .utf8)!
            )
        ]

        let aniService = AniListMetadataService(httpClient: mockHTTP)
        // Input comes from Shikimori (has malId=132214, anilistId=nil)
        let fromShikimori = Manga(
            id: "shikimori-132214",
            source: .shikimori,
            shikimoriId: 132214,
            malId: 132214,
            title: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            category: .manhwa
        )

        let detailed = try await aniService.fetchMangaDetails(fromShikimori)
        XCTAssertEqual(detailed.anilistId, 119257)
        XCTAssertEqual(detailed.malId, 132214)
        XCTAssertTrue(detailed.externalLinks.contains(where: { $0.url.contains("webtoons.com/en/action/omniscient-reader/list?title_no=2154") }))
    }

    // MARK: - 4. Official WEBTOON Public RSS Syndication Parser

    func testWebtoonOfficialRSSParserExtractsRealEpisodesSpecialsAndViewerURLs() throws {
        let listURL = "https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154"
        let parsedURL = try XCTUnwrap(WebtoonOfficialRSSService.parseWebtoonSeriesURL(listURL))
        XCTAssertEqual(parsedURL.rssURL.absoluteString, "https://www.webtoons.com/en/action/omniscient-reader/rss?title_no=2154")
        XCTAssertEqual(parsedURL.languageCode, "en")

        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>Omniscient Reader</title>
            <item>
              <title><![CDATA[(S2) Ep. 312 - Chapter 51, Colossal Story (1) (Season 2 Premiere)]]></title>
              <link>https://www.webtoons.com/en/action/omniscient-reader/s2-ep-312/viewer?title_no=2154&amp;episode_no=314</link>
              <pubDate>Tue, 24 Nov 2026 13:00:04 GMT</pubDate>
            </item>
            <item>
              <title><![CDATA[Season 1 Afterword]]></title>
              <link>https://www.webtoons.com/en/action/omniscient-reader/afterword/viewer?title_no=2154&amp;episode_no=313</link>
              <pubDate>Mon, 23 Nov 2026 13:00:02 GMT</pubDate>
            </item>
            <item>
              <title><![CDATA[Episode 311 (Season 1 Finale)]]></title>
              <link>https://www.webtoons.com/en/action/omniscient-reader/ep-311/viewer?title_no=2154&amp;episode_no=312</link>
              <pubDate>Mon, 23 Nov 2026 13:00:02 GMT</pubDate>
            </item>
            <item>
              <title><![CDATA[Episode 310]]></title>
              <link>https://www.webtoons.com/en/action/omniscient-reader/ep-310/viewer?title_no=2154&amp;episode_no=311</link>
              <pubDate>Sun, 22 Nov 2026 13:00:03 GMT</pubDate>
            </item>
          </channel>
        </rss>
        """.data(using: .utf8)!

        let chapters = WebtoonOfficialRSSService.parseRSSData(xml, mangaId: "orv", languageCode: "en")
        XCTAssertEqual(chapters.count, 4)

        let ep310 = try XCTUnwrap(chapters.first(where: { $0.numberText == "310" }))
        XCTAssertEqual(ep310.contentSource, .webtoon)
        XCTAssertEqual(ep310.deliveryKind, .externalOfficialURL)
        XCTAssertEqual(ep310.externalURL?.absoluteString, "https://www.webtoons.com/en/action/omniscient-reader/ep-310/viewer?title_no=2154&episode_no=311")
        XCTAssertNotNil(ep310.publishedAt)

        let ep312 = try XCTUnwrap(chapters.first(where: { $0.numberText == "312" }))
        XCTAssertEqual(ep312.number, 312)
        XCTAssertTrue((ep312.title ?? "").contains("Colossal Story"))

        let afterword = try XCTUnwrap(chapters.first(where: { $0.number == nil }))
        XCTAssertEqual(afterword.chapterKind, .special)
        XCTAssertEqual(afterword.title, "Season 1 Afterword")
    }

    // MARK: - 5. Honest Russian Priority + Live Per-Language Counts + EN WEBTOON Merge

    func testReadingCoordinatorReportsHonestRussianStatusAndMergesWebtoonOnEnglish() async throws {
        let mockHTTP = DiscoveryMockHTTPClient()
        mockHTTP.routes = [
            // Russian open feed -> 0 chapters
            (
                { ep in
                    ep.path.contains("/feed")
                        && ep.queryItems.contains(where: { $0.name == "translatedLanguage[]" && $0.value == "ru" })
                        && !ep.queryItems.contains(where: { $0.name == "includeUnavailable" })
                },
                #"{"data":[],"total":0}"#.data(using: .utf8)!
            ),
            // Russian unavailable check -> 20 DMCA-removed chapters
            (
                { ep in
                    ep.path.contains("/feed")
                        && ep.queryItems.contains(where: { $0.name == "includeUnavailable" && $0.value == "1" })
                },
                #"{"data":[],"total":20}"#.data(using: .utf8)!
            ),
            // English open feed -> 1 in-app readable chapter (Ch. 255)
            (
                { ep in
                    ep.path.contains("/feed")
                        && ep.queryItems.contains(where: { $0.name == "translatedLanguage[]" && $0.value == "en" })
                },
                """
                {
                  "data": [
                    {
                      "id": "md-en-255",
                      "attributes": {
                        "chapter": "255",
                        "title": "Chapter 255",
                        "translatedLanguage": "en",
                        "pages": 42
                      },
                      "relationships": [
                        { "id": "g-en", "type": "scanlation_group", "attributes": { "name": "Flame" } }
                      ]
                    }
                  ],
                  "total": 1
                }
                """.data(using: .utf8)!
            ),
            // All-languages open feed diagnostic -> verified open counts (en: 1, pt-br: 2)
            (
                { ep in
                    ep.path.contains("/feed")
                        && !ep.queryItems.contains(where: { $0.name == "translatedLanguage[]" })
                },
                """
                {
                  "data": [
                    { "id": "a1", "attributes": { "chapter": "255", "translatedLanguage": "en", "pages": 42 }, "relationships": [] },
                    { "id": "a2", "attributes": { "chapter": "1", "translatedLanguage": "pt-br", "pages": 30 }, "relationships": [] },
                    { "id": "a3", "attributes": { "chapter": "2", "translatedLanguage": "pt-br", "pages": 32 }, "relationships": [] }
                  ],
                  "total": 3
                }
                """.data(using: .utf8)!
            ),
            // MangaUpdates series detail
            (
                { $0.path.contains("/v1/series/50369844984") },
                """
                {
                  "series_id": 50369844984,
                  "title": "Omniscient Reader",
                  "description": "Read on [English](https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154)",
                  "latest_chapter": 312,
                  "licensed": true,
                  "publishers": [{ "publisher_name": "LINE Webtoon", "type": "English" }]
                }
                """.data(using: .utf8)!
            ),
            (
                { $0.path.contains("/v1/releases/search") },
                #"{"total_hits":10,"results":[]}"#.data(using: .utf8)!
            )
        ]

        mockHTTP.urlData["webtoons.com/en/action/omniscient-reader/rss"] = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel>
          <item>
            <title>(S2) Ep. 312 - Season 2 Premiere</title>
            <link>https://www.webtoons.com/en/action/omniscient-reader/ep-312/viewer?title_no=2154&amp;episode_no=314</link>
            <pubDate>Tue, 24 Nov 2026 13:00:04 GMT</pubDate>
          </item>
          <item>
            <title>Episode 311</title>
            <link>https://www.webtoons.com/en/action/omniscient-reader/ep-311/viewer?title_no=2154&amp;episode_no=312</link>
            <pubDate>Mon, 23 Nov 2026 13:00:02 GMT</pubDate>
          </item>
        </channel></rss>
        """.data(using: .utf8)!

        let coordinator = ReadingCoordinatorService(
            mangaDexReader: MangaDexReadingService(httpClient: mockHTTP),
            kitsuService: KitsuMetadataService(httpClient: mockHTTP),
            mangaUpdatesService: MangaUpdatesService(httpClient: mockHTTP),
            webtoonService: WebtoonOfficialRSSService(httpClient: mockHTTP)
        )

        let orv = Manga(
            id: "orv-1",
            source: .mangaDex,
            malId: 132214,
            anilistId: 119257,
            mangaDexId: "9a414441-bbad-43f1-a3a7-dc262ca790a3",
            mangaUpdatesId: 50369844984,
            title: "Всеведущий читатель",
            russianTitle: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            russianLicensors: ["МИФ"],
            category: .manhwa,
            externalLinks: [
                ExternalMangaLink(
                    siteName: "WEBTOON",
                    url: "https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154",
                    language: "English"
                )
            ]
        )

        // 1. Russian check: strictly refuses to substitute EN chapters into RU list, reports DMCA + live counts + WEBTOON latest 312
        let ruResult = try await coordinator.loadChapterFeed(for: orv, preferredLanguage: .russian)
        if case .unavailableInLanguage(let lang, let reason, let otherLangs, _) = ruResult.availability {
            XCTAssertEqual(lang, .russian)
            XCTAssertTrue(reason.contains("20"))
            XCTAssertTrue(reason.contains("МИФ"))
            XCTAssertTrue(reason.contains("312"))
            XCTAssertEqual(otherLangs.first, "en")
            XCTAssertTrue(otherLangs.contains("pt-br"))
        } else {
            XCTFail("Russian feed must remain strictly unavailable when 0 open RU chapters exist")
        }
        XCTAssertEqual(ruResult.multiSourceReport.otherLanguageChapterCounts["en"], 1)
        XCTAssertEqual(ruResult.multiSourceReport.otherLanguageChapterCounts["pt-br"], 2)
        XCTAssertEqual(ruResult.multiSourceReport.discoveredLatestChapter, "312")
        XCTAssertEqual(ruResult.multiSourceReport.officialExternalEpisodes.count, 2)

        // 2. English check: merges MangaDex readable chapter 255 + WEBTOON official episodes 311 & 312!
        let enResult = try await coordinator.loadChapterFeed(for: orv, preferredLanguage: .english)
        if case .available(let chapters, _) = enResult.availability {
            XCTAssertEqual(chapters.count, 3)
            XCTAssertTrue(chapters.contains(where: { $0.numberText == "255" && $0.contentSource == .mangaDex && $0.isDirectlyReadableInApp }))
            XCTAssertTrue(chapters.contains(where: { $0.numberText == "312" && $0.contentSource == .webtoon && $0.deliveryKind == .externalOfficialURL }))
        } else {
            XCTFail("English feed should combine MangaDex readable chapters and official WEBTOON RSS episodes")
        }
    }
}
