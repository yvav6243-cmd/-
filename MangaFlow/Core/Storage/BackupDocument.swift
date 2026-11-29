import Foundation
import SwiftUI
import UniformTypeIdentifiers
import SwiftData

struct MangaFlowBackupPayload: Codable {
    struct SavedMangaSnapshot: Codable {
        let mangaId: String
        let sourceRaw: String
        let shikimoriId: Int?
        let malId: Int?
        let anilistId: Int?
        let mangaDexId: String?
        let kitsuId: String?
        let mangaUpdatesId: Int?
        let title: String
        let russianTitle: String?
        let englishTitle: String?
        let originalTitle: String?
        let romajiTitle: String?
        let nativeTitle: String?
        let alternativeTitles: [String]
        let synopsis: String
        let englishSynopsis: String?
        let fallbackOriginalSynopsis: String?
        let hasRussianSynopsis: Bool?
        let availableTranslatedLanguages: [String]?
        let russianLicensors: [String]?
        let coverURLString: String?
        let bannerURLString: String?
        let authors: [String]
        let artists: [String]
        let genres: [String]
        let tags: [String]
        let releaseYear: Int?
        let publicationStatusRaw: String
        let categoryRaw: String
        let communityRating: Double?
        let popularityCount: Int?
        let totalChapters: Int?
        let totalVolumes: Int?
        let externalLinksJSON: String?
        let readingStatusRaw: String?
        let isFavorite: Bool
        let personalRating: Double?
        let notes: String
        let chaptersRead: Int
        let lastReadChapterId: String?
        let lastReadChapterNumber: String?
        let lastReadChapterTitle: String?
        let lastReadPageIndex: Int
        let lastReadTotalPages: Int
        let preferredTranslationGroupKey: String?
        let preferredTranslationGroupName: String?
        let chapterTranslationOverridesJSON: String?
        let dateAdded: Date
        let lastReadAt: Date?
        let completedAt: Date?
    }

    struct CollectionSnapshot: Codable {
        let id: String
        let name: String
        let subtitle: String
        let iconSymbol: String
        let accentHex: String
        let createdAt: Date
        let mangaIds: [String]
    }

    struct ChapterProgressSnapshot: Codable {
        let mangaId: String
        let chapterId: String
        let canonicalGroupKey: String?
        let translationGroupId: String?
        let chapterNumberText: String
        let chapterNumberValue: Double?
        let chapterTitle: String?
        let lastPageIndex: Int
        let totalPages: Int
        let isCompleted: Bool
        let updatedAt: Date
    }

    struct SessionSnapshot: Codable {
        let id: String
        let mangaId: String
        let mangaTitle: String
        let coverURLString: String?
        let categoryRaw: String
        let genres: [String]
        let chapterId: String
        let chapterLabel: String
        let pagesRead: Int
        let chaptersCompleted: Int
        let durationSeconds: Int
        let startedAt: Date
        let endedAt: Date
    }

    let schemaVersion: Int
    let exportedAt: Date
    let savedManga: [SavedMangaSnapshot]
    let collections: [CollectionSnapshot]
    let chapterProgress: [ChapterProgressSnapshot]
    let readingSessions: [SessionSnapshot]
}

