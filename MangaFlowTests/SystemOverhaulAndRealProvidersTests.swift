import XCTest
import SwiftData
import UIKit
@testable import MangaFlow

private final class OverhaulMockHTTPClient: HTTPClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _recordedEndpoints: [Endpoint] = []
    private var _routes: [(match: (Endpoint) -> Bool, result: Result<Data, Error>)] = []

    var recordedEndpoints: [Endpoint] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedEndpoints
    }

    func resetRecordedEndpoints() {
        lock.lock()
        _recordedEndpoints.removeAll()
        lock.unlock()
    }

    func addRoute(
        match: @escaping (Endpoint) -> Bool,
        result: Result<Data, Error>
    ) {
        lock.lock()
        _routes.append((match, result))
        lock.unlock()
    }

    private func recordAndResolve(_ endpoint: Endpoint) -> Result<Data, Error> {
        lock.lock()
        defer { lock.unlock() }
        _recordedEndpoints.append(endpoint)
        if let hit = _routes.first(where: { $0.match(endpoint) }) {
            return hit.result
        }
        return .failure(NetworkError.emptyResponse)
    }

    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
        let outcome = recordAndResolve(endpoint)
        switch outcome {
        case .success(let data):
            return try decoder.decode(T.self, from: data)
        case .failure(let error):
            throw error
        }
    }

    func fetchData(from url: URL, useCache: Bool) async throws -> Data {
        throw NetworkError.emptyResponse
    }
}

final class SystemOverhaulAndRealProvidersTests: XCTestCase {

    // MARK: - 1. Base-36 & Legacy Numeric MangaUpdates ID Decoding (All 8 Target Manhwa)

