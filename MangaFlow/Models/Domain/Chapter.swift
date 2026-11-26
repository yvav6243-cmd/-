import Foundation

enum ChapterDeliveryKind: String, Codable, Hashable {
    case hostedPages = "hostedPages"
    case localFiles = "localFiles"
    case externalOfficialURL = "externalOfficialURL"
}

struct Chapter: Identifiable, Codable, Hashable {
    let id: String
    let mangaId: String
    let providerId: String
    let number: Double?
    let numberText: String
    let volumeText: String?
    let title: String?
    let languageCode: String
    let scanlationGroup: String?
    let publishedAt: Date?
    let pageCount: Int?
    let deliveryKind: ChapterDeliveryKind
    let externalURL: URL?

    var displayTitle: String {
        var prefixParts: [String] = []
        if let vol = volumeText, !vol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prefixParts.append("Том \(vol)")
        }
        if !numberText.isEmpty {
            prefixParts.append("Глава \(numberText)")
        } else {
            prefixParts.append("Спецвыпуск")
        }
        let prefix = prefixParts.joined(separator: " • ")
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(prefix) — \(title)"
        }
        return prefix
    }

    var shortLabel: String {
        numberText.isEmpty ? "Спец." : "Гл. \(numberText)"
    }

    var translationTeamDisplay: String {
        if let scanlationGroup, !scanlationGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return scanlationGroup
        }
        if deliveryKind == .localFiles {
            return "Локальный импорт"
        }
        if deliveryKind == .externalOfficialURL {
            return "Официальный ресурс (\(languageCode.uppercased()))"
        }
        return "Перевод без указания команды (\(languageCode.uppercased()))"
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
