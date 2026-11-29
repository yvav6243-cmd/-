import XCTest
import UIKit
@testable import MangaFlow

private final class ControlledMockHTTPClient: HTTPClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    var imageFetchDelayNanoseconds: UInt64 = 0
    var failFirstImageAttempt = false
    var imageDataByURL: [String: Data] = [:]
    var jsonResponsesByPathContains: [(needle: String, data: Data)] = []
    var failPathsContaining: [String] = []

    private var _imageRequestCount = 0
    private var _apiRequestCount = 0
    private var _failedOnce = false

    var imageRequestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _imageRequestCount
    }

    var apiRequestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _apiRequestCount
    }

    private func nextAPIAction(for endpoint: Endpoint) -> (shouldFail: Bool, data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        _apiRequestCount += 1
        let shouldFail = failPathsContaining.contains(where: { endpoint.path.contains($0) || endpoint.host.contains($0) })
        let match = jsonResponsesByPathContains.first(where: { endpoint.path.contains($0.needle) || endpoint.host.contains($0.needle) })
        return (shouldFail, match?.data)
    }

    private func nextImageAction(for url: URL) -> (delay: UInt64, shouldFailNow: Bool, payload: Data) {
        lock.lock()
        defer { lock.unlock() }
        _imageRequestCount += 1
        let delay = imageFetchDelayNanoseconds
        let shouldFailNow = failFirstImageAttempt && !_failedOnce
        if shouldFailNow { _failedOnce = true }
        let payload = imageDataByURL[url.absoluteString] ?? Self.makePNGData(width: 64, height: 64)
        return (delay, shouldFailNow, payload)
    }

    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
        let action = nextAPIAction(for: endpoint)
        if action.shouldFail {
            throw NetworkError.httpError(statusCode: 503, message: "Mock provider down")
        }
        guard let data = action.data else {
            throw NetworkError.emptyResponse
        }
        return try decoder.decode(T.self, from: data)
    }

    func fetchData(from url: URL, useCache: Bool) async throws -> Data {
        let action = nextImageAction(for: url)
        if action.delay > 0 {
            try await Task.sleep(nanoseconds: action.delay)
        }
        try Task.checkCancellation()
        if action.shouldFailNow {
            throw NetworkError.timeout
        }
        return action.payload
    }

    static func makePNGData(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let img = renderer.image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return img.pngData() ?? Data()
    }
}

final class PerformanceAndProvidersTests: XCTestCase {

    // MARK: - Part A: Chapter Loading Performance Tests

