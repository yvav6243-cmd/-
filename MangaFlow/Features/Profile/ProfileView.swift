import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ProfileView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext

    @Query private var savedManga: [SavedManga]
    @Query private var collections: [MangaCollection]
    @Query private var chapterProgress: [ChapterProgressRecord]
    @Query private var sessions: [ReadingSessionRecord]

    @State private var imageCacheBytes: Int64 = 0
    @State private var localStorageBytes: Int64 = 0

    @State private var backupDocument: MangaFlowBackupDocument? = nil
    @State private var showExportDialog = false
    @State private var showImportDialog = false
    @State private var showResetHistoryConfirmation = false
    @State private var showResetAllConfirmation = false
    @State private var statusBannerMessage: String? = nil

    private let avatarChoices = [
        "book.pages.fill", "sparkles", "moon.stars.fill", "flame.fill",
        "crown.fill", "bolt.heart.fill", "eyeglasses", "paintbrush.pointed.fill"
    ]

    var body: some View {
        @Bindable var prefs = container.preferences

        NavigationStack {
            Form {
                if let message = statusBannerMessage {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(message)
                                .font(.mfCaption)
                            Spacer()
                            Button {
                                statusBannerMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("Профиль и цели чтения") {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.16))
                                .frame(width: 52, height: 52)
                            Image(systemName: prefs.avatarSymbol)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Имя профиля", text: $prefs.displayName)
                                .font(.system(size: 16, weight: .semibold))
                            Text("В библиотеке: \(savedManga.filter(\.isInLibrary).count) • Коллекций: \(collections.count)")
                                .font(.mfCaption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(avatarChoices, id: \.self) { icon in
                                Button {
                                    Haptics.selection()
                                    prefs.avatarSymbol = icon
                                } label: {
                                    Image(systemName: icon)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(prefs.avatarSymbol == icon ? .white : .primary)
                                        .frame(width: 36, height: 36)
                                        .background(
                                            prefs.avatarSymbol == icon ? Color.accentColor : Color.secondary.opacity(0.12),
                                            in: Circle()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Stepper(
                        "Цель на неделю: \(prefs.weeklyChapterGoal) гл.",
                        value: $prefs.weeklyChapterGoal,
                        in: 1...200
                    )
                }

                Section {
                    Picker("Язык контента и глав", selection: $prefs.preferredChapterLanguage) {
                        ForEach(ContentLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang.rawValue)
                        }
                    }

                    Picker("Приоритетный каталог", selection: $prefs.preferredMetadataSource) {
                        ForEach(MetadataSourceKind.remoteProviders) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }

                    ForEach(MetadataSourceKind.remoteProviders) { provider in
                        Toggle(isOn: Binding(
                            get: { prefs.isProviderEnabled(provider) },
                            set: { newVal in
                                Haptics.selection()
                                prefs.setProvider(provider, enabled: newVal)
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.shortBadgeName)
                                    .font(.system(size: 14.5, weight: .medium))
                                Text(provider.capabilitiesDescription)
                                    .font(.mfMicro)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }

                    if !prefs.recentSearchQueries.isEmpty {
                        Button("Очистить историю поиска (\(prefs.recentSearchQueries.count))") {
                            prefs.clearSearchHistory()
                            statusBannerMessage = "История поисковых запросов очищена."
                        }
                    }
                } header: {
                    Text("Источники контента и мульти-поиск (\(prefs.enabledProviders.count) из \(MetadataSourceKind.remoteProviders.count))")
                } footer: {
                    Text("Поиск и проверка доступности глав объединяют все включённые источники (Shikimori, MangaDex, AniList, MAL, Kitsu, MangaUpdates) и официальные платформы (MANGA Plus, WEBTOON, Tapas, Comikey, INKR, K MANGA). Сбой одного источника не влияет на работу остальных.")
                }

                Section("Оформление") {
                    Picker("Тема", selection: $prefs.themePreference) {
                        ForEach(AppThemePreference.allCases) { theme in
                            Label(theme.title, systemImage: theme.icon).tag(theme)
                        }
                    }

                    Picker("Акцентный цвет", selection: $prefs.accentPalette) {
                        ForEach(AccentPalette.allCases) { palette in
                            Text(palette.title).tag(palette)
                        }
                    }

                    Picker("Сетка обложек", selection: $prefs.libraryGridColumns) {
                        Text("2 колонки (крупно)").tag(2)
                        Text("3 колонки (стандарт)").tag(3)
                        Text("4 колонки (компактно)").tag(4)
                    }

                    Toggle("Книжный шрифт с засечками в описании", isOn: $prefs.useEditorialDescriptionFont)
                }

                Section("Настройки читалки по умолчанию") {
                    Picker("Режим чтения", selection: $prefs.defaultReadingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Picker("Направление чтения", selection: $prefs.defaultReadingDirection) {
                        ForEach(ReadingDirection.allCases) { dir in
                            Text(dir.title).tag(dir)
                        }
                    }

                    Picker("Фон читалки", selection: $prefs.defaultReaderBackground) {
                        ForEach(ReaderBackgroundTheme.allCases) { bg in
                            Text(bg.title).tag(bg)
                        }
                    }

                    Picker("Масштаб страницы", selection: $prefs.defaultPageFitMode) {
                        ForEach(ReaderFitMode.allCases) { fit in
                            Text(fit.title).tag(fit)
                        }
                    }

                    Toggle("Показывать счётчик страниц", isOn: $prefs.showPersistentPageCounter)
                    Toggle("Не выключать экран при чтении", isOn: $prefs.keepScreenAwakeWhileReading)
                    Toggle("Предзагрузка следующей главы в фоне", isOn: $prefs.preloadNextChapterEnabled)
                    Toggle("Экономия трафика (сжатые страницы)", isOn: $prefs.useDataSaverImages)
                }

                Section("Резервное копирование: Импорт и Экспорт") {
                    Button {
                        exportLibraryJSON()
                    } label: {
                        Label("Экспортировать библиотеку (.json)", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showImportDialog = true
                    } label: {
                        Label("Импортировать резервную копию (.json)", systemImage: "square.and.arrow.down")
                    }
                }

                Section("Память и управление данными") {
                    HStack {
                        Text("Кэш изображений и сети")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: imageCacheBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }

                    Button("Очистить кэш изображений") {
                        Haptics.notification(.success)
                        Task {
                            await container.imageCache.clearAllCachesAsync()
                            container.readingService.clearPageMetadataCache()
                            await container.mangaService.clearMetadataCache()
                            refreshStorageUsage()
                            statusBannerMessage = "Кэш изображений, страниц и сетевых ответов очищен."
                        }
                    }

                    HStack {
                        Text("Импортированные офлайн-главы")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: localStorageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }

                    Button("Очистить историю чтения", role: .destructive) {
                        showResetHistoryConfirmation = true
                    }

                    Button("Сбросить библиотеку и настройки", role: .destructive) {
                        showResetAllConfirmation = true
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MangaFlow v\(appVersionString) (iOS 27 • RU)")
                            .font(.mfSubtitle)
                        Text("Мульти-поиск и проверка доступности по 6 источникам: Shikimori, MangaDex v5, AniList, MyAnimeList (Jikan), Kitsu и MangaUpdates + официальные платформы. Все данные и прогресс хранятся локально в SwiftData.")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Профиль")
            .onAppear {
                refreshStorageUsage()
            }
            .fileExporter(
                isPresented: $showExportDialog,
                document: backupDocument,
                contentType: .json,
                defaultFilename: "MangaFlow_RU_Backup_\(DateFormatters.dayKey(for: Date()))"
            ) { result in
                if case .success = result {
                    statusBannerMessage = "Резервная копия успешно сохранена."
                }
            }
            .fileImporter(
                isPresented: $showImportDialog,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImport(result: result)
            }
            .confirmationDialog(
                "Удалить все записи об истории чтения?",
                isPresented: $showResetHistoryConfirmation,
                titleVisibility: .visible
            ) {
                Button("Очистить историю", role: .destructive) {
                    for session in sessions {
                        modelContext.delete(session)
                    }
                    try? modelContext.save()
                    statusBannerMessage = "История чтения очищена."
                }
                Button("Отмена", role: .cancel) {}
            }
            .confirmationDialog(
                "Полностью удалить библиотеку, коллекции, офлайн-главы и сбросить настройки?",
                isPresented: $showResetAllConfirmation,
                titleVisibility: .visible
            ) {
                Button("Удалить все данные", role: .destructive) {
                    performFullReset()
                }
                Button("Отмена", role: .cancel) {}
            }
        }
    }

    private func refreshStorageUsage() {
        let imgDisk = container.imageCache.diskCacheUsageBytes()
        let netDisk = Int64(HTTPClient.shared.currentDiskCacheUsageBytes)
        imageCacheBytes = imgDisk + netDisk
        localStorageBytes = container.localStore.totalDiskUsageBytes()
    }

    private func exportLibraryJSON() {
        do {
            let payload = try BackupCoordinator.buildPayload(context: modelContext)
            backupDocument = try MangaFlowBackupDocument(payload: payload)
            showExportDialog = true
        } catch {
            statusBannerMessage = "Ошибка экспорта: \(error.localizedDescription)"
        }
    }

    private func handleBackupImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let summary = try BackupCoordinator.restore(from: data, into: modelContext)
                Haptics.notification(.success)
                statusBannerMessage = "Восстановлено тайтлов: \(summary.mangaCount), сессий: \(summary.sessionCount)."
            } catch {
                statusBannerMessage = "Ошибка импорта: \(error.localizedDescription)"
            }
        case .failure(let error):
            statusBannerMessage = "Импорт отменён: \(error.localizedDescription)"
        }
    }

    private var appVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.0"
    }

    private func performFullReset() {
        for item in savedManga { modelContext.delete(item) }
        for col in collections { modelContext.delete(col) }
        for prog in chapterProgress { modelContext.delete(prog) }
        for sess in sessions { modelContext.delete(sess) }
        try? modelContext.save()

        container.localStore.clearAllImportedFiles()
        container.readingService.clearPageMetadataCache()
        container.preferences.resetToDefaults()
        Task {
            await container.imageCache.clearAllCachesAsync()
            await container.mangaService.clearMetadataCache()
            refreshStorageUsage()
            statusBannerMessage = "Все локальные данные и настройки сброшены."
        }
    }
}
