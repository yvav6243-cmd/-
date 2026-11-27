import SwiftUI
import SwiftData
import Charts

struct StatisticsView: View {
    @Environment(AppContainer.self) private var container

    @Query private var savedManga: [SavedManga]
    @Query(sort: \ReadingSessionRecord.endedAt, order: .reverse)
    private var sessions: [ReadingSessionRecord]

    @State private var selectedTimeframe: StatsTimeframe = .monthly

    private var totalChaptersRead: Int {
        let librarySum = savedManga.reduce(0) { $0 + $1.chaptersRead }
        let sessionSum = sessions.reduce(0) { $0 + $1.chaptersCompleted }
        return max(librarySum, sessionSum)
    }

    private var totalMangaCompleted: Int {
        savedManga.filter { $0.readingStatus == .completed }.count
    }

    private var totalPagesRead: Int {
        sessions.reduce(0) { $0 + $1.pagesRead }
    }

    private var totalReadingMinutes: Int {
        sessions.reduce(0) { $0 + $1.durationSeconds } / 60
    }

    private var streaks: (current: Int, longest: Int) {
        ReadingStatsCalculator.currentAndLongestStreak(sessions: sessions)
    }

    private var weeklyChaptersRead: Int {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        return sessions
            .filter { $0.endedAt >= weekAgo }
            .reduce(0) { $0 + max($1.chaptersCompleted, $1.pagesRead >= 18 ? 1 : 0) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AdaptiveAppCanvas(accent: container.preferences.accentPalette.color)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                        summaryMetricsGrid
                        weeklyGoalCard
                        ActivityHeatmapView(columns: ReadingStatsCalculator.buildHeatmapGrid(sessions: sessions))
                            .padding(.horizontal, DesignTokens.Spacing.md)
                        readingTrendChartCard
                        favoriteGenresSection
                        libraryBreakdownSection
                        readingHistorySection
                    }
                    .padding(.vertical, DesignTokens.Spacing.sm)
                    .padding(.bottom, DesignTokens.Spacing.xl)
                }
            }
            .navigationTitle("Статистика")
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
        }
    }

    private var summaryMetricsGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            statTile(
                title: "Прочитано глав",
                value: "\(totalChaptersRead)",
                subtitle: "\(totalPagesRead) стр. в сессиях",
                icon: "book.pages.fill",
                tint: .accentColor
            )
            statTile(
                title: "Завершено",
                value: "\(totalMangaCompleted)",
                subtitle: "Прочитанных тайтлов",
                icon: "checkmark.seal.fill",
                tint: .green
            )
            statTile(
                title: "Серия дней",
                value: "\(streaks.current) дн.",
                subtitle: "Рекорд: \(streaks.longest) дн.",
                icon: "flame.fill",
                tint: .orange
            )
            statTile(
                title: "Время чтения",
                value: formattedReadingTime,
                subtitle: "Сессий: \(sessions.count)",
                icon: "clock.fill",
                tint: .purple
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var formattedReadingTime: String {
        if totalReadingMinutes >= 60 {
            let hours = Double(totalReadingMinutes) / 60.0
            return String(format: "%.1f ч", hours)
        }
        return "\(totalReadingMinutes) мин"
    }

    private func statTile(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
            }
            Text(value)
                .font(.mfStatValue)
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.mfMicro)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
    }

    private var weeklyGoalCard: some View {
        let goal = max(1, container.preferences.weeklyChapterGoal)
        let ratio = min(1.0, Double(weeklyChaptersRead) / Double(goal))

        return HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 7)
                    .frame(width: 58, height: 58)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(Color.accentColor.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 58, height: 58)
                Text("\(Int((ratio * 100).rounded()))%")
                    .font(.mfMicro)
                    .fontWeight(.bold)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Еженедельная цель")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text("Прочитано \(weeklyChaptersRead) из \(goal) глав за последние 7 дней")
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.md, elevation: .subtle, tint: .accentColor)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    private var readingTrendChartCard: some View {
        let points = ReadingStatsCalculator.buildTimeSeries(sessions: sessions, timeframe: selectedTimeframe)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Динамика чтения")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Picker("Период", selection: $selectedTimeframe) {
                    ForEach(StatsTimeframe.allCases) { tf in
                        Text(tf == .monthly ? "30 дн." : "12 мес.").tag(tf)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 138)
            }

            Chart(points) { point in
                BarMark(
                    x: .value("Период", point.date, unit: selectedTimeframe == .monthly ? .day : .month),
                    y: .value("Страницы", point.pagesRead)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(4)
            }
            .frame(height: 185)
            .chartYAxis {
                AxisMarks(position: .leading)
            }
        }
        .padding(16)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    @ViewBuilder
    private var favoriteGenresSection: some View {
        let genres = ReadingStatsCalculator.computeFavoriteGenres(savedManga: savedManga)

        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Любимые жанры", subtitle: "С учётом прочитанных глав и сохранённых тайтлов")

            if genres.isEmpty {
                Text("Добавьте тайтлы в библиотеку или начните чтение, чтобы увидеть распределение жанров.")
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)
            } else {
                Chart(genres) { item in
                    BarMark(
                        x: .value("Главы", item.chaptersWeight),
                        y: .value("Жанр", item.genre)
                    )
                    .foregroundStyle(Color.accentColor.gradient)
                    .cornerRadius(5)
                    .annotation(position: .trailing) {
                        Text("\(item.mangaCount) т.")
                            .font(.mfMicro)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: CGFloat(genres.count * 38 + 20))
            }
        }
        .padding(16)
        .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
        .padding(.horizontal, DesignTokens.Spacing.md)
    }

    @ViewBuilder
    private var libraryBreakdownSection: some View {
        let dist = ReadingStatsCalculator.computeStatusDistribution(savedManga: savedManga)

        if !dist.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Распределение по статусам", subtitle: "Состав вашей библиотеки")

                HStack(spacing: 20) {
                    Chart(dist) { item in
                        SectorMark(
                            angle: .value("Количество", item.count),
                            innerRadius: .ratio(0.62),
                            angularInset: 2
                        )
                        .foregroundStyle(by: .value("Статус", item.status.displayName))
                        .cornerRadius(4)
                    }
                    .frame(width: 130, height: 130)
                    .chartLegend(.hidden)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(dist) { item in
                            HStack {
                                Image(systemName: item.status.icon)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 16)
                                Text(item.status.displayName)
                                    .font(.mfCaption)
                                Spacer()
                                Text("\(item.count)")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                            }
                        }
                    }
                }
            }
            .padding(16)
            .ios27Glass(cornerRadius: DesignTokens.Radius.lg, prominence: .subtle)
            .padding(.horizontal, DesignTokens.Spacing.md)
        }
    }

    private var readingHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "История чтения",
                subtitle: sessions.isEmpty ? "Сессий пока нет" : "Последние \(min(25, sessions.count)) сессий"
            )
            .padding(.horizontal, DesignTokens.Spacing.md)

            if sessions.isEmpty {
                EmptyStateView(
                    icon: "clock.arrow.circlepath",
                    title: "История пока пуста",
                    message: "Откройте любую главу в читалке MangaFlow или отметьте прогресс чтения."
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(sessions.prefix(25)) { session in
                        let matchingSaved = savedManga.first(where: { $0.mangaId == session.mangaId })
                        if let matchingSaved {
                            NavigationLink(value: matchingSaved.toDomainManga()) {
                                sessionRow(session: session)
                            }
                            .buttonStyle(.plain)
                        } else {
                            sessionRow(session: session)
                        }
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
            }
        }
    }

    private func sessionRow(session: ReadingSessionRecord) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: session.coverURL, contentMode: .fill) {
                DefaultCoverPlaceholder(title: session.mangaTitle)
            }
            .frame(width: 44, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(session.mangaTitle)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(session.chapterLabel) • \(session.pagesRead) стр.")
                    .font(.mfCaption)
                    .foregroundStyle(.secondary)
                Text(DateFormatters.shortDateTime.string(from: session.endedAt))
                    .font(.mfMicro)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Text("\(max(1, session.durationSeconds / 60)) мин")
                .font(.mfCaption)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: DesignTokens.Radius.sm, elevation: .subtle)
    }
}
