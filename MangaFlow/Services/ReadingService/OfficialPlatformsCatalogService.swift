import Foundation

/// Aggregates and classifies verified authorized official publisher & reading platform links
/// (MANGA Plus, WEBTOON, Tapas, Comikey, INKR, K MANGA, Manta, Tappytoon, VIZ, and official Russian publishers)
/// without inventing URLs or scraping DRM/paywalled platforms.
enum OfficialPlatformsCatalogService {

    static func collectAuthorizedPlatforms(
        for manga: Manga,
        additionalLinks: [AuthorizedPlatformLink] = []
    ) -> [AuthorizedPlatformLink] {
        var collected: [AuthorizedPlatformLink] = []
        var seenURLs: Set<String> = []

        func appendIfNew(_ link: AuthorizedPlatformLink) {
            let key = link.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !seenURLs.contains(key) else { return }
            seenURLs.insert(key)
            collected.append(link)
        }

        // 1. Add verified official platform links already discovered from MangaUpdates / adapters
        for link in additionalLinks {
            appendIfNew(link)
        }

        // 2. Inspect externalLinks aggregated from AniList, MangaDex, Shikimori, Jikan, Kitsu
        for ext in manga.externalLinks {
            guard let parsedURL = URL(string: ext.url),
                  let host = parsedURL.host?.lowercased() else { continue }

            // Skip metadata-only catalog sites from the "Official Reading Platforms" strip
            if host.contains("anilist.co") || host.contains("myanimelist.net")
                || host.contains("shikimori.") || host.contains("kitsu.")
                || host.contains("mangaupdates.com") || host.contains("mangadex.org")
                || host.contains("twitter.com") || host.contains("x.com") {
                continue
            }

            let sourceKind = ChapterContentSource.from(externalURL: parsedURL)
            let platformName: String
            if sourceKind != .externalOfficial {
                platformName = sourceKind.displayName
            } else {
                platformName = ext.siteName
            }

            let normalizedExplicitLang: String? = {
                guard let raw = ext.language?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
                let low = raw.lowercased()
                if low == "ru" || low.contains("rus") { return "RU" }
                if low == "en" || low.contains("eng") { return "EN" }
                if low == "ko" || low.contains("kor") { return "KO" }
                if low == "ja" || low == "jp" || low.contains("jap") { return "JA" }
                if low.hasPrefix("zh") || low.contains("chin") { return "ZH" }
                if low == "fr" || low.contains("fren") { return "FR" }
                if low == "es" || low.contains("span") { return "ES" }
                if low == "de" || low.contains("germ") { return "DE" }
                if low == "th" || low.contains("thai") { return "TH" }
                if low == "id" || low.contains("indon") { return "ID" }
                return String(raw.prefix(4)).uppercased()
            }()
            let langBadge = normalizedExplicitLang
                ?? MangaUpdatesService.inferLanguageBadge(url: parsedURL, rawLabel: ext.siteName)

            appendIfNew(AuthorizedPlatformLink(
                platformName: platformName,
                url: ext.url,
                languageBadge: langBadge,
                sourceKind: sourceKind,
                requiresOfficialAppOrAuth: true
            ))
        }

        // Prioritize Russian platforms first, then English major legal reading platforms, then original KO/JA, then other languages
        return collected.sorted { lhs, rhs in
            let lPriority = Self.platformSortPriority(lhs)
            let rPriority = Self.platformSortPriority(rhs)
            if lPriority != rPriority { return lPriority < rPriority }
            return lhs.platformName.localizedCaseInsensitiveCompare(rhs.platformName) == .orderedAscending
        }
    }

    private static func platformSortPriority(_ link: AuthorizedPlatformLink) -> Int {
        if link.languageBadge == "RU" || link.sourceKind == .officialRussian { return 0 }
        if link.languageBadge == "EN" && link.sourceKind != .externalOfficial { return 1 }
        if link.languageBadge == "EN" { return 2 }
        if link.languageBadge == "KO" || link.languageBadge == "JA" { return 3 }
        if link.sourceKind != .externalOfficial { return 4 }
        return 5
    }
}
