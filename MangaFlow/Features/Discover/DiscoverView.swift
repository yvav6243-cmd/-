import SwiftUI
import SwiftData

struct DiscoverView: View {
    @Environment(AppContainer.self) private var container

    @Query private var savedManga: [SavedManga]

    @State private var viewModel: DiscoverViewModel?
    @State private var isFilterSheetPresented = false

    private var savedById: [String: SavedManga] {
        Dictionary(uniqueKeysWithValues: savedManga.map { ($0.mangaId, $0) })
    }

    var body: some View {
        NavigationStack {
            Group {
                if let vm = viewModel {
                    discoverContent(vm: vm)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

                if vm.isLoading && vm.results.isEmpty {
                    ProgressView("Поиск по русскоязычному каталогу…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 64)
                } else if let error = vm.errorMessage, vm.results.isEmpty {
                    ErrorStateView(message: error) {
                        vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                } else if vm.results.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: vm.filters.requireTranslatedChapters
                            ? "Нет тайтлов с главами на выбранном языке"
                            : "Ничего не найдено",
                        message: vm.filters.requireTranslatedChapters
                            ? "По запросу не найдено открытых глав на языке «\(vm.filters.language.displayName)». Вы можете посмотреть карточки тайтлов в каталоге без переведённых глав или сбросить фильтры."
                            : "Попробуйте ввести русское, оригинальное или альтернативное название либо измените параметры фильтра.",
                        actionTitle: vm.filters.requireTranslatedChapters
                            ? "Показать весь каталог (вкл. без глав)"
                            : "Сбросить фильтры",
                        action: {
                            if vm.filters.requireTranslatedChapters {
                                vm.filters.requireTranslatedChapters = false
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
                            ForEach(vm.results) { manga in
                                NavigationLink(value: manga) {
                                    MangaRowCard(manga: manga, savedRecord: savedById[manga.id])
                                }
                                .buttonStyle(.plain)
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
                            ForEach(vm.results) { manga in
                                NavigationLink(value: manga) {
                                    MangaPosterCard(manga: manga, savedRecord: savedById[manga.id])
                                }
                                .buttonStyle(.plain)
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
        }
        .searchable(
            text: $bindableVM.filters.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Русское, оригинальное или альт. название…"
        )
        .onChange(of: vm.filters.query) { _, _ in
            vm.scheduleDebouncedSearch(preferredSource: container.preferences.preferredMetadataSource)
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
                        Text("Язык: \(vm.filters.language.displayName)")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .liquidGlassPill(isSelected: true)
                }

                // Require translated chapters toggle
                Button {
                    Haptics.selection()
                    vm.filters.requireTranslatedChapters.toggle()
                    vm.applyFiltersImmediately(preferredSource: container.preferences.preferredMetadataSource)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: vm.filters.requireTranslatedChapters ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11, weight: .semibold))
                        Text("С главами (\(vm.filters.language.shortBadge))")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(vm.filters.requireTranslatedChapters ? .white : .primary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .liquidGlassPill(isSelected: vm.filters.requireTranslatedChapters)
                }
                .buttonStyle(.plain)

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
                            .padding(.vertical, 7)
                            .liquidGlassPill(isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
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
                    .padding(.vertical, 7)
                    .liquidGlassPill(isSelected: false)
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
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(
                                selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.10),
                                in: Capsule(style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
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