    func testMangaDexBase36AndLegacyMangaUpdatesIdParsingForAllEightTargetManhwa() {
        // Exact live MangaDex `links["mu"]` base-36 slugs -> MangaUpdates REST v1 `series_id`
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("n50wl4o"), 50_369_844_984) // Omniscient Reader's Viewpoint
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("6z1uqw7"), 15_180_124_327) // Solo Leveling
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("rwg23en"), 60_735_012_287) // The Beginning After the End
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("5z98aus"), 13_015_731_700) // Tower of God
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("i41kc6g"), 39_426_575_272) // The World After the Fall
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("4mnd0g3"), 10_076_623_491) // Eleceed
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("7v63sfr"), 17_122_182_327) // SSS-Class Revival Hunter
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("cmx86o6"), 27_507_453_126) // Return of the Mount Hua Sect

        // Legacy numeric MangaUpdates IDs
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("150772"), 150_772)
        XCTAssertEqual(MangaDexMetadataService.parseMangaUpdatesLinkId("  150772  "), 150_772)

        // Invalid / blank values must return nil safely
        XCTAssertNil(MangaDexMetadataService.parseMangaUpdatesLinkId(nil))
        XCTAssertNil(MangaDexMetadataService.parseMangaUpdatesLinkId(""))
        XCTAssertNil(MangaDexMetadataService.parseMangaUpdatesLinkId("   "))
        XCTAssertNil(MangaDexMetadataService.parseMangaUpdatesLinkId("bad-slug!"))
        XCTAssertNil(MangaDexMetadataService.parseMangaUpdatesLinkId("0"))
    }

    // MARK: - 2. MangaDex Relevance Search, Book Version Deprioritization & ko-ro English Titles

    func testMangaDexRelevanceSearchAndBookVersionDeprioritizationResolvesCanonicalTBATE() async throws {
        let mock = OverhaulMockHTTPClient()

        let tbateResponse = """
        {
          "data": [
            {
              "id": "dead0000-0000-0000-0000-000000000001",
              "attributes": {
                "title": { "en": "The Beginning After the End (Book Version)" },
                "altTitles": [
                  { "ru": "Начало после конца" }
                ],
                "description": {},
                "originalLanguage": "en",
                "status": "ongoing",
                "year": 2022,
                "availableTranslatedLanguages": ["en"],
                "links": {}
              },
              "relationships": []
            },
            {
              "id": "4ada20eb-085a-491a-8c49-477ab42014d7",
              "attributes": {
                "title": { "en": "The Beginning After the End" },
                "altTitles": [
                  { "ru": "Начало после конца" },
                  { "ko": "끝이 아닌 시작" }
                ],
                "description": { "en": "King Grey reincarnates into a world of magic." },
                "originalLanguage": "en",
                "status": "ongoing",
                "year": 2018,
                "availableTranslatedLanguages": ["ru", "en", "fr"],
                "links": {
                  "mu": "rwg23en",
                  "kt": "54597",
                  "engtl": "https://tapas.io/series/tbate-comic/info"
                }
              },
              "relationships": []
            }
          ],
          "total": 2
        }
        """.data(using: .utf8)!

        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/manga" },
            result: .success(tbateResponse)
        )
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/statistics/manga" },
            result: .success(Data("{\"statistics\":{}}".utf8))
        )

        // 2a. Metadata search MUST send order[relevance]=desc when searching by title
        let metadataService = MangaDexMetadataService(httpClient: mock)
        var filters = SearchFilters()
        filters.query = "The Beginning After the End"
        filters.availabilityFilter = .allCatalog
        let searchResult = try await metadataService.searchManga(filters: filters, page: 1, perPage: 10)

        let searchEndpoint = try XCTUnwrap(mock.recordedEndpoints.first(where: { $0.path == "/manga" }))
        XCTAssertTrue(
            searchEndpoint.queryItems.contains(where: { $0.name == "order[relevance]" && $0.value == "desc" }),
            "Title search on MangaDex MUST use order[relevance]=desc instead of order[followedCount]=desc"
        )
        XCTAssertFalse(
            searchEndpoint.queryItems.contains(where: { $0.name == "order[followedCount]" }),
            "Title search must NOT override relevance with order[followedCount]"
        )

        let canonicalFromSearch = try XCTUnwrap(searchResult.items.first(where: { $0.mangaDexId == "4ada20eb-085a-491a-8c49-477ab42014d7" }))
        XCTAssertEqual(canonicalFromSearch.title, "Начало после конца")
        XCTAssertEqual(canonicalFromSearch.mangaUpdatesId, 60_735_012_287, "Base-36 MU slug 'rwg23en' must decode to exact MU ID")
        XCTAssertEqual(canonicalFromSearch.kitsuId, "54597")

        // 2b. Reading entry resolver MUST prefer canonical series over "(Book Version)"
        mock.resetRecordedEndpoints()
        let readingService = MangaDexReadingService(httpClient: mock, interPageDelayNanoseconds: 0)
        let targetManga = Manga(
            id: "kitsu-54597",
            source: .kitsu,
            kitsuId: "54597",
            title: "Начало после конца",
            russianTitle: "Начало после конца",
            englishTitle: "The Beginning After the End",
            releaseYear: 2018,
            category: .manhwa
        )
        let resolved = try await readingService.resolveMangaDexEntry(for: targetManga, preferredLanguage: .russian)
        XCTAssertEqual(resolved?.id, "4ada20eb-085a-491a-8c49-477ab42014d7")

        let resolveEndpoint = try XCTUnwrap(mock.recordedEndpoints.first(where: { $0.path == "/manga" }))
        XCTAssertTrue(
            resolveEndpoint.queryItems.contains(where: { $0.name == "order[relevance]" && $0.value == "desc" }),
            "MangaDex chapter resolver MUST use order[relevance]=desc"
        )
    }

    func testKoRoEnglishTitleRecognizedWithoutMisclassifyingRomaji() throws {
        // Real MangaDex payload pattern for Return of the Mount Hua Sect ("ko-ro" stores English title)
        let mountHuaJSON = """
        {
          "data": {
            "id": "f0f62b75-5989-4f32-9b59-ab56abe35fc1",
            "attributes": {
              "title": { "ko-ro": "Return of the Blossoming Blade" },
              "altTitles": [
                { "ko": "화산귀환" }
              ],
              "description": {},
              "originalLanguage": "ko",
              "status": "ongoing",
              "year": 2021,
              "availableTranslatedLanguages": ["pl"],
              "links": { "mu": "cmx86o6" }
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let mountHuaEnvelope = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: mountHuaJSON)
        let mountHua = mountHuaEnvelope.data.toDomainManga()
        XCTAssertEqual(mountHua.englishTitle, "Return of the Blossoming Blade")
        XCTAssertEqual(mountHua.title, "Return of the Blossoming Blade")
        XCTAssertEqual(mountHua.mangaUpdatesId, 27_507_453_126)

        // Pure Japanese romaji in ja-ro MUST remain original/romaji, NOT English
        let yotsubaJSON = """
        {
          "data": {
            "id": "58be6aa6-06cb-4ca5-bd20-f1392ce451fb",
            "attributes": {
              "title": { "ja-ro": "Yotsuba to!" },
              "altTitles": [
                { "ja": "よつばと!" }
              ],
              "description": {},
              "originalLanguage": "ja",
              "status": "ongoing",
              "year": 2003,
              "availableTranslatedLanguages": ["en"],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let yotsubaEnvelope = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: yotsubaJSON)
        let yotsuba = yotsubaEnvelope.data.toDomainManga()
        XCTAssertNil(yotsuba.englishTitle, "Japanese romaji 'Yotsuba to!' must never be misclassified as English")
        XCTAssertEqual(yotsuba.title, "Yotsuba to!")
    }

    // MARK: - 3. Chapter Validation Integrity

    func testChapterValidationPreservesMissingOptionalFieldsAndRejectsBrokenEntries() {
        // Valid chapter missing optional title, volume, scanlationGroup, publishedAt, and pageCount
        let sparseValid = Chapter(
            id: "ch-valid-sparse",
            mangaId: "m-1",
            providerId: "p-1",
            number: 42,
            numberText: "42",
            volumeText: nil,
            title: nil,
            languageCode: "ru",
            scanlationGroup: nil,
            publishedAt: nil,
            pageCount: nil,
            deliveryKind: .hostedPages,
            externalURL: nil
        )
        XCTAssertTrue(
            MangaDexReadingService.validateChapter(sparseValid, expectedLanguageCode: "ru"),
            "Valid chapter missing optional metadata must NEVER be discarded"
        )

        // Dead 0-page hosted placeholder must be rejected
        let zeroPageBroken = Chapter(
            id: "ch-broken-0p",
            mangaId: "m-1",
            providerId: "p-2",
            number: 43,
            numberText: "43",
            volumeText: nil,
            title: "Removed",
            languageCode: "ru",
            scanlationGroup: "Team",
            publishedAt: nil,
            pageCount: 0,
            deliveryKind: .hostedPages,
            externalURL: nil
        )
        XCTAssertFalse(MangaDexReadingService.validateChapter(zeroPageBroken, expectedLanguageCode: "ru"))

        // Language mismatch must be rejected
        let wrongLang = Chapter(
            id: "ch-en",
            mangaId: "m-1",
            providerId: "p-3",
            number: 44,
            numberText: "44",
            volumeText: nil,
            title: nil,
            languageCode: "en",
            scanlationGroup: "EN Team",
            publishedAt: nil,
            pageCount: 25,
            deliveryKind: .hostedPages,
            externalURL: nil
        )
        XCTAssertFalse(MangaDexReadingService.validateChapter(wrongLang, expectedLanguageCode: "ru"))

        // External official link without URL must be rejected, with URL accepted
        let brokenExternal = Chapter(
            id: "ch-ext-nil",
            mangaId: "m-1",
            providerId: "p-4",
            number: 45,
            numberText: "45",
            volumeText: nil,
            title: nil,
            languageCode: "en",
            scanlationGroup: "WEBTOON",
            publishedAt: nil,
            pageCount: nil,
            deliveryKind: .externalOfficialURL,
            externalURL: nil
        )
        XCTAssertFalse(MangaDexReadingService.validateChapter(brokenExternal, expectedLanguageCode: "en"))

        let validExternal = Chapter(
            id: "ch-ext-ok",
            mangaId: "m-1",
            providerId: "p-5",
            number: 45,
            numberText: "45",
            volumeText: nil,
            title: "Ep. 45",
            languageCode: "en",
            scanlationGroup: "WEBTOON",
            publishedAt: nil,
            pageCount: nil,
            deliveryKind: .externalOfficialURL,
            externalURL: URL(string: "https://www.webtoons.com/en/action/omniscient-reader/episode-45/viewer?title_no=2154&episode_no=46")
        )
        XCTAssertTrue(MangaDexReadingService.validateChapter(validExternal, expectedLanguageCode: "en"))
    }

    // MARK: - 4. Honest Provider Error Propagation (Never Mask 5xx/Timeout as "No Translation")

    func testReadingCoordinatorRethrowsProviderNetworkErrorsInsteadOfClaimingUnavailable() async {
        let mock = OverhaulMockHTTPClient()
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" },
            result: .failure(NetworkError.httpError(statusCode: 503, message: "Upstream MangaDex gateway error"))
        )

        let coordinator = ReadingCoordinatorService(
            mangaDexReader: MangaDexReadingService(httpClient: mock, interPageDelayNanoseconds: 0),
            kitsuService: KitsuMetadataService(httpClient: mock),
            mangaUpdatesService: MangaUpdatesService(httpClient: mock),
            webtoonService: WebtoonOfficialRSSService(httpClient: mock)
        )

        let manga = Manga(
            id: "test-eleceed-err-\(UUID().uuidString)",
            source: .mangaDex,
            mangaDexId: "7e544761-7d3d-4fce-8137-719814d7d138",
            title: "Элисед",
            russianTitle: "Элисед",
            englishTitle: "Eleceed",
            category: .manhwa
        )

        do {
            _ = try await coordinator.loadChapterFeed(
                for: manga,
                preferredLanguage: .russian,
                forceRefresh: true,
                enabledProviders: [.mangaDex]
            )
            XCTFail("Expected ReadingCoordinatorService to propagate MangaDex 503 error instead of masking it as 'No chapters available'")
        } catch let err as NetworkError {
            if case .httpError(let code, _) = err {
                XCTAssertEqual(code, 503)
            } else {
                XCTFail("Expected HTTP 503 error, got \(err)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - 5. Five-State Russian Translation Status Accuracy

    func testFiveStateRussianTranslationStatusTransitions() {
        let coordinator = ReadingCoordinatorService()

        func makeChapter(_ num: Double, id: String) -> Chapter {
            Chapter(
                id: id,
                mangaId: "m-status",
                providerId: id,
                number: num,
                numberText: String(Int(num)),
                volumeText: nil,
                title: nil,
                languageCode: "ru",
                scanlationGroup: "Команда РФ",
                publishedAt: Date(),
                pageCount: 24,
                deliveryKind: .hostedPages,
                externalURL: nil
            )
        }

        // State 1: Completed manga with all regular chapters -> .fullTranslation
        let finishedManga = Manga(id: "m-status", source: .mangaDex, title: "Тест", status: .finished, totalChapters: 3)
        let fullSummary = coordinator.buildFeedSummary(
            for: finishedManga,
            language: .russian,
            availability: .available(chapters: [makeChapter(1, id: "1"), makeChapter(2, id: "2"), makeChapter(3, id: "3")], matchedMangaDexTitle: nil)
        )
        XCTAssertEqual(fullSummary.translationStatus, .fullTranslation(availableChapters: 3))
        XCTAssertTrue(fullSummary.translationStatus.badgeText.contains("Перевод завершён"))

        // State 2: Ongoing/releasing manga with continuous chapters (no gaps) -> .ongoingTranslation
        let ongoingManga = Manga(id: "m-status", source: .mangaDex, title: "Элисед", status: .releasing, totalChapters: nil)
        let ongoingSummary = coordinator.buildFeedSummary(
            for: ongoingManga,
            language: .russian,
            availability: .available(chapters: [makeChapter(1, id: "1"), makeChapter(2, id: "2"), makeChapter(3, id: "3")], matchedMangaDexTitle: nil)
        )
        XCTAssertEqual(ongoingSummary.translationStatus, .ongoingTranslation(availableChapters: 3, totalChapters: nil))
        XCTAssertTrue(ongoingSummary.translationStatus.badgeText.contains("Перевод идёт"))

        // State 3: Ongoing manga WITH missing chapter 2 -> .partialTranslation (never .ongoingTranslation!)
        let partialSummary = coordinator.buildFeedSummary(
            for: ongoingManga,
            language: .russian,
            availability: .available(chapters: [makeChapter(1, id: "1"), makeChapter(3, id: "3")], matchedMangaDexTitle: nil)
        )
        XCTAssertEqual(partialSummary.translationStatus, .partialTranslation(availableChapters: 2, totalChapters: nil))

        // State 4: Licensed in RU, no open feed -> .licensedNoOpenFeed
        let licensedManga = Manga(id: "m-lic", source: .shikimori, title: "Всеведущий читатель", russianLicensors: ["МИФ"])
        let licensedSummary = coordinator.buildFeedSummary(
            for: licensedManga,
            language: .russian,
            availability: .unavailableInLanguage(requestedLanguage: .russian, reason: "Нет открытых глав", otherLanguages: ["en"], officialLinks: [])
        )
        XCTAssertEqual(licensedSummary.translationStatus, .licensedNoOpenFeed(licensors: ["МИФ"]))

        // State 5: Unlicensed, 0 open RU chapters -> .unavailable
        let unlicensedManga = Manga(id: "m-none", source: .mangaDex, title: "Unknown")
        let unavailableSummary = coordinator.buildFeedSummary(
            for: unlicensedManga,
            language: .russian,
            availability: .unavailableInLanguage(requestedLanguage: .russian, reason: "Не найден", otherLanguages: ["en"], officialLinks: [])
        )
        XCTAssertEqual(unavailableSummary.translationStatus, .unavailable(otherLanguages: ["en"]))
    }

    // MARK: - 6. Composite Metadata Cache & Pagination Page >= 2 Fix

    func testCompositeMetadataCacheAvoidsDuplicateCallsAndPaginationDoesNotRepeatAliasExpansion() async throws {
        let mock = OverhaulMockHTTPClient()

        let singleMangaJSON = """
        {
          "data": {
            "id": "7e544761-7d3d-4fce-8137-719814d7d138",
            "attributes": {
              "title": { "en": "Eleceed" },
              "altTitles": [{ "ru": "Элисед" }],
              "description": { "ru": "История про Джиу и Кайдена." },
              "originalLanguage": "ko",
              "status": "ongoing",
              "year": 2018,
              "availableTranslatedLanguages": ["ru", "en"],
              "links": { "mu": "4mnd0g3" }
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let searchListJSON = """
        {
          "data": [
            {
              "id": "9a414441-bbad-43f1-a3a7-dc262ca790a3",
              "attributes": {
                "title": { "en": "Omniscient Reader's Viewpoint" },
                "altTitles": [{ "ru": "Всеведущий читатель" }],
                "description": {},
                "originalLanguage": "ko",
                "status": "ongoing",
                "year": 2020,
                "availableTranslatedLanguages": ["en"],
                "links": { "mu": "n50wl4o" }
              },
              "relationships": []
            }
          ],
          "total": 40
        }
        """.data(using: .utf8)!

        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path.hasPrefix("/manga/7e544761") },
            result: .success(singleMangaJSON)
        )
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/manga" },
            result: .success(searchListJSON)
        )
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/statistics/manga" },
            result: .success(Data("{\"statistics\":{}}".utf8))
        )

        let composite = CompositeMangaService(
            shikimoriService: ShikimoriMetadataService(httpClient: mock),
            mangaDexService: MangaDexMetadataService(httpClient: mock),
            aniListService: AniListMetadataService(httpClient: mock),
            jikanService: JikanMetadataService(httpClient: mock),
            kitsuService: KitsuMetadataService(httpClient: mock),
            mangaUpdatesService: MangaUpdatesService(httpClient: mock)
        )

        let seed = Manga(
            id: "mangadex-7e544761-7d3d-4fce-8137-719814d7d138",
            source: .mangaDex,
            mangaDexId: "7e544761-7d3d-4fce-8137-719814d7d138",
            title: "Элисед",
            russianTitle: "Элисед",
            englishTitle: "Eleceed",
            category: .manhwa
        )

        // First call populates TTL cache
        _ = try await composite.fetchMangaDetails(seed, enabledProviders: [.mangaDex], forceRefresh: false)
        let afterFirstCount = mock.recordedEndpoints.count
        XCTAssertGreaterThan(afterFirstCount, 0)

        // Second call MUST hit cache with ZERO extra network requests
        _ = try await composite.fetchMangaDetails(seed, enabledProviders: [.mangaDex], forceRefresh: false)
        XCTAssertEqual(mock.recordedEndpoints.count, afterFirstCount, "Reopening details within TTL must hit metadata cache")

        // Force refresh bypasses cache
        _ = try await composite.fetchMangaDetails(seed, enabledProviders: [.mangaDex], forceRefresh: true)
        XCTAssertGreaterThan(mock.recordedEndpoints.count, afterFirstCount, "forceRefresh=true must bypass metadata cache")

        // clearMetadataCache invalidates cache
        let afterForceCount = mock.recordedEndpoints.count
        await composite.clearMetadataCache()
        _ = try await composite.fetchMangaDetails(seed, enabledProviders: [.mangaDex], forceRefresh: false)
        XCTAssertGreaterThan(mock.recordedEndpoints.count, afterForceCount, "clearMetadataCache must force fresh load")

        // Page 2 infinite scroll MUST NOT run page-1 cross-alias extra search calls
        mock.resetRecordedEndpoints()
        var page2Filters = SearchFilters()
        page2Filters.query = "Всеведущий читатель"
        page2Filters.availabilityFilter = .allCatalog
        _ = try await composite.searchManga(
            filters: page2Filters,
            preferredSource: .mangaDex,
            enabledProviders: [.mangaDex],
            page: 2,
            perPage: 20
        )
        let page2MangaCalls = mock.recordedEndpoints.filter { $0.path == "/manga" }
        XCTAssertEqual(page2MangaCalls.count, 1, "Infinite scroll page >= 2 must issue only 1 paginated MangaDex call, no alias fan-out")
        XCTAssertTrue(page2MangaCalls[0].queryItems.contains(where: { $0.name == "offset" && $0.value == "20" }))
    }

    // MARK: - 7. HomeViewModel Section Fault Isolation

    @MainActor
    func testHomeViewModelFaultIsolatesFailingDiscoverySections() async {
        let mock = OverhaulMockHTTPClient()

        let validListJSON = """
        {
          "data": [
            {
              "id": "7e544761-7d3d-4fce-8137-719814d7d138",
              "attributes": {
                "title": { "en": "Eleceed" },
                "altTitles": [{ "ru": "Элисед" }],
                "description": {},
                "originalLanguage": "ko",
                "status": "ongoing",
                "year": 2018,
                "availableTranslatedLanguages": ["ru"],
                "links": {}
              },
              "relationships": []
            }
          ],
          "total": 1
        }
        """.data(using: .utf8)!

        // Make Chinese manhua queries fail 503 while all other sections succeed!
        mock.addRoute(
            match: { endpoint in
                endpoint.host == "api.mangadex.org"
                    && endpoint.path == "/manga"
                    && endpoint.queryItems.contains(where: { $0.name == "originalLanguage[]" && $0.value == "zh" })
            },
            result: .failure(NetworkError.httpError(statusCode: 503, message: "Manhua endpoint down"))
        )
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/manga" },
            result: .success(validListJSON)
        )
        mock.addRoute(
            match: { $0.host == "api.mangadex.org" && $0.path == "/statistics/manga" },
            result: .success(Data("{\"statistics\":{}}".utf8))
        )

        let composite = CompositeMangaService(
            shikimoriService: ShikimoriMetadataService(httpClient: mock),
            mangaDexService: MangaDexMetadataService(httpClient: mock),
            aniListService: AniListMetadataService(httpClient: mock),
            jikanService: JikanMetadataService(httpClient: mock),
            kitsuService: KitsuMetadataService(httpClient: mock),
            mangaUpdatesService: MangaUpdatesService(httpClient: mock)
        )

        let vm = HomeViewModel(mangaService: composite)
        await vm.reload(
            preferredSource: .mangaDex,
            language: .russian,
            enabledProviders: [.mangaDex],
            favoriteGenres: ["Экшен"]
        )

        XCTAssertFalse(vm.isLoading)
        XCTAssertNil(vm.errorMessage, "A single failing section must NOT surface a full-screen error when other sections succeeded")
        XCTAssertFalse(vm.topRatedTitles.isEmpty)
        XCTAssertFalse(vm.trendingManga.isEmpty)
        XCTAssertFalse(vm.popularManhwa.isEmpty)
        XCTAssertTrue(vm.popularManhua.isEmpty, "Failing manhua section stays empty while others populate cleanly")
    }

    // MARK: - 8. Reading Status Filter & SwiftData Backup Round-Trip + Legacy v3 Compatibility

    @MainActor
    func testSearchFiltersReadingStatusAndSwiftDataBackupRoundTripWithLegacyCompatibility() throws {
        // 8a. SearchFilters readingStatusFilter tracking & reset
        var filters = SearchFilters()
        XCTAssertFalse(filters.hasActiveFilters)
        XCTAssertEqual(filters.activeFilterCount, 0)
        filters.readingStatusFilter = .reading
        XCTAssertTrue(filters.hasActiveFilters)
        XCTAssertEqual(filters.activeFilterCount, 1)
        filters.reset()
        XCTAssertNil(filters.readingStatusFilter)
        XCTAssertFalse(filters.hasActiveFilters)

        // 8b. SwiftData persistence + Backup round-trip of malId / kitsuId / mangaUpdatesId + non-regression of newer progress
        let schema = Schema([
            SavedManga.self,
            MangaCollection.self,
            ChapterProgressRecord.self,
            ReadingSessionRecord.self
        ])
        let sourceContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let sourceCtx = sourceContainer.mainContext

        let orv = Manga(
            id: "shikimori-132214",
            source: .shikimori,
            shikimoriId: 132214,
            malId: 132214,
            anilistId: 119257,
            mangaDexId: "9a414441-bbad-43f1-a3a7-dc262ca790a3",
            kitsuId: "56452",
            mangaUpdatesId: 50_369_844_984,
            title: "Всеведущий читатель",
            russianTitle: "Всеведущий читатель",
            englishTitle: "Omniscient Reader's Viewpoint",
            category: .manhwa,
            totalChapters: 313
        )
        let saved = SavedManga(manga: orv, readingStatus: .reading)
        saved.chaptersRead = 45
        saved.lastReadPageIndex = 12
        saved.lastReadAt = Date(timeIntervalSince1970: 1_700_000_000)
        sourceCtx.insert(saved)
        try sourceCtx.save()

        let payload = try BackupCoordinator.buildPayload(context: sourceCtx)
        let document = try MangaFlowBackupDocument(payload: payload)

        // Restore into a fresh container
        let destContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let destCtx = destContainer.mainContext
        let summary = try BackupCoordinator.restore(from: document.data, into: destCtx)
        XCTAssertEqual(summary.mangaCount, 1)

        let restoredList = try destCtx.fetch(FetchDescriptor<SavedManga>())
        let restored = try XCTUnwrap(restoredList.first)
        XCTAssertEqual(restored.malId, 132214)
        XCTAssertEqual(restored.kitsuId, "56452")
        XCTAssertEqual(restored.mangaUpdatesId, 50_369_844_984)
        XCTAssertEqual(restored.category, .manhwa)
        XCTAssertEqual(restored.lastReadPageIndex, 12)

        // Advance local reading progress to a newer timestamp, then restore older backup -> must NOT overwrite newer page index!
        restored.lastReadPageIndex = 28
        restored.lastReadAt = Date(timeIntervalSince1970: 1_800_000_000)
        try destCtx.save()

        _ = try BackupCoordinator.restore(from: document.data, into: destCtx)
        let afterOlderRestore = try XCTUnwrap(try destCtx.fetch(FetchDescriptor<SavedManga>()).first)
        XCTAssertEqual(afterOlderRestore.lastReadPageIndex, 28, "Older backup snapshot must NEVER regress newer local page progress")

        // 8c. Legacy v3 JSON WITHOUT malId / kitsuId / mangaUpdatesId MUST still decode cleanly
        let legacyJSON = """
        {
          "schemaVersion": 3,
          "exportedAt": "2026-01-01T00:00:00Z",
          "savedManga": [
            {
              "mangaId": "legacy-1",
              "sourceRaw": "shikimori",
              "shikimoriId": 121496,
              "anilistId": 105398,
              "mangaDexId": "32d76d19-8a05-4db0-9fc2-e0b0648fe9d0",
              "title": "Поднятие уровня в одиночку",
              "alternativeTitles": [],
              "synopsis": "",
              "authors": [],
              "artists": [],
              "genres": [],
              "tags": [],
              "publicationStatusRaw": "FINISHED",
              "categoryRaw": "manhwa",
              "isFavorite": true,
              "notes": "",
              "chaptersRead": 200,
              "lastReadPageIndex": 0,
              "lastReadTotalPages": 0,
              "dateAdded": "2026-01-01T00:00:00Z"
            }
          ],
          "collections": [],
          "chapterProgress": [],
          "readingSessions": []
        }
        """.data(using: .utf8)!

        let legacyRestore = try BackupCoordinator.restore(from: legacyJSON, into: destCtx)
        XCTAssertEqual(legacyRestore.mangaCount, 1)
    }

    // MARK: - 9. LocalChapterStore Folder Import & Russian Decimal Comma Parsing

    func testLocalChapterStoreFolderImportAndRussianDecimalComma() throws {
        let testMangaId = "unit-test-folder-\(UUID().uuidString)"
        let tempFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowImportTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempFolder) }

        // Create 3 real PNG page images inside the temporary folder
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let pngData = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }.pngData() ?? Data([0x89, 0x50, 0x4E, 0x47])

        for idx in 1...3 {
            let fileURL = tempFolder.appendingPathComponent(String(format: "%03d.png", idx))
            try pngData.write(to: fileURL)
        }

        let imported = try LocalChapterStore.shared.importChapterImages(
            mangaId: testMangaId,
            chapterNumberText: "12,5",
            chapterTitle: "Спецглава",
            imageURLs: [tempFolder]
        )
        defer {
            LocalChapterStore.shared.deleteLocalChapter(mangaId: testMangaId, chapterId: imported.id)
        }

        XCTAssertEqual(imported.number, 12.5, "Russian decimal comma '12,5' must parse as Double 12.5")
        XCTAssertEqual(imported.numberText, "12,5")
        XCTAssertEqual(imported.pageCount, 3)

        let pages = LocalChapterStore.shared.loadPages(mangaId: testMangaId, chapterId: imported.id)
        XCTAssertEqual(pages.count, 3)
        for page in pages {
            let localURL = try XCTUnwrap(page.localFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: localURL.path))
        }
    }

    // MARK: - 10. Real-Provider Live Verification Smoke Test (Skips Cleanly Only on Offline / CI Rate-Limit)

    func testLivePublicProvidersDiscoveryAndChaptersForTargetManhwa() async throws {
        let dexReader = MangaDexReadingService(httpClient: HTTPClient.shared, interPageDelayNanoseconds: 100_000_000)
        let shikiService = ShikimoriMetadataService(httpClient: HTTPClient.shared)
        var verifiedProviderChecks = 0

        func isTransientUpstreamError(_ error: Error) -> Bool {
            if let net = error as? NetworkError {
                switch net {
                case .noConnection, .timeout, .rateLimited:
                    return true
                case .httpError(let code, _):
                    return code < 0 || code == 403 || code == 429 || code >= 500
                default:
                    return false
                }
            }
            return (error as? URLError) != nil
        }

        // 1. Live TBATE resolution on MangaDex must hit canonical 4ada20eb (never Book Version)
        do {
            let tbateSeed = Manga(
                id: "kitsu-54597",
                source: .kitsu,
                kitsuId: "54597",
                title: "Начало после конца",
                russianTitle: "Начало после конца",
                englishTitle: "The Beginning After the End",
                releaseYear: 2018,
                category: .manhwa
            )
            let resolvedTBATE = try await dexReader.resolveMangaDexEntry(for: tbateSeed, preferredLanguage: .russian)
            XCTAssertEqual(
                resolvedTBATE?.id,
                "4ada20eb-085a-491a-8c49-477ab42014d7",
                "Live MangaDex lookup must resolve canonical TBATE, never (Book Version)"
            )
            verifiedProviderChecks += 1

            // 2. Live Eleceed Russian chapter feed on MangaDex must return > 100 real Russian chapters
            let eleceedFeed = try await dexReader.fetchAllChaptersWithMetadata(
                mangaId: "mangadex-7e544761-7d3d-4fce-8137-719814d7d138",
                mangaDexId: "7e544761-7d3d-4fce-8137-719814d7d138",
                language: .russian,
                bypassCache: true
            )
            let eleceedGroups = ChapterDeduplicationEngine.buildChapterGroups(from: eleceedFeed.chapters, preferredLanguage: .russian)
            XCTAssertGreaterThanOrEqual(eleceedGroups.count, 100, "Eleceed live Russian feed must return hundreds of real chapters")
            verifiedProviderChecks += 1
        } catch where isTransientUpstreamError(error) {
            // Transient upstream rate-limit or network issue on shared runner
        }

        // 3. Live Shikimori (`shikimori.io`) Russian localization for Omniscient Reader's Viewpoint
        do {
            var shikiFilters = SearchFilters()
            shikiFilters.query = "Всеведущий читатель"
            shikiFilters.availabilityFilter = .allCatalog
            let orvShikiResponse = try await shikiService.searchManga(filters: shikiFilters, page: 1, perPage: 10)
            let orvShiki = orvShikiResponse.items.first(where: { $0.shikimoriId == 132214 }) ?? orvShikiResponse.items.first
            XCTAssertEqual(orvShiki?.shikimoriId, 132214)
            XCTAssertEqual(orvShiki?.hasRussianTitle, true)
            XCTAssertTrue(
                orvShiki?.title.lowercased().contains("всеведущ") == true,
                "Expected verified Russian ORV title (official 'Точка зрения Всеведущего читателя' or 'Всеведущий читатель'), got: \(orvShiki?.title ?? "nil")"
            )
            verifiedProviderChecks += 1
        } catch where isTransientUpstreamError(error) {
            // Shared CI runner IP rate-limited by Shikimori
        }

        // 4. Live WEBTOON Official Public RSS for Omniscient Reader's Viewpoint
        do {
            let rssURL = try XCTUnwrap(URL(string: "https://www.webtoons.com/en/action/omniscient-reader/rss?title_no=2154"))
            let xmlData = try await HTTPClient.shared.fetchData(from: rssURL, useCache: false)
            let episodes = WebtoonOfficialRSSService.parseRSSData(
                xmlData,
                mangaId: "shikimori-132214",
                languageCode: "en"
            )
            XCTAssertGreaterThanOrEqual(episodes.count, 10, "WEBTOON official RSS must parse live ORV episodes")
            verifiedProviderChecks += 1
        } catch where isTransientUpstreamError(error) {
            // Shared CI runner IP rate-limited or unreachable for WEBTOON
        }

        if verifiedProviderChecks == 0 {
            throw XCTSkip("All live upstream providers were offline or rate-limited in this test environment")
        }
    }
}
