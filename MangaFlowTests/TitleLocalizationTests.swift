import XCTest
@testable import MangaFlow

final class TitleLocalizationTests: XCTestCase {

    // MARK: - 1. Strict Priority: 1. Russian -> 2. English -> 3. Original (Japanese Manga)

    func testJapaneseMangaResolvesRussianThenEnglishThenOriginalNeverRandomLanguage() throws {
        // Case A: MangaDex provides ja-ro primary, Russian alt, English alt, plus Arabic/Thai/Ukrainian noise
        let withRuJson = """
        {
          "data": {
            "id": "jp-aot",
            "attributes": {
              "title": { "ja-ro": "Shingeki no Kyojin" },
              "altTitles": [
                { "ar": "هجوم العمالقة" },
                { "th": "ผ่าพิภพไททัน" },
                { "uk": "Атака титанів" },
                { "en": "Attack on Titan" },
                { "ru": "Атака титанов" },
                { "ja": "進撃の巨人" }
              ],
              "description": {
                "ar": "وصف بالعربية",
                "en": "Humanity fights giant Titans behind massive walls.",
                "ru": "Человечество сражается с титанами за гигантскими стенами."
              },
              "originalLanguage": "ja",
              "availableTranslatedLanguages": ["ru", "en"],
              "status": "completed",
              "year": 2009,
              "tags": [],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let aotWithRu = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: withRuJson).data.toDomainManga()
        XCTAssertEqual(aotWithRu.title, "Атака титанов")
        XCTAssertEqual(aotWithRu.displayTitleLanguage, .russian)
        XCTAssertEqual(aotWithRu.englishTitle, "Attack on Titan")
        XCTAssertEqual(aotWithRu.romajiTitle, "Shingeki no Kyojin")
        XCTAssertEqual(aotWithRu.nativeTitle, "進撃の巨人")
        XCTAssertEqual(aotWithRu.secondaryDisplayTitle, "Attack on Titan")
        XCTAssertTrue(aotWithRu.hasRussianSynopsis)
        XCTAssertEqual(aotWithRu.englishSynopsis, "Humanity fights giant Titans behind massive walls.")
        // Unrelated foreign scripts (Arabic, Thai, Ukrainian) must NEVER leak into displayed subtitleTitles
        XCTAssertFalse(aotWithRu.subtitleTitles.contains(where: { $0.contains("هجوم") || $0.contains("ผ่าพิภพ") || $0.contains("титанів") }))
        // Original Japanese native title stays searchable
        XCTAssertTrue(aotWithRu.allSearchableTitles.contains("進撃の巨人"))

        // Case B: No Russian title, ONLY Ukrainian + Arabic + ja-ro + English alt -> MUST pick English (NEVER Ukrainian or ja-ro!)
        let noRuJson = """
        {
          "data": {
            "id": "jp-aot-noru",
            "attributes": {
              "title": { "ja-ro": "Shingeki no Kyojin" },
              "altTitles": [
                { "uk": "Атака титанів" },
                { "bg": "Атака на титаните" },
                { "fr": "L'Attaque des Titans" },
                { "en": "Attack on Titan" },
                { "ja": "進撃の巨人" }
              ],
              "description": {
                "fr": "Description française",
                "en": "Humanity fights giant Titans behind massive walls."
              },
              "originalLanguage": "ja",
              "availableTranslatedLanguages": ["en"],
              "status": "completed",
              "year": 2009,
              "tags": [],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let aotNoRu = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: noRuJson).data.toDomainManga()
        XCTAssertEqual(aotNoRu.title, "Attack on Titan")
        XCTAssertEqual(aotNoRu.displayTitleLanguage, .english)
        XCTAssertNil(aotNoRu.russianTitle)
        XCTAssertEqual(aotNoRu.englishTitle, "Attack on Titan")
        XCTAssertEqual(aotNoRu.secondaryDisplayTitle, "Shingeki no Kyojin")
        XCTAssertFalse(aotNoRu.hasRussianSynopsis)
        XCTAssertEqual(aotNoRu.englishSynopsis, "Humanity fights giant Titans behind massive walls.")

        // Case C: Neither Russian nor English exists -> Original fallback with explicit .original flag
        let origOnlyJson = """
        {
          "data": {
            "id": "jp-orig-only",
            "attributes": {
              "title": { "ja-ro": "Yotsuba to!" },
              "altTitles": [
                { "ja": "よつばと!" },
                { "fr": "Yotsuba&!" }
              ],
              "description": { "ja": "よつばの日常物語" },
              "originalLanguage": "ja",
              "availableTranslatedLanguages": [],
              "status": "ongoing",
              "year": 2003,
              "tags": [],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let origOnly = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: origOnlyJson).data.toDomainManga()
        XCTAssertEqual(origOnly.title, "Yotsuba to!")
        XCTAssertEqual(origOnly.displayTitleLanguage, .original)
        XCTAssertTrue(origOnly.isOriginalOnlyTitle)
        XCTAssertNil(origOnly.russianTitle)
        XCTAssertNil(origOnly.englishTitle)
    }

    // MARK: - 2. Korean Manhwa: Never Confuse Korean Romanization (ko-ro) or Hangul for English

    func testKoreanManhwaPicksEnglishFromAltTitlesOverKoRoAndAvoidsShortAcronyms() throws {
        let orvNoRuJson = """
        {
          "data": {
            "id": "kr-orv",
            "attributes": {
              "title": { "ko-ro": "Jeonjijeok Dokja Sijeom" },
              "altTitles": [
                { "en": "ORV" },
                { "en": "Omniscient Reader's Viewpoint" },
                { "ko": "전지적 독자 시점" },
                { "th": "อ่านชะตาวันสิ้นโลก" }
              ],
              "description": {
                "de": "Deutsche Beschreibung",
                "en": "Kim Dokja is the sole reader of a web novel that becomes reality."
              },
              "originalLanguage": "ko",
              "availableTranslatedLanguages": ["en"],
              "status": "ongoing",
              "year": 2020,
              "tags": [],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let orv = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: orvNoRuJson).data.toDomainManga()
        XCTAssertEqual(orv.category, .manhwa)
        XCTAssertEqual(orv.title, "Omniscient Reader's Viewpoint")
        XCTAssertEqual(orv.displayTitleLanguage, .english)
        XCTAssertEqual(orv.romajiTitle, "Jeonjijeok Dokja Sijeom")
        XCTAssertEqual(orv.nativeTitle, "전지적 독자 시점")
        XCTAssertTrue(orv.allSearchableTitles.contains("전지적 독자 시점"))
        XCTAssertEqual(orv.englishSynopsis, "Kim Dokja is the sole reader of a web novel that becomes reality.")
    }

    // MARK: - 3. Chinese Manhua: Never Mistake Pinyin (zh-ro) or Hanzi for English

    func testChineseManhuaRejectsPinyinAsEnglishAndPicksVerifiedEnglishOrRussian() throws {
        let martialPeakJson = """
        {
          "data": {
            "id": "cn-mp",
            "attributes": {
              "title": { "zh-ro": "Wǔ Liàn Diānfēng" },
              "altTitles": [
                { "en": "Martial Peak" },
                { "zh": "武炼巅峰" },
                { "vi": "Võ Luyện Đỉnh Phong" }
              ],
              "description": {
                "vi": "Mô tả tiếng Việt",
                "en": "The journey to the martial peak is a lonely, solitary and long one."
              },
              "originalLanguage": "zh",
              "availableTranslatedLanguages": ["ru", "en"],
              "status": "ongoing",
              "year": 2018,
              "tags": [],
              "links": {}
            },
            "relationships": []
          }
        }
        """.data(using: .utf8)!

        let mp = try JSONDecoder().decode(MangaDexSingleMangaEnvelope.self, from: martialPeakJson).data.toDomainManga()
        XCTAssertEqual(mp.category, .manhua)
        XCTAssertEqual(mp.title, "Martial Peak")
        XCTAssertEqual(mp.displayTitleLanguage, .english)
        XCTAssertEqual(mp.romajiTitle, "Wǔ Liàn Diānfēng")
        XCTAssertEqual(mp.nativeTitle, "武炼巅峰")
        XCTAssertFalse(TitleLocalizationEngine.isVerifiedEnglishTitle("Wǔ Liàn Diānfēng"))
        XCTAssertTrue(mp.allSearchableTitles.contains("武炼巅峰"))
    }

    // MARK: - 4. All 4 Providers (Shikimori, AniList, Jikan) & Cross-Provider Merge Upgrade

    func testShikimoriAniListJikanAndMultiSourceMergeEnforcePriorityAndLocalizeCreators() throws {
        // Shikimori with NO Russian title but WITH English title must show English (NOT Romaji `name`)
        let shikiJson = """
        {
          "data": {
            "mangas": [
              {
                "id": "55555",
                "name": "Na Honjaman Level-Up",
                "russian": null,
                "licenseNameRu": null,
                "english": "Solo Leveling",
                "japanese": "나 혼자만 레벨업",
                "synonyms": [],
                "kind": "manhwa",
                "score": 8.7,
                "status": "released",
                "chapters": 200,
                "volumes": 14,
                "licensors": [],
                "description": null,
                "url": "/mangas/55555",
                "airedOn": { "year": 2018 },
                "poster": null,
                "genres": [{ "name": "Action", "russian": "Экшен", "kind": "genre" }],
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

        let shikiManga = try XCTUnwrap(JSONDecoder().decode(ShikimoriGraphQLEnvelope.self, from: shikiJson).data?.mangas?.first?.toDomainManga())
        XCTAssertEqual(shikiManga.title, "Solo Leveling")
        XCTAssertEqual(shikiManga.displayTitleLanguage, .english)
        XCTAssertEqual(shikiManga.englishTitle, "Solo Leveling")
        XCTAssertEqual(shikiManga.romajiTitle, "Na Honjaman Level-Up")

        // AniList with English + Romaji + Native
        let aniJson = """
        {
          "data": {
            "Media": {
              "id": 105398,
              "title": {
                "romaji": "Na Honjaman Level-Up",
                "english": "Solo Leveling",
                "native": "나 혼자만 레벨업"
              },
              "synonyms": ["Поднятие уровня в одиночку", "І рівень українською"],
              "description": "Ten years ago, the Gate appeared.",
              "status": "FINISHED",
              "countryOfOrigin": "KR",
              "chapters": 200,
              "volumes": 14,
              "averageScore": 87,
              "popularity": 250000,
              "genres": ["Action", "Adventure", "Fantasy"]
            }
          }
        }
        """.data(using: .utf8)!

        let aniManga = try XCTUnwrap(JSONDecoder().decode(AniListSingleEnvelope.self, from: aniJson).data?.Media?.toDomainManga())
        XCTAssertEqual(aniManga.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(aniManga.displayTitleLanguage, .russian)
        XCTAssertEqual(aniManga.englishTitle, "Solo Leveling")
        XCTAssertEqual(aniManga.genres, ["Экшен", "Приключения", "Фэнтези"])

        // Merging a MangaDex original-only entry with Shikimori upgrades title AND localizes authors to Russian!
        let rawDexOrigOnly = Manga(
            id: "mangadex-raw-sl",
            source: .mangaDex,
            mangaDexId: "dex-sl",
            title: "Na Honjaman Level-Up",
            romajiTitle: "Na Honjaman Level-Up",
            nativeTitle: "나 혼자만 레벨업",
            authors: ["Chugong"],
            category: .manhwa
        )
        XCTAssertEqual(rawDexOrigOnly.displayTitleLanguage, .original)

        let composite = CompositeMangaService()
        let mergedWithShiki = composite.mergeTwoManga(primary: rawDexOrigOnly, incoming: shikiManga)
        XCTAssertEqual(mergedWithShiki.title, "Solo Leveling")
        XCTAssertEqual(mergedWithShiki.displayTitleLanguage, .english)
        XCTAssertEqual(mergedWithShiki.authors, ["Чхугон"])

        let mergedWithRu = composite.mergeTwoManga(primary: mergedWithShiki, incoming: aniManga)
        XCTAssertEqual(mergedWithRu.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(mergedWithRu.displayTitleLanguage, .russian)
    }

    // MARK: - 5. Transliteration Deduplication & Chapter Title Priority

    func testTransliterationDeduplicationRemovesDuplicateSpellingsAndChapterTitlesFollowPriority() {
        let deduped = TitleLocalizationEngine.deduplicateDisplayTitles(
            primaryTitle: "Токийский гуль",
            russianTitles: ["Токийский гуль", "Токийский Гуль"],
            englishTitles: ["Tokyo Ghoul", "Toukyou Ghoul"],
            originalTitles: ["Toukyou Ghoul", "東京喰種"]
        )

        // Keeps 1 English ("Tokyo Ghoul") + 1 Native ("東京喰種"), drops duplicate "Toukyou Ghoul" & duplicate RU casing
        XCTAssertEqual(deduped, ["Tokyo Ghoul", "東京喰種"])

        // Chapter title priority: 1. Russian -> 2. English -> 3. Original
        let resolvedRu = TitleLocalizationEngine.resolveChapterTitle(
            selected: nil,
            siblings: ["第1話 始まり", "The Beginning", "Начало пути"]
        )
        XCTAssertEqual(resolvedRu, "Начало пути")

        let resolvedEn = TitleLocalizationEngine.resolveChapterTitle(
            selected: "第1話 始まり",
            siblings: ["The Beginning"]
        )
        XCTAssertEqual(resolvedEn, "The Beginning")

        let resolvedOrig = TitleLocalizationEngine.resolveChapterTitle(
            selected: "第1話 始まり",
            siblings: []
        )
        XCTAssertEqual(resolvedOrig, "第1話 始まり")
    }
}
