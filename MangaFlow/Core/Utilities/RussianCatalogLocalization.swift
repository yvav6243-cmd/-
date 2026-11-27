import Foundation

enum ContentLanguage: String, CaseIterable, Codable, Identifiable, Hashable {
    case russian = "ru"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case chinese = "zh"
    case ukrainian = "uk"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .russian: return "Русский"
        case .english: return "Английский (EN)"
        case .japanese: return "Японский (JA)"
        case .korean: return "Корейский (KO)"
        case .chinese: return "Китайский (ZH)"
        case .ukrainian: return "Украинский (UK)"
        }
    }

    var shortBadge: String {
        rawValue.uppercased()
    }

    static func from(code: String) -> ContentLanguage {
        ContentLanguage(rawValue: code.lowercased()) ?? .russian
    }
}

enum DisplayTitleLanguage: String, Codable, Hashable {
    case russian = "ru"
    case english = "en"
    case original = "original"

    var shortBadgeText: String? {
        switch self {
        case .russian: return nil
        case .english: return "EN"
        case .original: return "Ориг."
        }
    }

    var detailBadgeText: String? {
        switch self {
        case .russian: return nil
        case .english: return "Название на EN"
        case .original: return "Оригинал • нет перевода RU/EN"
        }
    }
}

enum TitleLocalizationEngine {

    struct ResolvedTitleSet: Equatable {
        let displayTitle: String
        let displayLanguage: DisplayTitleLanguage
        let russianTitle: String?
        let englishTitle: String?
        let originalTitle: String?
        let romajiTitle: String?
        let nativeTitle: String?
    }

    // Characters unique to non-Russian Cyrillic languages (Ukrainian, Belarusian, Kazakh, Serbian, Macedonian)
    private static let nonRussianCyrillicScalars: Set<UnicodeScalar> = Set(
        "іїєґІЇЄҐўЎәғқңөұүһӘҒҚҢӨҰҮҺћђљњџјЋЂЉЊЏЈ".unicodeScalars
    )

    // Pinyin tone diacritics commonly present in Chinese romanization (e.g. "Wǔ Liàn Diānfēng", "Bǎiliàn Chéngshén")
    private static let pinyinToneScalars: Set<UnicodeScalar> = Set(
        "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙǕǗǙǛ".unicodeScalars
    )

    // Strong Japanese/Korean/Chinese romanization grammatical markers (whole-word tokens)
    private static let romanizationMarkerWords: Set<String> = [
        // Japanese particles & common romaji title words
        "no", "wa", "ga", "wo", "ni", "kara", "made", "datta", "dake", "shite", "naru", "naritai",
        "sekai", "isekai", "monogatari", "bouken", "shingeki", "kyojin", "kimetsu", "yaiba",
        "kokurasetai", "kaisen", "jujutsu", "tensei", "maou", "yuusha", "mahou", "shoujo",
        "shounen", "gakuen", "sensei", "senpai", "kouhai", "kawaii", "kimi", "boku", "ore",
        "watashi", "tachi", "koto", "mono", "hito", "toki", "yume", "tsuki", "hoshi", "sora",
        "kuro", "shiro", "akai", "aoi", "toukyou", "kyouto",
        // Korean romanization markers
        "honjaman", "jeonjijeok", "sijeom", "dokja", "haekkol", "donjoneul", "jikiji", "motaettta",
        "agyeogui", "jugeumppun", "angnyeo", "josimhaseyo", "reul", "eul", "neun", "eun", "eseo",
        "sarang", "wangja", "gongju", "hyeong", "oppa", "namja", "yeoja", "saranamgi",
        // Chinese pinyin markers
        "lian", "dianfeng", "chengshen", "bailian", "wulian", "douluo", "dalu", "tian", "shen",
        "xian", "mo", "dao", "jian", "zun", "di", "wang", "zhi", "shi", "jie", "chuan"
    ]

    /// True if text contains Cyrillic characters and is valid Russian (not Ukrainian/Belarusian/Kazakh/Serbian and no CJK/Arabic).
    static func isVerifiedRussianText(_ text: String?) -> Bool {
        guard let trimmed = cleaned(text) else { return false }
        var cyrillicCount = 0
        for scalar in trimmed.unicodeScalars {
            if nonRussianCyrillicScalars.contains(scalar) {
                return false
            }
            if isEastAsianOrOtherNonRussianScript(scalar) {
                return false
            }
            if (0x0400...0x04FF).contains(scalar.value) {
                cyrillicCount += 1
            }
        }
        return cyrillicCount >= 1
    }

