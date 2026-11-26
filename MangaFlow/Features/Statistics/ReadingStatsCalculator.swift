import Foundation

enum StatsTimeframe: String, CaseIterable, Identifiable {
    case monthly = "Monthly (30d)"
    case yearly = "Yearly (12m)"

    var id: String { rawValue }
}

struct TimeBucketPoint: Identifiable, Equatable {
    let id: String
    let label: String
    let date: Date
    let pagesRead: Int
    let chaptersCompleted: Int
    let minutesRead: Int
}

struct GenreStatItem: Identifiable, Equatable {
    var id: String { genre }
    let genre: String
    let mangaCount: Int
    let chaptersWeight: Int
}

struct StatusDistributionItem: Identifiable, Equatable {
    var id: String { status.rawValue }
    let status: LibraryReadingStatus
    let count: Int
}

struct ActivityDayCell: Identifiable, Equatable {
    var id: String { dayKey }
    let date: Date
    let dayKey: String
    let pagesRead: Int
    let chaptersRead: Int
    let minutesRead: Int

    var intensityLevel: Int {
        if pagesRead == 0 && chaptersRead == 0 { return 0 }
        if pagesRead < 20 { return 1 }
        if pagesRead < 50 { return 2 }
        if pagesRead < 100 { return 3 }
        return 4
    }
}

