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

enum RussianCatalogLocalization {
    private static let genreAndTagMap: [String: String] = [
        // Core genres
        "action": "Экшен",
        "adventure": "Приключения",
        "comedy": "Комедия",
        "drama": "Драма",
        "ecchi": "Этти",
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
        "magic": "Магия",
        "demons": "Демоны",
        "vampires": "Вампиры",
        "monsters": "Монстры",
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
        "mafia": "Мафия",
        "mythology": "Мифология",
        "ninja": "Ниндзя",
        "office workers": "Офисная жизнь",
        "oneshot": "Ваншот",
        "anthology": "Антология",
        "zombies": "Зомби",
        "animals": "Животные",
        "boys' love": "Сёнен-ай",
        "girls' love": "Сёдзё-ай",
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
        if containsCyrillic(trimmed) {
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
            .lowercased()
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
