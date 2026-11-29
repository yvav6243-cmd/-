import SwiftUI
import SwiftData

struct HomeView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \SavedManga.dateAdded, order: .reverse)
    private var savedManga: [SavedManga]

    @Query(sort: \MangaCollection.updatedAt, order: .reverse)
    private var collections: [MangaCollection]

    @State private var viewModel: HomeViewModel?
    @State private var resumingMangaId: String?
    @State private var navigationPath = NavigationPath()

    private var savedById: [String: SavedManga] {
        Dictionary(savedManga.map { ($0.mangaId, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var continueReadingItems: [SavedManga] {
        savedManga
            .filter { $0.readingStatus == .reading || ($0.chaptersRead > 0 && $0.readingStatus != .completed) }
            .sorted { ($0.lastReadAt ?? $0.dateAdded) > ($1.lastReadAt ?? $1.dateAdded) }
    }

    private var recentlyReadItems: [SavedManga] {
        savedManga
            .filter { $0.lastReadAt != nil }
            .sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
    }

    private var topUserGenres: [String] {
        var counts: [String: Int] = [:]
        for item in savedManga {
            let weight = item.isFavorite ? 3 : 1
            for genre in item.genres {
                counts[genre, default: 0] += weight
            }
        }
        return counts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                AdaptiveAppCanvas(accent: container.preferences.accentPalette.color)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                        welcomeBanner

                        if !continueReadingItems.isEmpty {
                            continueReadingSection
                        }

                        if let spotlight = viewModel?.spotlightManga {
                            featuredSpotlightCard(manga: spotlight)
                        }

                        if !recentlyReadItems.isEmpty {
                            recentlyReadSection
                        }

                        if !collections.isEmpty {
                            personalizedCollectionsSection
                        }

                        if let vm = viewModel {
                            if let error = vm.errorMessage, vm.trendingManga.isEmpty {
                                ErrorStateView(message: error) {
                                    Task {
                                        await vm.reload(
                                            preferredSource: container.preferences.preferredMetadataSource,
                                            language: container.preferences.contentLanguage,
                                            enabledProviders: container.preferences.enabledProviders,
                                            favoriteGenres: topUserGenres
                                        )
                                    }
                                }
                                .padding(.horizontal, DesignTokens.Spacing.md)
                            } else {
                                remoteCarouselSection(
                                    title: "Высший рейтинг на русском",
                                    subtitle: "Лучшие серии с проверенными русскими главами",
                                    items: vm.topRatedTitles,
                                    isLoading: vm.isLoading,
                                    seeAllAction: { container.jumpToDiscover() }
                                )

                                remoteCarouselSection(
                                    title: "В тренде: манга",
                                    subtitle: "Популярные японские серии с переводом на русский",
                                    items: vm.trendingManga,
                                    isLoading: vm.isLoading,
                                    seeAllAction: { container.jumpToDiscover(category: .manga) }
                                )

                                remoteCarouselSection(
                                    title: "Популярная манхва",
                                    subtitle: "Лучшие корейские вебтуны на русском языке",
                                    items: vm.popularManhwa,
                                    isLoading: vm.isLoading,
                                    seeAllAction: { container.jumpToDiscover(category: .manhwa) }
                                )

                                if !vm.popularManhua.isEmpty || vm.isLoading {
                                    remoteCarouselSection(
                                        title: "Популярная маньхуа",
                                        subtitle: "Избранные китайские серии на русском",
                                        items: vm.popularManhua,
                                        isLoading: vm.isLoading,
                                        seeAllAction: { container.jumpToDiscover(category: .manhua) }
                                    )
                                }

                                if !vm.completedClassics.isEmpty || vm.isLoading {
                                    remoteCarouselSection(
                                        title: "Завершённые шедевры",
                                        subtitle: "Законченные истории для чтения без ожидания",
                                        items: vm.completedClassics,
                                        isLoading: vm.isLoading,
                                        seeAllAction: { container.jumpToDiscover() }
                                    )
                                }

                                remoteCarouselSection(
                                    title: "Рекомендации для вас",
                                    subtitle: topUserGenres.isEmpty
                                        ? "Высокооценённые тайтлы русскоязычного каталога"
                                        : "По вашим жанрам: \(topUserGenres.joined(separator: ", "))",
                                    items: vm.recommendedTitles,
                                    isLoading: vm.isLoading,
                                    seeAllAction: { container.jumpToDiscover(genre: topUserGenres.first) }
                                )

                                remoteCarouselSection(
                                    title: "Свежие обновления глав",
                                    subtitle: "Недавно загруженные главы на русском языке",
                                    items: vm.recentlyUpdatedTitles,
                                    isLoading: vm.isLoading,
                                    seeAllAction: { container.jumpToDiscover() }
                                )
                            }
                        }
                    }
                    .padding(.vertical, DesignTokens.Spacing.sm)
                    .padding(.bottom, DesignTokens.Spacing.xl)
                }
            }
            .navigationTitle("MangaFlow")
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
            .navigationDestination(for: CollectionRoute.self) { route in
                if let collection = collections.first(where: { $0.id == route.id }) {
                    CollectionDetailView(collection: collection)
                }
            }
            .refreshable {
                await viewModel?.reload(
                    preferredSource: container.preferences.preferredMetadataSource,
                    language: container.preferences.contentLanguage,
                    enabledProviders: container.preferences.enabledProviders,
                    favoriteGenres: topUserGenres
                )
            }
            .task(id: "\(container.preferences.preferredChapterLanguage)|\(container.preferences.enabledProviderRawValues.joined(separator: ","))") {
                if viewModel == nil {
                    viewModel = HomeViewModel(mangaService: container.mangaService)
                }
                await viewModel?.loadIfNeeded(
                    preferredSource: container.preferences.preferredMetadataSource,
                    language: container.preferences.contentLanguage,
                    enabledProviders: container.preferences.enabledProviders,
                    favoriteGenres: topUserGenres
                )
            }
        }
    }

    private var welcomeBanner: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.16))
                    .frame(width: 46, height: 46)
                Circle()
                    .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.67)
                    .frame(width: 46, height: 46)
                Image(systemName: container.preferences.avatarSymbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text("Привет, \(container.preferences.displayName)")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    StatusBadge(
                        text: container.preferences.contentLanguage.shortBadge,
                        tint: .accentColor
                    )
                }
                Text(summarySubtitle)
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Haptics.selection()
                container.jumpToDiscover()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .ios27Chip(isSelected: false)
            }
            .buttonStyle(.liquidGlassPress)
        }
        .padding(14)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle, tint: .accentColor)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private func featuredSpotlightCard(manga: Manga) -> some View {
        NavigationLink(value: manga) {
            HStack(spacing: 16) {
                CachedAsyncImage(url: manga.coverURL, contentMode: .fill) {
                    DefaultCoverPlaceholder(title: manga.title)
                }
                .frame(width: 96, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.67)
                }
                .shadow(color: .black.opacity(0.20), radius: 10, x: 0, y: 5)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text("ВЫБОР КАТАЛОГА")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(Color.accentColor)
                        Spacer(minLength: 4)
                        if let rating = manga.formattedRating {
                            HStack(spacing: 2.5) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.yellow)
                                Text(rating)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                            }
                        }
                    }

                    Text(manga.title)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    FlowLayout(spacing: 5, lineSpacing: 5) {
                        TranslationStatusPill(status: manga.russianTranslationStatus, compact: false)
                        StatusBadge(text: manga.category.displayName, tint: .secondary)
                    }

                    if manga.hasRussianSynopsis && !manga.synopsis.isEmpty {
                        Text(manga.synopsis)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else if let enSyn = manga.englishSynopsis, !enSyn.isEmpty {
                        Text(enSyn)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else if !manga.genres.isEmpty {
                        Text(manga.genres.prefix(3).joined(separator: " • "))
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(14)
            .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .regular, tint: .accentColor)
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
        .buttonStyle(.liquidGlassPress)
    }

    private var summarySubtitle: String {
        let activeCount = continueReadingItems.count
        let totalCh = savedManga.reduce(0) { $0 + $1.chaptersRead }
        if activeCount > 0 {
            return "Читаете: \(activeCount) • Прочитано глав: \(totalCh)"
        }
        return "6 источников каталога • приоритет русского перевода"
    }

    private var continueReadingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Продолжить чтение",
                subtitle: "Вернитесь к последней странице",
                actionTitle: "Библиотека",
                action: { container.selectedTab = .library }
            )
            .padding(.horizontal, DesignTokens.Spacing.md)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(continueReadingItems.prefix(8)) { item in
                        ContinueReadingCard(
                            saved: item,
                            isResuming: resumingMangaId == item.mangaId,
                            onIncrementChapter: {
                                incrementChapterProgress(for: item)
                            },
                            onResumeReader: {
                                Task { await resumeReading(for: item) }
                            }
                        )
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
            }
        }
    }

    private var recentlyReadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Недавно прочитанное",
                subtitle: "Последние открытые тайтлы"
            )
            .padding(.horizontal, DesignTokens.Spacing.md)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(recentlyReadItems.prefix(10)) { saved in
                        NavigationLink(value: saved.toDomainManga()) {
                            MangaPosterCard(
                                manga: saved.toDomainManga(),
                                savedRecord: saved,
                                fixedWidth: 126
                            )
                        }
                        .buttonStyle(.liquidGlassPress)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
            }
        }
    }

    private var personalizedCollectionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Персональные коллекции",
                subtitle: "Ваши тематические подборки",
                actionTitle: "Все",
                action: { container.selectedTab = .library }
            )
            .padding(.horizontal, DesignTokens.Spacing.md)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(collections) { collection in
                        NavigationLink(value: CollectionRoute(id: collection.id)) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.15))
                                        .frame(width: 42, height: 42)
                                    Image(systemName: collection.iconSymbol)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(collection.name)
                                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(collection.items.count) тайтлов")
                                        .font(.mfCaption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
                        }
                        .buttonStyle(.liquidGlassPress)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
            }
        }
    }

    @ViewBuilder
    private func remoteCarouselSection(
        title: String,
        subtitle: String,
        items: [Manga],
        isLoading: Bool,
        seeAllAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: title,
                subtitle: subtitle,
                actionTitle: "Все",
                action: seeAllAction
            )
            .padding(.horizontal, DesignTokens.Spacing.md)

            if items.isEmpty && isLoading {
                PosterSkeletonRow()
            } else if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { manga in
                            NavigationLink(value: manga) {
                                MangaPosterCard(
                                    manga: manga,
                                    savedRecord: savedById[manga.id],
                                    fixedWidth: 136
                                )
                            }
                            .buttonStyle(.liquidGlassPress)
                        }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                }
            }
        }
    }

    private func incrementChapterProgress(for saved: SavedManga) {
        Haptics.impact(.light)
        let nextChapter = saved.chaptersRead + 1
        if let maxCh = saved.totalChapters, maxCh > 0, nextChapter >= maxCh {
            saved.chaptersRead = maxCh
            saved.readingStatus = .completed
        } else {
            saved.chaptersRead = nextChapter
            if saved.readingStatus == nil {
                saved.readingStatus = .reading
            }
        }
        saved.lastReadAt = Date()

        let session = ReadingSessionRecord(
            mangaId: saved.mangaId,
            mangaTitle: saved.title,
            coverURLString: saved.coverURLString,
            categoryRaw: saved.categoryRaw,
            genres: saved.genres,
            chapterId: "manual-\(nextChapter)",
            chapterLabel: "Гл. \(nextChapter)",
            pagesRead: 22,
            chaptersCompleted: 1,
            durationSeconds: 360,
            startedAt: Date().addingTimeInterval(-360)
        )
        modelContext.insert(session)
        try? modelContext.save()
    }

    private func resumeReading(for saved: SavedManga) async {
        resumingMangaId = saved.mangaId
        defer { resumingMangaId = nil }

        let domainManga = saved.toDomainManga()
        do {
            let feedResult = try await container.readingService.loadChapterFeed(
                for: domainManga,
                preferredLanguage: container.preferences.contentLanguage,
                enabledProviders: container.preferences.enabledProviders
            )
            let availability = feedResult.availability
            let resolvedDexId = feedResult.resolvedMangaDexId
            if let resolvedDexId, saved.mangaDexId != resolvedDexId {
                saved.mangaDexId = resolvedDexId
                try? modelContext.save()
            }

            if case .available(let chapters, _) = availability {
                let groups = ChapterDeduplicationEngine.buildChapterGroups(
                    from: chapters,
                    preferredLanguage: container.preferences.contentLanguage,
                    preferredGroupKey: saved.preferredTranslationGroupKey,
                    perChapterSelection: saved.chapterTranslationOverrides
                )
                let deduplicatedReadable = groups.compactMap { group in
                    if group.selectedChapter.isDirectlyReadableInApp {
                        return group.selectedChapter
                    }
                    return group.translations.first(where: \.isDirectlyReadableInApp)
                }
                if let lastId = saved.lastReadChapterId,
                   let matchGroup = groups.first(where: { g in g.translations.contains(where: { $0.id == lastId }) }) {
                    let targetChapter = matchGroup.selectedChapter.isDirectlyReadableInApp
                        ? matchGroup.selectedChapter
                        : (matchGroup.translations.first(where: \.isDirectlyReadableInApp) ?? matchGroup.selectedChapter)
                    let resolvedStart = ResolvedChapterProgress(
                        isCompleted: false,
                        lastPageIndex: max(0, saved.lastReadPageIndex),
                        totalPages: max(0, saved.lastReadTotalPages),
                        updatedAt: saved.lastReadAt,
                        sourceChapterId: lastId
                    ).mappedStartPage(for: targetChapter)
                    container.presentReader(
                        ReaderLaunchContext(
                            manga: domainManga,
                            initialChapter: targetChapter,
                            allChapters: deduplicatedReadable,
                            startPageIndex: max(0, resolvedStart)
                        )
                    )
                    return
                } else if let nextTarget = deduplicatedReadable.first(where: { ($0.number ?? 1) > Double(saved.chaptersRead) }) ?? deduplicatedReadable.first {
                    container.presentReader(
                        ReaderLaunchContext(
                            manga: domainManga,
                            initialChapter: nextTarget,
                            allChapters: deduplicatedReadable,
                            startPageIndex: 0
                        )
                    )
                    return
                }
            }
        } catch {
            // Fall through to opening details if network chapter stream is unavailable
        }
        navigationPath.append(domainManga)
    }
}

