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

    private var progressByChapterId: [String: ChapterProgressRecord] {
        let filtered = allChapterProgress.filter { $0.mangaId == activeManga.id }
        return Dictionary(uniqueKeysWithValues: filtered.map { ($0.chapterId, $0) })
    }

    private var mangaSessions: [ReadingSessionRecord] {
        allSessions.filter { $0.mangaId == activeManga.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                heroHeaderSection
                actionButtonsBar
                metadataStatsStrip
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
                    mangaService: container.mangaService,
                    readingService: container.readingService
                )
            }
            if let vm = viewModel {
                let dexId = await vm.loadAllIfNeeded()
                if let existing = savedRecord {
                    existing.updateMetadata(from: vm.manga)
                    if let dexId { existing.mangaDexId = dexId }
                    try? modelContext.save()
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
                .frame(height: 256)
                .clipped()
                .blur(radius: activeManga.bannerURL == nil ? 20 : 6)

                LinearGradient(
                    colors: [
                        Color(.systemBackground).opacity(0.15),
                        Color(.systemBackground).opacity(0.75),
                        Color(.systemBackground)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(height: 256)

            HStack(alignment: .bottom, spacing: 16) {
                Button {
                    showCoverPreview = true
                } label: {
                    CachedAsyncImage(url: activeManga.coverURL, contentMode: .fill) {
                        DefaultCoverPlaceholder(title: activeManga.title)
                    }
                    .frame(width: 118, height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.28), radius: 12, x: 0, y: 6)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 6) {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        StatusBadge(text: activeManga.category.displayName, tint: .accentColor)
                        StatusBadge(text: activeManga.status.displayName, tint: .secondary)
                        if !activeManga.hasRussianTitle {
                            StatusBadge(text: "Без рус. названия", tint: .orange)
                        }
                    }

                    Text(activeManga.title)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(3)

                    if let orig = activeManga.originalTitle,
                       orig.caseInsensitiveCompare(activeManga.title) != .orderedSame {
                        Text(orig)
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
            if let primaryReadable = nextReadableChapter {
                Button {
                    openChapterInReader(primaryReadable)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "book.pages.fill")
                        Text(resumeButtonLabel(for: primaryReadable))
                            .fontWeight(.semibold)
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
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
                .frame(maxWidth: nextReadableChapter == nil ? .infinity : nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var metadataStatsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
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
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle)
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
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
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
                        .background(Color.accentColor.gradient, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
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
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .regular)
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
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .foregroundStyle(.orange)
                        Text("Описание на русском языке отсутствует в открытых каталогах.")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }

                    if let origSynopsis = activeManga.fallbackOriginalSynopsis, !origSynopsis.isEmpty {
                        Button {
                            withAnimation(.snappy) {
                                showOriginalFallbackSynopsis.toggle()
                            }
                        } label: {
                            Text(showOriginalFallbackSynopsis ? "Скрыть иностранное описание" : "Показать описание на языке источника")
                                .font(.mfCaption)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)

                        if showOriginalFallbackSynopsis {
                            Text(origSynopsis)
                                .font(.mfCaption)
                                .foregroundStyle(.secondary)
                                .padding(10)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }

            if !activeManga.subtitleTitles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Оригинальные и альтернативные названия")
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
                                .font(.system(size: 14, weight: .medium))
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
                            .buttonStyle(.plain)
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
                    Menu {
                        Section("Язык глав") {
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
                        }

                        if !vm.availableTranslationGroups.isEmpty {
                            Section("Команды перевода") {
                                Button {
                                    vm.groupSelection = .deduplicatedPrimary
                                } label: {
                                    Label(
                                        "По порядку (основной)",
                                        systemImage: vm.groupSelection == .deduplicatedPrimary ? "checkmark" : "square.stack"
                                    )
                                }

                                Button {
                                    vm.groupSelection = .allReleases
                                } label: {
                                    Label(
                                        "Все варианты перевода",
                                        systemImage: vm.groupSelection == .allReleases ? "checkmark" : "person.2"
                                    )
                                }

                                ForEach(vm.availableTranslationGroups, id: \.self) { team in
                                    Button {
                                        vm.groupSelection = .specificGroup(team)
                                    } label: {
                                        Label(
                                            team,
                                            systemImage: vm.groupSelection == .specificGroup(team) ? "checkmark" : "person.text.rectangle"
                                        )
                                    }
                                }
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
                        .liquidGlassPill()
                    }
                }

                Button {
                    showImportChapterSheet = true
                } label: {
                    Label("Импорт", systemImage: "square.and.arrow.down")
                        .font(.mfCaption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassPill()
                }
                .buttonStyle(.plain)

                if let vm = viewModel, !vm.displayedChapters.isEmpty {
                    Button {
                        Haptics.selection()
                        vm.sortChaptersDescending.toggle()
                    } label: {
                        Image(systemName: vm.sortChaptersDescending ? "arrow.down" : "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)

            if let vm = viewModel {
                if vm.isLoadingChapters {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Поиск глав на языке «\(vm.selectedLanguage.displayName)»…")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                } else if let err = vm.chapterErrorMessage {
                    ErrorStateView(message: err) {
                        Task { _ = await vm.reloadChaptersOnly() }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                } else {
                    switch vm.chapterAvailability {
                    case .available:
                        chapterListRows(chapters: vm.displayedChapters)
                    case .externalOnly(_, let links):
                        externalPublisherNotice(links: links)
                        chapterListRows(chapters: vm.displayedChapters)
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

    private func chapterListRows(chapters: [Chapter]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(chapters) { chapter in
                let prog = progressByChapterId[chapter.id]
                let isRead = (prog?.isCompleted ?? false)
                    || (chapter.number != nil && Int(chapter.number ?? 0) <= (savedRecord?.chaptersRead ?? 0) && (savedRecord?.chaptersRead ?? 0) > 0)

                HStack(spacing: 12) {
                    Button {
                        if chapter.isDirectlyReadableInApp {
                            openChapterInReader(chapter)
                        } else if let ext = chapter.externalURL {
                            openURL(ext)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isRead ? "checkmark.circle.fill" : (chapter.isDirectlyReadableInApp ? "book.circle.fill" : "arrow.up.right.circle.fill"))
                                .font(.system(size: 20))
                                .foregroundStyle(isRead ? .green : Color.accentColor)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(chapter.displayTitle)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(isRead ? .secondary : .primary)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text(chapter.translationTeamDisplay)

                                    if let pub = chapter.publishedAt {
                                        Text("• \(DateFormatters.relativeString(from: pub))")
                                    }

                                    if let prog, !prog.isCompleted, prog.lastPageIndex > 0, prog.totalPages > 0 {
                                        Text("• Стр. \(prog.lastPageIndex + 1)/\(prog.totalPages)")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .font(.mfMicro)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }

                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        toggleChapterReadState(chapter: chapter, currentlyRead: isRead)
                    } label: {
                        Image(systemName: isRead ? "eye.slash" : "checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRead ? "Отметить непрочитанной" : "Отметить прочитанной")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle)
                .contextMenu {
                    if chapter.deliveryKind == .localFiles {
                        Button(role: .destructive) {
                            LocalChapterStore.shared.deleteLocalChapter(
                                mangaId: activeManga.id,
                                chapterId: chapter.id
                            )
                            Task { _ = await viewModel?.reloadChaptersOnly() }
                        } label: {
                            Label("Удалить офлайн-главу", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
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
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle, tint: .accentColor)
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
                Text("Справочно: в источнике присутствуют главы на других языках (\(otherLanguages.prefix(5).map { $0.uppercased() }.joined(separator: ", "))), но они не подставляются вместо русского.")
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
            }

            if !links.isEmpty {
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
                    .background(Color.accentColor.gradient, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle, tint: .orange)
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
                    .background(Color.accentColor.gradient, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle)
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
                    .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    // MARK: - Helpers

    private var effectiveTotalChapters: Int? {
        if let total = activeManga.totalChapters, total > 0 {
            return total
        }
        if let vm = viewModel, !vm.displayedChapters.isEmpty {
            return vm.displayedChapters.count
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
        if !vm.displayedChapters.isEmpty {
            return "\(vm.displayedChapters.count) гл. (\(vm.selectedLanguage.shortBadge)) • \(vm.groupSelection.displayLabel)"
        }
        return nil
    }

    private var nextReadableChapter: Chapter? {
        guard let vm = viewModel else { return nil }
        let ascending = vm.orderedReadableChaptersAscending
        guard !ascending.isEmpty else { return nil }

        if let lastId = savedRecord?.lastReadChapterId,
           let lastMatch = ascending.first(where: { $0.id == lastId }) {
            if let prog = progressByChapterId[lastId], prog.isCompleted {
                if let idx = ascending.firstIndex(of: lastMatch), idx + 1 < ascending.count {
                    return ascending[idx + 1]
                }
            }
            return lastMatch
        }

        let readCount = savedRecord?.chaptersRead ?? 0
        if readCount > 0 {
            if let next = ascending.first(where: { ($0.number ?? 0) > Double(readCount) }) {
                return next
            }
        }
        return ascending.first
    }

    private func resumeButtonLabel(for chapter: Chapter) -> String {
        if let prog = progressByChapterId[chapter.id], !prog.isCompleted, prog.lastPageIndex > 0 {
            return "Продолжить \(chapter.shortLabel)"
        }
        if (savedRecord?.chaptersRead ?? 0) > 0 {
            return "Читать \(chapter.shortLabel)"
        }
        return "Начать с \(chapter.shortLabel)"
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

    private func toggleChapterReadState(chapter: Chapter, currentlyRead: Bool) {
        Haptics.selection()
        let record = ensureSavedRecord()
        if let existing = progressByChapterId[chapter.id] {
            existing.isCompleted = !currentlyRead
            existing.updatedAt = Date()
        } else {
            let prog = ChapterProgressRecord(
                mangaId: activeManga.id,
                chapterId: chapter.id,
                chapterNumberText: chapter.numberText,
                chapterNumberValue: chapter.number,
                chapterTitle: chapter.title,
                lastPageIndex: 0,
                totalPages: chapter.pageCount ?? 0,
                isCompleted: !currentlyRead
            )
            modelContext.insert(prog)
        }

        if !currentlyRead, let num = chapter.number {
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

    private func openChapterInReader(_ chapter: Chapter) {
        let ascending = viewModel?.orderedReadableChaptersAscending ?? [chapter]
        let savedPage = progressByChapterId[chapter.id]
        let startPage = (savedPage?.isCompleted == true) ? 0 : (savedPage?.lastPageIndex ?? 0)

        let record = ensureSavedRecord()
        if record.readingStatus == nil {
            record.readingStatus = .reading
        }
        try? modelContext.save()

        container.presentReader(
            ReaderLaunchContext(
                manga: activeManga,
                initialChapter: chapter,
                allChapters: ascending,
                startPageIndex: max(0, startPage)
            )
        )
    }
}