    /// True if text contains Japanese Kana, CJK Ideographs, Korean Hangul, Arabic, Thai, Hebrew, Devanagari, etc.
    static func containsEastAsianOrNonLatinForeignScript(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.unicodeScalars.contains(where: isEastAsianOrOtherNonRussianScript)
    }

    /// True if text contains Japanese Kana, Chinese Hanzi/Kanji, or Korean Hangul specifically.
    static func containsCJKOrHangul(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) // Hiragana + Katakana
                || (0x3400...0x4DBF).contains(v) // CJK Ext A
                || (0x4E00...0x9FFF).contains(v) // CJK Unified
                || (0xAC00...0xD7AF).contains(v) // Hangul Syllables
                || (0x1100...0x11FF).contains(v) // Hangul Jamo
                || (0x3130...0x318F).contains(v) { // Hangul Compatibility
                return true
            }
        }
        return false
    }

    static func containsPinyinToneMarks(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.unicodeScalars.contains(where: { pinyinToneScalars.contains($0) })
    }

    /// Detects whether a Latin-script string is actually a Japanese/Korean/Chinese romanization
    /// (e.g., "Na Honjaman Level-Up", "Jeonjijeok Dokja Sijeom", "Wǔ Liàn Diānfēng", "Shingeki no Kyojin")
    /// rather than an English translation.
    static func isLikelyRomanizedOriginal(_ text: String?, romajiReference: String? = nil) -> Bool {
        guard let trimmed = cleaned(text) else { return false }
        if containsPinyinToneMarks(trimmed) { return true }
        if containsEastAsianOrNonLatinForeignScript(trimmed) { return true }

        let words = trimmed
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        let markerHits = words.filter { romanizationMarkerWords.contains($0) }.count

        // Strong multi-word romanization signal (e.g. "Shingeki no Kyojin", "Kaguya-sama wa Kokurasetai", "Na Honjaman Level-Up")
        if markerHits >= 2 {
            return true
        }
        // Single strong non-English romanization token when matching the romaji reference or Korean/Chinese patterns
        if markerHits == 1 {
            let strictNonEnglishMarkers: Set<String> = [
                "honjaman", "jeonjijeok", "sijeom", "dokja", "haekkol", "donjoneul", "jikiji",
                "motaettta", "agyeogui", "jugeumppun", "angnyeo", "josimhaseyo", "saranamgi",
                "shingeki", "kimetsu", "kokurasetai", "monogatari", "bouken", "toukyou", "kyouto",
                "dianfeng", "chengshen", "bailian", "wulian", "douluo"
            ]
            if words.contains(where: { strictNonEnglishMarkers.contains($0) }) {
                return true
            }
            if let ref = cleaned(romajiReference),
               canonicalTransliterationKey(ref) == canonicalTransliterationKey(trimmed) {
                return true
            }
        }

        return false
    }

    /// Validates whether a candidate string is acceptable as a verified English title.
    static func isVerifiedEnglishTitle(_ text: String?, romajiReference: String? = nil) -> Bool {
        guard let trimmed = cleaned(text) else { return false }
        if RussianCatalogLocalization.containsCyrillic(trimmed) { return false }
        if containsEastAsianOrNonLatinForeignScript(trimmed) { return false }
        if containsPinyinToneMarks(trimmed) { return false }
        if isLikelyRomanizedOriginal(trimmed, romajiReference: romajiReference) { return false }
        // Must contain at least one ASCII Latin letter or digit
        return trimmed.unicodeScalars.contains { ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A) }
    }

    /// Selects the highest-quality English title from multiple candidates (e.g. MangaDex `title["en"]` + `altTitles["en"]`).
    static func pickBestEnglishTitle(
        primary: String?,
        alternatives: [String],
        romajiReference: String? = nil
    ) -> String? {
        var candidates: [(text: String, isPrimary: Bool)] = []
        if let p = cleaned(primary) {
            candidates.append((p, true))
        }
        for alt in alternatives {
            if let c = cleaned(alt), !candidates.contains(where: { $0.text.caseInsensitiveCompare(c) == .orderedSame }) {
                candidates.append((c, false))
            }
        }

        let verified = candidates.filter { isVerifiedEnglishTitle($0.text, romajiReference: romajiReference) }
        guard !verified.isEmpty else { return nil }

        // Prefer non-acronym natural English titles (avoid picking "ORV" over "Omniscient Reader's Viewpoint")
        return verified.max { lhs, rhs in
            scoreEnglishCandidate(lhs.text, isPrimary: lhs.isPrimary) < scoreEnglishCandidate(rhs.text, isPrimary: rhs.isPrimary)
        }?.text
    }

    /// Selects the highest-quality verified Russian title from explicit candidates.
    static func pickBestRussianTitle(primary: String?, alternatives: [String] = []) -> String? {
        if let p = cleaned(primary), isVerifiedRussianText(p) {
            return p
        }
        for alt in alternatives {
            if let c = cleaned(alt), isVerifiedRussianText(c) {
                return c
            }
        }
        return nil
    }

    /// Resolves the strict 3-tier title hierarchy:
    /// 1. Russian (verified Cyrillic Russian)
    /// 2. English (verified English, never mistaking CJK/Hangul/Pinyin/Romaji for English)
    /// 3. Original fallback (Romaji -> Original -> Native)
    static func resolveTitle(
        russianCandidates: [String?],
        englishCandidates: [String?],
        romajiTitle: String?,
        originalFallback: String?,
        nativeTitle: String?
    ) -> ResolvedTitleSet {
        let cleanRomaji = cleaned(romajiTitle)
        let cleanNative = cleaned(nativeTitle)
        let cleanOriginalFallback = cleaned(originalFallback)

        let cleanRuList = russianCandidates.compactMap(cleaned)
        let resolvedRu = pickBestRussianTitle(primary: cleanRuList.first, alternatives: Array(cleanRuList.dropFirst()))

        let cleanEnList = englishCandidates.compactMap(cleaned)
        let resolvedEn = pickBestEnglishTitle(
            primary: cleanEnList.first,
            alternatives: Array(cleanEnList.dropFirst()),
            romajiReference: cleanRomaji
        )

        // Original reference: prefer Romanized original, then fallback, then native script
        let resolvedOriginal = cleanRomaji
            ?? (cleanOriginalFallback != resolvedRu ? cleanOriginalFallback : nil)
            ?? cleanNative
            ?? resolvedEn

        if let resolvedRu {
            return ResolvedTitleSet(
                displayTitle: resolvedRu,
                displayLanguage: .russian,
                russianTitle: resolvedRu,
                englishTitle: resolvedEn,
                originalTitle: resolvedOriginal,
                romajiTitle: cleanRomaji,
                nativeTitle: cleanNative
            )
        }

        if let resolvedEn {
            return ResolvedTitleSet(
                displayTitle: resolvedEn,
                displayLanguage: .english,
                russianTitle: nil,
                englishTitle: resolvedEn,
                originalTitle: resolvedOriginal,
                romajiTitle: cleanRomaji,
                nativeTitle: cleanNative
            )
        }

        let fallback = cleanRomaji ?? cleanOriginalFallback ?? cleanNative ?? "Без названия"
        return ResolvedTitleSet(
            displayTitle: fallback,
            displayLanguage: .original,
            russianTitle: nil,
            englishTitle: nil,
            originalTitle: fallback,
            romajiTitle: cleanRomaji,
            nativeTitle: cleanNative
        )
    }

    /// Produces a transliteration-folded canonical key so near-duplicate transliterations
    /// (e.g. "Toukyou Ghoul" vs "Tokyo Ghoul", "Shingeki no Kyōjin" vs "Shingeki no Kyojin")
    /// collapse cleanly into a single entry.
    static func canonicalTransliterationKey(_ text: String) -> String {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "ё", with: "е")

        // Transliterate Cyrillic -> Latin for cross-spelling deduplication inside the same script family
        var latinized = ""
        latinized.reserveCapacity(folded.count)
        let cyrMap: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z",
            "и": "i", "й": "i", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p",
            "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts", "ч": "ch",
            "ш": "sh", "щ": "sh", "ъ": "", "ы": "i", "ь": "", "э": "e", "ю": "yu", "я": "ya"
        ]

        for ch in folded {
            if let mapped = cyrMap[ch] {
                latinized.append(mapped)
            } else if ch.isLetter || ch.isNumber {
                latinized.append(ch)
            }
        }

        // Normalize common Hepburn / Korean / Pinyin transliteration variants
        var norm = latinized
            .replacingOccurrences(of: "ou", with: "o")
            .replacingOccurrences(of: "oo", with: "u")
            .replacingOccurrences(of: "uu", with: "u")
            .replacingOccurrences(of: "ph", with: "f")
            .replacingOccurrences(of: "kh", with: "h")
            .replacingOccurrences(of: "ck", with: "k")
            .replacingOccurrences(of: "y", with: "i")

        // Collapse consecutive repeated letters (e.g. "motaettta" -> "motaeta", "levelup")
        var collapsed = ""
        collapsed.reserveCapacity(norm.count)
        var prev: Character? = nil
        for ch in norm {
            if ch != prev {
                collapsed.append(ch)
                prev = ch
            }
        }
        return collapsed
    }

    /// Deduplicates alternative titles across transliteration variants while preserving script diversity
    /// (keeps 1 Russian + 1 English + 1 Original when they differ, removes spelling duplicates like "Toukyou Ghoul" vs "Tokyo Ghoul").
    static func deduplicateDisplayTitles(
        primaryTitle: String,
        russianTitles: [String],
        englishTitles: [String],
        originalTitles: [String],
        maxCount: Int = 6
    ) -> [String] {
        var result: [String] = []
        var seenExactKeys: Set<String> = [RussianCatalogLocalization.normalizeForMatching(primaryTitle)]
        var seenTranslitKeys: Set<String> = [canonicalTransliterationKey(primaryTitle)]

        func consider(_ raw: String, allowDifferentScriptDuplicate: Bool) {
            guard result.count < maxCount, let clean = cleaned(raw) else { return }
            let exactKey = RussianCatalogLocalization.normalizeForMatching(clean)
            guard !exactKey.isEmpty, !seenExactKeys.contains(exactKey) else { return }

            let translitKey = canonicalTransliterationKey(clean)
            if !allowDifferentScriptDuplicate && !translitKey.isEmpty && seenTranslitKeys.contains(translitKey) {
                return
            }

            seenExactKeys.insert(exactKey)
            if !translitKey.isEmpty {
                seenTranslitKeys.insert(translitKey)
            }
            result.append(clean)
        }

        // 1. Verified Russian alternative titles first
        for ru in russianTitles where isVerifiedRussianText(ru) {
            consider(ru, allowDifferentScriptDuplicate: false)
        }
        // 2. Verified English alternative titles second
        for en in englishTitles where isVerifiedEnglishTitle(en) {
            consider(en, allowDifferentScriptDuplicate: false)
        }
        // 3. Original title (Romaji and/or native JP/KR/CN script) last
        for orig in originalTitles {
            let isNativeScript = containsCJKOrHangul(orig)
            consider(orig, allowDifferentScriptDuplicate: isNativeScript)
        }

        return result
    }

    /// Ranks creator names (authors/artists) so localized Russian names take priority over English/Romaji,
    /// which take priority over raw native CJK/Hangul scripts.
    static func preferLocalizedCreators(primary: [String], secondary: [String]) -> [String] {
        let pClean = primary.compactMap(cleaned).uniqued()
        let sClean = secondary.compactMap(cleaned).uniqued()
        if pClean.isEmpty { return sClean }
        if sClean.isEmpty { return pClean }

        let pHasRu = pClean.contains(where: { isVerifiedRussianText($0) })
        let sHasRu = sClean.contains(where: { isVerifiedRussianText($0) })
        if sHasRu && !pHasRu { return sClean }
        if pHasRu && !sHasRu { return pClean }

        let pHasNativeOnly = pClean.allSatisfy { containsCJKOrHangul($0) }
        let sHasLatin = sClean.contains { !containsCJKOrHangul($0) }
        if pHasNativeOnly && sHasLatin { return sClean }

        return pClean
    }

    /// Applies strict 1. Russian -> 2. English -> 3. Original priority to chapter titles across sibling releases.
    static func resolveChapterTitle(selected: String?, siblings: [String?]) -> String? {
        let all = ([selected] + siblings).compactMap(cleaned)
        guard !all.isEmpty else { return nil }

        // 1. Prefer verified Russian chapter title (selected first if Russian)
        if let sel = cleaned(selected), isVerifiedRussianText(sel) {
            return sel
        }
        if let ruSibling = all.first(where: { isVerifiedRussianText($0) }) {
            return ruSibling
        }

        // 2. Prefer verified English chapter title
        if let sel = cleaned(selected), isVerifiedEnglishTitle(sel) {
            return sel
        }
        if let enSibling = all.first(where: { isVerifiedEnglishTitle($0) }) {
            return enSibling
        }

        // 3. Fallback to original
        return cleaned(selected) ?? all.first
    }

    // MARK: - Private Helpers

    private static func cleaned(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func scoreEnglishCandidate(_ text: String, isPrimary: Bool) -> Int {
        var score = isPrimary ? 40 : 25
        let words = text.split(separator: " ")
        // Penalize short all-caps abbreviations like "ORV" or "AOT" when full English titles exist
        let isShortAcronym = text.count <= 4 && text == text.uppercased()
        if isShortAcronym { score -= 50 }
        // Reward natural multi-word or well-formed English titles without being overly verbose
        if (6...48).contains(text.count) { score += 20 }
        if words.count >= 2 && words.count <= 7 { score += 10 }
        // Mildly penalize overly long fan subtitles
        if text.count > 65 { score -= 10 }
        return score
    }

    private static func isEastAsianOrOtherNonRussianScript(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (0x3040...0x30FF).contains(v) // Hiragana / Katakana
            || (0x3400...0x4DBF).contains(v) // CJK Ext A
            || (0x4E00...0x9FFF).contains(v) // CJK Unified Ideographs
            || (0xAC00...0xD7AF).contains(v) // Hangul Syllables
            || (0x1100...0x11FF).contains(v) // Hangul Jamo
            || (0x3130...0x318F).contains(v) // Hangul Compat
            || (0x0600...0x06FF).contains(v) // Arabic
            || (0x0750...0x077F).contains(v) // Arabic Supplement
            || (0x0590...0x05FF).contains(v) // Hebrew
            || (0x0E00...0x0E7F).contains(v) // Thai
            || (0x0900...0x097F).contains(v) // Devanagari
            || (0x0980...0x09FF).contains(v) // Bengali
            || (0x10A0...0x10FF).contains(v) // Georgian
            || (0x1E00...0x1EFF).contains(v) // Latin Extended Additional (Vietnamese diacritics)
    }
}

