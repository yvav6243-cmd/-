import XCTest
import SwiftData
@testable import MangaFlow

private final class MockMissingTranslationHTTPClient: HTTPClientProtocol {
    var feedResponseData: Data = Data("{\"data\":[],\"total\":0}".utf8)

    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
        try decoder.decode(T.self, from: feedResponseData)
    }

    func fetchData(from url: URL, useCache: Bool) async throws -> Data {
        Data()
    }
}

final class ChapterDeduplicationTests: XCTestCase {

    // MARK: - Helpers

    private func makeChapter(
        id: String,
        mangaId: String = "manga-1",
        number: Double? = nil,
        numberText: String,
        volumeText: String? = "1",
        title: String? = nil,
        languageCode: String = "ru",
        groupId: String? = nil,
        teamName: String? = nil,
        pages: Int? = 32,
        publishedAt: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        deliveryKind: ChapterDeliveryKind = .hostedPages,
        contentSource: ChapterContentSource? = nil
    ) -> Chapter {
        Chapter(
            id: id,
            mangaId: mangaId,
            providerId: id,
            contentSource: contentSource,
            number: number ?? Double(numberText.replacingOccurrences(of: ",", with: ".")),
            numberText: numberText,
            volumeText: volumeText,
            title: title,
            languageCode: languageCode,
            translationGroupId: groupId,
            scanlationGroup: teamName,
            publishedAt: publishedAt,
            pageCount: pages,
            deliveryKind: deliveryKind,
            externalURL: deliveryKind == .externalOfficialURL ? URL(string: "https://example.com/ch/\(id)") : nil
        )
    }

    // MARK: - 1. Three Translation Teams for One Chapter

