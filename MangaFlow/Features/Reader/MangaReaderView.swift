import SwiftUI
import SwiftData
import UIKit

struct MangaReaderView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let launchContext: ReaderLaunchContext

    @Query private var savedMangaList: [SavedManga]

    @State private var viewModel: MangaReaderViewModel?
    @State private var isHUDHidden = false
    @State private var showSettingsSheet = false
    @State private var showChapterListSheet = false
    @State private var verticalScrollPosition: Int? = 0
    @State private var didApplyInitialScroll = false

    var body: some View {
        Group {
            if let vm = viewModel {
                readerCanvas(vm: vm)
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView()
                        .tint(.white)
                }
            }
        }
        .statusBarHidden(isHUDHidden)
        .task {
            if viewModel == nil {
                let saved = savedMangaList.first(where: { $0.mangaId == launchContext.manga.id })
                let vm = MangaReaderViewModel(
                    context: launchContext,
                    preferences: container.preferences,
                    savedManga: saved,
                    readingService: container.readingService,
                    imageCache: container.imageCache
                )
                viewModel = vm
                if container.preferences.keepScreenAwakeWhileReading {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
                await vm.loadCurrentChapterPages(targetStartPage: launchContext.startPageIndex)
                verticalScrollPosition = vm.currentPageIndex
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let vm = viewModel {
                vm.persistProgress(modelContext: modelContext)
                vm.flushReadingSession(modelContext: modelContext)
            }
        }
    }

    @ViewBuilder
    private func readerCanvas(vm: MangaReaderViewModel) -> some View {
        ZStack {
            vm.backgroundTheme.backgroundColor
                .ignoresSafeArea()

            if vm.isLoading {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(vm.backgroundTheme.foregroundColor)
                    Text("Загрузка \(vm.currentChapter.shortLabel)…")
                        .font(.mfSubtitle)
                        .foregroundStyle(vm.backgroundTheme.foregroundColor.opacity(0.8))
                }
            } else if let err = vm.errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 34))
                        .foregroundStyle(.orange)
                    Text("Не удалось открыть главу")
                        .font(.mfSectionTitle)
                        .foregroundStyle(vm.backgroundTheme.foregroundColor)
                    Text(err)
                        .font(.mfCaption)
                        .foregroundStyle(vm.backgroundTheme.foregroundColor.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)

                    HStack(spacing: 12) {
                        Button("Закрыть") {
                            dismiss()
                        }
                        .buttonStyle(.bordered)

                        Button("Повторить") {
                            Task { await vm.loadCurrentChapterPages() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if !vm.pages.isEmpty {
                switch vm.readingMode {
                case .verticalScroll:
                    verticalStripReader(vm: vm)
                case .horizontalPaged:
                    horizontalPagedReader(vm: vm)
                }
            }

            // Software brightness veil
            if vm.brightnessLevel < 0.99 {
                Color.black
                    .opacity(1.0 - vm.brightnessLevel)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // Minimalist floating page counter when HUD is hidden
            if isHUDHidden && vm.showPersistentCounter && !vm.pages.isEmpty {
                VStack {
                    Spacer()
                    Text("\(vm.currentPageIndex + 1) / \(vm.pages.count)")
                        .font(.mfMicro)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: Capsule(style: .continuous))
                        .padding(.bottom, 10)
                }
                .allowsHitTesting(false)
            }

            // Top & Bottom Liquid Glass HUD
            if !isHUDHidden {
                hudOverlay(vm: vm)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            ReaderSettingsSheet(viewModel: vm) {
                vm.persistStylePreferencesToManga(modelContext: modelContext)
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showChapterListSheet) {
            ChapterListSheet(
                chapters: vm.allChapters,
                currentChapter: vm.currentChapter
            ) { selected in
                Task {
                    didApplyInitialScroll = false
                    await vm.switchToChapter(selected, startAtPage: 0, modelContext: modelContext)
                    verticalScrollPosition = 0
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func verticalStripReader(vm: MangaReaderViewModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: CGFloat(vm.verticalSpacing)) {
                    ForEach(vm.pages, id: \.index) { page in
                        ZoomablePageView(
                            page: page,
                            fitMode: .fitWidth,
                            foregroundColor: vm.backgroundTheme.foregroundColor,
                            isPagedMode: false
                        ) { _, _ in
                            toggleHUD()
                        }
                        .id(page.index)
                    }

                    chapterTransitionFooter(vm: vm)
                        .padding(.vertical, 36)
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $verticalScrollPosition, anchor: .center)
            .onAppear {
                if !didApplyInitialScroll && vm.currentPageIndex > 0 {
                    didApplyInitialScroll = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        proxy.scrollTo(vm.currentPageIndex, anchor: .top)
                    }
                }
            }
            .onChange(of: verticalScrollPosition) { _, newPos in
                if let newPos {
                    vm.onPageChanged(newIndex: newPos, modelContext: modelContext)
                }
            }
        }
        .ignoresSafeArea(edges: .vertical)
    }

    private func horizontalPagedReader(vm: MangaReaderViewModel) -> some View {
        @Bindable var bindableVM = vm

        return TabView(selection: $bindableVM.currentPageIndex) {
            ForEach(vm.pages, id: \.index) { page in
                ZoomablePageView(
                    page: page,
                    fitMode: vm.fitMode,
                    foregroundColor: vm.backgroundTheme.foregroundColor,
                    isPagedMode: true
                ) { tapLocation, size in
                    handlePagedTap(location: tapLocation, in: size, vm: vm)
                }
                .environment(\.layoutDirection, .leftToRight)
                .tag(page.index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(
            \.layoutDirection,
            vm.readingDirection == .rightToLeft ? .rightToLeft : .leftToRight
        )
        .ignoresSafeArea()
        .onChange(of: vm.currentPageIndex) { _, newIndex in
            vm.onPageChanged(newIndex: newIndex, modelContext: modelContext)
        }
    }

    private func chapterTransitionFooter(vm: MangaReaderViewModel) -> some View {
        VStack(spacing: 14) {
            Text("Глава \(vm.currentChapter.numberText) прочитана")
                .font(.mfSectionTitle)
                .foregroundStyle(vm.backgroundTheme.foregroundColor)

            if let next = vm.nextChapter {
                Button {
                    Haptics.impact(.medium)
                    Task {
                        didApplyInitialScroll = false
                        await vm.switchToChapter(next, startAtPage: 0, modelContext: modelContext)
                        verticalScrollPosition = 0
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("Следующая: \(next.shortLabel)")
                            .fontWeight(.semibold)
                        Image(systemName: "arrow.right")
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Color.accentColor.gradient, in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Text("Это последняя доступная глава на выбранном языке.")
                    .font(.mfCaption)
                    .foregroundStyle(vm.backgroundTheme.foregroundColor.opacity(0.7))

                Button("Вернуться к описанию") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private func hudOverlay(vm: MangaReaderViewModel) -> some View {
        VStack {
            // Top Bar
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.manga.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(vm.currentChapter.displayTitle)
                        .font(.mfCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    showChapterListSheet = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .liquidGlassCard(cornerRadius: DesignTokens.Radius.lg, elevation: .floating)
            .padding(.horizontal, 12)
            .padding(.top, 6)

            Spacer()

            // Bottom Scrubber & Chapter Switcher Bar
            if !vm.pages.isEmpty {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button {
                            if let prev = vm.previousChapter {
                                Haptics.selection()
                                Task {
                                    didApplyInitialScroll = false
                                    await vm.switchToChapter(prev, startAtPage: 0, modelContext: modelContext)
                                    verticalScrollPosition = 0
                                }
                            }
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.previousChapter == nil)
                        .opacity(vm.previousChapter == nil ? 0.35 : 1.0)

                        if vm.pages.count > 1 {
                            Slider(
                                value: Binding(
                                    get: { Double(vm.currentPageIndex) },
                                    set: { newVal in
                                        let target = Int(newVal.rounded())
                                        vm.onPageChanged(newIndex: target, modelContext: modelContext)
                                        verticalScrollPosition = target
                                    }
                                ),
                                in: 0...Double(max(1, vm.pages.count - 1)),
                                step: 1
                            )
                            .environment(
                                \.layoutDirection,
                                (vm.readingMode == .horizontalPaged && vm.readingDirection == .rightToLeft)
                                    ? .rightToLeft
                                    : .leftToRight
                            )
                        } else {
                            Spacer()
                        }

                        Button {
                            if let next = vm.nextChapter {
                                Haptics.selection()
                                Task {
                                    didApplyInitialScroll = false
                                    await vm.switchToChapter(next, startAtPage: 0, modelContext: modelContext)
                                    verticalScrollPosition = 0
                                }
                            }
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.nextChapter == nil)
                        .opacity(vm.nextChapter == nil ? 0.35 : 1.0)
                    }

                    HStack {
                        Text(vm.readingMode == .verticalScroll ? "Вертикально" : "\(vm.readingDirection.shortLabel) • Постранично")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)

                        Spacer()

                        Text("Стр. \(vm.currentPageIndex + 1) из \(vm.pages.count)")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .contentTransition(.numericText())

                        Spacer()

                        Text(vm.currentChapter.shortLabel)
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .liquidGlassCard(cornerRadius: DesignTokens.Radius.lg, elevation: .floating)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
    }

    private func toggleHUD() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isHUDHidden.toggle()
        }
    }

    private func handlePagedTap(location: CGPoint, in size: CGSize, vm: MangaReaderViewModel) {
        guard size.width > 0 else { return }
        let ratio = location.x / size.width

        if ratio >= 0.32 && ratio <= 0.68 {
            toggleHUD()
            return
        }

        let tappedLeft = ratio < 0.32
        let shouldAdvance: Bool
        switch vm.readingDirection {
        case .rightToLeft:
            shouldAdvance = tappedLeft
        case .leftToRight:
            shouldAdvance = !tappedLeft
        }

        if shouldAdvance {
            if vm.currentPageIndex + 1 < vm.pages.count {
                withAnimation(.snappy(duration: 0.22)) {
                    vm.onPageChanged(newIndex: vm.currentPageIndex + 1, modelContext: modelContext)
                }
            } else if let next = vm.nextChapter {
                Haptics.impact(.light)
                Task {
                    await vm.switchToChapter(next, startAtPage: 0, modelContext: modelContext)
                }
            } else {
                toggleHUD()
            }
        } else {
            if vm.currentPageIndex > 0 {
                withAnimation(.snappy(duration: 0.22)) {
                    vm.onPageChanged(newIndex: vm.currentPageIndex - 1, modelContext: modelContext)
                }
            } else if let prev = vm.previousChapter {
                Haptics.impact(.light)
                Task {
                    await vm.switchToChapter(prev, startAtPage: 0, modelContext: modelContext)
                }
            }
        }
    }
}
