import Foundation
import SwiftData

@Model
final class ChapterProgressRecord {
    @Attribute(.unique) var chapterKey: String
    var mangaId: String
    var chapterId: String
    var canonicalGroupKey: String?
    var translationGroupId: String?
    var chapterNumberText: String
    var chapterNumberValue: Double?
    var chapterTitle: String?
    var lastPageIndex: Int
    var totalPages: Int
    var isCompleted: Bool
    var updatedAt: Date

    init(
        mangaId: String,
        chapterId: String,
        canonicalGroupKey: String? = nil,
        translationGroupId: String? = nil,
        chapterNumberText: String,
        chapterNumberValue: Double?,
        chapterTitle: String?,
        lastPageIndex: Int = 0,
        totalPages: Int = 0,
        isCompleted: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.chapterKey = "\(mangaId)::\(chapterId)"
        self.mangaId = mangaId
        self.chapterId = chapterId
        self.canonicalGroupKey = canonicalGroupKey
        self.translationGroupId = translationGroupId
        self.chapterNumberText = chapterNumberText
        self.chapterNumberValue = chapterNumberValue
        self.chapterTitle = chapterTitle
        self.lastPageIndex = lastPageIndex
        self.totalPages = totalPages
        self.isCompleted = isCompleted
        self.updatedAt = updatedAt
    }

    var progressFraction: Double {
        if isCompleted { return 1.0 }
        guard totalPages > 0 else { return 0 }
        return min(1.0, max(0.0, Double(lastPageIndex + 1) / Double(totalPages)))
    }
}

@Model
final class ReadingSessionRecord {
    @Attribute(.unique) var id: String
    var mangaId: String
    var mangaTitle: String
    var coverURLString: String?
    var categoryRaw: String
    var genres: [String]
    var chapterId: String
    var chapterLabel: String
    var pagesRead: Int
    var chaptersCompleted: Int
    var durationSeconds: Int
    var startedAt: Date
    var endedAt: Date
    var dayKey: String

    init(
        id: String = UUID().uuidString,
        mangaId: String,
        mangaTitle: String,
        coverURLString: String?,
        categoryRaw: String,
        genres: [String],
        chapterId: String,
        chapterLabel: String,
        pagesRead: Int,
        chaptersCompleted: Int,
        durationSeconds: Int,
        startedAt: Date,
        endedAt: Date = Date()
    ) {
        self.id = id
        self.mangaId = mangaId
        self.mangaTitle = mangaTitle
        self.coverURLString = coverURLString
        self.categoryRaw = categoryRaw
        self.genres = genres
        self.chapterId = chapterId
        self.chapterLabel = chapterLabel
        self.pagesRead = max(0, pagesRead)
        self.chaptersCompleted = max(0, chaptersCompleted)
        self.durationSeconds = max(1, durationSeconds)
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.dayKey = DateFormatters.dayKey(for: endedAt)
    }

    var coverURL: URL? {
        guard let coverURLString else { return nil }
        return URL(string: coverURLString)
    }
}
