import Foundation

struct ResolvedChapterProgress: Equatable {
    let isCompleted: Bool
    let lastPageIndex: Int
    let totalPages: Int
    let updatedAt: Date?
    let sourceChapterId: String?

    var hasPartialProgress: Bool {
        !isCompleted && lastPageIndex > 0
    }

    var progressFraction: Double {
        if isCompleted { return 1.0 }
        guard totalPages > 0 else { return 0.0 }
        return min(1.0, max(0.0, Double(lastPageIndex + 1) / Double(totalPages)))
    }

    /// Maps saved page index when switching between translation teams so reading progress is preserved.
    func mappedStartPage(for targetChapter: Chapter) -> Int {
        if isCompleted { return 0 }
        guard lastPageIndex > 0 else { return 0 }

        if sourceChapterId == targetChapter.id {
            return lastPageIndex
        }

        if let targetTotal = targetChapter.pageCount, targetTotal > 1, totalPages > 1 {
            if abs(targetTotal - totalPages) <= 3 {
                return min(lastPageIndex, targetTotal - 1)
            }
            let ratio = Double(lastPageIndex) / Double(totalPages - 1)
            let mapped = Int((ratio * Double(targetTotal - 1)).rounded())
            return min(max(0, mapped), targetTotal - 1)
        }

        return lastPageIndex
    }
}

enum ChapterDeduplicationEngine {

    /// Intelligently groups duplicate translations of the same chapter while protecting genuinely distinct content
    /// (volume-reset anthologies, split parts, distinct specials/extras/one-shots, and translator notices).
    static func buildChapterGroups(
        from chapters: [Chapter],
        preferredLanguage: ContentLanguage = .russian,
        preferredGroupKey: String? = nil,
        perChapterSelection: [String: String] = [:]
    ) -> [ChapterGroup] {
        guard !chapters.isEmpty else { return [] }

        let volumeResetsPerVolume = detectVolumeResetSeries(chapters: chapters)

        // Maintain ordered buckets keyed by canonical content key, supporting multiple distinct sub-buckets per baseKey
        var buckets: [String: [Chapter]] = [:]
        var bucketKeysByBaseKey: [String: [String]] = [:]
        var orderedKeys: [String] = []

        for chapter in chapters {
            let baseKey = makeCanonicalKey(
                for: chapter,
                includeVolumeInKey: volumeResetsPerVolume
            )

            let candidateKeys = bucketKeysByBaseKey[baseKey] ?? []
            var matchedKey: String? = nil
            for key in candidateKeys {
                if let existing = buckets[key],
                   !isGenuinelyDifferentContent(candidate: chapter, existingInBucket: existing) {
                    matchedKey = key
                    break
                }
            }

            let targetKey: String
            if let matchedKey {
                targetKey = matchedKey
            } else if candidateKeys.isEmpty {
                targetKey = baseKey
            } else {
                targetKey = "\(baseKey)|distinct:\(chapter.id)"
            }

            if buckets[targetKey] == nil {
                orderedKeys.append(targetKey)
                bucketKeysByBaseKey[baseKey, default: []].append(targetKey)
                buckets[targetKey] = [chapter]
            } else {
                buckets[targetKey]?.append(chapter)
            }
        }

        var groups: [ChapterGroup] = []
        groups.reserveCapacity(orderedKeys.count)

        for key in orderedKeys {
            guard let rawList = buckets[key], !rawList.isEmpty else { continue }

            // Sort translations inside the group by Russian priority, preferred team, readability, page completeness, and date
            let sortedTranslations = sortTranslations(
                rawList,
                preferredLanguage: preferredLanguage,
                preferredGroupKey: preferredGroupKey
            )

            let selected: Chapter
            if let explicitId = perChapterSelection[key],
               let explicitMatch = sortedTranslations.first(where: { $0.id == explicitId }) {
                selected = explicitMatch
            } else {
                selected = sortedTranslations[0]
            }

            let parsedNum = parseChapterNumber(selected.numberText, numericFallback: selected.number)
            let volumeText = selected.volumeText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? selected.volumeText
                : sortedTranslations.compactMap(\.volumeText).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

            let displayNumber = preferredDisplayNumber(from: sortedTranslations, selected: selected)

            let group = ChapterGroup(
                id: "\(selected.mangaId)::\(key)",
                mangaId: selected.mangaId,
                canonicalKey: key,
                displayNumberText: displayNumber,
                sortNumber: parsedNum.sortValue,
                volumeText: volumeText,
                chapterKind: selected.chapterKind,
                translations: sortedTranslations,
                selectedChapter: selected
            )
            groups.append(group)
        }

        return sortGroupsAscending(groups)
    }

