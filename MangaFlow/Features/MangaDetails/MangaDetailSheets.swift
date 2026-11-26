import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct CollectionPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var savedManga: SavedManga
    @Query(sort: \MangaCollection.name) private var collections: [MangaCollection]

    @State private var newCollectionName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Быстрое создание коллекции") {
                    HStack {
                        TextField("Название новой коллекции…", text: $newCollectionName)
                        Button("Создать") {
                            createAndAssign()
                        }
                        .disabled(newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Ваши коллекции") {
                    if collections.isEmpty {
                        Text("Коллекций пока нет. Создайте первую выше, чтобы добавить в неё этот тайтл.")
                            .font(.mfCaption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(collections) { collection in
                            let isMember = savedManga.collections.contains(where: { $0.id == collection.id })
                            Button {
                                Haptics.selection()
                                if isMember {
                                    savedManga.collections.removeAll { $0.id == collection.id }
                                } else {
                                    savedManga.collections.append(collection)
                                }
                                collection.updatedAt = Date()
                                try? modelContext.save()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: collection.iconSymbol)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 24)
                                    Text(collection.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: isMember ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isMember ? Color.accentColor : .secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("В коллекцию")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func createAndAssign() {
        let trimmed = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let col = MangaCollection(name: trimmed)
        modelContext.insert(col)
        savedManga.collections.append(col)
        newCollectionName = ""
        try? modelContext.save()
    }
}

struct LocalChapterImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let manga: Manga
    let onImported: () -> Void

    @State private var chapterNumber: String = "1"
    @State private var chapterTitle: String = ""
    @State private var showFileImporter = false
    @State private var errorMessage: String? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Параметры главы (на русском)") {
                    TextField("Номер главы (напр. 1 или 12.5)", text: $chapterNumber)
                        .keyboardType(.decimalPad)
                    TextField("Название главы (необязательно)", text: $chapterTitle)
                }

                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Выбрать изображения страниц или папку…", systemImage: "photo.stack")
                    }
                } footer: {
                    Text("Выберите файлы страниц (.jpg, .png, .webp, .heic) или папку с упорядоченными страницами главы. Страницы сохраняются локально и доступны без интернета.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.mfCaption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Импорт офлайн-главы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image, .folder],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    do {
                        try LocalChapterStore.shared.importChapterImages(
                            mangaId: manga.id,
                            chapterNumberText: chapterNumber,
                            chapterTitle: chapterTitle.isEmpty ? nil : chapterTitle,
                            imageURLs: urls
                        )
                        onImported()
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
        }
    }
}

struct CoverArtworkPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let manga: Manga

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                CachedAsyncImage(url: manga.coverURL, contentMode: .fit) {
                    DefaultCoverPlaceholder(title: manga.title)
                }
                .padding(20)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
        }
    }
}
