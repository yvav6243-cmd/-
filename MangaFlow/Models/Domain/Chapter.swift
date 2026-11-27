import Foundation

enum ChapterDeliveryKind: String, Codable, Hashable {
    case hostedPages = "hostedPages"
    case localFiles = "localFiles"
    case externalOfficialURL = "externalOfficialURL"
}

enum ChapterContentSource: String, Codable, Hashable {
    case mangaDex = "mangadex"
    case localOffline = "local"
    case mangaPlus = "mangaplus"
    case webtoon = "webtoon"
    case tapas = "tapas"
    case comikey = "comikey"
    case inkr = "inkr"
    case kManga = "kmanga"
    case officialRussian = "official_ru"
    case externalOfficial = "external"

    var displayName: String {
        switch self {
        case .mangaDex: return "MangaDex"
        case .localOffline: return "Офлайн-импорт"
        case .mangaPlus: return "MANGA Plus"
        case .webtoon: return "WEBTOON"
        case .tapas: return "Tapas"
        case .comikey: return "Comikey"
        case .inkr: return "INKR"
        case .kManga: return "K MANGA"
        case .officialRussian: return "Офиц. издание РФ"
        case .externalOfficial: return "Официальный источник"
        }
    }

    var requiresExternalAppOrWeb: Bool {
        switch self {
        case .mangaDex, .localOffline:
            return false
        default:
            return true
        }
    }

    static func from(externalURL: URL?) -> ChapterContentSource {
        guard let host = externalURL?.host?.lowercased() else { return .externalOfficial }
        if host.contains("mangaplus.shueisha") { return .mangaPlus }
        if host.contains("webtoons.com") || host.contains("naver.com") { return .webtoon }
        if host.contains("tapas.io") { return .tapas }
        if host.contains("comikey.com") { return .comikey }
        if host.contains("inkr.com") { return .inkr }
        if host.contains("kmanga.kodansha") || host.contains("kodansha.us") { return .kManga }
        if host.contains("litres.ru") || host.contains("books.yandex") || host.contains("azbooka.ru")
            || host.contains("ast.ru") || host.contains("xlm.ru") || host.contains("istari.ru") {
            return .officialRussian
        }
        return .externalOfficial
    }
}

enum ChapterKind: String, Codable, Hashable {
    case regular
    case decimal
    case special
    case extra
    case oneshot

    var badgeLabel: String? {
        switch self {
        case .regular: return nil
        case .decimal: return "Доп."
        case .special: return "Спецвыпуск"
        case .extra: return "Экстра"
        case .oneshot: return "Ваншот"
        }
    }
}

struct Chapter: Identifiable, Codable, Hashable {
    let id: String
    let mangaId: String
    let providerId: String
    let contentSource: ChapterContentSource
    let number: Double?
    let numberText: String
    let volumeText: String?
    let title: String?
    let languageCode: String
    let translationGroupId: String?
    let scanlationGroup: String?
    let publishedAt: Date?
    let pageCount: Int?
    let deliveryKind: ChapterDeliveryKind
    let externalURL: URL?

    init(
        id: String,
        mangaId: String,
        providerId: String,
        contentSource: ChapterContentSource? = nil,
        number: Double?,
        numberText: String,
        volumeText: String?,
        title: String?,
        languageCode: String,
        translationGroupId: String? = nil,
        scanlationGroup: String?,
        publishedAt: Date?,
        pageCount: Int?,
        deliveryKind: ChapterDeliveryKind,
        externalURL: URL?
    ) {
        self.id = id
        self.mangaId = mangaId
        self.providerId = providerId
        if let contentSource {
            self.contentSource = contentSource
        } else {
            switch deliveryKind {
            case .localFiles: self.contentSource = .localOffline
            case .externalOfficialURL: self.contentSource = ChapterContentSource.from(externalURL: externalURL)
            case .hostedPages: self.contentSource = .mangaDex
            }
        }
        self.number = number
        self.numberText = numberText
        self.volumeText = volumeText
        self.title = title
        self.languageCode = languageCode
        self.translationGroupId = translationGroupId
        self.scanlationGroup = scanlationGroup
        self.publishedAt = publishedAt
        self.pageCount = pageCount
        self.deliveryKind = deliveryKind
        self.externalURL = externalURL
    }

