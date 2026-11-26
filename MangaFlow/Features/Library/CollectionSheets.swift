import SwiftUI
import SwiftData
import PhotosUI

struct CollectionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingCollection: MangaCollection?

    @State private var name: String = ""
    @State private var subtitle: String = ""
    @State private var selectedIcon: String = "books.vertical.fill"

    private let symbolOptions = [
        "books.vertical.fill", "sparkles", "flame.fill", "heart.fill",
        "moon.stars.fill", "crown.fill", "bolt.fill", "leaf.fill",
        "wand.and.stars", "globe.asia.australia.fill", "bookmark.fill", "trophy.fill"
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Информация о коллекции") {
                    TextField("Название коллекции", text: $name)
                    TextField("Описание (необязательно)", text: $subtitle)
                }

                Section("Значок") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(symbolOptions, id: \.self) { symbol in
                            let isSelected = selectedIcon == symbol
                            Button {
                                Haptics.selection()
                                selectedIcon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .frame(width: 42, height: 42)
                                    .background(
                                        isSelected ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(existingCollection == nil ? "Новая коллекция" : "Редактирование")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        saveCollection()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let col = existingCollection {
                    name = col.name
                    subtitle = col.subtitle
                    selectedIcon = col.iconSymbol
                }
            }
        }
    }

    private func saveCollection() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        if let col = existingCollection {
            col.name = trimmedName
            col.subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            col.iconSymbol = selectedIcon
            col.updatedAt = Date()
        } else {
            let newCol = MangaCollection(
                name: trimmedName,
                subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
                iconSymbol: selectedIcon
            )
            modelContext.insert(newCol)
        }
        try? modelContext.save()
    }
}

struct CollectionDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext

    @Bindable var collection: MangaCollection
    @Query(sort: \SavedManga.title) private var allSaved: [SavedManga]

    @State private var showEditSheet = false
    @State private var showAddTitlesSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                if !collection.subtitle.isEmpty {
                    Text(collection.subtitle)
                        .font(.mfBody)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DesignTokens.Spacing.md)
                }

                if collection.items.isEmpty {
                    EmptyStateView(
                        icon: collection.iconSymbol,
                        title: "Коллекция пуста",
                        message: "Добавляйте тайтлы из вашей библиотеки или со страницы любого произведения.",
                        actionTitle: "Добавить из библиотеки",
                        action: { showAddTitlesSheet = true }
                    )
                    .padding(.top, 32)
                } else {
                    let columns = Array(
                        repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                        count: container.preferences.libraryGridColumns
                    )
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(collection.items) { saved in
                            NavigationLink(value: saved.toDomainManga()) {
                                MangaPosterCard(manga: saved.toDomainManga(), savedRecord: saved)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    collection.items.removeAll { $0.mangaId == saved.mangaId }
                                    collection.updatedAt = Date()
                                    try? modelContext.save()
                                } label: {
                                    Label("Убрать из коллекции", systemImage: "folder.badge.minus")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                }
            }
            .padding(.vertical, DesignTokens.Spacing.sm)
        }
        .navigationTitle(collection.name)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showAddTitlesSheet = true
                } label: {
                    Image(systemName: "plus")
                }

                Button {
                    showEditSheet = true
                } label: {
                    Image(systemName: "pencil")
                }
            }
        }
        .sheet(isPresented: $showEditSheet) {
            CollectionEditorSheet(existingCollection: collection)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddTitlesSheet) {
            NavigationStack {
                List {
                    let candidates = allSaved.filter(\.isInLibrary)
                    if candidates.isEmpty {
                        Text("Сначала сохраните тайтлы в библиотеку, чтобы добавить их в коллекцию.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(candidates) { item in
                            let included = collection.items.contains(where: { $0.mangaId == item.mangaId })
                            Button {
                                Haptics.selection()
                                if included {
                                    collection.items.removeAll { $0.mangaId == item.mangaId }
                                } else {
                                    collection.items.append(item)
                                }
                                collection.updatedAt = Date()
                                try? modelContext.save()
                            } label: {
                                HStack {
                                    Text(item.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(included ? Color.accentColor : .secondary)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Управление составом")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { showAddTitlesSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct LocalMangaCreatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var title: String = ""
    @State private var originalTitle: String = ""
    @State private var author: String = ""
    @State private var synopsis: String = ""
    @State private var category: MangaCategory = .manga
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var coverData: Data? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Офлайн-тайтл на русском") {
                    TextField("Название на русском", text: $title)
                    TextField("Оригинальное название (необязательно)", text: $originalTitle)
                    TextField("Автор / Художник", text: $author)
                    Picker("Категория", selection: $category) {
                        ForEach(MangaCategory.allCases) { cat in
                            Text(cat.displayName).tag(cat)
                        }
                    }
                    TextField("Описание на русском", text: $synopsis, axis: .vertical)
                        .lineLimit(3...6)
                }

                Section("Обложка (необязательно)") {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        HStack {
                            Label("Выбрать изображение обложки", systemImage: "photo.on.rectangle")
                            Spacer()
                            if coverData != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Добавить офлайн-тайтл")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        createLocalEntry()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newValue in
                Task {
                    if let data = try? await newValue?.loadTransferable(type: Data.self) {
                        coverData = data
                    }
                }
            }
        }
    }

    private func createLocalEntry() {
        let localId = "local-\(UUID().uuidString)"
        var savedCoverURL: URL? = nil
        if let coverData {
            savedCoverURL = try? LocalChapterStore.shared.saveCustomCoverImage(coverData, mangaId: localId)
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOrig = originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSyn = synopsis.trimmingCharacters(in: .whitespacesAndNewlines)

        let manga = Manga(
            id: localId,
            source: .local,
            title: cleanTitle,
            russianTitle: cleanTitle,
            originalTitle: cleanOrig.isEmpty ? nil : cleanOrig,
            synopsis: cleanSyn,
            hasRussianSynopsis: !cleanSyn.isEmpty,
            availableTranslatedLanguages: ["ru"],
            coverURL: savedCoverURL,
            authors: trimmedAuthor.isEmpty ? ["Локальная коллекция"] : [trimmedAuthor],
            tags: ["Офлайн"],
            releaseYear: Calendar.current.component(.year, from: Date()),
            status: .releasing,
            category: category,
            updatedAt: Date()
        )

        let record = SavedManga(manga: manga, readingStatus: .reading)
        modelContext.insert(record)
        try? modelContext.save()
    }
}
