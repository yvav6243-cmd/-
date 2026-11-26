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
        Dictionary(uniqueKeysWithValues: savedManga.map { ($0.mangaId, $0) })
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                    welcomeBanner

                    if !continueReadingItems.isEmpty {
                        continueReadingSection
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
                                        favoriteGenres: topUserGenres
                                    )
                                }
                            }
                            .padding(.horizontal, DesignTokens.Spacing.md)
                        } else {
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
                .padding(.bottom, DesignTokens.Spacing.lg)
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
                    favoriteGenres: topUserGenres
                )
            }
            .task(id: container.preferences.preferredChapterLanguage) {
                if viewModel == nil {
                    viewModel = HomeViewModel(mangaService: container.mangaService)
                }
                await viewModel?.loadIfNeeded(
                    preferredSource: container.preferences.preferredMetadataSource,
                    language: container.preferences.contentLanguage,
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
                Image(systemName: container.preferences.avatarSymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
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
                container.jumpToDiscover()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle, tint: .accentColor)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var summarySubtitle: String {
        let activeCount = continueReadingItems.count
        let totalCh = savedManga.reduce(0) { $0 + $1.chaptersRead }
        if activeCount > 0 {
            return "Читаете: \(activeCount) • Прочитано глав: \(totalCh)"
        }
        return "Библиотека манги, манхвы и маньхуа на русском"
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
                                fixedWidth: 124
                            )
                        }
                        .buttonStyle(.plain)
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
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.16))
                                        .frame(width: 42, height: 42)
                                    Image(systemName: collection.iconSymbol)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(collection.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(collection.items.count) тайтлов")
                                        .font(.mfCaption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle)
                        }
                        .buttonStyle(.plain)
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
                            .buttonStyle(.plain)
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
            let (availability, resolvedDexId) = try await container.readingService.loadChapterFeed(
                for: domainManga,
                preferredLanguage: container.preferences.contentLanguage
            )
            if let resolvedDexId, saved.mangaDexId != resolvedDexId {
                saved.mangaDexId = resolvedDexId
                try? modelContext.save()
            }

            if case .available(let chapters, _) = availability {
                let readable = chapters.filter(\.isDirectlyReadableInApp)
                if let lastId = saved.lastReadChapterId,
                   let match = readable.first(where: { $0.id == lastId }) {
                    container.presentReader(
                        ReaderLaunchContext(
                            manga: domainManga,
                            initialChapter: match,
                            allChapters: readable,
                            startPageIndex: max(0, saved.lastReadPageIndex)
                        )
                    )
                    return
                } else if let nextTarget = readable.first(where: { ($0.number ?? 1) > Double(saved.chaptersRead) }) ?? readable.first {
                    container.presentReader(
                        ReaderLaunchContext(
                            manga: domainManga,
                            initialChapter: nextTarget,
                            allChapters: readable,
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
                .frame(width: 72, height: 102)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(value: saved.toDomainManga()) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(saved.title)
                            .font(.system(size: 15, weight: .semibold))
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
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.gradient, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isResuming)

                    Button(action: onIncrementChapter) {
                        Text("+1 гл.")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(width: 288, alignment: .leading)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .regular)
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
