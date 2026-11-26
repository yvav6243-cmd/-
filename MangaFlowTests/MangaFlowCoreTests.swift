import XCTest
import SwiftData
@testable import MangaFlow

private final class MockRussianHTTPClient: HTTPClientProtocol {
    var mockFeedData: Data = Data("{\"data\":[],\"total\":0}".utf8)

    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T {
        return try decoder.decode(T.self, from: mockFeedData)
    }

    func fetchData(from url: URL, useCache: Bool) async throws -> Data {
        return Data()
    }
}

final class MangaFlowCoreTests: XCTestCase {

    func testHTMLSanitizerCleansShikimoriBBCodeAndCyrillicEntities() {
        let raw = "<p>Главный герой [character=101]Сон Джину[/character] входит в подземелье.<br>[spoiler]Секретный финал[/spoiler] &laquo;Ранг S&raquo; &mdash; начало.</p>"
        let cleaned = HTMLSanitizer.clean(raw)
        XCTAssertFalse(cleaned.contains("[character"))
        XCTAssertFalse(cleaned.contains("Секретный финал"))
        XCTAssertTrue(cleaned.contains("Сон Джину"))
        XCTAssertTrue(cleaned.contains("«Ранг S» — начало."))
    }

    func testCyrillicYoNormalizationMatchesSearchQueries() {
        let withYo = RussianCatalogLocalization.normalizeForMatching("Чёрный клевер: Моё перерождение")
        let withoutYo = RussianCatalogLocalization.normalizeForMatching("Черный клевер: Мое перерождение")
        XCTAssertEqual(withYo, withoutYo)
    }

