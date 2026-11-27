import SwiftUI
import SwiftData

enum LibrarySegment: Hashable, Identifiable {
    case all
    case status(LibraryReadingStatus)
    case favorites
    case collections

    var id: String {
        switch self {
        case .all: return "all"
        case .status(let st): return st.rawValue
        case .favorites: return "favorites"
        case .collections: return "collections"
        }
    }

    var title: String {
        switch self {
        case .all: return "Все"
        case .status(let st): return st.displayName
        case .favorites: return "Избранное"
        case .collections: return "Коллекции"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .status(let st): return st.icon
        case .favorites: return "heart.fill"
        case .collections: return "folder.fill"
        }
    }

    static var orderedCases: [LibrarySegment] {
        [
            .all,
            .status(.reading),
            .status(.planToRead),
            .status(.completed),
            .status(.onHold),
            .status(.dropped),
            .favorites,
            .collections
        ]
    }
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case lastRead = "По дате чтения"
    case dateAdded = "По дате добавления"
    case titleAZ = "По алфавиту (А–Я)"
    case personalRating = "По личной оценке"
    case progress = "По прочитанным главам"

    var id: String { rawValue }
}

struct LibraryView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \SavedManga.dateAdded, order: .reverse)
    private var allSaved: [SavedManga]

    @Query(sort: \MangaCollection.updatedAt, order: .reverse)
    private var collections: [MangaCollection]

    @State private var selectedSegment: LibrarySegment = .status(.reading)
    @State private var sortOrder: LibrarySortOrder = .lastRead
    @State private var categoryFilter: MangaCategory? = nil
    @State private var searchText: String = ""
    @State private var useListLayout = false
    @State private var showNewCollectionSheet = false
    @State private var editingCollection: MangaCollection? = nil
    @State private var showCreateLocalMangaSheet = false

    private var libraryManga: [SavedManga] {
        allSaved.filter(\.isInLibrary)
    }

    private var filteredManga: [SavedManga] {
        var list = libraryManga

        switch selectedSegment {
        case .all, .collections:
            break
        case .status(let status):
            list = list.filter { $0.readingStatus == status }
        case .favorites:
            list = list.filter(\.isFavorite)
        }

        if let categoryFilter {
            list = list.filter { $0.category == categoryFilter }
        }

        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let normQuery = RussianCatalogLocalization.normalizeForMatching(trimmed)
            list = list.filter { item in
                let candidateStrings = [
                    item.title,
                    item.russianTitle,
                    item.originalTitle,
                    item.romajiTitle,
                    item.nativeTitle
                ].compactMap { $0 } + item.alternativeTitles + item.authors

                return candidateStrings.contains { str in
                    str.localizedCaseInsensitiveContains(trimmed)
                        || (!normQuery.isEmpty && RussianCatalogLocalization.normalizeForMatching(str).contains(normQuery))
                }
            }
        }

        switch sortOrder {
        case .lastRead:
            list.sort { ($0.lastReadAt ?? $0.dateAdded) > ($1.lastReadAt ?? $1.dateAdded) }
        case .dateAdded:
            list.sort { $0.dateAdded > $1.dateAdded }
        case .titleAZ:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .personalRating:
            list.sort { ($0.personalRating ?? 0) > ($1.personalRating ?? 0) }
        case .progress:
            list.sort { $0.chaptersRead > $1.chaptersRead }
        }

        return list
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AdaptiveAppCanvas(accent: container.preferences.accentPalette.color)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                        segmentFilterBar

                        if selectedSegment == .collections {
                            collectionsGridSection
                        } else {
                            secondaryFilterBar

                            if filteredManga.isEmpty {
                                EmptyStateView(
                                    icon: selectedSegment.icon,
                                    title: emptyTitle,
                                    message: emptySubtitle,
                                    actionTitle: "Перейти в Обзор",
                                    action: { container.selectedTab = .discover }
                                )
                                .padding(.top, 24)
                            } else if useListLayout {
                                LazyVStack(spacing: 12) {
                                    ForEach(filteredManga) { item in
                                        NavigationLink(value: item.toDomainManga()) {
                                            MangaRowCard(manga: item.toDomainManga(), savedRecord: item)
                                        }
                                        .buttonStyle(.liquidGlassPress)
                                        .contextMenu {
                                            libraryContextMenu(for: item)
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
                                    ForEach(filteredManga) { item in
                                        NavigationLink(value: item.toDomainManga()) {
                                            MangaPosterCard(manga: item.toDomainManga(), savedRecord: item)
                                        }
                                        .buttonStyle(.liquidGlassPress)
                                        .contextMenu {
                                            libraryContextMenu(for: item)
                                        }
                                    }
                                }
                                .padding(.horizontal, DesignTokens.Spacing.md)
                            }
                        }
                    }
                    .padding(.vertical, DesignTokens.Spacing.xs)
                    .padding(.bottom, DesignTokens.Spacing.lg)
                }
            }
            .navigationTitle("Библиотека")
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
            .navigationDestination(for: CollectionRoute.self) { route in
                if let collection = collections.first(where: { $0.id == route.id }) {
                    CollectionDetailView(collection: collection)
                }
            }
            .searchable(text: $searchText, prompt: "Поиск по русскому или ориг. названию…")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showCreateLocalMangaSheet = true
                    } label: {
                        Image(systemName: "plus.rectangle.on.folder")
                    }
                    .accessibilityLabel("Добавить офлайн-тайтл")

                    Button {
                        showNewCollectionSheet = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("Новая коллекция")

                    Button {
                        Haptics.selection()
                        withAnimation(.snappy) {
                            useListLayout.toggle()
                        }
                    } label: {
                        Image(systemName: useListLayout ? "square.grid.3x3" : "list.bullet")
                    }
                }
            }
            .sheet(isPresented: $showNewCollectionSheet) {
                CollectionEditorSheet(existingCollection: nil)
                    .presentationDetents([.medium])
            }
            .sheet(item: $editingCollection) { col in
                CollectionEditorSheet(existingCollection: col)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showCreateLocalMangaSheet) {
                LocalMangaCreatorSheet()
            }
        }
    }

    private var segmentFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibrarySegment.orderedCases) { segment in
                    let isSelected = selectedSegment == segment
                    let count = badgeCount(for: segment)

                    Button {
                        Haptics.selection()
                        withAnimation(.snappy) {
                            selectedSegment = segment
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: segment.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(segment.title)
                                .font(.system(size: 13, weight: .semibold))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.mfMicro)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        isSelected ? Color.white.opacity(0.24) : Color.secondary.opacity(0.16),
                                        in: Capsule(style: .continuous)
                                    )
                            }
                        }
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .ios27Chip(isSelected: isSelected)
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private var secondaryFilterBar: some View {
        HStack {
            Menu {
                Button("Все форматы") { categoryFilter = nil }
                ForEach(MangaCategory.allCases) { cat in
                    Button {
                        categoryFilter = cat
                    } label: {
                        Label(
                            cat.displayName,
                            systemImage: categoryFilter == cat ? "checkmark" : "book"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(categoryFilter?.displayName ?? "Все форматы")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .font(.mfCaption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            }

            Spacer()

            Menu {
                ForEach(LibrarySortOrder.allCases) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        Label(
                            order.rawValue,
                            systemImage: sortOrder == order ? "checkmark" : "arrow.up.arrow.down"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .semibold))
                    Text(sortOrder.rawValue)
                }
                .font(.mfCaption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var collectionsGridSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if collections.isEmpty {
                EmptyStateView(
                    icon: "folder.badge.plus",
                    title: "Коллекций пока нет",
                    message: "Объединяйте любимую мангу и манхву в собственные тематические полки.",
                    actionTitle: "Создать коллекцию",
                    action: { showNewCollectionSheet = true }
                )
            } else {
                ForEach(collections) { collection in
                    NavigationLink(value: CollectionRoute(id: collection.id)) {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.15))
                                    .frame(width: 52, height: 52)
                                Image(systemName: collection.iconSymbol)
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(collection.name)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.primary)
                                if !collection.subtitle.isEmpty {
                                    Text(collection.subtitle)
                                        .font(.mfCaption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Text("\(collection.items.count) тайтлов")
                                    .font(.mfMicro)
                                    .foregroundStyle(Color.accentColor)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
                    }
                    .buttonStyle(.liquidGlassPress)
                    .contextMenu {
                        Button {
                            editingCollection = collection
                        } label: {
                            Label("Изменить коллекцию", systemImage: "pencil")
                        }

                        Button(role: .destructive) {
                            modelContext.delete(collection)
                            try? modelContext.save()
                        } label: {
                            Label("Удалить коллекцию", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    @ViewBuilder
    private func libraryContextMenu(for item: SavedManga) -> some View {
        Button {
            item.isFavorite.toggle()
            try? modelContext.save()
        } label: {
            Label(
                item.isFavorite ? "Убрать из избранного" : "В избранное",
                systemImage: item.isFavorite ? "heart.slash" : "heart"
            )
        }

        Menu("Изменить статус") {
            ForEach(LibraryReadingStatus.allCases) { st in
                Button {
                    item.readingStatus = st
                    try? modelContext.save()
                } label: {
                    Label(st.displayName, systemImage: st.icon)
                }
            }
        }

        Button(role: .destructive) {
            item.readingStatus = nil
            item.isFavorite = false
            item.collections.removeAll()
            try? modelContext.save()
        } label: {
            Label("Удалить из библиотеки", systemImage: "trash")
        }
    }

    private func badgeCount(for segment: LibrarySegment) -> Int {
        switch segment {
        case .all:
            return libraryManga.count
        case .status(let st):
            return libraryManga.filter { $0.readingStatus == st }.count
        case .favorites:
            return libraryManga.filter(\.isFavorite).count
        case .collections:
            return collections.count
        }
    }

    private var emptyTitle: String {
        switch selectedSegment {
        case .all: return "Библиотека пуста"
        case .status(let st): return "В списке «\(st.displayName)» пусто"
        case .favorites: return "Нет избранных тайтлов"
        case .collections: return "Нет коллекций"
        }
    }

    private var emptySubtitle: String {
        if !searchText.isEmpty || categoryFilter != nil {
            return "По текущему поисковому запросу или фильтру ничего не найдено."
        }
        return "Добавляйте мангу, манхву и маньхуа из вкладки «Обзор» или создавайте собственные офлайн-серии."
    }
}
