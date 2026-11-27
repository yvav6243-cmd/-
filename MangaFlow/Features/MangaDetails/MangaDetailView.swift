import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct MangaDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    let initialManga: Manga

    @Query private var allSaved: [SavedManga]
    @Query private var allChapterProgress: [ChapterProgressRecord]
    @Query(sort: \ReadingSessionRecord.endedAt, order: .reverse)
    private var allSessions: [ReadingSessionRecord]

    @State private var viewModel: MangaDetailViewModel?
    @State private var isDescriptionExpanded = false
    @State private var showOriginalFallbackSynopsis = false
    @State private var collectionTargetRecord: SavedManga?
    @State private var translationPickerGroup: ChapterGroup?
    @State private var showImportChapterSheet = false
    @State private var showCoverPreview = false
    @State private var showManualChapterAlert = false
    @State private var manualChapterInput = ""

    init(manga: Manga) {
        self.initialManga = manga
    }

    private var activeManga: Manga {
        viewModel?.manga ?? initialManga
    }

    private var savedRecord: SavedManga? {
        allSaved.first(where: { $0.mangaId == activeManga.id })
    }

    private var mangaProgressRecords: [ChapterProgressRecord] {
        allChapterProgress.filter { $0.mangaId == activeManga.id }
    }

    private var mangaSessions: [ReadingSessionRecord] {
        allSessions.filter { $0.mangaId == activeManga.id }
    }

    var body: some View {
        ZStack {
            AdaptiveAppCanvas(accent: container.preferences.accentPalette.color)

            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                    heroHeaderSection
                    actionButtonsBar
                    metadataStatsStrip
                    translationAvailabilityCard
                    trackerCardSection
                    synopsisSection
                    genresAndCreatorsSection
                    chaptersSection

                    if !mangaSessions.isEmpty {
                        mangaReadingHistorySection
                    }
                }
                .padding(.bottom, DesignTokens.Spacing.xl)
            }
            .refreshable {
                if let vm = viewModel {
                    _ = await vm.reload(forceRefresh: true)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    toggleFavorite()
                } label: {
                    Image(systemName: (savedRecord?.isFavorite ?? false) ? "heart.fill" : "heart")
                        .foregroundStyle((savedRecord?.isFavorite ?? false) ? .pink : .primary)
                }

                Button {
                    let record = ensureSavedRecord()
                    try? modelContext.save()
                    collectionTargetRecord = record
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .sheet(item: $collectionTargetRecord) { record in
            CollectionPickerSheet(savedManga: record)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $translationPickerGroup) { group in
            if let vm = viewModel {
                let currentGroup = vm.deduplicatedGroupsAscending.first(where: { $0.id == group.id }) ?? group
                ChapterTranslationPickerSheet(
                    group: currentGroup,
                    progress: resolvedProgress(for: currentGroup),
                    defaultTeamKey: vm.preferredTeamKey,
                    onSelectForChapter: { chosen in
                        selectTranslation(chosen, for: currentGroup, vm: vm)
                    },
                    onSetDefaultTeam: { chosen in
                        setDefaultTranslationTeam(from: chosen, vm: vm)
                    },
                    onClearDefaultTeam: {
                        clearDefaultTranslationTeam(vm: vm)
                    },
                    onOpenChapter: { chosen in
                        openChapterInReader(chosen, group: currentGroup)
                    }
                )
                .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showImportChapterSheet) {
            LocalChapterImportSheet(manga: activeManga) {
                let record = ensureSavedRecord()
                if record.readingStatus == nil {
                    record.readingStatus = .reading
                }
                try? modelContext.save()
                Task {
                    _ = await viewModel?.reloadChaptersOnly()
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCoverPreview) {
            CoverArtworkPreviewSheet(manga: activeManga)
        }
        .alert("Указать прочитанные главы", isPresented: $showManualChapterAlert) {
            TextField("Количество глав", text: $manualChapterInput)
                .keyboardType(.numberPad)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                if let value = Int(manualChapterInput), value >= 0 {
                    let record = ensureSavedRecord()
                    record.chaptersRead = value
                    record.lastReadAt = Date()
                    if record.readingStatus == nil && value > 0 {
                        record.readingStatus = .reading
                    }
                    try? modelContext.save()
                }
            }
        }
        .task {
            if viewModel == nil {
                viewModel = MangaDetailViewModel(
                    manga: initialManga,
                    initialLanguage: container.preferences.contentLanguage,
                    savedPreferenceKey: savedRecord?.preferredTranslationGroupKey,
                    savedPreferenceName: savedRecord?.preferredTranslationGroupName,
                    savedChapterOverrides: savedRecord?.chapterTranslationOverrides ?? [:],
                    enabledProviders: container.preferences.enabledProviders,
                    mangaService: container.mangaService,
                    readingService: container.readingService
                )
            }
            if let vm = viewModel {
                vm.enabledProviders = container.preferences.enabledProviders
                let dexId = await vm.loadAllIfNeeded()
                if let existing = savedRecord {
                    existing.updateMetadata(from: vm.manga)
                    if let dexId { existing.mangaDexId = dexId }
                    try? modelContext.save()
                }
                // Warm up next unread chapter metadata + first 2 pages in background for instant opening
                if container.preferences.preloadNextChapterEnabled,
                   let nextGroup = nextUnreadChapterGroup,
                   nextGroup.selectedChapter.isDirectlyReadableInApp {
                    let targetCh = nextGroup.selectedChapter
                    let service = container.readingService
                    let cache = container.imageCache
                    let saver = container.preferences.useDataSaverImages
                    Task.detached(priority: .utility) {
                        await service.warmChapter(targetCh, useDataSaver: saver, imageCache: cache, prefetchFirstPages: 2)
                    }
                }
            }
        }
    }

    // MARK: - Sections

    private var heroHeaderSection: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                CachedAsyncImage(url: activeManga.bannerURL ?? activeManga.coverURL, contentMode: .fill) {
                    Color.secondary.opacity(0.15)
                }
                .frame(height: 262)
                .clipped()
                .blur(radius: activeManga.bannerURL == nil ? 22 : 7)
                .opacity(0.85)

                LinearGradient(
                    stops: [
                        .init(color: Color(.systemGroupedBackground).opacity(0.12), location: 0.0),
                        .init(color: Color(.systemGroupedBackground).opacity(0.72), location: 0.65),
                        .init(color: Color(.systemGroupedBackground), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(height: 262)

            HStack(alignment: .bottom, spacing: 16) {
                Button {
                    showCoverPreview = true
                } label: {
                    CachedAsyncImage(url: activeManga.coverURL, contentMode: .fill) {
                        DefaultCoverPlaceholder(title: activeManga.title)
                    }
                    .frame(width: 118, height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.36), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.28), radius: 14, x: 0, y: 7)
                }
                .buttonStyle(.liquidGlassPress)

                VStack(alignment: .leading, spacing: 6) {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        StatusBadge(text: activeManga.category.displayName, tint: .accentColor)
                        StatusBadge(text: activeManga.status.displayName, tint: .secondary)
                        if let titleLangBadge = activeManga.displayTitleLanguage.detailBadgeText {
                            StatusBadge(
                                text: titleLangBadge,
                                tint: activeManga.isOriginalOnlyTitle ? .orange : .secondary
                            )
                        }
                    }

                    Text(activeManga.title)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(3)

                    if let secondary = activeManga.secondaryDisplayTitle {
                        Text(secondary)
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(activeManga.creatorLine)
                        .font(.mfSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 10) {
            if let nextGroup = nextUnreadChapterGroup {
                Button {
                    openChapterInReader(nextGroup.selectedChapter, group: nextGroup)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book.pages.fill")
                        Text(resumeButtonLabel(for: nextGroup))
                            .fontWeight(.semibold)
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .ios27Chip(isSelected: true)
                }
                .buttonStyle(.liquidGlassPress)
            }

            Menu {
                ForEach(LibraryReadingStatus.allCases) { status in
                    Button {
                        Haptics.selection()
                        let record = ensureSavedRecord()
                        record.readingStatus = status
                        try? modelContext.save()
                    } label: {
                        Label(
                            status.displayName,
                            systemImage: savedRecord?.readingStatus == status ? "checkmark" : status.icon
                        )
                    }
                }

                if savedRecord?.readingStatus != nil {
                    Divider()
                    Button(role: .destructive) {
                        savedRecord?.readingStatus = nil
                        try? modelContext.save()
                    } label: {
                        Label("Убрать статус чтения", systemImage: "xmark.circle")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: savedRecord?.readingStatus?.icon ?? "plus.circle.fill")
                    Text(savedRecord?.readingStatus?.displayName ?? "В библиотеку")
                        .fontWeight(.semibold)
                }
                .font(.system(size: 14))
                .foregroundStyle(savedRecord?.readingStatus != nil ? Color.accentColor : .primary)
                .frame(maxWidth: nextUnreadChapterGroup == nil ? .infinity : nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .ios27Glass(cornerRadius: DesignTokens.Radius.pill, prominence: .subtle)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var metadataStatsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                metadataStatPill(
                    label: "Рейтинг",
                    value: activeManga.formattedRating.map { "★ \($0)" } ?? "—"
                )
                metadataStatPill(
                    label: "Главы",
                    value: effectiveTotalChapters.map(String.init) ?? "Выходит"
                )
                metadataStatPill(
                    label: "Год",
                    value: activeManga.releaseYear.map(String.init) ?? "—"
                )
                metadataStatPill(
                    label: "Тип",
                    value: activeManga.category.displayName
                )
                metadataStatPill(
                    label: "Язык глав",
                    value: (viewModel?.selectedLanguage ?? .russian).displayName
                )
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private func metadataStatPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.mfMicro)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle)
    }

    @ViewBuilder
    private var translationAvailabilityCard: some View {
        let activeStatus = viewModel?.chapterSummary?.translationStatus ?? activeManga.russianTranslationStatus

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Статус перевода и каталог глав", systemImage: "globe.europe.africa.fill")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                if viewModel?.isLoadingChapters == true || viewModel?.isRefreshingChapters == true {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    TranslationStatusPill(status: activeStatus, compact: false)
                }
            }

            if let summary = viewModel?.chapterSummary {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Доступно глав")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                        if let totalKnown = summary.providerReportedTotalChapters, totalKnown > 0 {
                            Text("\(summary.totalUniqueChapters) / \(totalKnown) (\(summary.language.shortBadge))")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        } else {
                            Text("\(summary.totalUniqueChapters) гл. (\(summary.language.shortBadge))")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        if summary.providerReportedReleaseCount > summary.totalUniqueChapters {
                            Text("\(summary.providerReportedReleaseCount) релизов • \(summary.pagesFetched) стр. API")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let latest = summary.latestChapterNumberText {
                        Divider().frame(height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Последняя глава")
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                            Text("Гл. \(latest)")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            if let src = summary.latestChapterSource {
                                Text(src.displayName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    if !summary.translationGroups.isEmpty {
                        Divider().frame(height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Команды")
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                            Text("\(summary.translationGroups.count)")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            if summary.decimalAndSpecialCount > 0 {
                                Text("+\(summary.decimalAndSpecialCount) доп./спец.")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // Honest partial catalog / missing chapters / pagination diagnostics
                if summary.failedPageCount > 0 {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text("Не удалось загрузить \(summary.failedPageCount) стр. списка глав от источника. Нажмите «Обновить» для повторной загрузки.")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                    .padding(9)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if summary.isTruncatedByProviderLimit {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text("Источник ограничивает выдачу API (\(summary.providerReportedReleaseCount) релизов). Загружены начальные и новейшие главы.")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                    .padding(9)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if summary.isPartialCatalog && summary.missingRegularChapterCount > 0 && summary.totalUniqueChapters > 0 {
                    let sourceNames = summary.contentSources.isEmpty
                        ? "MangaDex"
                        : summary.contentSources.map(\.displayName).joined(separator: ", ")
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                        Text("Неполный каталог у источника (\(sourceNames)): в диапазоне отсутствует около \(summary.missingRegularChapterCount) гл. Все доступные \(summary.totalUniqueChapters) гл. загружены полностью (\(summary.pagesFetched) стр. API).")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                    .padding(9)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let latestTeam = summary.latestChapterTeam, let latestNum = summary.latestChapterNumberText {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        let pubSuffix = summary.latestChapterPublishedAt.map { " • \(DateFormatters.relativeString(from: $0))" } ?? ""
                        Text("Крайняя: Гл. \(latestNum) — \(latestTeam)\(pubSuffix)")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("Метаданные: \(activeManga.contributingSources.map(\.shortBadgeName).joined(separator: " • "))")
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let summary = viewModel?.chapterSummary {
                    Text("Пров. \(DateFormatters.relativeString(from: summary.lastRefreshedAt))")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            if let platforms = viewModel?.multiSourceReport?.authorizedPlatforms, !platforms.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(platforms.prefix(6)) { platform in
                            if let url = URL(string: platform.url) {
                                Link(destination: url) {
                                    HStack(spacing: 4) {
                                        Text(platform.platformName)
                                        Text(platform.languageBadge)
                                            .font(.system(size: 9, weight: .bold))
                                            .opacity(0.75)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .font(.mfMicro)
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(Color.accentColor.opacity(0.10), in: Capsule(style: .continuous))
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(15)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var trackerCardSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Прогресс чтения", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))

                Spacer()

                Button {
                    manualChapterInput = String(savedRecord?.chaptersRead ?? 0)
                    showManualChapterAlert = true
                } label: {
                    Text("Изменить вручную")
                        .font(.mfCaption)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Отмечено")
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                    Text(progressSummaryText)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        adjustChaptersRead(by: -1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .ios27Chip(isSelected: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled((savedRecord?.chaptersRead ?? 0) <= 0)

                    Button {
                        adjustChaptersRead(by: 1)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                            Text("1 гл.")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .ios27Chip(isSelected: true)
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }

            if let maxCh = effectiveTotalChapters, maxCh > 0 {
                ProgressView(
                    value: min(1.0, Double(savedRecord?.chaptersRead ?? 0) / Double(maxCh))
                )
                .tint(Color.accentColor)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Ваша оценка")
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)

                StarRatingControl(
                    rating: Binding(
                        get: { savedRecord?.personalRating },
                        set: { newValue in
                            let record = ensureSavedRecord()
                            record.personalRating = newValue
                            try? modelContext.save()
                        }
                    )
                )
            }

            if let record = savedRecord, !record.collections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(record.collections) { col in
                            Label(col.name, systemImage: col.iconSymbol)
                                .font(.mfMicro)
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(16)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .regular)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var synopsisSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Описание")

            if activeManga.hasRussianSynopsis && !activeManga.synopsis.isEmpty {
                Text(activeManga.synopsis)
                    .font(container.preferences.useEditorialDescriptionFont ? .mfEditorialBody : .mfBody)
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineSpacing(4)
                    .lineLimit(isDescriptionExpanded ? nil : 4)

                if activeManga.synopsis.count > 200 {
                    Button {
                        withAnimation(.snappy) {
                            isDescriptionExpanded.toggle()
                        }
                    } label: {
                        Text(isDescriptionExpanded ? "Свернуть" : "Читать полностью")
                            .font(.mfSubtitle)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            } else if let enSynopsis = activeManga.englishSynopsis, !enSynopsis.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        StatusBadge(text: "EN", tint: .secondary)
                        Text("Русское описание отсутствует — показан оригинал на английском")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }

                    Text(enSynopsis)
                        .font(container.preferences.useEditorialDescriptionFont ? .mfEditorialBody : .mfBody)
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineSpacing(4)
                        .lineLimit(isDescriptionExpanded ? nil : 4)

                    if enSynopsis.count > 200 {
                        Button {
                            withAnimation(.snappy) {
                                isDescriptionExpanded.toggle()
                            }
                        } label: {
                            Text(isDescriptionExpanded ? "Свернуть" : "Читать полностью")
                                .font(.mfSubtitle)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .foregroundStyle(.orange)
                        Text("Описание на русском и английском языках недоступно в открытых каталогах.")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }

                    if let origSynopsis = activeManga.fallbackOriginalSynopsis, !origSynopsis.isEmpty {
                        Button {
                            withAnimation(.snappy) {
                                showOriginalFallbackSynopsis.toggle()
                            }
                        } label: {
                            Text(showOriginalFallbackSynopsis ? "Скрыть оригинальное описание" : "Показать оригинальное описание")
                                .font(.mfCaption)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)

                        if showOriginalFallbackSynopsis {
                            Text(origSynopsis)
                                .font(.mfCaption)
                                .foregroundStyle(.secondary)
                                .padding(10)
                                .ios27Glass(cornerRadius: DesignTokens.Radius.sm, prominence: .subtle)
                        }
                    }
                }
            }

            if !activeManga.subtitleTitles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Альтернативные и оригинальные названия")
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)

                    ForEach(activeManga.subtitleTitles, id: \.self) { alt in
                        Text("• \(alt)")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var genresAndCreatorsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !activeManga.authors.isEmpty || !activeManga.artists.isEmpty || !activeManga.russianLicensors.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 20) {
                        if !activeManga.authors.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Автор")
                                    .font(.mfCaption)
                                    .foregroundStyle(.secondary)
                                Text(activeManga.authors.joined(separator: ", "))
                                    .font(.system(size: 14, weight: .medium))
                            }
                        }
                        if !activeManga.artists.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Художник")
                                    .font(.mfCaption)
                                    .foregroundStyle(.secondary)
                                Text(activeManga.artists.joined(separator: ", "))
                                    .font(.system(size: 14, weight: .medium))
                            }
                        }
                    }

                    if !activeManga.russianLicensors.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Официальный издатель в РФ")
                                .font(.mfCaption)
                                .foregroundStyle(.secondary)
                            Text(activeManga.russianLicensors.joined(separator: ", "))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }

            if !activeManga.genres.isEmpty || !activeManga.tags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Жанры и теги")
                        .font(.mfSubtitle)
                        .foregroundStyle(.secondary)

                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(activeManga.genres, id: \.self) { genre in
                            Button {
                                container.jumpToDiscover(genre: genre)
                            } label: {
                                Text(genre)
                                    .font(.mfCaption)
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.13), in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.liquidGlassPress)
                        }

                        ForEach(activeManga.tags.prefix(10), id: \.self) { tag in
                            Text(tag)
                                .font(.mfCaption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(Color.secondary.opacity(0.10), in: Capsule(style: .continuous))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    // MARK: - Redesigned Deduplicated Chapter List

    @ViewBuilder
    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(
                    title: "Главы",
                    subtitle: chapterSubtitle
                )

                Spacer()

                if let vm = viewModel {
                    Button {
                        Haptics.selection()
                        Task { _ = await vm.refreshChapters() }
                    } label: {
                        HStack(spacing: 4) {
                            if vm.isRefreshingChapters {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text("Обновить")
                                .font(.mfCaption)
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .ios27Chip(isSelected: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled(vm.isLoadingChapters || vm.isRefreshingChapters)

                    Menu {
                        ForEach(ContentLanguage.allCases) { lang in
                            Button {
                                Task { await vm.changeLanguage(lang) }
                            } label: {
                                Label(
                                    lang.displayName,
                                    systemImage: vm.selectedLanguage == lang ? "checkmark" : "globe"
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .semibold))
                            Text(vm.selectedLanguage.shortBadge)
                                .font(.mfCaption)
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .ios27Chip(isSelected: false)
                    }
                }

                Button {
                    showImportChapterSheet = true
                } label: {
                    Label("Импорт", systemImage: "square.and.arrow.down")
                        .font(.mfCaption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .ios27Chip(isSelected: false)
                }
                .buttonStyle(.liquidGlassPress)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)

            if let vm = viewModel {
                if let notice = vm.lastRefreshNotice, !vm.isRefreshingChapters, !vm.isLoadingChapters {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                        Text(notice)
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            vm.lastRefreshNotice = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .ios27Glass(cornerRadius: DesignTokens.Radius.sm, prominence: .subtle)
                    .padding(.horizontal, DesignTokens.Spacing.md)
                }

                if vm.isLoadingChapters {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            ProgressView()
                            if vm.expectedReleaseCount > 0 {
                                Text("Загрузка всех глав (\(vm.selectedLanguage.shortBadge)): \(vm.loadedReleaseCount) из \(vm.expectedReleaseCount)…")
                                    .font(.mfCaption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Полная загрузка и группировка глав (\(vm.selectedLanguage.displayName))…")
                                    .font(.mfCaption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if vm.expectedReleaseCount > 0 {
                            ProgressView(
                                value: min(1.0, Double(vm.loadedReleaseCount) / Double(max(1, vm.expectedReleaseCount)))
                            )
                            .tint(Color.accentColor)
                            .padding(.horizontal, 32)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                } else if let err = vm.chapterErrorMessage {
                    ErrorStateView(message: err) {
                        Task { _ = await vm.reloadChaptersOnly(forceRefresh: true) }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                } else {
                    switch vm.chapterAvailability {
                    case .available:
                        chapterToolbarControls(vm: vm)
                        nextUnreadShortcutCard(vm: vm)
                        chapterGroupListRows(vm: vm)
                    case .externalOnly(_, let links):
                        externalPublisherNotice(links: links)
                        chapterToolbarControls(vm: vm)
                        chapterGroupListRows(vm: vm)
                    case .unavailableInLanguage(let reqLang, let reason, let otherLangs, let links):
                        unavailableRussianNoticeCard(
                            requestedLanguage: reqLang,
                            reason: reason,
                            otherLanguages: otherLangs,
                            links: links
                        )
                    case .trackingOnly(let reason, let links):
                        trackingOnlyNoticeCard(reason: reason, links: links)
                    case .none:
                        EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chapterToolbarControls(vm: MangaDetailViewModel) -> some View {
        @Bindable var bindableVM = vm

        VStack(spacing: 10) {
            // Chapter Search Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Поиск по номеру, названию или команде…", text: $bindableVM.chapterSearchQuery)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()

                if !vm.chapterSearchQuery.isEmpty {
                    Button {
                        vm.chapterSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle)

            // Sort + Default Translation Team bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // 3-way chapter sorting
                    Menu {
                        ForEach(ChapterSortOrder.allCases) { order in
                            Button {
                                Haptics.selection()
                                withAnimation(.snappy) {
                                    vm.chapterSortOrder = order
                                }
                            } label: {
                                Label(
                                    order.rawValue,
                                    systemImage: vm.chapterSortOrder == order ? "checkmark" : order.icon
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: vm.chapterSortOrder.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(vm.chapterSortOrder.rawValue)
                                .font(.mfCaption)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .ios27Chip(isSelected: false)
                    }

                    // Default translation team preference selector
                    if vm.availableTranslationTeams.count > 1 {
                        Menu {
                            Button {
                                Haptics.selection()
                                clearDefaultTranslationTeam(vm: vm)
                            } label: {
                                Label(
                                    "Автовыбор (лучший \(vm.selectedLanguage.shortBadge))",
                                    systemImage: vm.preferredTeamKey == nil ? "checkmark" : "sparkles"
                                )
                            }

                            Divider()

                            ForEach(vm.availableTranslationTeams) { team in
                                Button {
                                    Haptics.selection()
                                    setDefaultTranslationTeam(team, vm: vm)
                                } label: {
                                    Label(
                                        "\(team.displayName) (\(team.chapterCount) гл.)",
                                        systemImage: vm.preferredTeamKey == team.groupKey ? "checkmark" : "person.2"
                                    )
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "person.2.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(vm.preferredTeamName.map { "Команда: \($0)" } ?? "Команда: Авто")
                                    .font(.mfCaption)
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(vm.preferredTeamKey != nil ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .ios27Chip(isSelected: vm.preferredTeamKey != nil)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    @ViewBuilder
    private func nextUnreadShortcutCard(vm: MangaDetailViewModel) -> some View {
        if vm.chapterSearchQuery.isEmpty, let nextGroup = nextUnreadChapterGroup {
            let prog = resolvedProgress(for: nextGroup)
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 38, height: 38)
                    Image(systemName: prog.hasPartialProgress ? "bookmark.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(prog.hasPartialProgress ? "Продолжить чтение" : "Следующая непрочитанная")
                        .font(.mfMicro)
                        .foregroundStyle(Color.accentColor)
                    Text(nextGroup.primaryHeaderLabel + (nextGroup.title.map { " — \($0)" } ?? ""))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(nextGroup.selectedChapter.translationTeamDisplay)
                        if prog.hasPartialProgress && prog.totalPages > 0 {
                            Text("• Стр. \(prog.lastPageIndex + 1)/\(prog.totalPages)")
                        }
                    }
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer()

                Button {
                    openChapterInReader(nextGroup.selectedChapter, group: nextGroup)
                } label: {
                    Text("Читать")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .ios27Chip(isSelected: true)
                }
                .buttonStyle(.liquidGlassPress)
            }
            .padding(12)
            .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle, tint: .accentColor)
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    @ViewBuilder
    private func chapterGroupListRows(vm: MangaDetailViewModel) -> some View {
        let groups = vm.displayedGroups(progressLookup: resolvedProgress(for:))

        if groups.isEmpty {
            EmptyStateView(
                icon: "doc.text.magnifyingglass",
                title: "Главы не найдены",
                message: "По запросу «\(vm.chapterSearchQuery)» совпадений нет.",
                actionTitle: "Сбросить поиск",
                action: { vm.chapterSearchQuery = "" }
            )
            .padding(.horizontal, DesignTokens.Spacing.md)
        } else {
            LazyVStack(spacing: 9) {
                ForEach(groups) { group in
                    let prog = resolvedProgress(for: group)
                    ChapterGroupRow(
                        group: group,
                        progress: prog,
                        isDefaultTeamSelected: vm.preferredTeamKey != nil
                            && group.selectedChapter.normalizedTranslationGroupKey == vm.preferredTeamKey,
                        onOpenPrimary: {
                            if group.selectedChapter.isDirectlyReadableInApp {
                                openChapterInReader(group.selectedChapter, group: group)
                            } else if let ext = group.selectedChapter.externalURL {
                                openURL(ext)
                            }
                        },
                        onSelectTranslationTap: {
                            Haptics.selection()
                            translationPickerGroup = group
                        },
                        onToggleRead: {
                            toggleGroupReadState(group: group, currentlyRead: prog.isCompleted)
                        }
                    )
                    .contextMenu {
                        Button {
                            translationPickerGroup = group
                        } label: {
                            Label(
                                "Выбрать перевод (\(group.translations.count))",
                                systemImage: "person.2"
                            )
                        }

                        Button {
                            toggleGroupReadState(group: group, currentlyRead: prog.isCompleted)
                        } label: {
                            Label(
                                prog.isCompleted ? "Отметить непрочитанной" : "Отметить прочитанной",
                                systemImage: prog.isCompleted ? "eye.slash" : "checkmark.circle"
                            )
                        }

                        if group.selectedChapter.deliveryKind == .localFiles {
                            Button(role: .destructive) {
                                LocalChapterStore.shared.deleteLocalChapter(
                                    mangaId: activeManga.id,
                                    chapterId: group.selectedChapter.id
                                )
                                Task { _ = await vm.reloadChaptersOnly() }
                            } label: {
                                Label("Удалить офлайн-главу", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private func externalPublisherNotice(links: [ExternalMangaLink]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Внешняя официальная публикация", systemImage: "link.badge.plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text("Главы на выбранном языке ведут на сайт официального правообладателя и не хранят прямых файлов страниц. Нажмите на главу для перехода к официальному источнику или импортируйте собственные офлайн-файлы.")
                .font(.mfCaption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle, tint: .accentColor)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private func unavailableRussianNoticeCard(
        requestedLanguage: ContentLanguage,
        reason: String,
        otherLanguages: [String],
        links: [ExternalMangaLink]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.bubble.fill")
                    .foregroundStyle(.orange)
                Text(
                    requestedLanguage == .russian
                        ? "Перевод на русский язык недоступен"
                        : "Перевод на язык «\(requestedLanguage.displayName)» недоступен"
                )
                .font(.system(size: 15, weight: .semibold))
            }

            Text(reason)
                .font(.mfCaption)
                .foregroundStyle(.secondary)

            if !otherLanguages.isEmpty {
                let langCounts = viewModel?.multiSourceReport?.otherLanguageChapterCounts ?? [:]
                VStack(alignment: .leading, spacing: 6) {
                    Text("Доступны главы на других языках (автоподстановка отключена):")
                        .font(.mfMicro)
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(otherLanguages.prefix(6), id: \.self) { code in
                                let countSuffix = langCounts[code.lowercased()].map { " (\($0))" } ?? ""
                                if let targetLang = ContentLanguage(rawValue: code.lowercased()), let vm = viewModel {
                                    Button {
                                        Haptics.selection()
                                        Task { await vm.changeLanguage(targetLang) }
                                    } label: {
                                        Label("Открыть \(targetLang.shortBadge)\(countSuffix)", systemImage: "globe")
                                            .font(.mfMicro)
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Text("\(code.uppercased())\(countSuffix)")
                                        .font(.mfMicro)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.secondary.opacity(0.10), in: Capsule(style: .continuous))
                                }
                            }
                        }
                    }
                }
            }

            if let report = viewModel?.multiSourceReport,
               !report.officialExternalEpisodes.isEmpty {
                let extLang = (report.officialExternalLanguageCode ?? "en").uppercased()
                let recentOfficial = Array(report.officialExternalEpisodes.reversed().prefix(5))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Последние официальные главы WEBTOON (\(extLang))", systemImage: "sparkles.rectangle.stack")
                            .font(.mfMicro)
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        if let vm = viewModel,
                           let targetLang = ContentLanguage(rawValue: (report.officialExternalLanguageCode ?? "en").lowercased()),
                           vm.selectedLanguage != targetLang {
                            Button("Все (\(report.officialExternalEpisodes.count))") {
                                Haptics.selection()
                                Task { await vm.changeLanguage(targetLang) }
                            }
                            .font(.mfMicro)
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(recentOfficial) { episode in
                        if let extURL = episode.externalURL {
                            Link(destination: extURL) {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.up.right.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(episode.displayTitle)
                                            .font(.mfCaption)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let pub = episode.publishedAt {
                                            Text("WEBTOON • \(DateFormatters.relativeString(from: pub))")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let report = viewModel?.multiSourceReport, !report.providerReports.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Проверенные источники (\(report.providerReports.count)):")
                        .font(.mfMicro)
                        .foregroundStyle(.secondary)

                    ForEach(report.providerReports) { item in
                        HStack(spacing: 6) {
                            Image(systemName: providerStatusIcon(for: item.state))
                                .font(.system(size: 11))
                                .foregroundStyle(providerStatusColor(for: item.state))
                            Text("\(item.providerName): \(providerStatusSummary(for: item.state))")
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let authPlatforms = viewModel?.multiSourceReport?.authorizedPlatforms, !authPlatforms.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Официальные платформы чтения:")
                        .font(.mfMicro)
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(authPlatforms) { platform in
                                if let url = URL(string: platform.url) {
                                    Link(destination: url) {
                                        HStack(spacing: 5) {
                                            Text("\(platform.platformName) (\(platform.languageBadge))")
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 10, weight: .bold))
                                        }
                                        .font(.mfCaption)
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                                    }
                                }
                            }
                        }
                    }
                }
            } else if !links.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(links) { link in
                            if let url = URL(string: link.url) {
                                Link(destination: url) {
                                    HStack(spacing: 5) {
                                        Text(link.siteName)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    .font(.mfCaption)
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                                }
                            }
                        }
                    }
                }
            }

            Button {
                showImportChapterSheet = true
            } label: {
                Label("Импортировать главы на русском (офлайн)", systemImage: "folder.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .ios27Chip(isSelected: true)
            }
            .buttonStyle(.liquidGlassPress)
        }
        .padding(16)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle, tint: .orange)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private func trackingOnlyNoticeCard(reason: String, links: [ExternalMangaLink]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Режим трекера • Нет загруженных глав")
                    .font(.system(size: 14.5, weight: .semibold))
            }

            Text(reason)
                .font(.mfCaption)
                .foregroundStyle(.secondary)

            Button {
                showImportChapterSheet = true
            } label: {
                Label("Импортировать страницы главы", systemImage: "folder.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .ios27Chip(isSelected: true)
            }
            .buttonStyle(.liquidGlassPress)
        }
        .padding(16)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var mangaReadingHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "История чтения", subtitle: "Ваши сессии по этому тайтлу")
                .padding(.horizontal, DesignTokens.Spacing.md)

            VStack(spacing: 8) {
                ForEach(mangaSessions.prefix(6)) { session in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.chapterLabel)
                                .font(.system(size: 14, weight: .semibold))
                            Text(DateFormatters.shortDateTime.string(from: session.endedAt))
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(session.pagesRead) стр. • \(max(1, session.durationSeconds / 60)) мин")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    // MARK: - Helpers & Progress Persistence

    private func resolvedProgress(for group: ChapterGroup) -> ResolvedChapterProgress {
        ChapterDeduplicationEngine.resolveProgress(
            for: group,
            records: mangaProgressRecords,
            fallbackChaptersReadCount: savedRecord?.chaptersRead ?? 0
        )
    }

    private var effectiveTotalChapters: Int? {
        let best = [
            activeManga.totalChapters,
            viewModel?.multiSourceReport?.discoveredTotalChapters
        ].compactMap { $0 }.filter { $0 > 0 }.max()
        if let best {
            return best
        }
        if let vm = viewModel, !vm.deduplicatedGroupsAscending.isEmpty {
            return vm.deduplicatedGroupsAscending.count
        }
        return nil
    }

    private var progressSummaryText: String {
        let current = savedRecord?.chaptersRead ?? 0
        if let maxCh = effectiveTotalChapters, maxCh > 0 {
            return "\(current) из \(maxCh) глав"
        }
        return "Прочитано глав: \(current)"
    }

    private var chapterSubtitle: String? {
        guard let vm = viewModel else { return nil }
        let count = vm.deduplicatedGroupsAscending.count
        if count > 0 {
            let teamCount = vm.availableTranslationTeams.count
            if teamCount > 1 {
                return "\(count) глав (\(vm.selectedLanguage.shortBadge)) • \(teamCount) команд перевода"
            }
            return "\(count) глав (\(vm.selectedLanguage.shortBadge))"
        }
        return nil
    }

    private var nextUnreadChapterGroup: ChapterGroup? {
        viewModel?.nextUnreadGroup(progressLookup: resolvedProgress(for:))
    }

    private func resumeButtonLabel(for group: ChapterGroup) -> String {
        let prog = resolvedProgress(for: group)
        if prog.hasPartialProgress {
            return "Продолжить \(group.selectedChapter.shortLabel)"
        }
        if (savedRecord?.chaptersRead ?? 0) > 0 {
            return "Читать \(group.selectedChapter.shortLabel)"
        }
        return "Начать с \(group.selectedChapter.shortLabel)"
    }

    @discardableResult
    private func ensureSavedRecord() -> SavedManga {
        if let existing = savedRecord {
            existing.updateMetadata(from: activeManga)
            return existing
        }
        let created = SavedManga(manga: activeManga)
        modelContext.insert(created)
        return created
    }

    private func selectTranslation(_ chosen: Chapter, for group: ChapterGroup, vm: MangaDetailViewModel) {
        let existingProgress = resolvedProgress(for: group)
        vm.selectTranslation(chosen, for: group)

        let record = ensureSavedRecord()
        record.chapterTranslationOverrides = vm.perChapterOverrides

        // Carry over existing reading progress to the newly selected translation without resetting it
        if existingProgress.isCompleted || existingProgress.hasPartialProgress {
            let mappedPage = existingProgress.mappedStartPage(for: chosen)
            let targetTotal = chosen.pageCount ?? existingProgress.totalPages
            upsertProgressRecord(
                chapter: chosen,
                canonicalKey: group.canonicalKey,
                lastPageIndex: mappedPage,
                totalPages: targetTotal,
                isCompleted: existingProgress.isCompleted
            )
            if record.lastReadChapterId != nil && group.translations.contains(where: { $0.id == record.lastReadChapterId }) {
                record.lastReadChapterId = chosen.id
                record.lastReadPageIndex = mappedPage
                record.lastReadTotalPages = targetTotal
            }
        }
        try? modelContext.save()
    }

    private func setDefaultTranslationTeam(_ team: TranslationTeamOption, vm: MangaDetailViewModel) {
        vm.setDefaultTeam(team)
        let record = ensureSavedRecord()
        record.preferredTranslationGroupKey = team.groupKey
        record.preferredTranslationGroupName = team.displayName
        record.chapterTranslationOverrides = [:]
        try? modelContext.save()
    }

    private func setDefaultTranslationTeam(from chapter: Chapter, vm: MangaDetailViewModel) {
        vm.setDefaultTeam(from: chapter)
        let record = ensureSavedRecord()
        record.preferredTranslationGroupKey = chapter.normalizedTranslationGroupKey
        record.preferredTranslationGroupName = chapter.translationTeamDisplay
        record.chapterTranslationOverrides = [:]
        try? modelContext.save()
    }

    private func clearDefaultTranslationTeam(vm: MangaDetailViewModel) {
        vm.setDefaultTeam(nil)
        let record = ensureSavedRecord()
        record.preferredTranslationGroupKey = nil
        record.preferredTranslationGroupName = nil
        record.chapterTranslationOverrides = [:]
        try? modelContext.save()
    }

    private func toggleFavorite() {
        Haptics.impact(.medium)
        let record = ensureSavedRecord()
        record.isFavorite.toggle()
        try? modelContext.save()
    }

    private func adjustChaptersRead(by delta: Int) {
        Haptics.selection()
        let record = ensureSavedRecord()
        let updated = max(0, record.chaptersRead + delta)
        if let maxCh = effectiveTotalChapters, maxCh > 0, updated >= maxCh {
            record.chaptersRead = maxCh
            record.readingStatus = .completed
        } else {
            record.chaptersRead = updated
            if updated > 0 && record.readingStatus == nil {
                record.readingStatus = .reading
            }
        }
        record.lastReadAt = Date()

        if delta > 0 {
            let session = ReadingSessionRecord(
                mangaId: record.mangaId,
                mangaTitle: record.title,
                coverURLString: record.coverURLString,
                categoryRaw: record.categoryRaw,
                genres: record.genres,
                chapterId: "tracker-\(record.chaptersRead)",
                chapterLabel: "Гл. \(record.chaptersRead)",
                pagesRead: 20,
                chaptersCompleted: delta,
                durationSeconds: 300,
                startedAt: Date().addingTimeInterval(-300)
            )
            modelContext.insert(session)
        }
        try? modelContext.save()
    }

    private func toggleGroupReadState(group: ChapterGroup, currentlyRead: Bool) {
        Haptics.selection()
        let record = ensureSavedRecord()
        let targetCompleted = !currentlyRead

        // Update all sibling translation progress records for this canonical chapter so switching teams stays consistent
        let siblingIds = Set(group.translations.map(\.id))
        var touchedSelected = false
        for existing in mangaProgressRecords where siblingIds.contains(existing.chapterId) || existing.canonicalGroupKey == group.canonicalKey {
            existing.isCompleted = targetCompleted
            if !targetCompleted {
                existing.lastPageIndex = 0
            }
            existing.canonicalGroupKey = group.canonicalKey
            existing.updatedAt = Date()
            if existing.chapterId == group.selectedChapter.id {
                touchedSelected = true
            }
        }

        if !touchedSelected {
            upsertProgressRecord(
                chapter: group.selectedChapter,
                canonicalKey: group.canonicalKey,
                lastPageIndex: 0,
                totalPages: group.selectedChapter.pageCount ?? 0,
                isCompleted: targetCompleted
            )
        }

        if targetCompleted, let num = group.sortNumber {
            let intNum = Int(num.rounded(.down))
            if intNum > record.chaptersRead {
                record.chaptersRead = intNum
                record.lastReadAt = Date()
                if record.readingStatus == nil {
                    record.readingStatus = .reading
                }
            }
        }
        try? modelContext.save()
    }

    private func upsertProgressRecord(
        chapter: Chapter,
        canonicalKey: String,
        lastPageIndex: Int,
        totalPages: Int,
        isCompleted: Bool
    ) {
        let key = "\(activeManga.id)::\(chapter.id)"
        let descriptor = FetchDescriptor<ChapterProgressRecord>(
            predicate: #Predicate { $0.chapterKey == key }
        )
        if let existing = (try? modelContext.fetch(descriptor).first)
            ?? mangaProgressRecords.first(where: { $0.chapterKey == key }) {
            existing.canonicalGroupKey = canonicalKey
            existing.translationGroupId = chapter.translationGroupId
            existing.lastPageIndex = lastPageIndex
            existing.totalPages = max(existing.totalPages, totalPages)
            existing.isCompleted = isCompleted
            existing.updatedAt = Date()
        } else {
            let created = ChapterProgressRecord(
                mangaId: activeManga.id,
                chapterId: chapter.id,
                canonicalGroupKey: canonicalKey,
                translationGroupId: chapter.translationGroupId,
                chapterNumberText: chapter.numberText,
                chapterNumberValue: chapter.number,
                chapterTitle: chapter.title,
                lastPageIndex: lastPageIndex,
                totalPages: totalPages,
                isCompleted: isCompleted
            )
            modelContext.insert(created)
        }
    }

    private func openChapterInReader(_ chapter: Chapter, group: ChapterGroup) {
        let ascending = viewModel?.orderedReadableChaptersAscending ?? [chapter]
        let resolvedProg = resolvedProgress(for: group)
        let startPage = resolvedProg.mappedStartPage(for: chapter)

        let record = ensureSavedRecord()
        if record.readingStatus == nil {
            record.readingStatus = .reading
        }
        // Ensure canonicalGroupKey is stamped so future team switches always resolve cleanly
        upsertProgressRecord(
            chapter: chapter,
            canonicalKey: group.canonicalKey,
            lastPageIndex: startPage,
            totalPages: chapter.pageCount ?? resolvedProg.totalPages,
            isCompleted: resolvedProg.isCompleted
        )
        try? modelContext.save()

        // Begin loading chapter page metadata & first 3 images immediately on tap before reader animation completes
        if chapter.isDirectlyReadableInApp {
            let service = container.readingService
            let cache = container.imageCache
            let saver = container.preferences.useDataSaverImages
            Task.detached(priority: .userInitiated) {
                await service.warmChapter(chapter, useDataSaver: saver, imageCache: cache, prefetchFirstPages: 3)
            }
        }

        container.presentReader(
            ReaderLaunchContext(
                manga: activeManga,
                initialChapter: chapter,
                allChapters: ascending,
                startPageIndex: max(0, startPage)
            )
        )
    }

    private func providerStatusIcon(for state: ProviderAvailabilityState) -> String {
        switch state {
        case .readableInApp: return "checkmark.circle.fill"
        case .externalOfficialChapters, .officialPlatformOnly: return "arrow.up.right.circle.fill"
        case .metadataCatalogOnly: return "list.bullet.rectangle.portrait"
        case .unavailableInRequestedLanguage: return "globe"
        case .disabledByUser: return "minus.circle"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private func providerStatusColor(for state: ProviderAvailabilityState) -> Color {
        switch state {
        case .readableInApp: return .green
        case .externalOfficialChapters, .officialPlatformOnly: return Color.accentColor
        case .metadataCatalogOnly: return .secondary
        case .unavailableInRequestedLanguage, .error: return .orange
        case .disabledByUser: return .secondary
        }
    }

    private func providerStatusSummary(for state: ProviderAvailabilityState) -> String {
        switch state {
        case .readableInApp(let unique, _, let lang):
            return "\(unique) гл. (\(lang)) доступны в читалке"
        case .externalOfficialChapters(let count, let platform):
            return "\(count) гл. на \(platform) (официальный переход)"
        case .metadataCatalogOnly(let count, let latest, let groups):
            var parts: [String] = []
            if let count, count > 0 { parts.append("каталог \(count) гл.") }
            else if let latest { parts.append("посл. гл. \(latest)") }
            if !groups.isEmpty { parts.append("команды: \(groups.prefix(2).joined(separator: ", "))") }
            return parts.isEmpty ? "только метаданные" : parts.joined(separator: " • ") + " (без прямых изображений)"
        case .unavailableInRequestedLanguage(let other, let removed):
            if removed > 0 {
                let langPart = other.isEmpty ? "" : "; открыто: \(other.prefix(4).map { $0.uppercased() }.joined(separator: ", "))"
                return "0 открытых глав (удалено правообладателем: \(removed)\(langPart))"
            }
            if !other.isEmpty {
                return "нет на выбранном языке; есть \(other.prefix(4).map { $0.uppercased() }.joined(separator: ", "))"
            }
            return "главы отсутствуют"
        case .officialPlatformOnly(let platforms):
            return platforms.joined(separator: ", ") + " (требуется официальное приложение/сайт)"
        case .disabledByUser:
            return "отключён в настройках"
        case .error(let msg):
            return "ошибка источника (\(msg))"
        }
    }
}

// MARK: - Deduplicated Chapter Row Component

private struct ChapterGroupRow: View {
    let group: ChapterGroup
    let progress: ResolvedChapterProgress
    let isDefaultTeamSelected: Bool
    let onOpenPrimary: () -> Void
    let onSelectTranslationTap: () -> Void
    let onToggleRead: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                Button(action: onOpenPrimary) {
                    HStack(alignment: .top, spacing: 12) {
                        statusIndicatorView
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(group.primaryHeaderLabel)
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(progress.isCompleted ? .secondary : .primary)
                                    .lineLimit(1)

                                if let kindBadge = group.chapterKind.badgeLabel {
                                    Text(kindBadge)
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.14), in: Capsule(style: .continuous))
                                }

                                Text(group.selectedChapter.languageDisplayBadge)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                            }

                            if let chapterTitle = group.title, !chapterTitle.isEmpty {
                                Text(chapterTitle)
                                    .font(.system(size: 13))
                                    .foregroundStyle(progress.isCompleted ? .tertiary : .secondary)
                                    .lineLimit(1)
                            }

                            HStack(spacing: 6) {
                                if let pub = group.latestPublishedAt {
                                    Text(DateFormatters.relativeString(from: pub))
                                }
                                if let pages = group.selectedChapter.pageCount, pages > 0 {
                                    Text("• \(pages) стр.")
                                }
                                Text("• \(progressText)")
                                    .foregroundStyle(progress.hasPartialProgress ? Color.accentColor : .secondary)
                            }
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }

                        Spacer(minLength: 4)
                    }
                }
                .buttonStyle(.plain)

                Button(action: onToggleRead) {
                    Image(systemName: progress.isCompleted ? "eye.slash" : "checkmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(progress.isCompleted ? .secondary : Color.accentColor)
                        .frame(width: 30, height: 30)
                        .ios27Chip(isSelected: false)
                }
                .buttonStyle(.liquidGlassPress)
                .accessibilityLabel(progress.isCompleted ? "Отметить непрочитанной" : "Отметить прочитанной")
            }

            if progress.hasPartialProgress {
                ProgressView(value: progress.progressFraction)
                    .tint(Color.accentColor)
            }

            // Bottom translation team selector strip
            HStack(spacing: 8) {
                Button(action: onSelectTranslationTap) {
                    HStack(spacing: 5) {
                        Image(systemName: isDefaultTeamSelected ? "star.fill" : "person.2.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isDefaultTeamSelected ? .green : Color.accentColor)

                        Text(group.selectedChapter.translationTeamDisplay)
                            .font(.mfMicro)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if group.hasMultipleTranslations {
                            Text("• +\(group.translations.count - 1) пер.")
                                .font(.mfMicro)
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        group.hasMultipleTranslations
                            ? Color.accentColor.opacity(0.11)
                            : Color.secondary.opacity(0.09),
                        in: Capsule(style: .continuous)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                group.hasMultipleTranslations ? Color.accentColor.opacity(0.24) : Color.clear,
                                lineWidth: 0.5
                            )
                    }
                }
                .buttonStyle(.liquidGlassPress)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: group.selectedChapter.isDirectlyReadableInApp ? "server.rack" : "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text(group.selectedChapter.contentSource.displayName)
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .ios27Glass(cornerRadius: DesignTokens.Radius.md, prominence: .subtle)
    }

    @ViewBuilder
    private var statusIndicatorView: some View {
        if progress.isCompleted {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.green)
        } else if progress.hasPartialProgress {
            ZStack {
                Circle()
                    .stroke(Color.accentColor.opacity(0.22), lineWidth: 2.5)
                    .frame(width: 20, height: 20)
                Circle()
                    .trim(from: 0, to: progress.progressFraction)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 20, height: 20)
            }
        } else {
            Image(systemName: group.selectedChapter.isDirectlyReadableInApp ? "book.circle.fill" : "arrow.up.right.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.accentColor)
        }
    }

    private var progressText: String {
        if progress.isCompleted {
            return "Прочитано"
        }
        if progress.hasPartialProgress {
            if progress.totalPages > 0 {
                return "Стр. \(progress.lastPageIndex + 1) из \(progress.totalPages)"
            }
            return "Стр. \(progress.lastPageIndex + 1)"
        }
        return "Не прочитано"
    }
}