enum RussianCatalogLocalization {
    private static let genreAndTagMap: [String: String] = [
        // Core genres
        "action": "Экшен",
        "adventure": "Приключения",
        "avant garde": "Авангард",
        "comedy": "Комедия",
        "drama": "Драма",
        "ecchi": "Этти",
        "erotica": "Эротика",
        "fantasy": "Фэнтези",
        "horror": "Ужасы",
        "mahou shoujo": "Махо-сёдзё",
        "magical girls": "Махо-сёдзё",
        "mecha": "Меха",
        "music": "Музыка",
        "mystery": "Детектив",
        "psychological": "Психология",
        "romance": "Романтика",
        "sci-fi": "Фантастика",
        "slice of life": "Повседневность",
        "sports": "Спорт",
        "supernatural": "Сверхъестественное",
        "suspense": "Саспенс",
        "thriller": "Триллер",
        "tragedy": "Трагедия",
        "crime": "Криминал",
        "historical": "История",
        "philosophical": "Философия",
        "medical": "Медицина",
        "wuxia": "Уся",
        "isekai": "Исекай",

        // Common themes, demographics & tags
        "martial arts": "Боевые искусства",
        "reincarnation": "Реинкарнация",
        "time travel": "Путешествия во времени",
        "school life": "Школа",
        "school": "Школа",
        "seinen": "Сэйнэн",
        "shounen": "Сёнэн",
        "shonen": "Сёнэн",
        "shoujo": "Сёдзё",
        "shojo": "Сёдзё",
        "josei": "Дзёсэй",
        "kids": "Детское",
        "magic": "Магия",
        "demons": "Демоны",
        "vampire": "Вампиры",
        "vampires": "Вампиры",
        "monsters": "Монстры",
        "monster girls": "Девушки-монстры",
        "survival": "Выживание",
        "post-apocalyptic": "Постапокалипсис",
        "apocalyptic": "Апокалипсис",
        "revenge": "Месть",
        "dungeon": "Подземелья",
        "video games": "Видеоигры",
        "virtual reality": "Виртуальная реальность",
        "cultivation": "Культивация",
        "villainess": "Злодейка",
        "web comic": "Веб-комикс",
        "webtoon": "Вебтун",
        "long strip": "Вертикальный вебтун",
        "full color": "В цвете",
        "official colored": "Официальный цвет",
        "adaptation": "Адаптация",
        "award winning": "Отмечено наградами",
        "military": "Военное",
        "parody": "Пародия",
        "police": "Полиция",
        "samurai": "Самураи",
        "space": "Космос",
        "super power": "Суперсила",
        "superhero": "Супергерои",
        "cooking": "Кулинария",
        "gourmet": "Гурман",
        "harem": "Гарем",
        "reverse harem": "Обратный гарем",
        "delinquents": "Хулиганы",
        "detective": "Детектив",
        "ghosts": "Призраки",
        "gore": "Жестокость",
        "mafia": "Мафия",
        "organized crime": "Организованная преступность",
        "mythology": "Мифология",
        "ninja": "Ниндзя",
        "office workers": "Офисная жизнь",
        "workplace": "Работа",
        "oneshot": "Ваншот",
        "anthology": "Антология",
        "zombies": "Зомби",
        "animals": "Животные",
        "pets": "Питомцы",
        "aliens": "Пришельцы",
        "boys' love": "Сёнен-ай",
        "boys love": "Сёнен-ай",
        "shounen ai": "Сёнен-ай",
        "girls' love": "Сёдзё-ай",
        "girls love": "Сёдзё-ай",
        "shoujo ai": "Сёдзё-ай",
        "crossdressing": "Кроссдрессинг",
        "genderswap": "Смена пола",
        "childcare": "Воспитание детей",
        "strategy game": "Стратегические игры",
        "high stakes game": "Игры на выживание",
        "team sports": "Командный спорт",
        "combat sports": "Единоборства",
        "racing": "Гонки",
        "urban fantasy": "Городское фэнтези",
        "dark fantasy": "Тёмное фэнтези",
        "game": "Игры",
        "love polygon": "Любовный треугольник",
        "performing arts": "Сценическое искусство",
        "visual arts": "Изобразительное искусство",
        "showbiz": "Шоу-бизнес",
        "traditional games": "Традиционные игры",
        "offline": "Офлайн"
    ]

