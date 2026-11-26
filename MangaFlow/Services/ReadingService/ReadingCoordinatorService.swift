import Foundation

protocol ReadingContentProvider {
    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage
    ) async throws -> (availability: ChapterFeedAvailability, resolvedMangaDexId: String?)

    func loadChapterPages(
        for chapter: Chapter,
        useDataSaver: Bool
    ) async throws -> [ChapterPage]
}

final class ReadingCoordinatorService: ReadingContentProvider {
    private let mangaDexReader: MangaDexReadingService
    private let localStore: LocalChapterStore

    init(
        mangaDexReader: MangaDexReadingService = MangaDexReadingService(),
        localStore: LocalChapterStore = .shared
    ) {
        self.mangaDexReader = mangaDexReader
        self.localStore = localStore
    }

    func loadChapterFeed(
        for manga: Manga,
        preferredLanguage: ContentLanguage = .russian
    ) async throws -> (availability: ChapterFeedAvailability, resolvedMangaDexId: String?) {
        let localChapters = localStore.listChapters(for: manga.id)

        if manga.source == .local {
            if localChapters.isEmpty {
                return (
                    .trackingOnly(
                        reason: "Для этого локального тайтла ещё не добавлены главы. Нажмите «Импорт», чтобы загрузить страницы на русском языке из файлов или папки.",
                        officialLinks: []
                    ),
                    nil
                )
            }
            return (.available(chapters: localChapters, matchedMangaDexTitle: nil), nil)
        }

        do {
            guard let resolved = try await mangaDexReader.resolveMangaDexEntry(
                for: manga,
                preferredLanguage: preferredLanguage
            ) else {
                if !localChapters.isEmpty {
                    return (.available(chapters: localChapters, matchedMangaDexTitle: nil), nil)
                }
                let reasonText: String
                if preferredLanguage == .russian {
                    if !manga.russianLicensors.isEmpty {
                        reasonText = "Главы на русском языке не размещены в открытом каталоге MangaDex (официальный издатель в РФ: \(manga.russianLicensors.joined(separator: ", "))). Вы можете отслеживать прогресс чтения или импортировать собственные офлайн-главы."
                    } else {
                        reasonText = "Перевод на русский язык не найден в открытых авторизованных источниках. Английские главы автоматически не подставляются."
                    }
                } else {
                    reasonText = "Главы на выбранном языке (\(preferredLanguage.displayName)) не найдены в открытых источниках."
                }
                return (
                    .unavailableInLanguage(
                        requestedLanguage: preferredLanguage,
                        reason: reasonText,
                        otherLanguages: [],
                        officialLinks: manga.externalLinks
                    ),
                    nil
                )
            }

            let remoteChapters = try await mangaDexReader.fetchChapters(
                mangaId: manga.id,
                mangaDexId: resolved.id,
                language: preferredLanguage
            )

            let combined = mergeChapters(local: localChapters, remote: remoteChapters)

            if combined.isEmpty {
                let allLangs = resolved.availableLanguages.isEmpty
                    ? await mangaDexReader.fetchAvailableLanguagesForManga(mangaDexId: resolved.id)
                    : resolved.availableLanguages
                let otherLangs = allLangs.filter { $0.lowercased() != preferredLanguage.rawValue.lowercased() }

                let noTranslationReason: String
                if preferredLanguage == .russian {
                    if !manga.russianLicensors.isEmpty {
                        noTranslationReason = "Главы на русском языке отсутствуют на MangaDex (лицензиар в РФ: \(manga.russianLicensors.joined(separator: ", "))). Другие языки автоматически не подставляются."
                    } else {
                        noTranslationReason = "Для этого тайтла пока нет доступных глав на русском языке на MangaDex. Английские главы не подставляются."
                    }
                } else {
                    noTranslationReason = "Главы на языке «\(preferredLanguage.displayName)» отсутствуют."
                }

                return (
                    .unavailableInLanguage(
                        requestedLanguage: preferredLanguage,
                        reason: noTranslationReason,
                        otherLanguages: otherLangs,
                        officialLinks: manga.externalLinks
                    ),
                    resolved.id
                )
            }

            let hasHostedOrLocal = combined.contains(where: \.isDirectlyReadableInApp)
            if hasHostedOrLocal {
                return (
                    .available(chapters: combined, matchedMangaDexTitle: resolved.matchedTitle),
                    resolved.id
                )
            } else {
                return (
                    .externalOnly(chapters: combined, officialLinks: manga.externalLinks),
                    resolved.id
                )
            }
        } catch let error as NetworkError where error.isOfflineError {
            if !localChapters.isEmpty {
                return (.available(chapters: localChapters, matchedMangaDexTitle: nil), manga.mangaDexId)
            }
            throw error
        }
    }

    func loadChapterPages(
        for chapter: Chapter,
        useDataSaver: Bool
    ) async throws -> [ChapterPage] {
        switch chapter.deliveryKind {
        case .localFiles:
            let pages = localStore.loadPages(mangaId: chapter.mangaId, chapterId: chapter.id)
            if pages.isEmpty {
                throw NetworkError.contentUnavailable("Локальные файлы страниц этой главы не найдены на устройстве.")
            }
            return pages
        case .hostedPages:
            return try await mangaDexReader.fetchChapterPages(
                chapterId: chapter.providerId,
                useDataSaver: useDataSaver
            )
        case .externalOfficialURL:
            throw NetworkError.contentUnavailable("Эта глава доступна только по внешней ссылке на сайте официального издателя.")
        }
    }

    private func mergeChapters(local: [Chapter], remote: [Chapter]) -> [Chapter] {
        if local.isEmpty { return remote }
        var combined = local + remote
        combined.sort { lhs, rhs in
            switch (lhs.number, rhs.number) {
            case let (l?, r?) where l != r:
                return l < r
            default:
                return lhs.numberText.localizedStandardCompare(rhs.numberText) == .orderedAscending
            }
        }
        return combined
    }
}