    /// Aggregates all available translation teams across the chapter list, sorted by coverage (most chapters translated first).
    static func extractTranslationTeams(from chapters: [Chapter]) -> [TranslationTeamOption] {
        var counts: [String: (groupId: String?, name: String, lang: String, count: Int)] = [:]
        var seenPerTeamChapter: [String: Set<String>] = [:]

        for ch in chapters {
            let key = ch.normalizedTranslationGroupKey
            let chMarker = ch.numberText.isEmpty ? ch.id : normalizeNumberString(ch.numberText)
            if seenPerTeamChapter[key, default: []].contains(chMarker) {
                continue
            }
            seenPerTeamChapter[key, default: []].insert(chMarker)

            if var entry = counts[key] {
                entry.count += 1
                counts[key] = entry
            } else {
                counts[key] = (
                    groupId: ch.translationGroupId,
                    name: ch.translationTeamDisplay,
                    lang: ch.languageCode,
                    count: 1
                )
            }
        }

        return counts.map { key, val in
            TranslationTeamOption(
                groupKey: key,
                groupId: val.groupId,
                displayName: val.name,
                languageCode: val.lang,
                chapterCount: val.count
            )
        }
        .sorted {
            if $0.chapterCount != $1.chapterCount {
                return $0.chapterCount > $1.chapterCount
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Resolves reading progress for a `ChapterGroup` across all sibling translation releases so switching teams never drops progress.
    static func resolveProgress(
        for group: ChapterGroup,
        records: [ChapterProgressRecord],
        fallbackChaptersReadCount: Int = 0
    ) -> ResolvedChapterProgress {
        let siblingIds = Set(group.translations.map(\.id))

        let matchingRecords = records.filter { rec in
            guard rec.mangaId == group.mangaId else { return false }
            if rec.chapterId == group.selectedChapter.id { return true }
            if rec.canonicalGroupKey == group.canonicalKey { return true }
            if siblingIds.contains(rec.chapterId) { return true }
            if group.chapterKind == .regular,
               let gNum = group.sortNumber,
               let rNum = rec.chapterNumberValue,
               rNum == gNum,
               (rec.canonicalGroupKey == nil || rec.canonicalGroupKey == group.canonicalKey) {
                return true
            }
            return false
        }

        if !matchingRecords.isEmpty {
            let anyCompleted = matchingRecords.contains(where: \.isCompleted)
            // Prefer exact selected chapter record if it has progress, otherwise pick the latest/furthest sibling record
            let bestRecord = matchingRecords
                .sorted { lhs, rhs in
                    if lhs.isCompleted != rhs.isCompleted { return lhs.isCompleted && !rhs.isCompleted }
                    if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                    return lhs.lastPageIndex > rhs.lastPageIndex
                }
                .first!

            return ResolvedChapterProgress(
                isCompleted: anyCompleted,
                lastPageIndex: bestRecord.lastPageIndex,
                totalPages: bestRecord.totalPages,
                updatedAt: bestRecord.updatedAt,
                sourceChapterId: bestRecord.chapterId
            )
        }

        // Fallback to manual chapter tracker count for regular integer chapters
        if group.chapterKind == .regular,
           let num = group.sortNumber,
           fallbackChaptersReadCount > 0,
           Int(num.rounded(.down)) <= fallbackChaptersReadCount {
            return ResolvedChapterProgress(
                isCompleted: true,
                lastPageIndex: 0,
                totalPages: group.selectedChapter.pageCount ?? 0,
                updatedAt: nil,
                sourceChapterId: nil
            )
        }

        return ResolvedChapterProgress(
            isCompleted: false,
            lastPageIndex: 0,
            totalPages: group.selectedChapter.pageCount ?? 0,
            updatedAt: nil,
            sourceChapterId: nil
        )
    }

    /// Filters and sorts grouped chapters according to user query, sort mode, and read state.
    static func filterAndSort(
        groups: [ChapterGroup],
        searchQuery: String,
        sortOrder: ChapterSortOrder,
        progressLookup: (ChapterGroup) -> ResolvedChapterProgress
    ) -> [ChapterGroup] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [ChapterGroup]

        if trimmed.isEmpty {
            filtered = groups
        } else {
            let normQuery = RussianCatalogLocalization.normalizeForMatching(trimmed)
            filtered = groups.filter { group in
                if group.displayNumberText.localizedCaseInsensitiveContains(trimmed) { return true }
                if group.primaryHeaderLabel.localizedCaseInsensitiveContains(trimmed) { return true }
                if let title = group.title,
                   title.localizedCaseInsensitiveContains(trimmed)
                    || (!normQuery.isEmpty && RussianCatalogLocalization.normalizeForMatching(title).contains(normQuery)) {
                    return true
                }
                for tr in group.translations {
                    if tr.translationTeamDisplay.localizedCaseInsensitiveContains(trimmed)
                        || (!normQuery.isEmpty && RussianCatalogLocalization.normalizeForMatching(tr.translationTeamDisplay).contains(normQuery)) {
                        return true
                    }
                    if let t = tr.title, t.localizedCaseInsensitiveContains(trimmed) {
                        return true
                    }
                }
                return false
            }
        }

        let ascending = sortGroupsAscending(filtered)
        switch sortOrder {
        case .oldestFirst:
            return ascending
        case .newestFirst:
            return Array(ascending.reversed())
        case .unreadFirst:
            return ascending.sorted { lhs, rhs in
                let lProg = progressLookup(lhs)
                let rProg = progressLookup(rhs)
                // In-progress chapters first, then unread chapters in reading order, then read chapters
                let lRank = lProg.hasPartialProgress ? 0 : (lProg.isCompleted ? 2 : 1)
                let rRank = rProg.hasPartialProgress ? 0 : (rProg.isCompleted ? 2 : 1)
                if lRank != rRank { return lRank < rRank }
                return compareAscending(lhs, rhs)
            }
        }
    }

    /// Finds the next chapter the user should read: active in-progress chapter first, else first unread chapter in ascending order.
    static func nextUnreadGroup(
        in ascendingGroups: [ChapterGroup],
        progressLookup: (ChapterGroup) -> ResolvedChapterProgress
    ) -> ChapterGroup? {
        let readable = ascendingGroups.filter(\.isDirectlyReadableInApp)
        guard !readable.isEmpty else { return nil }

        // 1. Most recently updated in-progress chapter
        let inProgress = readable
            .map { (group: $0, prog: progressLookup($0)) }
            .filter { $0.prog.hasPartialProgress }
            .sorted { ($0.prog.updatedAt ?? .distantPast) > ($1.prog.updatedAt ?? .distantPast) }
        if let active = inProgress.first?.group {
            return active
        }

        // 2. First unread chapter in natural ascending reading order
        if let firstUnread = readable.first(where: { !progressLookup($0).isCompleted }) {
            return firstUnread
        }

        // 3. All read -> return latest chapter
        return readable.last
    }

    // MARK: - Catalog Coverage & Completeness Diagnostics

    struct CatalogCoverageReport: Equatable {
        let totalUniqueGroups: Int
        let readableUniqueGroups: Int
        let externalOnlyUniqueGroups: Int
        let regularChapterCount: Int
        let decimalAndSpecialCount: Int
        let highestRegularChapter: Int?
        let missingRegularChapterCount: Int
        let latestGroup: ChapterGroup?
        let contentSources: [ChapterContentSource]
        let isPartialCatalog: Bool
    }

    /// Analyzes deduplicated chapter groups to honestly detect partial catalogs, missing chapter gaps,
    /// latest available chapter, and actual content sources without inflating counts using extras/decimals.
    static func analyzeCatalogCoverage(
        groups: [ChapterGroup],
        knownTotalChapters: Int?,
        failedPageCount: Int = 0,
        isTruncatedByProviderLimit: Bool = false
    ) -> CatalogCoverageReport {
        let readableGroups = groups.filter(\.isDirectlyReadableInApp)
        let externalOnlyGroups = groups.filter { !$0.isDirectlyReadableInApp }

        let regularInts: Set<Int> = Set(groups.compactMap { group -> Int? in
            guard group.chapterKind == .regular,
                  let sortVal = group.sortNumber,
                  sortVal >= 1,
                  sortVal.truncatingRemainder(dividingBy: 1) == 0 else {
                return nil
            }
            return Int(sortVal)
        })

        let decimalAndSpecialCount = groups.filter { $0.chapterKind != .regular }.count
        let highestRegular = regularInts.max()

        let expectedCeiling: Int
        if let known = knownTotalChapters, known > 0 {
            expectedCeiling = max(known, highestRegular ?? 0)
        } else {
            expectedCeiling = highestRegular ?? 0
        }

        let missingRegularCount: Int
        if expectedCeiling >= 1 && !regularInts.isEmpty {
            missingRegularCount = max(0, expectedCeiling - regularInts.count)
        } else if let known = knownTotalChapters, known > 0 {
            missingRegularCount = known
        } else {
            missingRegularCount = 0
        }

        // Latest available chapter: highest numerically numbered chapter (preferring readable if tied), falling back to last group
        let latestGroup = groups.last(where: { $0.sortNumber != nil }) ?? groups.last

        let sources = groups
            .flatMap { $0.translations.map(\.contentSource) }
            .uniqued()

        let partial = failedPageCount > 0
            || isTruncatedByProviderLimit
            || missingRegularCount > 0
            || (knownTotalChapters ?? 0) > regularInts.count && (knownTotalChapters ?? 0) > 0

        return CatalogCoverageReport(
            totalUniqueGroups: groups.count,
            readableUniqueGroups: readableGroups.count,
            externalOnlyUniqueGroups: externalOnlyGroups.count,
            regularChapterCount: regularInts.count,
            decimalAndSpecialCount: decimalAndSpecialCount,
            highestRegularChapter: highestRegular,
            missingRegularChapterCount: missingRegularCount,
            latestGroup: latestGroup,
            contentSources: sources,
            isPartialCatalog: partial
        )
    }

    // MARK: - Canonical Key & Content Equivalence Helpers

    static func parseChapterNumber(
        _ rawText: String,
        numericFallback: Double?
    ) -> (canonical: String?, sortValue: Double?, partTag: String?) {
        var trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, numericFallback, nil)
        }

        // Strip common textual prefixes such as "Ch. 15", "Chapter 15.5", "Гл. 42", "Глава 12", "#7"
        if let prefixRegex = try? NSRegularExpression(
            pattern: "^(?:chapter|chap\\.?|ch\\.?|глава|гл\\.?|#)\\s*",
            options: [.caseInsensitive]
        ) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            let stripped = prefixRegex.stringByReplacingMatches(in: trimmed, options: [], range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                trimmed = stripped
            }
        }