    private static let reverseGenreToEnglish: [String: String] = {
        var result: [String: String] = [:]
        let canonicalPairs: [(en: String, ru: String)] = [
            ("Action", "Экшен"),
            ("Adventure", "Приключения"),
            ("Comedy", "Комедия"),
            ("Drama", "Драма"),
            ("Fantasy", "Фэнтези"),
            ("Horror", "Ужасы"),
            ("Mystery", "Детектив"),
            ("Psychological", "Психология"),
            ("Romance", "Романтика"),
            ("Sci-Fi", "Фантастика"),
            ("Slice of Life", "Повседневность"),
            ("Sports", "Спорт"),
            ("Supernatural", "Сверхъестественное"),
            ("Thriller", "Триллер")
        ]
        for pair in canonicalPairs {
            result[pair.ru.lowercased()] = pair.en
            result[pair.en.lowercased()] = pair.en
        }
        return result
    }()

    static func localizeGenreOrTag(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if TitleLocalizationEngine.isVerifiedRussianText(trimmed) {
            return trimmed
        }
        if let mapped = genreAndTagMap[trimmed.lowercased()] {
            return mapped
        }
        return trimmed
    }

    static func englishQueryGenre(for localizedOrRaw: String) -> String {
        reverseGenreToEnglish[localizedOrRaw.lowercased()] ?? localizedOrRaw
    }

    static func containsCyrillic(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        for scalar in text.unicodeScalars {
            if (0x0400...0x04FF).contains(scalar.value) || (0x0500...0x052F).contains(scalar.value) {
                return true
            }
        }
        return false
    }

    /// Normalizes both Cyrillic (including ё -> е) and Latin titles for fuzzy cross-source matching.
    static func normalizeForMatching(_ text: String) -> String {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "ё", with: "е")
        let allowed = CharacterSet.alphanumerics
        return folded.unicodeScalars
            .filter { allowed.contains($0) }
            .reduce(into: "") { $0.append(Character($1)) }
    }
}

extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
