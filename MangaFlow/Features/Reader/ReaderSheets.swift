import SwiftUI

struct ReaderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: MangaReaderViewModel
    let onStyleChanged: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Режим чтения") {
                    Picker("Режим", selection: $viewModel.readingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.readingMode) { _, _ in onStyleChanged() }

                    if viewModel.readingMode == .horizontalPaged {
                        Picker("Направление", selection: $viewModel.readingDirection) {
                            ForEach(ReadingDirection.allCases) { dir in
                                Text(dir.title).tag(dir)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: viewModel.readingDirection) { _, _ in onStyleChanged() }

                        Picker("Масштаб страницы", selection: $viewModel.fitMode) {
                            ForEach(ReaderFitMode.allCases) { fit in
                                Text(fit.title).tag(fit)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Отступ между страницами")
                                Spacer()
                                Text("\(Int(viewModel.verticalSpacing)) пт")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $viewModel.verticalSpacing, in: 0...24, step: 2)
                        }
                    }
                }

                Section("Фон и яркость") {
                    Picker("Фон читалки", selection: $viewModel.backgroundTheme) {
                        ForEach(ReaderBackgroundTheme.allCases) { bg in
                            Text(bg.title).tag(bg)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "sun.min.fill")
                                .foregroundStyle(.secondary)
                            Slider(value: $viewModel.brightnessLevel, in: 0.25...1.0, step: 0.05)
                            Image(systemName: "sun.max.fill")
                                .foregroundStyle(.yellow)
                        }
                    }

                    Toggle("Показывать счётчик страниц", isOn: $viewModel.showPersistentCounter)
                }
            }
            .navigationTitle("Настройки чтения")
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

struct ChapterListSheet: View {
    @Environment(\.dismiss) private var dismiss
    let chapters: [Chapter]
    let currentChapter: Chapter
    let onSelectChapter: (Chapter) -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    let isCurrent = chapter.id == currentChapter.id
                    Button {
                        Haptics.selection()
                        onSelectChapter(chapter)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(chapter.displayTitle)
                                    .font(.system(size: 15, weight: isCurrent ? .bold : .medium))
                                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                Text(chapter.translationTeamDisplay)
                                    .font(.mfMicro)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isCurrent {
                                Text("Сейчас")
                                    .font(.mfMicro)
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule(style: .continuous))
                            }
                        }
                    }
                    .id(chapter.id)
                }
                .onAppear {
                    proxy.scrollTo(currentChapter.id, anchor: .center)
                }
            }
            .navigationTitle("Список глав (\(chapters.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
