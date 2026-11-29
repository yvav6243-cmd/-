import SwiftUI
import SwiftData

struct DiscoverView: View {
    @Environment(AppContainer.self) private var container

    @Query private var savedManga: [SavedManga]

    @State private var viewModel: DiscoverViewModel?
    @State private var isFilterSheetPresented = false

    private var savedById: [String: SavedManga] {
        Dictionary(savedManga.map { ($0.mangaId, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func filteredResults(for vm: DiscoverViewModel) -> [Manga] {
        guard let readingStatus = vm.filters.readingStatusFilter else {
            return vm.results
        }
        return vm.results.filter { manga in
            savedById[manga.id]?.readingStatus == readingStatus
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AdaptiveAppCanvas(accent: container.preferences.accentPalette.color)

                Group {
                    if let vm = viewModel {
                        discoverContent(vm: vm)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .navigationTitle("Обзор")
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
            .task {
                if viewModel == nil {
                    let vm = DiscoverViewModel(mangaService: container.mangaService)
                    vm.filters.language = container.preferences.contentLanguage
                    viewModel = vm
                }
                consumePendingNavigationFilters()
                await viewModel?.loadInitialIfNeeded(preferredSource: container.preferences.preferredMetadataSource)
            }
            .onChange(of: container.pendingDiscoverGenre) { _, _ in
                consumePendingNavigationFilters()
            }
            .onChange(of: container.pendingDiscoverCategory) { _, _ in
                consumePendingNavigationFilters()
            }
        }
    }

    @ViewBuilder
    private func discoverContent(vm: DiscoverViewModel) -> some View {
        @Bindable var bindableVM = vm

        ScrollView {
            LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                languageAndCategoryBar(vm: vm)
                genreChipsStrip(vm: vm)

                if vm.filters.query.isEmpty && !container.preferences.recentSearchQueries.isEmpty {
                    recentSearchesStrip(vm: vm)
                }

                let displayedResults = filteredResults(for: vm)

                if !vm.activeProviders.isEmpty && !displayedResults.isEmpty {
                    ProviderAttributionBar(
                        providers: vm.activeProviders,
                        resultCount: displayedResults.count
                    )
                    .padding(.horizontal, DesignTokens.Spacing.md)
                }

                if vm.isLoading && displayedResults.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                        Text(
                            vm.filters.query.isEmpty
                                ? "Загрузка русскоязычного каталога…"
                                : "Поиск по Shikimori, MangaDex, AniList, MAL, Kitsu и MangaUpdates…"
                        )
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 64)
                } else if let error = vm.errorMessage, displayedResults.isEmpty {
                    ErrorStateView(message: error) {
                        vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                } else if displayedResults.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: vm.filters.availabilityFilter == .withTranslatedChapters
                            ? "Нет тайтлов с главами на выбранном языке"
                            : "Ничего не найдено",
                        message: vm.filters.availabilityFilter == .withTranslatedChapters
                            ? "В открытых источниках не найдено глав на языке «\(vm.filters.language.displayName)» по этому запросу. Переключите на «Все источники», чтобы найти тайтл по 6 базам и проверить статус перевода."
                            : "Попробуйте русское, оригинальное или альтернативное название либо сбросьте активные фильтры.",
                        actionTitle: vm.filters.availabilityFilter == .withTranslatedChapters
                            ? "Искать по всем 6 источникам"
                            : "Сбросить фильтры",
                        action: {
                            if vm.filters.availabilityFilter == .withTranslatedChapters {
                                vm.filters.availabilityFilter = .allCatalog
                            } else {
                                vm.filters.reset()
                                vm.filters.query = ""
                            }
                            vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                        }
                    )
                } else {
                    if vm.useDetailedListLayout {
                        LazyVStack(spacing: 12) {
                            ForEach(displayedResults) { manga in
                                NavigationLink(value: manga) {
                                    MangaRowCard(manga: manga, savedRecord: savedById[manga.id])
                                }
                                .buttonStyle(.liquidGlassPress)
                                .onAppear {
                                    Task {
                                        await vm.loadMoreIfNeeded(
                                            currentItem: manga,
                                            preferredSource: container.preferences.preferredMetadataSource
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, DesignTokens.Spacing.md)
                    } else {
                        let columns = Array(
                            repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                            count: container.preferences.libraryGridColumns
                        )
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(displayedResults) { manga in
                                NavigationLink(value: manga) {
                                    MangaPosterCard(manga: manga, savedRecord: savedById[manga.id])
                                }
                                .buttonStyle(.liquidGlassPress)
                                .onAppear {
                                    Task {
                                        await vm.loadMoreIfNeeded(
                                            currentItem: manga,
                                            preferredSource: container.preferences.preferredMetadataSource
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, DesignTokens.Spacing.md)
                    }

                    if vm.isLoadingMore {
                        HStack {
                            Spacer()
                            ProgressView()
                                .padding(.vertical, 16)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.vertical, DesignTokens.Spacing.xs)
            .padding(.bottom, DesignTokens.Spacing.lg)
        }
        .searchable(
            text: $bindableVM.filters.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Русское, оригинальное или альт. название…"
        )
        .onChange(of: vm.filters.query) { _, _ in
            vm.scheduleDebouncedSearch(
                preferredSource: container.preferences.preferredMetadataSource
            ) { committed in
                container.preferences.recordSearchQuery(committed)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) {
                        vm.useDetailedListLayout.toggle()
                    }
                } label: {
                    Image(systemName: vm.useDetailedListLayout ? "square.grid.3x3" : "list.bullet.rectangle")
                }

                Button {
                    isFilterSheetPresented = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "slider.horizontal.3")
                        if vm.filters.activeFilterCount > 0 {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 8, height: 8)
                                .offset(x: 3, y: -3)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isFilterSheetPresented) {
            DiscoverFilterSheet(filters: $bindableVM.filters) {
                container.preferences.contentLanguage = vm.filters.language
                vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func languageAndCategoryBar(vm: DiscoverViewModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Language selector (Russian by default)
                Menu {
                    ForEach(ContentLanguage.allCases) { lang in
                        Button {
                            Haptics.selection()
                            vm.filters.language = lang
                            container.preferences.contentLanguage = lang
                            vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                        } label: {
                            Label(
                                lang.displayName,
                                systemImage: vm.filters.language == lang ? "checkmark" : "globe"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe")
                            .font(.system(size: 11, weight: .semibold))
                        Text(vm.filters.language.displayName)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7.5)
                    .ios27Chip(isSelected: true)
                }

                // Translation availability mode selector
                Menu {
                    ForEach(TranslationAvailabilityFilter.allCases) { mode in
                        Button {
                            Haptics.selection()
                            vm.filters.availabilityFilter = mode
                            vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                        } label: {
                            Label(
                                mode.displayName,
                                systemImage: vm.filters.availabilityFilter == mode ? "checkmark" : "book.pages"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: vm.filters.availabilityFilter == .withTranslatedChapters ? "checkmark.seal.fill" : "square.stack.3d.up")
                            .font(.system(size: 11, weight: .semibold))
                        Text(
                            vm.filters.availabilityFilter == .withTranslatedChapters
                                ? "С главами (\(vm.filters.language.shortBadge))"
                                : vm.filters.availabilityFilter.shortLabel
                        )
                        .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(vm.filters.availabilityFilter == .withTranslatedChapters ? .white : .primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7.5)
                    .ios27Chip(isSelected: vm.filters.availabilityFilter == .withTranslatedChapters)
                }

                ForEach(MangaCategory.allCases) { category in
                    let isSelected = vm.filters.category == category
                    Button {
                        Haptics.selection()
                        vm.filters.category = isSelected ? nil : category
                        vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                    } label: {
                        Text(category.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isSelected ? .white : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7.5)
                            .ios27Chip(isSelected: isSelected)
                    }
                    .buttonStyle(.liquidGlassPress)
                }

                Menu {
                    ForEach(DiscoverSortOption.allCases) { option in
                        Button {
                            vm.filters.sortBy = option
                            vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                        } label: {
                            Label(
                                option.displayName,
                                systemImage: vm.filters.sortBy == option ? "checkmark" : option.icon
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                        Text(vm.filters.sortBy.displayName)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7.5)
                    .ios27Chip(isSelected: false)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private func genreChipsStrip(vm: DiscoverViewModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(SearchFilters.availableGenres, id: \.self) { genre in
                    let selected = vm.filters.selectedGenres.contains(genre)
                    Button {
                        Haptics.selection()
                        if selected {
                            vm.filters.selectedGenres.remove(genre)
                        } else {
                            vm.filters.selectedGenres.insert(genre)
                        }
                        vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                    } label: {
                        Text(genre)
                            .font(.mfCaption)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .padding(.horizontal, 11.5)
                            .padding(.vertical, 6)
                            .background(
                                selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.10),
                                in: Capsule(style: .continuous)
                            )
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        selected ? Color.accentColor.opacity(0.35) : Color.clear,
                                        lineWidth: 0.6
                                    )
                            }
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private func recentSearchesStrip(vm: DiscoverViewModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(container.preferences.recentSearchQueries, id: \.self) { query in
                    Button {
                        Haptics.selection()
                        vm.filters.query = query
                        vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                    } label: {
                        Text(query)
                            .font(.mfMicro)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .ios27Chip(isSelected: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                }

                Button {
                    container.preferences.clearSearchHistory()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private func consumePendingNavigationFilters() {
        guard let vm = viewModel else { return }
        var changed = false
        if let genre = container.pendingDiscoverGenre {
            vm.filters.reset()
            vm.filters.language = container.preferences.contentLanguage
            vm.filters.selectedGenres = [genre]
            container.pendingDiscoverGenre = nil
            changed = true
        }
        if let category = container.pendingDiscoverCategory {
            vm.filters.reset()
            vm.filters.language = container.preferences.contentLanguage
            vm.filters.category = category
            container.pendingDiscoverCategory = nil
            changed = true
        }
        if changed {
            vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
        }
    }
}