struct MangaFlowBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(payload: MangaFlowBackupPayload) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.data = try encoder.encode(payload)
    }

    init(configuration: ReadConfiguration) throws {
        guard let fileData = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = fileData
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum BackupCoordinator {
    @MainActor
    static func buildPayload(context: ModelContext) throws -> MangaFlowBackupPayload {
        let savedList = try context.fetch(FetchDescriptor<SavedManga>())
        let collectionList = try context.fetch(FetchDescriptor<MangaCollection>())
        let progressList = try context.fetch(FetchDescriptor<ChapterProgressRecord>())
        let sessionList = try context.fetch(FetchDescriptor<ReadingSessionRecord>())

        let mangaSnapshots = savedList.map { item in
            MangaFlowBackupPayload.SavedMangaSnapshot(
                mangaId: item.mangaId,
                sourceRaw: item.sourceRaw,
                shikimoriId: item.shikimoriId,
                malId: item.malId ?? item.shikimoriId,
                anilistId: item.anilistId,
                mangaDexId: item.mangaDexId,
                kitsuId: item.kitsuId,
                mangaUpdatesId: item.mangaUpdatesId,
                title: item.title,
                russianTitle: item.russianTitle,
                englishTitle: item.englishTitle,
                originalTitle: item.originalTitle,
                romajiTitle: item.romajiTitle,
                nativeTitle: item.nativeTitle,
                alternativeTitles: item.alternativeTitles,
                synopsis: item.synopsis,
                englishSynopsis: item.englishSynopsis,
                fallbackOriginalSynopsis: item.fallbackOriginalSynopsis,
                hasRussianSynopsis: item.hasRussianSynopsis,
                availableTranslatedLanguages: item.availableTranslatedLanguages,
                russianLicensors: item.russianLicensors,
                coverURLString: item.coverURLString,
                bannerURLString: item.bannerURLString,
                authors: item.authors,
                artists: item.artists,
                genres: item.genres,
                tags: item.tags,
                releaseYear: item.releaseYear,
                publicationStatusRaw: item.publicationStatusRaw,
                categoryRaw: item.categoryRaw,
                communityRating: item.communityRating,
                popularityCount: item.popularityCount,
                totalChapters: item.totalChapters,
                totalVolumes: item.totalVolumes,
                externalLinksJSON: item.externalLinksJSON,
                readingStatusRaw: item.readingStatusRaw,
                isFavorite: item.isFavorite,
                personalRating: item.personalRating,
                notes: item.notes,
                chaptersRead: item.chaptersRead,
                lastReadChapterId: item.lastReadChapterId,
                lastReadChapterNumber: item.lastReadChapterNumber,
                lastReadChapterTitle: item.lastReadChapterTitle,
                lastReadPageIndex: item.lastReadPageIndex,
                lastReadTotalPages: item.lastReadTotalPages,
                preferredTranslationGroupKey: item.preferredTranslationGroupKey,
                preferredTranslationGroupName: item.preferredTranslationGroupName,
                chapterTranslationOverridesJSON: item.chapterTranslationOverridesJSON,
                dateAdded: item.dateAdded,
                lastReadAt: item.lastReadAt,
                completedAt: item.completedAt
            )
        }

        let collectionSnapshots = collectionList.map { col in
            MangaFlowBackupPayload.CollectionSnapshot(
                id: col.id,
                name: col.name,
                subtitle: col.subtitle,
                iconSymbol: col.iconSymbol,
                accentHex: col.accentHex,
                createdAt: col.createdAt,
                mangaIds: col.items.map(\.mangaId)
            )
        }

        let progressSnapshots = progressList.map { prog in
            MangaFlowBackupPayload.ChapterProgressSnapshot(
                mangaId: prog.mangaId,
                chapterId: prog.chapterId,
                canonicalGroupKey: prog.canonicalGroupKey,
                translationGroupId: prog.translationGroupId,
                chapterNumberText: prog.chapterNumberText,
                chapterNumberValue: prog.chapterNumberValue,
                chapterTitle: prog.chapterTitle,
                lastPageIndex: prog.lastPageIndex,
                totalPages: prog.totalPages,
                isCompleted: prog.isCompleted,
                updatedAt: prog.updatedAt
            )
        }

        let sessionSnapshots = sessionList.map { sess in
            MangaFlowBackupPayload.SessionSnapshot(
                id: sess.id,
                mangaId: sessSnapId(sess),
                mangaTitle: sess.mangaTitle,
                coverURLString: sess.coverURLString,
                categoryRaw: sess.categoryRaw,
                genres: sess.genres,
                chapterId: sess.chapterId,
                chapterLabel: sess.chapterLabel,
                pagesRead: sess.pagesRead,
                chaptersCompleted: sess.chaptersCompleted,
                durationSeconds: sess.durationSeconds,
                startedAt: sess.startedAt,
                endedAt: sess.endedAt
            )
        }

        return MangaFlowBackupPayload(
            schemaVersion: 3,
            exportedAt: Date(),
            savedManga: mangaSnapshots,
            collections: collectionSnapshots,
            chapterProgress: progressSnapshots,
            readingSessions: sessionSnapshots
        )
    }

    private static func sessSnapId(_ sess: ReadingSessionRecord) -> String {
        sess.mangaId
    }

    @MainActor
    static func restore(from data: Data, into context: ModelContext) throws -> (mangaCount: Int, sessionCount: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(MangaFlowBackupPayload.self, from: data)

        let existingManga = try context.fetch(FetchDescriptor<SavedManga>())
        var mangaById = Dictionary(existingManga.map { ($0.mangaId, $0) }, uniquingKeysWith: { first, _ in first })

        for snap in payload.savedManga {
            let record: SavedManga
            if let found = mangaById[snap.mangaId] {
                record = found
            } else {
                let placeholder = Manga(
                    id: snap.mangaId,
                    source: MetadataSourceKind(rawValue: snap.sourceRaw) ?? .shikimori,
                    shikimoriId: snap.shikimoriId,
                    malId: snap.malId ?? snap.shikimoriId,
                    anilistId: snap.anilistId,
                    mangaDexId: snap.mangaDexId,
                    kitsuId: snap.kitsuId,
                    mangaUpdatesId: snap.mangaUpdatesId,
                    title: snap.title,
                    russianTitle: snap.russianTitle,
                    englishTitle: snap.englishTitle,
                    originalTitle: snap.originalTitle,
                    romajiTitle: snap.romajiTitle,
                    nativeTitle: snap.nativeTitle,
                    alternativeTitles: snap.alternativeTitles,
                    synopsis: snap.synopsis,
                    englishSynopsis: snap.englishSynopsis,
                    fallbackOriginalSynopsis: snap.fallbackOriginalSynopsis,
                    hasRussianSynopsis: snap.hasRussianSynopsis,
                    availableTranslatedLanguages: snap.availableTranslatedLanguages ?? [],
                    russianLicensors: snap.russianLicensors ?? [],
                    coverURL: snap.coverURLString.flatMap(URL.init(string:)),
                    bannerURL: snap.bannerURLString.flatMap(URL.init(string:)),
                    authors: snap.authors,
                    artists: snap.artists,
                    genres: snap.genres,
                    tags: snap.tags,
                    releaseYear: snap.releaseYear,
                    status: PublicationStatus(rawValue: snap.publicationStatusRaw) ?? .unknown,
                    category: MangaCategory(rawValue: snap.categoryRaw) ?? .manga,
                    averageRating: snap.communityRating,
                    popularityCount: snap.popularityCount,
                    totalChapters: snap.totalChapters,
                    totalVolumes: snap.totalVolumes,
                    externalLinks: [],
                    updatedAt: snap.lastReadAt
                )
                record = SavedManga(manga: placeholder)
                context.insert(record)
                mangaById[snap.mangaId] = record
            }

            if let malId = snap.malId { record.malId = record.malId ?? malId }
            if let kitsuId = snap.kitsuId { record.kitsuId = record.kitsuId ?? kitsuId }
            if let muId = snap.mangaUpdatesId { record.mangaUpdatesId = record.mangaUpdatesId ?? muId }
            record.externalLinksJSON = snap.externalLinksJSON ?? record.externalLinksJSON
            record.readingStatusRaw = snap.readingStatusRaw ?? record.readingStatusRaw
            record.isFavorite = snap.isFavorite || record.isFavorite
            record.personalRating = snap.personalRating ?? record.personalRating
            if !snap.notes.isEmpty { record.notes = snap.notes }
            record.chaptersRead = max(record.chaptersRead, snap.chaptersRead)
            let snapIsNewer = (snap.lastReadAt ?? .distantPast) >= (record.lastReadAt ?? .distantPast)
            if snapIsNewer || record.lastReadChapterId == nil {
                record.lastReadChapterId = snap.lastReadChapterId ?? record.lastReadChapterId
                record.lastReadChapterNumber = snap.lastReadChapterNumber ?? record.lastReadChapterNumber
                record.lastReadChapterTitle = snap.lastReadChapterTitle ?? record.lastReadChapterTitle
                record.lastReadPageIndex = max(record.lastReadPageIndex, snap.lastReadPageIndex)
                record.lastReadTotalPages = max(record.lastReadTotalPages, snap.lastReadTotalPages)
            }
            record.preferredTranslationGroupKey = snap.preferredTranslationGroupKey ?? record.preferredTranslationGroupKey
            record.preferredTranslationGroupName = snap.preferredTranslationGroupName ?? record.preferredTranslationGroupName
            record.chapterTranslationOverridesJSON = snap.chapterTranslationOverridesJSON ?? record.chapterTranslationOverridesJSON
            record.dateAdded = min(record.dateAdded, snap.dateAdded)
            if let snapLast = snap.lastReadAt {
                if let curLast = record.lastReadAt {
                    record.lastReadAt = max(curLast, snapLast)
                } else {
                    record.lastReadAt = snapLast
                }
            }
            record.completedAt = snap.completedAt ?? record.completedAt
        }

        let existingCollections = try context.fetch(FetchDescriptor<MangaCollection>())
        let collectionsById = Dictionary(existingCollections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for colSnap in payload.collections {
            let collection = collectionsById[colSnap.id] ?? {
                let created = MangaCollection(
                    id: colSnap.id,
                    name: colSnap.name,
                    subtitle: colSnap.subtitle,
                    iconSymbol: colSnap.iconSymbol,
                    accentHex: colSnap.accentHex
                )
                created.createdAt = colSnap.createdAt
                context.insert(created)
                return created
            }()

            for mangaId in colSnap.mangaIds {
                if let saved = mangaById[mangaId], !collection.items.contains(where: { $0.mangaId == mangaId }) {
                    collection.items.append(saved)
                }
            }
        }

        let existingProgress = try context.fetch(FetchDescriptor<ChapterProgressRecord>())
        let progressByKey = Dictionary(existingProgress.map { ($0.chapterKey, $0) }, uniquingKeysWith: { first, _ in first })

        for progSnap in payload.chapterProgress {
            let key = "\(progSnap.mangaId)::\(progSnap.chapterId)"
            if let found = progressByKey[key] {
                found.canonicalGroupKey = progSnap.canonicalGroupKey ?? found.canonicalGroupKey
                found.translationGroupId = progSnap.translationGroupId ?? found.translationGroupId
                found.lastPageIndex = max(found.lastPageIndex, progSnap.lastPageIndex)
                found.totalPages = max(found.totalPages, progSnap.totalPages)
                found.isCompleted = found.isCompleted || progSnap.isCompleted
                found.updatedAt = max(found.updatedAt, progSnap.updatedAt)
            } else {
                let created = ChapterProgressRecord(
                    mangaId: progSnap.mangaId,
                    chapterId: progSnap.chapterId,
                    canonicalGroupKey: progSnap.canonicalGroupKey,
                    translationGroupId: progSnap.translationGroupId,
                    chapterNumberText: progSnap.chapterNumberText,
                    chapterNumberValue: progSnap.chapterNumberValue,
                    chapterTitle: progSnap.chapterTitle,
                    lastPageIndex: progSnap.lastPageIndex,
                    totalPages: progSnap.totalPages,
                    isCompleted: progSnap.isCompleted,
                    updatedAt: progSnap.updatedAt
                )
                context.insert(created)
            }
        }

        let existingSessions = try context.fetch(FetchDescriptor<ReadingSessionRecord>())
        let sessionIds = Set(existingSessions.map(\.id))

        for sessSnap in payload.readingSessions where !sessionIds.contains(sessSnap.id) {
            let created = ReadingSessionRecord(
                id: sessSnap.id,
                mangaId: sessSnap.mangaId,
                mangaTitle: sessSnap.mangaTitle,
                coverURLString: sessSnap.coverURLString,
                categoryRaw: sessSnap.categoryRaw,
                genres: sessSnap.genres,
                chapterId: sessSnap.chapterId,
                chapterLabel: sessSnap.chapterLabel,
                pagesRead: sessSnap.pagesRead,
                chaptersCompleted: sessSnap.chaptersCompleted,
                durationSeconds: sessSnap.durationSeconds,
                startedAt: sessSnap.startedAt,
                endedAt: sessSnap.endedAt
            )
            context.insert(created)
        }

        try context.save()
        return (payload.savedManga.count, payload.readingSessions.count)
    }
}