    var normalizedTranslationGroupKey: String {
        if let gid = translationGroupId?.trimmingCharacters(in: .whitespacesAndNewlines), !gid.isEmpty {
            return gid.lowercased()
        }
        if let name = scanlationGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return "name:\(RussianCatalogLocalization.normalizeForMatching(name))"
        }
        return "source:\(contentSource.rawValue):\(languageCode.lowercased())"
    }

    var chapterKind: ChapterKind {
        let lowerTitle = (title ?? "").lowercased()
        let trimmedNum = numberText.trimmingCharacters(in: .whitespacesAndNewlines)

        let oneshotKeywords = ["oneshot", "one-shot", "one shot", "ваншот", "сингл"]
        if oneshotKeywords.contains(where: { lowerTitle.contains($0) }) {
            return .oneshot
        }

        let extraKeywords = ["extra", "omake", "bonus", "экстра", "омак", "бонус", "дополнение"]
        if extraKeywords.contains(where: { lowerTitle.contains($0) }) {
            return .extra
        }

        let specialKeywords = ["special", "prologue", "epilogue", "afterword", "interlude", "спецвыпуск", "спешл", "пролог", "эпилог", "послесловие", "интерлюдия"]
        if specialKeywords.contains(where: { lowerTitle.contains($0) }) {
            return .special
        }

        if trimmedNum.isEmpty {
            return .special
        }

        if let num = number ?? ChapterDeduplicationEngine.parseChapterNumber(trimmedNum, numericFallback: nil).sortValue {
            if num == 0 { return .special }
            if num.truncatingRemainder(dividingBy: 1) != 0 {
                return .decimal
            }
            return .regular
        }

        return .special
    }

    var displayNumberLabel: String {
        let trimmed = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return "Глава \(trimmed)"
        }
        switch chapterKind {
        case .oneshot: return "Ваншот"
        case .extra: return "Экстра"
        default: return "Спецвыпуск"
        }
    }

    var displayTitle: String {
        var prefixParts: [String] = []
        if let vol = volumeText?.trimmingCharacters(in: .whitespacesAndNewlines), !vol.isEmpty {
            prefixParts.append("Том \(vol)")
        }
        prefixParts.append(displayNumberLabel)
        let prefix = prefixParts.joined(separator: " • ")
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(prefix) — \(title)"
        }
        return prefix
    }

    var shortLabel: String {
        let trimmed = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return "Гл. \(trimmed)"
        }
        return chapterKind == .oneshot ? "Ваншот" : "Спец."
    }

    var translationTeamDisplay: String {
        if let scanlationGroup, !scanlationGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return scanlationGroup
        }
        if deliveryKind == .localFiles {
            return "Локальный импорт"
        }
        if deliveryKind == .externalOfficialURL {
            return "Официальный ресурс"
        }
        return "Без указания команды"
    }

    var languageDisplayBadge: String {
        ContentLanguage.from(code: languageCode).shortBadge
    }

    var isDirectlyReadableInApp: Bool {
        deliveryKind == .hostedPages || deliveryKind == .localFiles
    }
}

struct ChapterPage: Identifiable, Codable, Hashable {
    let id: String
    let index: Int
    let remoteURL: URL?
    let localFileURL: URL?

    init(index: Int, remoteURL: URL? = nil, localFileURL: URL? = nil) {
        self.id = "page-\(index)-\(remoteURL?.absoluteString ?? localFileURL?.lastPathComponent ?? UUID().uuidString)"
        self.index = index
        self.remoteURL = remoteURL
        self.localFileURL = localFileURL
    }
}

struct TranslationTeamOption: Identifiable, Hashable {
    var id: String { groupKey }
    let groupKey: String
    let groupId: String?
    let displayName: String
    let languageCode: String
    let chapterCount: Int
}

struct ChapterGroup: Identifiable, Hashable {
    let id: String                     // Stable: "\(mangaId)::\(canonicalKey)"
    let mangaId: String
    let canonicalKey: String
    let displayNumberText: String
    let sortNumber: Double?
    let volumeText: String?
    let chapterKind: ChapterKind
    let translations: [Chapter]
    let selectedChapter: Chapter

    var title: String? {
        TitleLocalizationEngine.resolveChapterTitle(
            selected: selectedChapter.title,
            siblings: translations.map(\.title)
        )
    }

    var primaryHeaderLabel: String {
        var parts: [String] = []
        if let vol = volumeText?.trimmingCharacters(in: .whitespacesAndNewlines), !vol.isEmpty {
            parts.append("Том \(vol)")
        }
        if !displayNumberText.isEmpty {
            parts.append("Глава \(displayNumberText)")
        } else {
            parts.append(selectedChapter.displayNumberLabel)
        }
        return parts.joined(separator: " • ")
    }

    var availableLanguages: [String] {
        translations.map { $0.languageCode.lowercased() }.uniqued()
    }

    var latestPublishedAt: Date? {
        selectedChapter.publishedAt ?? translations.compactMap(\.publishedAt).max()
    }

    var hasMultipleTranslations: Bool {
        translations.count > 1
    }

    var isDirectlyReadableInApp: Bool {
        selectedChapter.isDirectlyReadableInApp || translations.contains(where: \.isDirectlyReadableInApp)
    }
}

enum ChapterSortOrder: String, CaseIterable, Identifiable {
    case newestFirst = "Сначала новые"
    case oldestFirst = "Сначала старые"
    case unreadFirst = "Сначала непрочитанные"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .newestFirst: return "arrow.down.circle"
        case .oldestFirst: return "arrow.up.circle"
        case .unreadFirst: return "circle.badge.exclamationmark"
        }
    }
}

enum ChapterFeedAvailability: Equatable {
    case available(chapters: [Chapter], matchedMangaDexTitle: String?)
    case externalOnly(chapters: [Chapter], officialLinks: [ExternalMangaLink])
    case unavailableInLanguage(
        requestedLanguage: ContentLanguage,
        reason: String,
        otherLanguages: [String],
        officialLinks: [ExternalMangaLink]
    )
    case trackingOnly(reason: String, officialLinks: [ExternalMangaLink])
}