    func testGroupsThreeTranslationTeamsIntoSinglePrimaryChapterEntry() {
        let ch15TeamA = makeChapter(
            id: "ch-15-a", numberText: "15", title: "Тёмный замок",
            groupId: "grp-a", teamName: "Team A", pages: 34,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let ch15TeamB = makeChapter(
            id: "ch-15-b", numberText: "15", title: "Мрачная крепость",
            groupId: "grp-b", teamName: "Team B", pages: 36,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_200)
        )
        let ch15TeamC = makeChapter(
            id: "ch-15-c", numberText: "15", title: "Тёмная цитадель",
            groupId: "grp-c", teamName: "Team C", pages: 32,
            publishedAt: Date(timeIntervalSince1970: 1_700_000_300)
        )
        let ch16TeamA = makeChapter(
            id: "ch-16-a", numberText: "16", title: "Пробуждение",
            groupId: "grp-a", teamName: "Team A", pages: 30,
            publishedAt: Date(timeIntervalSince1970: 1_700_010_000)
        )

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15TeamA, ch15TeamB, ch15TeamC, ch16TeamA],
            preferredLanguage: .russian
        )

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].displayNumberText, "15")
        XCTAssertEqual(groups[0].translations.count, 3)
        XCTAssertTrue(groups[0].hasMultipleTranslations)
        // Highest page count among Russian in-app chapters selected by default (Team B with 36 pages)
        XCTAssertEqual(groups[0].selectedChapter.id, "ch-15-b")
        XCTAssertEqual(
            Set(groups[0].translations.map(\.translationTeamDisplay)),
            Set(["Team A", "Team B", "Team C"])
        )

        XCTAssertEqual(groups[1].displayNumberText, "16")
        XCTAssertEqual(groups[1].translations.count, 1)
        XCTAssertFalse(groups[1].hasMultipleTranslations)
        XCTAssertEqual(groups[1].selectedChapter.id, "ch-16-a")

        // Team aggregation should rank Team A (2 chapters) first
        let teams = ChapterDeduplicationEngine.extractTranslationTeams(
            from: [ch15TeamA, ch15TeamB, ch15TeamC, ch16TeamA]
        )
        XCTAssertEqual(teams.count, 3)
        XCTAssertEqual(teams[0].displayName, "Team A")
        XCTAssertEqual(teams[0].chapterCount, 2)
    }

    // MARK: - 2. Different Numbering Formats ("01", "1", "1.0", "015" vs "15")

    func testNormalizesEquivalentNumberingFormatsWithoutCreatingDuplicates() {
        let ch01 = makeChapter(id: "c1-a", numberText: "01", groupId: "g1", teamName: "Команда 1", pages: 28)
        let ch1 = makeChapter(id: "c1-b", numberText: "1", groupId: "g2", teamName: "Команда 2", pages: 30)
        let ch1Dot0 = makeChapter(id: "c1-c", numberText: "1.0", groupId: "g3", teamName: "Команда 3", pages: 29)
        let ch015 = makeChapter(id: "c15-a", numberText: "015", groupId: "g1", teamName: "Команда 1", pages: 25)
        let ch15 = makeChapter(id: "c15-b", numberText: "15", groupId: "g2", teamName: "Команда 2", pages: 26)

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch015, ch1Dot0, ch01, ch15, ch1],
            preferredLanguage: .russian
        )

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].displayNumberText, "1")
        XCTAssertEqual(groups[0].translations.count, 3)
        XCTAssertEqual(groups[1].displayNumberText, "15")
        XCTAssertEqual(groups[1].translations.count, 2)
    }

    // MARK: - 3. Decimal Chapters

    func testHandlesDecimalChaptersSeparatelyAndSortsNumerically() {
        let ch15 = makeChapter(id: "d-15", numberText: "15", groupId: "g1", teamName: "Alpha")
        let ch15_1 = makeChapter(id: "d-15-1", numberText: "15.1", groupId: "g1", teamName: "Alpha")
        let ch15_5a = makeChapter(id: "d-15-5a", numberText: "15.5", groupId: "g1", teamName: "Alpha", pages: 14)
        let ch15_5b = makeChapter(id: "d-15-5b", numberText: "15.50", groupId: "g2", teamName: "Beta", pages: 16)
        let ch16 = makeChapter(id: "d-16", numberText: "16", groupId: "g1", teamName: "Alpha")

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch16, ch15_5a, ch15, ch15_5b, ch15_1],
            preferredLanguage: .russian
        )

        XCTAssertEqual(groups.map(\.displayNumberText), ["15", "15.1", "15.5", "16"])
        XCTAssertEqual(groups[1].chapterKind, .decimal)
        XCTAssertEqual(groups[2].chapterKind, .decimal)
        XCTAssertEqual(groups[2].translations.count, 2)
        XCTAssertEqual(groups[2].selectedChapter.id, "d-15-5b")
    }

    // MARK: - 4. Special Chapters, Extras, One-Shots & Genuinely Different Content Protection

    func testSpecialsExtrasOneShotsAndNeverMergesGenuinelyDifferentContent() {
        // Same extra by two teams -> should merge into one group
        let beachTeamA = makeChapter(id: "ex-1a", number: nil, numberText: "", volumeText: "3", title: "Экстра: Пляжный выпуск", groupId: "g1", teamName: "Team A", pages: 12)
        let beachTeamB = makeChapter(id: "ex-1b", number: nil, numberText: "", volumeText: "3", title: "Экстра: Пляжный выпуск", groupId: "g2", teamName: "Team B", pages: 14)
        // Different extra with empty number -> must remain separate
        let winterExtra = makeChapter(id: "ex-2", number: nil, numberText: "", volumeText: "3", title: "Экстра: Зимняя сказка", groupId: "g1", teamName: "Team A", pages: 10)
        // Chapter 0 Prologue vs Chapter 0 Pilot One-shot -> must remain separate
        let prologue = makeChapter(id: "sp-0a", number: 0, numberText: "0", volumeText: "1", title: "Пролог", groupId: "g1", teamName: "Team A", pages: 24)
        let pilot = makeChapter(id: "sp-0b", number: 0, numberText: "0", volumeText: "1", title: "Ваншот-пилот", groupId: "g2", teamName: "Team B", pages: 44)
        // Split parts (15a vs 15b, and Part 1 vs Part 2) -> must remain separate
        let ch15a = makeChapter(id: "p-15a", number: nil, numberText: "15a", title: "Битва", groupId: "g1", teamName: "Team A", pages: 18)
        let ch15b = makeChapter(id: "p-15b", number: nil, numberText: "15b", title: "Битва", groupId: "g1", teamName: "Team A", pages: 19)
        let ch20Part1 = makeChapter(id: "p-20-1", number: 20, numberText: "20", title: "Штурм (Часть 1)", groupId: "g1", teamName: "Team A", pages: 20)
        let ch20Part2 = makeChapter(id: "p-20-2", number: 20, numberText: "20", title: "Штурм (Часть 2)", groupId: "g1", teamName: "Team A", pages: 22)
        // 2-page translator notice tagged as Chapter 21 vs actual 34-page Chapter 21 (even if notice comes first!)
        let ch21Notice = makeChapter(id: "n-21", number: 21, numberText: "21", title: nil, groupId: "g1", teamName: "Team A", pages: 2)
        let ch21RealA = makeChapter(id: "r-21a", number: 21, numberText: "21", title: "Настоящая глава", groupId: "g2", teamName: "Team B", pages: 34)
        let ch21RealB = makeChapter(id: "r-21b", number: 21, numberText: "21", title: "Реальная глава", groupId: "g3", teamName: "Team C", pages: 35)

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [beachTeamA, beachTeamB, winterExtra, prologue, pilot, ch15a, ch15b, ch20Part1, ch20Part2, ch21Notice, ch21RealA, ch21RealB],
            preferredLanguage: .russian
        )

        // Beach extra merged (1), winter extra (1), prologue (1), pilot (1), 15a (1), 15b (1), 20 pt1 (1), 20 pt2 (1), 21 notice (1), 21 real merged (1) = 10 groups
        XCTAssertEqual(groups.count, 10)

        let beachGroup = groups.first(where: { $0.translations.contains(where: { $0.id == "ex-1a" }) })
        XCTAssertEqual(beachGroup?.translations.count, 2)
        XCTAssertEqual(beachGroup?.chapterKind, .extra)

        let pilotGroup = groups.first(where: { $0.selectedChapter.id == "sp-0b" })
        XCTAssertEqual(pilotGroup?.chapterKind, .oneshot)

        let real21Group = groups.first(where: { $0.translations.contains(where: { $0.id == "r-21a" }) })
        XCTAssertEqual(real21Group?.translations.count, 2)
        XCTAssertFalse(real21Group?.translations.contains(where: { $0.id == "n-21" }) ?? true)
    }

    func testVolumeResetAnthologyDoesNotMergeDifferentVolumesWithSameChapterNumber() {
        let vol1Ch1A = makeChapter(id: "v1-1-a", numberText: "1", volumeText: "1", title: "История 1", groupId: "g1", teamName: "Team A")
        let vol1Ch1B = makeChapter(id: "v1-1-b", numberText: "1", volumeText: "1", title: "История 1", groupId: "g2", teamName: "Team B")
        let vol2Ch1A = makeChapter(id: "v2-1-a", numberText: "1", volumeText: "2", title: "История 2", groupId: "g1", teamName: "Team A")

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [vol2Ch1A, vol1Ch1A, vol1Ch1B],
            preferredLanguage: .russian
        )

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].volumeText, "1")
        XCTAssertEqual(groups[0].translations.count, 2)
        XCTAssertEqual(groups[1].volumeText, "2")
        XCTAssertEqual(groups[1].translations.count, 1)
    }

    // MARK: - 5. Missing Russian Translations Never Substitutes English

    func testMissingRussianTranslationsReturnsUnavailableWithoutEnglishSubstitution() async throws {
        let mockHTTP = MockMissingTranslationHTTPClient()
        mockHTTP.feedResponseData = """
        {
          "data": [
            {
              "id": "ch-en-only-1",
              "attributes": {
                "volume": "1",
                "chapter": "1",
                "title": "English Only Release",
                "translatedLanguage": "en",
                "externalUrl": null,
                "pages": 40
              },
              "relationships": []
            }
          ],
          "total": 1
        }
        """.data(using: .utf8)!

        let dexService = MangaDexReadingService(httpClient: mockHTTP)
        let coordinator = ReadingCoordinatorService(mangaDexReader: dexService)
        let manga = Manga(
            id: "test-missing-ru",
            source: .mangaDex,
            mangaDexId: "dex-missing-ru",
            title: "Непереведённая манга",
            availableTranslatedLanguages: ["en", "es"]
        )

        let result = try await coordinator.loadChapterFeed(
            for: manga,
            preferredLanguage: .russian,
            enabledProviders: [.mangaDex]
        )
        if case .unavailableInLanguage(let requested, _, let otherLanguages, _) = result.availability {
            XCTAssertEqual(requested, .russian)
            XCTAssertTrue(otherLanguages.contains("en"))
        } else {
            XCTFail("Expected .unavailableInLanguage for missing Russian chapters, got \(result.availability)")
        }
    }

    // MARK: - 6. Switching Translation Teams & Default Team Preference

    func testPrefersRussianByDefaultAndRespectsDefaultTeamAndPerChapterOverrides() {
        let ch15RuA = makeChapter(id: "ru-a", numberText: "15", languageCode: "ru", groupId: "grp-a", teamName: "Команда А", pages: 30)
        let ch15RuB = makeChapter(id: "ru-b", numberText: "15", languageCode: "ru", groupId: "grp-b", teamName: "Команда Б", pages: 36)
        let ch15En = makeChapter(id: "en-c", numberText: "15", languageCode: "en", groupId: "grp-en", teamName: "English Scans", pages: 42)

        // Default auto-selection prefers Russian over higher-page English
        let defaultGroups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15En, ch15RuA, ch15RuB],
            preferredLanguage: .russian
        )
        XCTAssertEqual(defaultGroups.first?.selectedChapter.id, "ru-b")

        // Setting manga-wide default team selects Team A automatically
        let teamAGroups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15En, ch15RuA, ch15RuB],
            preferredLanguage: .russian,
            preferredGroupKey: ch15RuA.normalizedTranslationGroupKey
        )
        XCTAssertEqual(teamAGroups.first?.selectedChapter.id, "ru-a")

        // Per-chapter override takes priority over default team
        let key = teamAGroups[0].canonicalKey
        let overriddenGroups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15En, ch15RuA, ch15RuB],
            preferredLanguage: .russian,
            preferredGroupKey: ch15RuA.normalizedTranslationGroupKey,
            perChapterSelection: [key: "ru-b"]
        )
        XCTAssertEqual(overriddenGroups.first?.selectedChapter.id, "ru-b")
    }

    // MARK: - 7. Reading Progress Restoration Across Team Switches & Backup Round-Trip

    @MainActor
    func testReadingProgressPreservedAcrossTeamSwitchAndBackupRoundTrip() throws {
        let ch15A = makeChapter(id: "ch-15-a", mangaId: "m-prog", numberText: "15", groupId: "g-a", teamName: "Team A", pages: 30)
        let ch15B = makeChapter(id: "ch-15-b", mangaId: "m-prog", numberText: "15", groupId: "g-b", teamName: "Team B", pages: 32)
        let ch15C = makeChapter(id: "ch-15-c", mangaId: "m-prog", numberText: "15", groupId: "g-c", teamName: "Team C", pages: 60)

        let groupWithA = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15A, ch15B, ch15C],
            preferredLanguage: .russian,
            preferredGroupKey: ch15A.normalizedTranslationGroupKey
        )[0]

        // User read up to page index 14 (page 15 of 30) in Team A
        let progressRecordA = ChapterProgressRecord(
            mangaId: "m-prog",
            chapterId: ch15A.id,
            canonicalGroupKey: groupWithA.canonicalKey,
            translationGroupId: ch15A.translationGroupId,
            chapterNumberText: "15",
            chapterNumberValue: 15,
            chapterTitle: nil,
            lastPageIndex: 14,
            totalPages: 30,
            isCompleted: false
        )

        // Switch selection to Team B (32 pages — close page count -> exact page index preserved)
        let groupWithB = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch15A, ch15B, ch15C],
            preferredLanguage: .russian,
            preferredGroupKey: ch15B.normalizedTranslationGroupKey
        )[0]
        let resolvedOnB = ChapterDeduplicationEngine.resolveProgress(for: groupWithB, records: [progressRecordA])
        XCTAssertFalse(resolvedOnB.isCompleted)
        XCTAssertTrue(resolvedOnB.hasPartialProgress)
        XCTAssertEqual(resolvedOnB.mappedStartPage(for: ch15B), 14)

        // Switch selection to Team C (60 pages — proportional ratio mapping preserves ~50% spot)
        let mappedOnC = resolvedOnB.mappedStartPage(for: ch15C)
        XCTAssertGreaterThanOrEqual(mappedOnC, 27)
        XCTAssertLessThanOrEqual(mappedOnC, 30)

        // Completed state on Team A stays completed on Team B
        progressRecordA.isCompleted = true
        let resolvedCompleted = ChapterDeduplicationEngine.resolveProgress(for: groupWithB, records: [progressRecordA])
        XCTAssertTrue(resolvedCompleted.isCompleted)

        // SwiftData + Backup round-trip preserves preferred translation team and per-chapter overrides
        let sourceContainer = PersistenceController.makeContainer(inMemory: true)
        let sourceCtx = sourceContainer.mainContext
        let saved = SavedManga(manga: Manga(id: "m-prog", source: .mangaDex, title: "Тестовая манга"))
        saved.preferredTranslationGroupKey = ch15B.normalizedTranslationGroupKey
        saved.preferredTranslationGroupName = "Team B"
        saved.chapterTranslationOverrides = [groupWithB.canonicalKey: ch15C.id]
        sourceCtx.insert(saved)
        sourceCtx.insert(progressRecordA)
        try sourceCtx.save()

        let payload = try BackupCoordinator.buildPayload(context: sourceCtx)
        let doc = try MangaFlowBackupDocument(payload: payload)

        let destContainer = PersistenceController.makeContainer(inMemory: true)
        let destCtx = destContainer.mainContext
        _ = try BackupCoordinator.restore(from: doc.data, into: destCtx)

        let restoredSaved = try XCTUnwrap(try destCtx.fetch(FetchDescriptor<SavedManga>()).first)
        XCTAssertEqual(restoredSaved.preferredTranslationGroupKey, ch15B.normalizedTranslationGroupKey)
        XCTAssertEqual(restoredSaved.preferredTranslationGroupName, "Team B")
        XCTAssertEqual(restoredSaved.chapterTranslationOverrides[groupWithB.canonicalKey], ch15C.id)

        let restoredProgress = try XCTUnwrap(try destCtx.fetch(FetchDescriptor<ChapterProgressRecord>()).first)
        XCTAssertEqual(restoredProgress.canonicalGroupKey, groupWithA.canonicalKey)
        XCTAssertEqual(restoredProgress.translationGroupId, "g-a")
        XCTAssertTrue(restoredProgress.isCompleted)
    }

    // MARK: - 8. Sorting, Filtering & Next Unread Chapter Discovery

    func testSortingFilteringAndNextUnreadDiscovery() {
        let ch1 = makeChapter(id: "s-1", numberText: "1", title: "Начало пути", groupId: "g1", teamName: "Северный Ветер")
        let ch2 = makeChapter(id: "s-2", numberText: "2", title: "Чёрный лес", groupId: "g2", teamName: "Алый Лотос")
        let ch3 = makeChapter(id: "s-3", numberText: "3", title: "Испытание", groupId: "g1", teamName: "Северный Ветер")

        let groups = ChapterDeduplicationEngine.buildChapterGroups(
            from: [ch3, ch1, ch2],
            preferredLanguage: .russian
        )

        let progressById: [String: ResolvedChapterProgress] = [
            groups[0].id: ResolvedChapterProgress(isCompleted: true, lastPageIndex: 31, totalPages: 32, updatedAt: Date(timeIntervalSince1970: 100), sourceChapterId: "s-1"),
            groups[1].id: ResolvedChapterProgress(isCompleted: false, lastPageIndex: 10, totalPages: 32, updatedAt: Date(timeIntervalSince1970: 200), sourceChapterId: "s-2"),
            groups[2].id: ResolvedChapterProgress(isCompleted: false, lastPageIndex: 0, totalPages: 32, updatedAt: nil, sourceChapterId: nil)
        ]
        let lookup: (ChapterGroup) -> ResolvedChapterProgress = { group in
            progressById[group.id] ?? ResolvedChapterProgress(isCompleted: false, lastPageIndex: 0, totalPages: 0, updatedAt: nil, sourceChapterId: nil)
        }

        // Oldest first
        let oldest = ChapterDeduplicationEngine.filterAndSort(groups: groups, searchQuery: "", sortOrder: .oldestFirst, progressLookup: lookup)
        XCTAssertEqual(oldest.map(\.displayNumberText), ["1", "2", "3"])

        // Newest first
        let newest = ChapterDeduplicationEngine.filterAndSort(groups: groups, searchQuery: "", sortOrder: .newestFirst, progressLookup: lookup)
        XCTAssertEqual(newest.map(\.displayNumberText), ["3", "2", "1"])

        // Unread first (in-progress Ch. 2 -> unread Ch. 3 -> completed Ch. 1)
        let unreadFirst = ChapterDeduplicationEngine.filterAndSort(groups: groups, searchQuery: "", sortOrder: .unreadFirst, progressLookup: lookup)
        XCTAssertEqual(unreadFirst.map(\.displayNumberText), ["2", "3", "1"])

        // Search by Cyrillic title with е/ё normalization
        let titleSearch = ChapterDeduplicationEngine.filterAndSort(groups: groups, searchQuery: "черный", sortOrder: .oldestFirst, progressLookup: lookup)
        XCTAssertEqual(titleSearch.map(\.displayNumberText), ["2"])

        // Search by translation team name
        let teamSearch = ChapterDeduplicationEngine.filterAndSort(groups: groups, searchQuery: "Северный", sortOrder: .oldestFirst, progressLookup: lookup)
        XCTAssertEqual(teamSearch.map(\.displayNumberText), ["1", "3"])

        // Next unread chapter chooses active in-progress chapter (Ch. 2)
        let nextActive = ChapterDeduplicationEngine.nextUnreadGroup(in: groups, progressLookup: lookup)
        XCTAssertEqual(nextActive?.displayNumberText, "2")

        // Once Ch. 2 is completed, next unread moves to Ch. 3
        let lookupAfterCh2: (ChapterGroup) -> ResolvedChapterProgress = { group in
            if group.displayNumberText == "2" {
                return ResolvedChapterProgress(isCompleted: true, lastPageIndex: 31, totalPages: 32, updatedAt: Date(), sourceChapterId: "s-2")
            }
            return lookup(group)
        }
        let nextAfterCh2 = ChapterDeduplicationEngine.nextUnreadGroup(in: groups, progressLookup: lookupAfterCh2)
        XCTAssertEqual(nextAfterCh2?.displayNumberText, "3")
    }

    // MARK: - 9. Complete Multi-Page Pagination & Large Catalog Integrity

    private final class PaginatedMockHTTPClient: HTTPClientProtocol {
        let allRecords: [(id: String, ch: String, vol: String?, teamId: String, teamName: String)]
        var requestedOffsets: [(offset: Int, limit: Int, order: String)] = []
        var failOnceAtOffset: Int? = nil
        var permanentFailAtOffset: Int? = nil
        private var failedOnceTriggered = false

        init(allRecords: [(id: String, ch: String, vol: String?, teamId: String, teamName: String)]) {
            self.allRecords = allRecords
        }

        func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
            let offset = endpoint.queryItems.first(where: { $0.name == "offset" })?.value.flatMap(Int.init) ?? 0
            let limit = endpoint.queryItems.first(where: { $0.name == "limit" })?.value.flatMap(Int.init) ?? 500
            let order = endpoint.queryItems.first(where: { $0.name == "order[chapter]" })?.value ?? "asc"
            requestedOffsets.append((offset, limit, order))

            if let perm = permanentFailAtOffset, offset == perm {
                throw NetworkError.httpError(statusCode: 503, message: "Service Unavailable")
            }
            if let once = failOnceAtOffset, offset == once, !failedOnceTriggered {
                failedOnceTriggered = true
                throw NetworkError.rateLimited(retryAfterSeconds: 1)
            }

            let ordered = order == "desc" ? Array(allRecords.reversed()) : allRecords
            let slice: ArraySlice<(id: String, ch: String, vol: String?, teamId: String, teamName: String)>
            if offset < ordered.count {
                let end = min(offset + limit, ordered.count)
                slice = ordered[offset..<end]
            } else {
                slice = []
            }

            let itemsJSON = slice.map { rec -> String in
                let volStr = rec.vol.map { "\"\($0)\"" } ?? "null"
                return """
                {
                  "id": "\(rec.id)",
                  "attributes": {
                    "volume": \(volStr),
                    "chapter": "\(rec.ch)",
                    "title": "Глава \(rec.ch)",
                    "translatedLanguage": "ru",
                    "externalUrl": null,
                    "publishAt": "2026-01-01T10:00:00+00:00",
                    "pages": 28
                  },
                  "relationships": [
                    {
                      "id": "\(rec.teamId)",
                      "type": "scanlation_group",
                      "attributes": { "name": "\(rec.teamName)" }
                    }
                  ]
                }
                """
            }.joined(separator: ",")

            let payload = """
            {
              "data": [\(itemsJSON)],
              "total": \(allRecords.count)
            }
            """.data(using: .utf8)!

            return try decoder.decode(T.self, from: payload)
        }

        func fetchData(from url: URL, useCache: Bool) async throws -> Data { Data() }
    }

    func testCompletePaginationRetrievesAllPagesAcrossAllGroupsWithoutStoppingAtFirstPage() async throws {
        // Simulate a large catalog of 12 releases across 3 Russian teams, fetched 3 items per page (4 full pages)
        var records: [(id: String, ch: String, vol: String?, teamId: String, teamName: String)] = []
        for idx in 1...10 {
            records.append(("r-\(idx)-a", "\(idx)", "1", "grp-a", "Команда А"))
        }
        // Add duplicate translations from 2 other groups for chapters 1 and 10
        records.append(("r-1-b", "01", "1", "grp-b", "Команда Б"))
        records.append(("r-10-c", "10.0", "1", "grp-c", "Команда В"))

        let mockHTTP = PaginatedMockHTTPClient(allRecords: records)
        mockHTTP.failOnceAtOffset = 3 // Simulate transient HTTP 429 on page 2 -> must retry and recover!

        let service = MangaDexReadingService(
            httpClient: mockHTTP,
            pageSize: 3,
            maxOffsetWindow: 50,
            interPageDelayNanoseconds: 0
        )

        let result = try await service.fetchAllChaptersWithMetadata(
            mangaId: "large-manga",
            mangaDexId: "dex-large",
            language: .russian,
            bypassCache: true
        )

        XCTAssertEqual(result.providerReportedTotal, 12)
        XCTAssertEqual(result.chapters.count, 12)
        XCTAssertEqual(result.pagesFetched, 4)
        XCTAssertEqual(result.failedPageCount, 0)
        XCTAssertFalse(result.isTruncatedByProviderLimit)

        // Deduplication must yield all 10 unique chapters, grouping teams on Ch 1 and Ch 10
        let groups = ChapterDeduplicationEngine.buildChapterGroups(from: result.chapters, preferredLanguage: .russian)
        XCTAssertEqual(groups.count, 10)
        XCTAssertEqual(groups.first?.translations.count, 2)
        XCTAssertEqual(groups.last?.displayNumberText, "10")
        XCTAssertEqual(groups.last?.translations.count, 2)
    }

    func testUltraLargeCatalogBeyondOffsetWindowRetrievesDescendingTailWithoutDuplicates() async throws {
        // 15 chapters with maxOffsetWindow = 9, pageSize = 3 -> ascending fetches 9 (Ch 1..9), descending tail fetches remaining 6 (Ch 10..15)
        let records = (1...15).map { idx in
            (id: "ultra-\(idx)", ch: "\(idx)", vol: "1" as String?, teamId: "grp-1", teamName: "Альянс")
        }
        let mockHTTP = PaginatedMockHTTPClient(allRecords: records)
        let service = MangaDexReadingService(
            httpClient: mockHTTP,
            pageSize: 3,
            maxOffsetWindow: 9,
            interPageDelayNanoseconds: 0
        )

        let result = try await service.fetchAllChaptersWithMetadata(
            mangaId: "ultra-manhua",
            mangaDexId: "dex-ultra",
            language: .russian
        )

        XCTAssertEqual(result.providerReportedTotal, 15)
        XCTAssertEqual(result.chapters.count, 15)
        XCTAssertEqual(result.chapters.first?.numberText, "1")
        XCTAssertEqual(result.chapters.last?.numberText, "15")
        XCTAssertFalse(result.isTruncatedByProviderLimit)
    }

    func testPermanentPageFailureIsReportedHonestlyInsteadOfSilentlySwallowed() async throws {
        let records = (1...9).map { idx in
            (id: "fail-\(idx)", ch: "\(idx)", vol: "1" as String?, teamId: "grp-1", teamName: "Команда")
        }
        let mockHTTP = PaginatedMockHTTPClient(allRecords: records)
        mockHTTP.permanentFailAtOffset = 3

        let service = MangaDexReadingService(
            httpClient: mockHTTP,
            pageSize: 3,
            maxOffsetWindow: 50,
            interPageDelayNanoseconds: 0
        )

        let result = try await service.fetchAllChaptersWithMetadata(
            mangaId: "partial-fail",
            mangaDexId: "dex-partial",
            language: .russian
        )

        XCTAssertEqual(result.providerReportedTotal, 9)
        XCTAssertEqual(result.chapters.count, 6) // Pages 1 and 3 succeeded; page 2 permanently failed
        XCTAssertEqual(result.failedPageCount, 1)
    }

    func testAlternativePrefixesNormalizeAndPartialCatalogNeverClaimsFullTranslation() {
        let ch1 = makeChapter(id: "alt-1a", number: nil, numberText: "Ch. 01", groupId: "g1", teamName: "Team A", pages: 30)
        let ch1Ru = makeChapter(id: "alt-1b", number: nil, numberText: "Глава 1", groupId: "g2", teamName: "Team B", pages: 32)
        let ch1_5 = makeChapter(id: "alt-15", number: nil, numberText: "Гл. 1,5", groupId: "g1", teamName: "Team A", pages: 12)
        let ch3 = makeChapter(id: "alt-3", number: nil, numberText: "#3", groupId: "g1", teamName: "Team A", pages: 28)

        let groups = ChapterDeduplicationEngine.buildChapterGroups(from: [ch3, ch1_5, ch1, ch1Ru], preferredLanguage: .russian)
        XCTAssertEqual(groups.map(\.displayNumberText), ["1", "1.5", "3"])
        XCTAssertEqual(groups[0].translations.count, 2)

        // Finished manga with 3 known chapters: Ch 2 is missing! Even though total groups == 3 (because of 1.5 extra),
        // MangaFlow must NOT claim full translation and must report 1 missing regular chapter!
        let finishedWithGap = Manga(
            id: "manga-1",
            source: .mangaDex,
            title: "Тест неполного каталога",
            status: .finished,
            totalChapters: 3
        )
        let coordinator = ReadingCoordinatorService()
        let summary = coordinator.buildFeedSummary(
            for: finishedWithGap,
            language: .russian,
            availability: .available(chapters: [ch1, ch1Ru, ch1_5, ch3], matchedMangaDexTitle: "Тест")
        )

        XCTAssertTrue(summary.isPartialCatalog)
        XCTAssertEqual(summary.missingRegularChapterCount, 1)
        XCTAssertEqual(summary.decimalAndSpecialCount, 1)
        XCTAssertEqual(summary.latestChapterNumberText, "3")
        XCTAssertEqual(summary.latestChapterSource, .mangaDex)
        if case .fullTranslation = summary.translationStatus {
            XCTFail("Must never claim .fullTranslation when regular chapter 2 is missing!")
        }
    }
}