        // Handle standard numeric formats like "01", "1", "1.0", "015.50", "15,5"
        let normalizedDots = trimmed.replacingOccurrences(of: ",", with: ".")
        if let val = Double(normalizedDots) {
            return (formatCanonicalNumber(val), val, nil)
        }

        // Handle split/alphanumeric numbering like "15a", "15b", "15-1", "15-2"
        let lower = normalizedDots.lowercased()
        if let regex = try? NSRegularExpression(pattern: "^0*([0-9]+(?:\\.[0-9]+)?)[\\s\\-]*([a-zа-я]|[0-9]+)$", options: []),
           let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let baseRange = Range(match.range(at: 1), in: lower),
           let suffixRange = Range(match.range(at: 2), in: lower),
           let baseVal = Double(lower[baseRange]) {
            let suffix = String(lower[suffixRange])
            let subOffset: Double
            if let intSuffix = Int(suffix) {
                subOffset = Double(min(intSuffix, 99)) * 0.001
            } else if let scalar = suffix.unicodeScalars.first {
                subOffset = Double(min(Int(scalar.value % 32) + 1, 99)) * 0.001
            } else {
                subOffset = 0.001
            }
            let baseCanonical = formatCanonicalNumber(baseVal)
            return ("\(baseCanonical)\(suffix)", baseVal + subOffset, suffix)
        }

