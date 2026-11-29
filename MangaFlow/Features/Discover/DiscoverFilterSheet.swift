import SwiftUI

struct DiscoverFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filters: SearchFilters
    let onApply: () -> Void

    private let selectableStatuses: [PublicationStatus] = [
        .releasing, .finished, .hiatus, .cancelled, .notYetReleased
    ]

    private var selectableYears: [Int] {
        let currentYear = Calendar.current.component(.year, from: Date())
        return Array((1985...currentYear).reversed())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Язык перевода", selection: $filters.language) {
                        ForEach(ContentLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }

                    Picker("Доступность глав", selection: $filters.availabilityFilter) {
                        ForEach(TranslationAvailabilityFilter.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                } header: {
                    Text("Язык и статус перевода")
                } footer: {
                    Text("По умолчанию используется русский язык (RU). Поиск охватывает Shikimori, MangaDex, AniList, MyAnimeList, Kitsu и MangaUpdates без автоматической подмены английскими главами.")
                }

                Section("Сортировка и статус чтения") {
                    Picker("Сортировать", selection: $filters.sortBy) {
                        ForEach(DiscoverSortOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }

                    Picker("Статус в библиотеке", selection: $filters.readingStatusFilter) {
                        Text("Любой").tag(LibraryReadingStatus?.none)
                        ForEach(LibraryReadingStatus.allCases) { status in
                            Label(status.displayName, systemImage: status.icon).tag(LibraryReadingStatus?.some(status))
                        }
                    }
                }

                Section("Формат и выпуск") {
                    Picker("Категория", selection: $filters.category) {
                        Text("Все категории").tag(MangaCategory?.none)
                        ForEach(MangaCategory.allCases) { cat in
                            Text(cat.displayName).tag(MangaCategory?.some(cat))
                        }
                    }

                    Picker("Статус выпуска", selection: $filters.status) {
                        Text("Любой статус").tag(PublicationStatus?.none)
                        ForEach(selectableStatuses) { status in
                            Text(status.displayName).tag(PublicationStatus?.some(status))
                        }
                    }

                    Picker("Год релиза", selection: $filters.releaseYear) {
                        Text("Любой год").tag(Int?.none)
                        ForEach(selectableYears, id: \.self) { year in
                            Text(String(year)).tag(Int?.some(year))
                        }
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Минимальный рейтинг")
                            Spacer()
                            if let minRating = filters.minimumRating, minRating > 0 {
                                Text(String(format: "от %.1f", minRating))
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Text("Любой")
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Slider(
                            value: Binding(
                                get: { filters.minimumRating ?? 0 },
                                set: { filters.minimumRating = $0 > 0.5 ? $0 : nil }
                            ),
                            in: 0...9.5,
                            step: 0.5
                        )
                    }
                } header: {
                    Text("Оценка")
                }

                Section("Жанры") {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(SearchFilters.availableGenres, id: \.self) { genre in
                            let isSelected = filters.selectedGenres.contains(genre)
                            Button {
                                Haptics.selection()
                                if isSelected {
                                    filters.selectedGenres.remove(genre)
                                } else {
                                    filters.selectedGenres.insert(genre)
                                }
                            } label: {
                                Text(genre)
                                    .font(.mfCaption)
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .ios27Chip(isSelected: isSelected)
                            }
                            .buttonStyle(.liquidGlassPress)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Фильтры и источники")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Сбросить") {
                        filters.reset()
                    }
                    .disabled(!filters.hasActiveFilters)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Применить") {
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
