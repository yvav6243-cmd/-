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

            let langBadge = (ext.language?.uppercased()).flatMap { $0.isEmpty ? nil : $0 }
                ?? (host.contains(".ru") ? "RU" : "EN")

            appendIfNew(AuthorizedPlatformLink(
                platformName: platformName,
                url: ext.url,
                languageBadge: langBadge,
                sourceKind: sourceKind,
                requiresOfficialAppOrAuth: true
            ))
        }

        // Prioritize Russian platforms first, then major global legal reading platforms
        return collected.sorted { lhs, rhs in
            let lRu = lhs.languageBadge == "RU" || lhs.sourceKind == .officialRussian
            let rRu = rhs.languageBadge == "RU" || rhs.sourceKind == .officialRussian
            if lRu != rRu { return lRu && !rRu }
            let lNamed = lhs.sourceKind != .externalOfficial
            let rNamed = rhs.sourceKind != .externalOfficial
            if lNamed != rNamed { return lNamed && !rNamed }
            return lhs.platformName.localizedCaseInsensitiveCompare(rhs.platformName) == .orderedAscending
        }
    }
}