        return (lower, numericFallback, nil)
    }

    private static func formatCanonicalNumber(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        // Strip trailing zeros e.g. 15.50 -> "15.5"
        var str = String(format: "%.4f", value)
        while str.hasSuffix("0") { str.removeLast() }
        if str.hasSuffix(".") { str.removeLast() }
        return str
    }

    private static func normalizeNumberString(_ raw: String) -> String {
        parseChapterNumber(raw, numericFallback: Double(raw)).canonical ?? raw.lowercased()
    }

    private static func extractTitlePartTag(_ title: String?) -> String? {
        guard let title, !title.isEmpty else { return nil }
        let lower = title.lowercased()
        let patterns = [
            "(?:часть|ч\\.|part|pt\\.?)\\s*([0-9]+)",
            "\\(([0-9]+)\\s*/\\s*[0-9]+\\)"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []),
               let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
               let numRange = Range(match.range(at: 1), in: lower) {
                return "p\(lower[numRange])"
            }
        }
        return nil
    }

    private static func isLikelyNoticeOrAnnouncement(_ chapter: Chapter) -> Bool {
        let lower = (chapter.title ?? "").lowercased()
        let noticeKeywords = ["объявление", "перерыв", "важно", "уведомление", "announcement", "hiatus notice", "notice"]
        if noticeKeywords.contains(where: { lower.contains($0) }) {
            return true
        }
        if let pages = chapter.pageCount, pages > 0, pages <= 2, chapter.chapterKind == .special {
            return true
        }
        return false
    }

    private static func detectVolumeResetSeries(chapters: [Chapter]) -> Bool {
        var groupNumberVolumes: [String: Set<String>] = [:]
        for ch in chapters where ch.chapterKind == .regular {
            guard let vol = ch.volumeText?.trimmingCharacters(in: .whitespacesAndNewlines), !vol.isEmpty,
                  let numCanon = parseChapterNumber(ch.numberText, numericFallback: ch.number).canonical else {
                continue
            }
            let composite = "\(ch.normalizedTranslationGroupKey)|\(numCanon)"
            groupNumberVolumes[composite, default: []].insert(vol)
            if (groupNumberVolumes[composite]?.count ?? 0) >= 2 {
                return true
            }
        }
        return false
    }

    private static func makeCanonicalKey(for chapter: Chapter, includeVolumeInKey: Bool) -> String {
        let parsed = parseChapterNumber(chapter.numberText, numericFallback: chapter.number)
        let titlePart = parsed.partTag ?? extractTitlePartTag(chapter.title)
        let volClean = chapter.volumeText?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Unnumbered specials / extras / one-shots use normalized title + optional volume
        guard let canonicalNum = parsed.canonical else {
            let normTitle = RussianCatalogLocalization.normalizeForMatching(chapter.title ?? "")
            if !normTitle.isEmpty {
                if let volClean, !volClean.isEmpty {
                    return "special:v\(volClean):\(normTitle)"
                }
                return "special:\(normTitle)"
            }
            return "special:id:\(chapter.id)"
        }

        // Chapter 0 or explicitly named extras/specials with distinct titles shouldn't collapse unrelated extras
        if (canonicalNum == "0" || chapter.chapterKind == .oneshot) {
            let normTitle = RussianCatalogLocalization.normalizeForMatching(chapter.title ?? "")
            if !normTitle.isEmpty {
                return "zero:\(canonicalNum):\(normTitle)"
            }
        }

        var parts: [String] = []
        if includeVolumeInKey, let volClean, !volClean.isEmpty {
            parts.append("v:\(volClean)")
        }
        parts.append("n:\(canonicalNum)")
        if let titlePart {
            parts.append("part:\(titlePart)")
        }
        if isLikelyNoticeOrAnnouncement(chapter) {
            parts.append("notice")
        }
        return parts.joined(separator: "|")
    }

    private static func isGenuinelyDifferentContent(candidate: Chapter, existingInBucket: [Chapter]) -> Bool {
        // Guard 1: Translator notice/announcement vs full chapter
        let candidateIsNotice = isLikelyNoticeOrAnnouncement(candidate)
        if existingInBucket.contains(where: { isLikelyNoticeOrAnnouncement($0) != candidateIsNotice }) {
            return true
        }

        // Guard 2: Extreme page-count mismatch where one is a 1-2 page note and another is a full chapter (>=10 pages)
        if let candPages = candidate.pageCount, candPages > 0 {
            for existing in existingInBucket {
                if let exPages = existing.pageCount, exPages > 0 {
                    if (candPages <= 2 && exPages >= 10) || (exPages <= 2 && candPages >= 10) {
                        return true
                    }
                }
            }
        }

        // Guard 3: Same translation group & same source & same language uploading two distinct releases with different volume or distinct titles
        let sameTeamReleases = existingInBucket.filter {
            $0.normalizedTranslationGroupKey == candidate.normalizedTranslationGroupKey
                && $0.languageCode.lowercased() == candidate.languageCode.lowercased()
                && $0.contentSource == candidate.contentSource
        }

        for sameTeam in sameTeamReleases {
            let v1 = sameTeam.volumeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let v2 = candidate.volumeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !v1.isEmpty && !v2.isEmpty && v1 != v2 {
                return true
            }
            let t1 = RussianCatalogLocalization.normalizeForMatching(sameTeam.title ?? "")
            let t2 = RussianCatalogLocalization.normalizeForMatching(candidate.title ?? "")
            if !t1.isEmpty && !t2.isEmpty && t1 != t2 && !t1.contains(t2) && !t2.contains(t1) {
                return true
            }
        }

        return false
    }

    private static func sortTranslations(
        _ list: [Chapter],
        preferredLanguage: ContentLanguage,
        preferredGroupKey: String?
    ) -> [Chapter] {
        list.sorted { lhs, rhs in
            // 1. User's preferred translation team for this manga
            if let preferredGroupKey {
                let lMatch = lhs.normalizedTranslationGroupKey == preferredGroupKey
                let rMatch = rhs.normalizedTranslationGroupKey == preferredGroupKey
                if lMatch != rMatch { return lMatch && !rMatch }
            }

            // 2. Requested language (Russian by default)
            let lLang = lhs.languageCode.lowercased() == preferredLanguage.rawValue.lowercased()
            let rLang = rhs.languageCode.lowercased() == preferredLanguage.rawValue.lowercased()
            if lLang != rLang { return lLang && !rLang }

            // 3. In-app readable (hosted or offline local) before external-only URL
            if lhs.isDirectlyReadableInApp != rhs.isDirectlyReadableInApp {
                return lhs.isDirectlyReadableInApp && !rhs.isDirectlyReadableInApp
            }

            // 4. Higher page count (more complete release)
            let lPages = lhs.pageCount ?? 0
            let rPages = rhs.pageCount ?? 0
            if lPages != rPages { return lPages > rPages }

            // 5. Newer upload / deterministic team name tie-breaker
            if let lDate = lhs.publishedAt, let rDate = rhs.publishedAt, lDate != rDate {
                return lDate > rDate
            }
            return lhs.translationTeamDisplay.localizedCaseInsensitiveCompare(rhs.translationTeamDisplay) == .orderedAscending
        }
    }

    private static func preferredDisplayNumber(from translations: [Chapter], selected: Chapter) -> String {
        let selTrimmed = selected.numberText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !selTrimmed.isEmpty {
            return parseChapterNumber(selTrimmed, numericFallback: selected.number).canonical ?? selTrimmed
        }
        if let alt = translations.first(where: { !$0.numberText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let trimmed = alt.numberText.trimmingCharacters(in: .whitespacesAndNewlines)
            return parseChapterNumber(trimmed, numericFallback: alt.number).canonical ?? trimmed
        }
        return ""
    }

    private static func sortGroupsAscending(_ groups: [ChapterGroup]) -> [ChapterGroup] {
        groups.sorted(by: compareAscending)
    }

    private static func compareAscending(_ lhs: ChapterGroup, _ rhs: ChapterGroup) -> Bool {
        // Compare volume when both belong to a volume-reset anthology key
        if lhs.canonicalKey.hasPrefix("v:") && rhs.canonicalKey.hasPrefix("v:"),
           let lv = lhs.volumeText.flatMap(Double.init),
           let rv = rhs.volumeText.flatMap(Double.init),
           lv != rv {
            return lv < rv
        }

        switch (lhs.sortNumber, rhs.sortNumber) {
        case let (l?, r?) where l != r:
            return l < r
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            let cmp = lhs.displayNumberText.localizedStandardCompare(rhs.displayNumberText)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return (lhs.title ?? "").localizedCaseInsensitiveCompare(rhs.title ?? "") == .orderedAscending
        }
    }
}