    func testInFlightRequestDeduplicatorPreventsDuplicateConcurrentCalls() async throws {
        let dedup = InFlightRequestDeduplicator()
        let counter = CounterBox()

        try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    try await dedup.run(key: "GET|at-home-123") {
                        await counter.increment()
                        try await Task.sleep(nanoseconds: 60_000_000)
                        return Data("ok".utf8)
                    }
                }
            }
            var responses = 0
            for try await data in group {
                XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
                responses += 1
            }
            XCTAssertEqual(responses, 6)
        }

        let executions = await counter.value
        let metrics = await dedup.metricsSnapshot()
        XCTAssertEqual(executions, 1, "6 concurrent identical requests must share 1 single network operation")
        XCTAssertEqual(metrics.total, 6)
        XCTAssertEqual(metrics.deduplicated, 5)
    }

    func testLosslessDiskCacheReopeningReusesCachedImageWithoutNetworkAndPreservesResolution() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowPerfCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockHTTP = ControlledMockHTTPClient()
        let pageURL = URL(string: "https://cdn.example.com/ch1/page-01.png")!
        mockHTTP.imageDataByURL[pageURL.absoluteString] = ControlledMockHTTPClient.makePNGData(width: 96, height: 144)

        let cache = ImageCacheService(httpClient: mockHTTP, diskDirectory: tempDir, maxDiskBytes: 10 * 1024 * 1024)

        // 1. First-time chapter opening (downloads over network)
        let firstLoad = try await cache.image(for: pageURL)
        XCTAssertEqual(Int(firstLoad.size.width * firstLoad.scale), 96)
        XCTAssertEqual(Int(firstLoad.size.height * firstLoad.scale), 144)
        XCTAssertEqual(mockHTTP.imageRequestCount, 1)

        // Allow async disk write to flush
        try await Task.sleep(nanoseconds: 120_000_000)

        // 2. Evict memory cache to simulate reopening chapter after memory pressure -> must hit disk with 0 network calls!
        cache.trimMemoryCache()
        let reopenedFromDisk = try await cache.image(for: pageURL)
        XCTAssertEqual(Int(reopenedFromDisk.size.width * reopenedFromDisk.scale), 96)
        XCTAssertEqual(Int(reopenedFromDisk.size.height * reopenedFromDisk.scale), 144)
        XCTAssertEqual(mockHTTP.imageRequestCount, 1, "Reopening cached page must NOT re-download over network")

        // 3. Immediate memory cache hit
        let memHit = cache.cachedMemoryImage(for: pageURL)
        XCTAssertNotNil(memHit)

        let stats = await cache.metricsSnapshot()
        XCTAssertEqual(stats.networkFetches, 1)
        XCTAssertGreaterThanOrEqual(stats.diskHits, 1)
        XCTAssertGreaterThanOrEqual(stats.memoryHits, 1)
        XCTAssertGreaterThan(stats.diskFileCount, 0)
    }

    func testLRUDiskCachePrunesOldestEntriesWhenExceedingLimit() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowLRU-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Cap at 4 KB; write 25 files (~1 KB each) -> pruneIfNeeded automatically trims down to <= 80% cap
        let store = ImageDiskCacheStore(directory: tempDir, maxDiskBytes: 4_096)
        let sampleBlob = Data(repeating: 0xAB, count: 900)
        for idx in 0..<25 {
            await store.saveRawData(sampleBlob, forKey: "page-\(idx)")
        }
        await store.pruneIfNeeded()

        let stats = await store.usageStats()
        XCTAssertLessThanOrEqual(stats.bytes, 4_096)
        XCTAssertLessThan(stats.fileCount, 25)
    }

    func testPrefetchWindowCancelsObsoleteDownloadsWhenReadingPositionJumps() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowPrefetch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockHTTP = ControlledMockHTTPClient()
        mockHTTP.imageFetchDelayNanoseconds = 350_000_000 // Simulate slow connection

        let cache = ImageCacheService(httpClient: mockHTTP, diskDirectory: tempDir)
        let earlyPages = (1...5).map { URL(string: "https://cdn.example.com/slow/p\($0).png")! }
        let laterPages = (20...22).map { URL(string: "https://cdn.example.com/slow/p\($0).png")! }

        cache.updatePrefetchWindow(priorityURLs: Array(earlyPages.prefix(2)), backgroundURLs: Array(earlyPages.dropFirst(2)))
        try await Task.sleep(nanoseconds: 60_000_000)

        // Jump to page 20 -> obsolete early prefetches must be cancelled!
        cache.updatePrefetchWindow(priorityURLs: laterPages, backgroundURLs: [])
        try await Task.sleep(nanoseconds: 80_000_000)

        let metrics = await cache.metricsSnapshot()
        XCTAssertGreaterThan(metrics.cancelledPrefetches, 0)
        cache.cancelAllPrefetches()
    }

    func testFailedImageRequestDoesNotPoisonCacheAndRecoversOnRetry() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowRetry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockHTTP = ControlledMockHTTPClient()
        mockHTTP.failFirstImageAttempt = true
        let url = URL(string: "https://cdn.example.com/flaky/p1.png")!
        let cache = ImageCacheService(httpClient: mockHTTP, diskDirectory: tempDir)

        do {
            _ = try await cache.image(for: url)
            XCTFail("Expected initial failure")
        } catch {
            // Expected timeout
        }

        // Second attempt must succeed and populate memory cache
        let recovered = try await cache.image(for: url)
        XCTAssertNotNil(recovered)
        XCTAssertNotNil(cache.cachedMemoryImage(for: url))
    }

    func testChapterPageListCacheAndWarmChapterEliminatesDuplicateAtHomeCalls() async throws {
        let mockHTTP = ControlledMockHTTPClient()
        mockHTTP.jsonResponsesByPathContains = [
            ("/at-home/server/", """
            {
              "baseUrl": "https://uploads.mangadex.org",
              "chapter": {
                "hash": "abc123",
                "data": ["1.png", "2.png", "3.png"],
                "dataSaver": ["1s.jpg", "2s.jpg", "3s.jpg"]
              }
            }
            """.data(using: .utf8)!)
        ]

        let dexService = MangaDexReadingService(httpClient: mockHTTP)
        let coordinator = ReadingCoordinatorService(mangaDexReader: dexService)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangaFlowWarm-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cache = ImageCacheService(httpClient: mockHTTP, diskDirectory: tempDir)

        let ch = Chapter(
            id: "mdch-fast-1",
            mangaId: "m1",
            providerId: "fast-1",
            number: 1,
            numberText: "1",
            volumeText: "1",
            title: "Глава 1",
            languageCode: "ru",
            scanlationGroup: "Команда",
            publishedAt: nil,
            pageCount: 3,
            deliveryKind: .hostedPages,
            externalURL: nil
        )

        // Warm chapter in background -> resolves page list + caches it
        await coordinator.warmChapter(ch, useDataSaver: false, imageCache: cache, prefetchFirstPages: 2)
        XCTAssertEqual(mockHTTP.apiRequestCount, 1)

        // Synchronous cache check returns immediately without spinner
        let instantCached = coordinator.cachedChapterPages(for: ch, useDataSaver: false)
        XCTAssertEqual(instantCached?.count, 3)

        // Opening chapter reuses cached page list -> STILL only 1 API call!
        let opened = try await coordinator.loadChapterPages(for: ch, useDataSaver: false)
        XCTAssertEqual(opened.count, 3)
        XCTAssertEqual(mockHTTP.apiRequestCount, 1)
    }

    // MARK: - Part B: Expanded Multi-Provider & Content Sources Tests

    func testKitsuDecodingMapsRussianAltTitleArtworkAndChapterCount() throws {
        let kitsuJSON = """
        {
          "data": {
            "id": "54114",
            "attributes": {
              "slug": "solo-levelling",
              "synopsis": "Sung Jinwoo becomes the sole player of the System.",
              "titles": {
                "en_us": "Solo Leveling",
                "en_kr": "Na Honjaman Level Up",
                "ko_kr": "나 혼자만 레벨업"
              },
              "canonicalTitle": "Solo Leveling",
              "abbreviatedTitles": ["Поднятие уровня в одиночку", "Тільки я візьму новий рівень"],
              "averageRating": "84.48",
              "userCount": 57843,
              "startDate": "2018-03-04",
              "status": "finished",
              "subtype": "manhwa",
              "chapterCount": 201,
              "volumeCount": 14,
              "posterImage": { "large": "https://media.kitsu.app/poster.jpg" },
              "coverImage": { "large": "https://media.kitsu.app/banner.jpg" }
            }
          }
        }
        """.data(using: .utf8)!

        let manga = try JSONDecoder().decode(KitsuSingleMangaEnvelope.self, from: kitsuJSON).data.toDomainManga()
        XCTAssertEqual(manga.source, .kitsu)
        XCTAssertEqual(manga.kitsuId, "54114")
        XCTAssertEqual(manga.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(manga.englishTitle, "Solo Leveling")
        XCTAssertEqual(manga.category, .manhwa)
        XCTAssertEqual(manga.totalChapters, 201)
        XCTAssertNotNil(manga.bannerURL)
        XCTAssertEqual(manga.averageRating ?? 0, 8.448, accuracy: 0.01)
    }

    func testMangaUpdatesDecodingExtractsVerifiedOfficialPlatformsAndPublishers() throws {
        let muJSON = """
        {
          "series_id": 15180124327,
          "title": "Solo Leveling",
          "url": "https://www.mangaupdates.com/series/6z1uqw7/solo-leveling",
          "associated": [
            { "title": "Поднятие уровня в одиночку" },
            { "title": "나 혼자만 레벨업" }
          ],
          "description": "Official English: [Tapas](https://tapas.io/series/solo-leveling-comic/info), [WEBTOON](https://www.webtoons.com/en/action/solo), [MANGA Plus](https://mangaplus.shueisha.co.jp/titles/100001), [Comikey](https://comikey.com/comics/solo/), [K MANGA](https://kmanga.kodansha.com/title/10001)",
          "type": "Manhwa",
          "year": "2018",
          "genres": [{ "genre": "Action" }, { "genre": "Fantasy" }],
          "latest_chapter": 201,
          "completed": true,
          "licensed": true,
          "bayesian_rating": 8.47,
          "rating_votes": 2329,
          "authors": [{ "name": "Chugong", "type": "Author" }, { "name": "DUBU", "type": "Artist" }],
          "publishers": [{ "publisher_name": "АСТ", "type": "Russian" }]
        }
        """.data(using: .utf8)!

        let detail = try JSONDecoder().decode(MangaUpdatesSeriesDetailDTO.self, from: muJSON)
        let manga = detail.toDomainManga()

        XCTAssertEqual(manga.mangaUpdatesId, 15180124327)
        XCTAssertEqual(manga.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(manga.englishTitle, "Solo Leveling")
        XCTAssertEqual(manga.totalChapters, 201)
        XCTAssertEqual(manga.russianLicensors, ["АСТ"])

        let platforms = OfficialPlatformsCatalogService.collectAuthorizedPlatforms(for: manga)
        let platformKinds = Set(platforms.map(\.sourceKind))
        XCTAssertTrue(platformKinds.contains(.tapas))
        XCTAssertTrue(platformKinds.contains(.webtoon))
        XCTAssertTrue(platformKinds.contains(.mangaPlus))
        XCTAssertTrue(platformKinds.contains(.comikey))
        XCTAssertTrue(platformKinds.contains(.kManga))
    }

    func testMultiProviderFaultIsolationAndAccurateMetadataVsReadableReport() async throws {
        // Kitsu fails (HTTP 503), MangaUpdates succeeds (201 chapters + Tapas), MangaDex returns 0 RU chapters (EN available)
        let mockHTTP = ControlledMockHTTPClient()
        mockHTTP.failPathsContaining = ["kitsu.io"]
        mockHTTP.jsonResponsesByPathContains = [
            ("/manga/dex-1/feed", """
            { "data": [], "total": 0 }
            """.data(using: .utf8)!),
            ("/v1/series/999", """
            {
              "series_id": 999,
              "title": "Solo Leveling",
              "description": "Read on [Tapas](https://tapas.io/series/solo-leveling-comic/info)",
              "latest_chapter": 201,
              "licensed": true,
              "publishers": []
            }
            """.data(using: .utf8)!),
            ("/v1/releases/search", """
            {
              "total_hits": 400,
              "results": [
                { "record": { "title": "Solo Leveling", "chapter": "201", "groups": [{ "name": "Redice Group" }] } }
              ]
            }
            """.data(using: .utf8)!)
        ]

        let dexService = MangaDexReadingService(httpClient: mockHTTP)
        let kitsuService = KitsuMetadataService(httpClient: mockHTTP)
        let muService = MangaUpdatesService(httpClient: mockHTTP)
        let coordinator = ReadingCoordinatorService(
            mangaDexReader: dexService,
            kitsuService: kitsuService,
            mangaUpdatesService: muService
        )

        let manga = Manga(
            id: "test-multi-1",
            source: .mangaDex,
            mangaDexId: "dex-1",
            kitsuId: "k-1",
            mangaUpdatesId: 999,
            title: "Поднятие уровня в одиночку",
            englishTitle: "Solo Leveling",
            availableTranslatedLanguages: ["en", "es"]
        )

        let result = try await coordinator.loadChapterFeed(for: manga, preferredLanguage: .russian)

        // Kitsu failure did NOT crash or break the response!
        if case .unavailableInLanguage(let lang, _, let otherLangs, _) = result.availability {
            XCTAssertEqual(lang, .russian)
            XCTAssertTrue(otherLangs.contains("en"))
        } else {
            XCTFail("Expected .unavailableInLanguage without faking readable chapters")
        }

        // Report distinguishes MangaUpdates metadata (201 ch) & official platform (Tapas) from readable images
        XCTAssertEqual(result.multiSourceReport.discoveredTotalChapters, 201)
        XCTAssertTrue(result.multiSourceReport.authorizedPlatforms.contains(where: { $0.sourceKind == .tapas }))
        XCTAssertTrue(result.multiSourceReport.providerReports.contains(where: { $0.providerId == "mangaupdates" }))
    }
}

private actor CounterBox {
    var value: Int = 0
    func increment() { value += 1 }
}
