import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class MangaReaderViewModel {
    let manga: Manga
    let allChapters: [Chapter]

    var currentChapter: Chapter
    var pages: [ChapterPage] = []
    var currentPageIndex: Int = 0
    var isLoading = false
    var errorMessage: String? = nil

    // Reader configuration for active session
    var readingMode: ReadingMode
    var readingDirection: ReadingDirection
    var backgroundTheme: ReaderBackgroundTheme
    var fitMode: ReaderFitMode
    var verticalSpacing: Double
    var brightnessLevel: Double = 1.0 // 0.25 ... 1.0
    var showPersistentCounter: Bool

    private let readingService: ReadingCoordinatorService
    private let imageCache: ImageCacheService
    private let useDataSaver: Bool

    // Session analytics tracking
    private var sessionStartedAt: Date = Date()
    private var visitedPageIndices: Set<Int> = []
    private var didMarkChapterCompletedInSession = false

    init(
        context: ReaderLaunchContext,
        preferences: AppPreferences,
        savedManga: SavedManga?,
        readingService: ReadingCoordinatorService,
        imageCache: ImageCacheService
    ) {
        self.manga = context.manga
        self.allChapters = context.allChapters.isEmpty ? [context.initialChapter] : context.allChapters
        self.currentChapter = context.initialChapter
        self.currentPageIndex = max(0, context.startPageIndex)
        self.readingService = readingService
        self.imageCache = imageCache
        self.useDataSaver = preferences.useDataSaverImages

        // Respect per-manga saved preference, or category recommendation for manhwa/manhua, or global default
        if let savedMode = savedManga?.preferredReadingModeRaw.flatMap(ReadingMode.init(rawValue:)) {
            self.readingMode = savedMode
        } else if context.manga.category == .manhwa || context.manga.category == .manhua {
            self.readingMode = .verticalScroll
        } else {
            self.readingMode = preferences.defaultReadingMode
        }

        if let savedDir = savedManga?.preferredDirectionRaw.flatMap(ReadingDirection.init(rawValue:)) {
            self.readingDirection = savedDir
        } else if context.manga.category == .manhwa || context.manga.category == .manhua {
            self.readingDirection = .leftToRight
        } else {
            self.readingDirection = preferences.defaultReadingDirection
        }

        self.backgroundTheme = preferences.defaultReaderBackground
        self.fitMode = preferences.defaultPageFitMode
        self.verticalSpacing = preferences.verticalPageSpacing
        self.showPersistentCounter = preferences.showPersistentPageCounter
    }

    var currentChapterIndex: Int? {
        allChapters.firstIndex(of: currentChapter)
    }

    var previousChapter: Chapter? {
        guard let idx = currentChapterIndex, idx > 0 else { return nil }
        return allChapters[idx - 1]
    }

    var nextChapter: Chapter? {
        guard let idx = currentChapterIndex, idx + 1 < allChapters.count else { return nil }
        return allChapters[idx + 1]
    }

    func loadCurrentChapterPages(targetStartPage: Int? = nil) async {
        isLoading = true
        errorMessage = nil
        pages = []
        sessionStartedAt = Date()
        visitedPageIndices.removeAll()
        didMarkChapterCompletedInSession = false

        do {
            let loaded = try await readingService.loadChapterPages(
                for: currentChapter,
                useDataSaver: useDataSaver
            )
            self.pages = loaded
            let requested = targetStartPage ?? currentPageIndex
            let clamped = loaded.isEmpty ? 0 : min(max(0, requested), loaded.count - 1)
            self.currentPageIndex = clamped
            self.visitedPageIndices.insert(clamped)
            prefetchUpcomingPages(around: clamped)
        } catch {
            self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        isLoading = false
    }

    func onPageChanged(newIndex: Int, modelContext: ModelContext) {
        guard !pages.isEmpty else { return }
        let clamped = min(max(0, newIndex), pages.count - 1)
        currentPageIndex = clamped
        visitedPageIndices.insert(clamped)
        prefetchUpcomingPages(around: clamped)
        persistProgress(modelContext: modelContext)
    }

    func switchToChapter(_ chapter: Chapter, startAtPage: Int = 0, modelContext: ModelContext) async {
        flushReadingSession(modelContext: modelContext)
        currentChapter = chapter
        currentPageIndex = startAtPage
        await loadCurrentChapterPages(targetStartPage: startAtPage)
        persistProgress(modelContext: modelContext)
    }

    func persistStylePreferencesToManga(modelContext: ModelContext) {
        if let saved = fetchOrCreateSavedManga(modelContext: modelContext) {
            saved.preferredReadingModeRaw = readingMode.rawValue
            saved.preferredDirectionRaw = readingDirection.rawValue
            try? modelContext.save()
        }
    }

    func persistProgress(modelContext: ModelContext) {
        guard !pages.isEmpty else { return }
        let isAtLastPage = currentPageIndex >= (pages.count - 1)

        let targetKey = "\(manga.id)::\(currentChapter.id)"
        let descriptor = FetchDescriptor<ChapterProgressRecord>(
            predicate: #Predicate { $0.chapterKey == targetKey }
        )

        let progressRecord: ChapterProgressRecord
        if let existing = try? modelContext.fetch(descriptor).first {
            progressRecord = existing
        } else {
            progressRecord = ChapterProgressRecord(
                mangaId: manga.id,
                chapterId: currentChapter.id,
                chapterNumberText: currentChapter.numberText,
                chapterNumberValue: currentChapter.number,
                chapterTitle: currentChapter.title
            )
            modelContext.insert(progressRecord)
        }

        progressRecord.lastPageIndex = currentPageIndex
        progressRecord.totalPages = pages.count
        progressRecord.updatedAt = Date()
        if isAtLastPage {
            if !progressRecord.isCompleted {
                didMarkChapterCompletedInSession = true
            }
            progressRecord.isCompleted = true
        }

        if let saved = fetchOrCreateSavedManga(modelContext: modelContext) {
            saved.lastReadChapterId = currentChapter.id
            saved.lastReadChapterNumber = currentChapter.numberText
            saved.lastReadChapterTitle = currentChapter.title
            saved.lastReadPageIndex = currentPageIndex
            saved.lastReadTotalPages = pages.count
            saved.lastReadAt = Date()
            if saved.readingStatus == nil {
                saved.readingStatus = .reading
            }

            if isAtLastPage {
                if let chNum = currentChapter.number {
                    let intNum = max(1, Int(chNum.rounded(.down)))
                    if intNum > saved.chaptersRead {
                        saved.chaptersRead = intNum
                    }
                } else if didMarkChapterCompletedInSession {
                    saved.chaptersRead += 1
                }

                if let maxCh = saved.totalChapters, maxCh > 0, saved.chaptersRead >= maxCh {
                    saved.readingStatus = .completed
                }
            }
        }

        try? modelContext.save()
    }

    func flushReadingSession(modelContext: ModelContext) {
        let uniquePages = visitedPageIndices.count
        let elapsed = Int(Date().timeIntervalSince(sessionStartedAt))
        guard uniquePages > 0, elapsed >= 3 else { return }

        let session = ReadingSessionRecord(
            mangaId: manga.id,
            mangaTitle: manga.title,
            coverURLString: manga.coverURL?.absoluteString,
            categoryRaw: manga.category.rawValue,
            genres: manga.genres,
            chapterId: currentChapter.id,
            chapterLabel: currentChapter.shortLabel,
            pagesRead: uniquePages,
            chaptersCompleted: didMarkChapterCompletedInSession ? 1 : 0,
            durationSeconds: elapsed,
            startedAt: sessionStartedAt,
            endedAt: Date()
        )
        modelContext.insert(session)
        try? modelContext.save()

        visitedPageIndices.removeAll()
        didMarkChapterCompletedInSession = false
        sessionStartedAt = Date()
    }

    private func prefetchUpcomingPages(around index: Int) {
        guard !pages.isEmpty else { return }
        let upper = min(pages.count - 1, index + 3)
        guard index + 1 <= upper else { return }
        let urls = pages[(index + 1)...upper].compactMap { $0.remoteURL ?? $0.localFileURL }
        imageCache.prefetch(urls: urls)
    }

    private func fetchOrCreateSavedManga(modelContext: ModelContext) -> SavedManga? {
        let targetId = manga.id
        let descriptor = FetchDescriptor<SavedManga>(
            predicate: #Predicate { $0.mangaId == targetId }
        )
        if let found = try? modelContext.fetch(descriptor).first {
            return found
        }
        let created = SavedManga(manga: manga, readingStatus: .reading)
        modelContext.insert(created)
        return created
    }
}