enum ReadingStatsCalculator {
    static func currentAndLongestStreak(
        sessions: [ReadingSessionRecord],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (current: Int, longest: Int) {
        let activeDayKeys = Set(sessions.map(\.dayKey))
        guard !activeDayKeys.isEmpty else { return (0, 0) }

        // Current streak (allowing today or yesterday as anchor)
        var currentStreak = 0
        var cursor = calendar.startOfDay(for: referenceDate)
        let todayKey = DateFormatters.dayKey(for: cursor, calendar: calendar)
        if !activeDayKeys.contains(todayKey),
           let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }

        while activeDayKeys.contains(DateFormatters.dayKey(for: cursor, calendar: calendar)) {
            currentStreak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        // Longest streak across all sorted dates
        let parsedDates: [Date] = activeDayKeys
            .compactMap { DateFormatters.dayKeyFormatter.date(from: $0) }
            .sorted()

        var longest = 0
        var run = 0
        var previousDate: Date? = nil

        for date in parsedDates {
            if let prev = previousDate,
               let diff = calendar.dateComponents([.day], from: prev, to: date).day,
               diff == 1 {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previousDate = date
        }

        return (currentStreak, max(longest, currentStreak))
    }

    static func buildHeatmapGrid(
        sessions: [ReadingSessionRecord],
        weeks: Int = 14,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [[ActivityDayCell]] {
        var grouped: [String: (pages: Int, chapters: Int, seconds: Int)] = [:]
        for session in sessions {
            var cur = grouped[session.dayKey] ?? (0, 0, 0)
            cur.pages += session.pagesRead
            cur.chapters += max(session.chaptersCompleted, session.pagesRead >= 15 ? 1 : 0)
            cur.seconds += session.durationSeconds
            grouped[session.dayKey] = cur
        }

        let endOfGrid = calendar.startOfDay(for: referenceDate)
        let totalDays = weeks * 7
        guard let startOfGrid = calendar.date(byAdding: .day, value: -(totalDays - 1), to: endOfGrid) else {
            return []
        }

        var columns: [[ActivityDayCell]] = []
        var currentColumn: [ActivityDayCell] = []

        for offset in 0..<totalDays {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startOfGrid) else { continue }
            let key = DateFormatters.dayKey(for: dayDate, calendar: calendar)
            let stats = grouped[key] ?? (0, 0, 0)
            let cell = ActivityDayCell(
                date: dayDate,
                dayKey: key,
                pagesRead: stats.pages,
                chaptersRead: stats.chapters,
                minutesRead: stats.seconds / 60
            )
            currentColumn.append(cell)
            if currentColumn.count == 7 {
                columns.append(currentColumn)
                currentColumn = []
            }
        }

        if !currentColumn.isEmpty {
            columns.append(currentColumn)
        }
        return columns
    }

    static func buildTimeSeries(
        sessions: [ReadingSessionRecord],
        timeframe: StatsTimeframe,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimeBucketPoint] {
        switch timeframe {
        case .monthly:
            let today = calendar.startOfDay(for: referenceDate)
            let shortFormatter = DateFormatter()
            shortFormatter.dateFormat = "MMM d"

            var byDay: [String: (pages: Int, chapters: Int, seconds: Int)] = [:]
            for s in sessions {
                var entry = byDay[s.dayKey] ?? (0, 0, 0)
                entry.pages += s.pagesRead
                entry.chapters += max(s.chaptersCompleted, s.pagesRead >= 18 ? 1 : 0)
                entry.seconds += s.durationSeconds
                byDay[s.dayKey] = entry
            }

            return (0..<30).reversed().compactMap { daysAgo in
                guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { return nil }
                let key = DateFormatters.dayKey(for: date, calendar: calendar)
                let val = byDay[key] ?? (0, 0, 0)
                return TimeBucketPoint(
                    id: key,
                    label: shortFormatter.string(from: date),
                    date: date,
                    pagesRead: val.pages,
                    chaptersCompleted: val.chapters,
                    minutesRead: val.seconds / 60
                )
            }

        case .yearly:
            let monthFormatter = DateFormatter()
            monthFormatter.dateFormat = "MMM"

            let startOfCurrentMonth = calendar.date(
                from: calendar.dateComponents([.year, .month], from: referenceDate)
            ) ?? referenceDate

            return (0..<12).reversed().compactMap { monthsAgo in
                guard let monthStart = calendar.date(byAdding: .month, value: -monthsAgo, to: startOfCurrentMonth),
                      let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) else {
                    return nil
                }

                let matching = sessions.filter { $0.endedAt >= monthStart && $0.endedAt < nextMonth }
                let pages = matching.reduce(0) { $0 + $1.pagesRead }
                let chapters = matching.reduce(0) { $0 + max($1.chaptersCompleted, $1.pagesRead >= 18 ? 1 : 0) }
                let secs = matching.reduce(0) { $0 + $1.durationSeconds }

                return TimeBucketPoint(
                    id: "\(calendar.component(.year, from: monthStart))-\(calendar.component(.month, from: monthStart))",
                    label: monthFormatter.string(from: monthStart),
                    date: monthStart,
                    pagesRead: pages,
                    chaptersCompleted: chapters,
                    minutesRead: secs / 60
                )
            }
        }
    }

    static func computeFavoriteGenres(savedManga: [SavedManga]) -> [GenreStatItem] {
        var counts: [String: (series: Int, chapters: Int)] = [:]
        for manga in savedManga where manga.isInLibrary || manga.chaptersRead > 0 {
            let chWeight = max(1, manga.chaptersRead)
            for genre in manga.genres {
                var entry = counts[genre] ?? (0, 0)
                entry.series += 1
                entry.chapters += chWeight
                counts[genre] = entry
            }
        }

        return counts.map { key, val in
            GenreStatItem(genre: key, mangaCount: val.series, chaptersWeight: val.chapters)
        }
        .sorted {
            if $0.chaptersWeight != $1.chaptersWeight {
                return $0.chaptersWeight > $1.chaptersWeight
            }
            return $0.mangaCount > $1.mangaCount
        }
        .prefix(6)
        .map { $0 }
    }

    static func computeStatusDistribution(savedManga: [SavedManga]) -> [StatusDistributionItem] {
        LibraryReadingStatus.allCases.compactMap { status in
            let count = savedManga.filter { $0.readingStatus == status }.count
            return count > 0 ? StatusDistributionItem(status: status, count: count) : nil
        }
    }
}
