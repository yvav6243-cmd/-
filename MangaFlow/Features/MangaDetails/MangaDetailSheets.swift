import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ChapterTranslationPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let group: ChapterGroup
    let progress: ResolvedChapterProgress
    let defaultTeamKey: String?
    let onSelectForChapter: (Chapter) -> Void
    let onSetDefaultTeam: (Chapter) -> Void
    let onClearDefaultTeam: () -> Void
    let onOpenChapter: (Chapter) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(group.primaryHeaderLabel)
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                            if let kindBadge = group.chapterKind.badgeLabel {
                                StatusBadge(text: kindBadge, tint: .orange)
                            }
                            Spacer()
                            StatusBadge(text: group.selectedChapter.languageDisplayBadge, tint: .accentColor)
                        }

                        if let title = group.title, !title.isEmpty {
                            Text(title)
                                .font(.mfBody)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            if progress.isCompleted {
                                Label("Глава прочитана", systemImage: "checkmark.circle.fill")
                                    .font(.mfCaption)
                                    .foregroundStyle(.green)
                            } else if progress.hasPartialProgress {
                                Label(
                                    "Прогресс сохранится при смене команды (стр. \(progress.lastPageIndex + 1)/\(max(progress.totalPages, progress.lastPageIndex + 1)))",
                                    systemImage: "arrow.triangle.2.circlepath.circle.fill"
                                )
                                .font(.mfCaption)
                                .foregroundStyle(Color.accentColor)
                            } else {
                                Text("Доступно переводов: \(group.translations.count)")
                                    .font(.mfCaption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    ForEach(group.translations) { translation in
                        let isSelected = translation.id == group.selectedChapter.id
                        let isDefaultTeam = defaultTeamKey != nil
                            && translation.normalizedTranslationGroupKey == defaultTeamKey

                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                Haptics.selection()
                                onSelectForChapter(translation)
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(translation.translationTeamDisplay)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            if isDefaultTeam {
                                                StatusBadge(text: "По умолчанию", tint: .green)
                                            }
                                        }

                                        if let title = translation.title, !title.isEmpty {
                                            Text(title)
                                                .font(.mfCaption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        HStack(spacing: 6) {
                                            Text(translation.languageDisplayBadge)
                                                .font(.mfMicro)
                                                .foregroundStyle(Color.accentColor)
                                            Text("• \(translation.contentSource.displayName)")
                                            if let pages = translation.pageCount, pages > 0 {
                                                Text("• \(pages) стр.")
                                            }
                                            if let pub = translation.publishedAt {
                                                Text("• \(DateFormatters.relativeString(from: pub))")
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

                            HStack(spacing: 10) {
                                Button {
                                    Haptics.selection()
                                    onSetDefaultTeam(translation)
                                } label: {
                                    Label(
                                        isDefaultTeam ? "Команда по умолчанию" : "Всегда выбирать эту команду",
                                        systemImage: isDefaultTeam ? "star.fill" : "star"
                                    )
                                    .font(.mfMicro)
                                    .foregroundStyle(isDefaultTeam ? .green : Color.accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        (isDefaultTeam ? Color.green : Color.accentColor).opacity(0.12),
                                        in: Capsule(style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                if translation.isDirectlyReadableInApp {
                                    Button {
                                        Haptics.impact(.light)
                                        onSelectForChapter(translation)
                                        dismiss()
                                        onOpenChapter(translation)
                                    } label: {
                                        Label("Читать", systemImage: "book.pages.fill")
                                            .font(.mfMicro)
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5.5)
                                            .ios27Chip(isSelected: true)
                                    }
                                    .buttonStyle(.liquidGlassPress)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Доступные переводы")
                }

                if defaultTeamKey != nil {
                    Section {
                        Button(role: .destructive) {
                            Haptics.selection()
                            onClearDefaultTeam()
                        } label: {
                            Label("Сбросить команду по умолчанию (Автовыбор RU)", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            }
            .navigationTitle("Выбор перевода")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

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