private struct ContinueReadingCard: View {
    let saved: SavedManga
    let isResuming: Bool
    let onIncrementChapter: () -> Void
    let onResumeReader: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: saved.toDomainManga()) {
                CachedAsyncImage(url: saved.coverURL, contentMode: .fill) {
                    DefaultCoverPlaceholder(title: saved.title)
                }
                .frame(width: 72, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(value: saved.toDomainManga()) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(saved.title)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(resumeSubtitle)
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)

                if let total = saved.totalChapters, total > 0 {
                    ProgressView(value: saved.progressFraction)
                        .tint(Color.accentColor)
                }

                HStack(spacing: 8) {
                    Button(action: onResumeReader) {
                        HStack(spacing: 5) {
                            if isResuming {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            Text("Читать")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6.5)
                        .ios27Chip(isSelected: true)
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled(isResuming)

                    Button(action: onIncrementChapter) {
                        Text("+1 гл.")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .ios27Chip(isSelected: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(width: 292, alignment: .leading)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .regular)
    }

    private var resumeSubtitle: String {
        if let chNum = saved.lastReadChapterNumber, !chNum.isEmpty {
            if saved.lastReadTotalPages > 0 {
                return "Гл. \(chNum) • Стр. \(saved.lastReadPageIndex + 1)/\(saved.lastReadTotalPages)"
            }
            return "Остановились на гл. \(chNum)"
        }
        return saved.progressLabel
    }
}