    func testShikimoriGraphQLDecodingPrioritizesRussianMetadata() throws {
        let json = """
        {
          "data": {
            "mangas": [
              {
                "id": "121496",
                "name": "Solo Leveling",
                "russian": "Поднятие уровня в одиночку",
                "licenseNameRu": "Поднятие уровня в одиночку",
                "english": "Solo Leveling",
                "japanese": "나 혼자만 레벨업",
                "synonyms": ["Соло Левелинг"],
                "kind": "manhwa",
                "score": 8.68,
                "status": "released",
                "chapters": 200,
                "volumes": 14,
                "licensors": ["АСТ"],
                "description": "Десять лет назад открылись [b]Врата[/b] в иной мир.",
                "url": "/mangas/121496-solo-leveling",
                "airedOn": { "year": 2018 },
                "poster": { "originalUrl": "https://shikimori.one/poster.jpg", "mainUrl": null },
                "genres": [
                  { "name": "Action", "russian": "Экшен", "kind": "genre" },
                  { "name": "Fantasy", "russian": "Фэнтези", "kind": "genre" }
                ],
                "personRoles": [
                  {
                    "rolesEn": ["Story"],
                    "rolesRu": ["Сюжет"],
                    "person": { "name": "Chugong", "russian": "Чхугон" }
                  }
                ]
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let envelope = try JSONDecoder().decode(ShikimoriGraphQLEnvelope.self, from: json)
        let manga = try XCTUnwrap(envelope.data?.mangas?.first?.toDomainManga())

        XCTAssertEqual(manga.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(manga.russianTitle, "Поднятие уровня в одиночку")
        XCTAssertEqual(manga.originalTitle, "Solo Leveling")
        XCTAssertTrue(manga.hasRussianTitle)
        XCTAssertTrue(manga.hasRussianSynopsis)
        XCTAssertEqual(manga.category, .manhwa)
        XCTAssertEqual(manga.genres, ["Экшен", "Фэнтези"])
        XCTAssertEqual(manga.authors, ["Чхугон"])
        XCTAssertEqual(manga.russianLicensors, ["АСТ"])
    }

    func testMangaDexExtractsRussianAltTitleAndNeverPassesEnglishDescriptionAsRussian() throws {
        let mangaJson = """
        {
          "data": {
            "id": "32d76d19-8a05-4db0-9fc2-e0b0648fe9d0",
            "attributes": {
              "title": { "en": "Omniscient Reader's Viewpoint" },
              "altTitles": [
                [],
                { "ru": "Всеведущий читатель" },
                { "ko-ro": "Jeonjijeok Dokja Sijeom" }
              ],
              "description": {
                "en": "Only I know the end of this world."
              },
              "originalLanguage": "ko",
              "availableTranslatedLanguages": ["ru", "en"],
              "status": "ongoing",
              "year": 2020,
              "tags": []
            },
            "relationships": [
              {
                "id": "cov-1",
                "type": "cover_art",
                "attributes": { "fileName": "cover123.jpg" }
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: mangaJson)
        let manga = decoded.data.toDomainManga()

        XCTAssertEqual(manga.title, "Всеведущий читатель")
        XCTAssertEqual(manga.russianTitle, "Всеведущий читатель")
        XCTAssertEqual(manga.originalTitle, "Omniscient Reader's Viewpoint")
        XCTAssertTrue(manga.hasVerifiedRussianChapters)
        // English description must NOT be presented as a Russian synopsis
        XCTAssertFalse(manga.hasRussianSynopsis)
        XCTAssertTrue(manga.synopsis.isEmpty)
        XCTAssertEqual(manga.fallbackOriginalSynopsis, "Only I know the end of this world.")
    }

    func testRussianChapterServiceNeverSubstitutesEnglishAndPreservesOrderAndTeamNames() async throws {
        let mockHTTP = MockRussianHTTPClient()
        mockHTTP.mockFeedData = """
        {
          "data": [
            {
              "id": "ch-ru-10",
              "attributes": {
                "volume": "2",
                "chapter": "10",
                "title": "Пробуждение",
                "translatedLanguage": "ru",
                "externalUrl": null,
                "pages": 38
              },
              "relationships": [
                {
                  "id": "g1",
                  "type": "scanlation_group",
                  "attributes": { "name": "Команда Север" }
                }
              ]
            },
            {
              "id": "ch-en-2",
              "attributes": {
                "volume": "1",
                "chapter": "2",
                "title": "English Chapter Leak",
                "translatedLanguage": "en",
                "externalUrl": null,
                "pages": 35
              },
              "relationships": []
            },
            {
              "id": "ch-ru-2",
              "attributes": {
                "volume": "1",
                "chapter": "2",
                "title": "Второе испытание",
                "translatedLanguage": "ru",
                "externalUrl": null,
                "pages": 41
              },
              "relationships": [
                {
                  "id": "g2",
                  "type": "scanlation_group",
                  "attributes": { "name": "Альянс Переводов" }
                }
              ]
            }
          ],
          "total": 3
        }
        """.data(using: .utf8)!

        let service = MangaDexReadingService(httpClient: mockHTTP)
        let chapters = try await service.fetchChapters(
            mangaId: "m1",
            mangaDexId: "dex-1",
            language: .russian
        )

        // English chapter must be strictly excluded; numeric ordering must place Ch. 2 before Ch. 10
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].numberText, "2")
        XCTAssertEqual(chapters[0].scanlationGroup, "Альянс Переводов")
        XCTAssertEqual(chapters[1].numberText, "10")
        XCTAssertEqual(chapters[1].scanlationGroup, "Команда Север")
        XCTAssertTrue(chapters.allSatisfy { $0.languageCode == "ru" })
    }

    @MainActor
    func testSwiftDataPersistenceAndBackupRoundTripPreservesRussianFields() throws {
        let sourceContainer = PersistenceController.makeContainer(inMemory: true)
        let sourceContext = sourceContainer.mainContext

        let sampleManga = Manga(
            id: "shikimori-1",
            source: .shikimori,
            shikimoriId: 1,
            title: "Монстр",
            russianTitle: "Монстр",
            originalTitle: "Monster",
            romajiTitle: "Monster",
            synopsis: "Захватывающий психологический триллер о докторе Тэмме.",
            hasRussianSynopsis: true,
            availableTranslatedLanguages: ["ru"],
            russianLicensors: ["XL Media"],
            authors: ["Наоки Урасава"],
            artists: ["Наоки Урасава"],
            genres: ["Детектив", "Психология", "Триллер"],
            releaseYear: 1994,
            status: .finished,
            category: .manga,
            averageRating: 9.1,
            totalChapters: 162,
            totalVolumes: 18,
            updatedAt: Date()
        )

        let saved = SavedManga(manga: sampleManga, readingStatus: .reading, isFavorite: true)
        saved.chaptersRead = 45
        saved.personalRating = 9.5
        sourceContext.insert(saved)

        let collection = MangaCollection(name: "Шедевры триллера", subtitle: "Золотой фонд")
        collection.items.append(saved)
        sourceContext.insert(collection)
        try sourceContext.save()

        let payload = try BackupCoordinator.buildPayload(context: sourceContext)
        let document = try MangaFlowBackupDocument(payload: payload)

        let destContainer = PersistenceController.makeContainer(inMemory: true)
        let destContext = destContainer.mainContext
        let summary = try BackupCoordinator.restore(from: document.data, into: destContext)

        XCTAssertEqual(summary.mangaCount, 1)
        let restored = try XCTUnwrap(try destContext.fetch(FetchDescriptor<SavedManga>()).first)
        XCTAssertEqual(restored.title, "Монстр")
        XCTAssertEqual(restored.russianTitle, "Монстр")
        XCTAssertEqual(restored.originalTitle, "Monster")
        XCTAssertEqual(restored.russianLicensors, ["XL Media"])
        XCTAssertEqual(restored.chaptersRead, 45)
        XCTAssertEqual(restored.collections.first?.name, "Шедевры триллера")
    }
}
