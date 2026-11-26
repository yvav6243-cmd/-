import Foundation
import Observation

enum TranslationGroupSelection: Hashable {
    case deduplicatedPrimary
    case allReleases
    case specificGroup(String)

    var displayLabel: String {
        switch self {
        case .deduplicatedPrimary: return "По порядку (основной)"
        case .allReleases: return "Все варианты перевода"
        case .specificGroup(let name): return name
        }
    }
}

@MainActor
@Observable
final class MangaDetailViewModel {
    var manga: Manga
    var selectedLanguage: ContentLanguage
    var groupSelection: TranslationGroupSelection = .deduplicatedPrimary
    var isLoadingMetadata = false
    var isLoadingChapters = false
    var chapterAvailability: ChapterFeedAvailability? = nil
    var chapterErrorMessage: String? = nil
    var sortChaptersDescending = true

    private let mangaService: CompositeMangaService
    private let readingService: ReadingCoordinatorService
    private var hasLoadedOnce = false

    init(
        manga: Manga,
        initialLanguage: ContentLanguage = .russian,
        mangaService: CompositeMangaService,
        readingService: ReadingCoordinatorService
    ) {
        self.manga = manga
        self.selectedLanguage = initialLanguage
        self.mangaService = mangaService
        self.readingService = readingService
    }

    private var allRawChaptersAscending: [Chapter] {
        switch chapterAvailability {
        case .available(let chapters, _), .externalOnly(let chapters, _):
            return chapters
        case .unavailableInLanguage, .trackingOnly, .none:
            return []
        }
    }

    var availableTranslationGroups: [String] {
        allRawChaptersAscending.compactMap(\.scanlationGroup).uniqued()
    }

    var orderedFilteredChaptersAscending: [Chapter] {
        let raw = allRawChaptersAscending
        guard !raw.isEmpty else { return [] }

        switch groupSelection {
        case .allReleases:
            return raw
        case .specificGroup(let groupName):
            return raw.filter { $0.scanlationGroup == groupName }
        case .deduplicatedPrimary:
            var seenKeys: [String: Chapter] = [:]
            var keyOrder: [String] = []
            for ch in raw {
                let key = ch.numberText.isEmpty ? ch.id : "num-\(ch.numberText)"
                if let existing = seenKeys[key] {
                    if !existing.isDirectlyReadableInApp && ch.isDirectlyReadableInApp {
                        seenKeys[key] = ch
                    } else if existing.isDirectlyReadableInApp == ch.isDirectlyReadableInApp,
                              (ch.pageCount ?? 0) > (existing.pageCount ?? 0) {
                        seenKeys[key] = ch
                    }
                } else {
                    seenKeys[key] = ch
                    keyOrder.append(key)
                }
            }
            return keyOrder.compactMap { seenKeys[$0] }
        }
    }

    var displayedChapters: [Chapter] {
        let asc = orderedFilteredChaptersAscending
        return sortChaptersDescending ? Array(asc.reversed()) : asc
    }

    var orderedReadableChaptersAscending: [Chapter] {
        orderedFilteredChaptersAscending.filter(\.isDirectlyReadableInApp)
    }

    func loadAllIfNeeded() async -> String? {
        guard !hasLoadedOnce else { return manga.mangaDexId }
        hasLoadedOnce = true
        return await reload()
    }

    func changeLanguage(_ newLanguage: ContentLanguage) async {
        guard selectedLanguage != newLanguage else { return }
        selectedLanguage = newLanguage
        groupSelection = .deduplicatedPrimary
        _ = await reloadChaptersOnly()
    }

    func reload() async -> String? {
        isLoadingMetadata = true
        isLoadingChapters = true
        chapterErrorMessage = nil

        if let detailed = try? await mangaService.fetchMangaDetails(manga) {
            self.manga = detailed
        }
        isLoadingMetadata = false

        return await reloadChaptersOnly()
    }

    func reloadChaptersOnly() async -> String? {
        isLoadingChapters = true
        chapterErrorMessage = nil
        var resolvedDexId: String? = manga.mangaDexId

        do {
            let result = try await readingService.loadChapterFeed(
                for: manga,
                preferredLanguage: selectedLanguage
            )
            self.chapterAvailability = result.availability
            resolvedDexId = result.resolvedMangaDexId ?? manga.mangaDexId
        } catch {
            self.chapterErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        isLoadingChapters = false
        return resolvedDexId
    }
}
