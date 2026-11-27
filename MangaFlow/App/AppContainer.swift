import Foundation
import Observation

enum MainTab: String, CaseIterable, Identifiable {
    case home
    case discover
    case library
    case statistics
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Главная"
        case .discover: return "Обзор"
        case .library: return "Библиотека"
        case .statistics: return "Статистика"
        case .profile: return "Профиль"
        }
    }

    var icon: String {
        switch self {
        case .home: return "sparkles.rectangle.stack"
        case .discover: return "safari"
        case .library: return "books.vertical"
        case .statistics: return "chart.bar.xaxis"
        case .profile: return "person.crop.circle"
        }
    }
}

struct ReaderLaunchContext: Identifiable, Hashable {
    var id: String { "\(manga.id)::\(initialChapter.id)" }
    let manga: Manga
    let initialChapter: Chapter
    let allChapters: [Chapter]
    let startPageIndex: Int
}

@MainActor
@Observable
final class AppContainer {
    let preferences: AppPreferences
    let mangaService: CompositeMangaService
    let readingService: ReadingCoordinatorService
    let imageCache: ImageCacheService
    let localStore: LocalChapterStore

    var selectedTab: MainTab = .home
    var pendingDiscoverGenre: String? = nil
    var pendingDiscoverCategory: MangaCategory? = nil
    var activeReaderContext: ReaderLaunchContext? = nil

    init(
        preferences: AppPreferences? = nil,
        mangaService: CompositeMangaService = CompositeMangaService(),
        readingService: ReadingCoordinatorService = ReadingCoordinatorService(),
        imageCache: ImageCacheService = .shared,
        localStore: LocalChapterStore = .shared
    ) {
        self.preferences = preferences ?? .shared
        self.mangaService = mangaService
        self.readingService = readingService
        self.imageCache = imageCache
        self.localStore = localStore
    }

    func jumpToDiscover(genre: String? = nil, category: MangaCategory? = nil) {
        pendingDiscoverGenre = genre
        pendingDiscoverCategory = category
        selectedTab = .discover
    }

    func presentReader(_ context: ReaderLaunchContext) {
        activeReaderContext = context
    }
}
