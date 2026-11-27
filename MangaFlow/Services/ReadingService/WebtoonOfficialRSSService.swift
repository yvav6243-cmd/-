import Foundation

struct WebtoonRSSFeedResult: Equatable {
    let languageCode: String
    let seriesListURL: URL
    let chapters: [Chapter]
    let latestEpisodeNumber: String?
}

/// Official WEBTOON public RSS syndication service (`https://www.webtoons.com/{lang}/{genre}/{slug}/rss?title_no={N}`).
/// Discovers verified official WEBTOON episodes (numbers, titles, publication dates, and direct legal viewer URLs)
/// purely from WEBTOON's standard public RSS feeds without scraping, DRM circumvention, or authentication bypass.
final class WebtoonOfficialRSSService: @unchecked Sendable {
    private let httpClient: HTTPClientProtocol

    init(httpClient: HTTPClientProtocol = HTTPClient.shared) {
        self.httpClient = httpClient
    }

    /// Discovers candidate official WEBTOON series list URLs from aggregated external links & authorized platforms,
    /// returning `(rssURL, listURL, languageCode)` tuples prioritized by `preferredLanguage` first, then English.
    static func discoverRSSFeeds(
        from externalLinks: [ExternalMangaLink],
        authorizedPlatforms: [AuthorizedPlatformLink],
        preferredLanguage: ContentLanguage
    ) -> [(rssURL: URL, listURL: URL, languageCode: String)] {
        var rawURLs: [String] = []
        for link in authorizedPlatforms { rawURLs.append(link.url) }
        for link in externalLinks { rawURLs.append(link.url) }

        var results: [(rssURL: URL, listURL: URL, languageCode: String)] = []
        var seenRSS: Set<String> = []

        for raw in rawURLs {
            guard let parsed = parseWebtoonSeriesURL(raw) else { continue }
            let key = parsed.rssURL.absoluteString.lowercased()
            guard !seenRSS.contains(key) else { continue }
            seenRSS.insert(key)
            results.append(parsed)
        }

        let prefCode = preferredLanguage.rawValue.lowercased()
        return results.sorted { lhs, rhs in
            let lPref = lhs.languageCode == prefCode
            let rPref = rhs.languageCode == prefCode
            if lPref != rPref { return lPref && !rPref }
            let lEn = lhs.languageCode == "en"
            let rEn = rhs.languageCode == "en"
            if lEn != rEn { return lEn && !rEn }
            return lhs.languageCode < rhs.languageCode
        }
    }

    /// Converts an official WEBTOON series list URL into its official public RSS syndication feed URL.
    /// Example:
    /// `https://www.webtoons.com/en/action/omniscient-reader/list?title_no=2154`
    /// -> `https://www.webtoons.com/en/action/omniscient-reader/rss?title_no=2154`
    static func parseWebtoonSeriesURL(_ rawURL: String) -> (rssURL: URL, listURL: URL, languageCode: String)? {
        guard let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(),
              host.contains("webtoons.com"),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        guard let titleNo = comps.queryItems?.first(where: { $0.name.lowercased() == "title_no" })?.value,
              !titleNo.isEmpty else {
            return nil
        }

        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 4 else { return nil }

        let langPath = parts[0].lowercased()
        let normalizedLang: String
        switch langPath {
        case "zh-hant", "zh-hans": normalizedLang = "zh"
        default: normalizedLang = langPath
        }

        let lastSegment = parts.last?.lowercased() ?? ""
        guard lastSegment == "list" || lastSegment == "rss" else { return nil }

        let baseParts = parts.dropLast()
        comps.scheme = "https"
        comps.host = "www.webtoons.com"
        comps.queryItems = [URLQueryItem(name: "title_no", value: titleNo)]

        var rssComps = comps
        rssComps.path = "/" + (baseParts + ["rss"]).joined(separator: "/")

        var listComps = comps
        listComps.path = "/" + (baseParts + ["list"]).joined(separator: "/")

        guard let rssURL = rssComps.url, let listURL = listComps.url else { return nil }
        return (rssURL, listURL, normalizedLang)
    }

    /// Fetches official WEBTOON episodes for the best matching feed (matching `preferredLanguage` if available,
    /// otherwise English official feed for transparent catalog discovery).
    func fetchOfficialEpisodes(
        mangaId: String,
        externalLinks: [ExternalMangaLink],
        authorizedPlatforms: [AuthorizedPlatformLink],
        preferredLanguage: ContentLanguage,
        bypassCache: Bool = false
    ) async -> WebtoonRSSFeedResult? {
        let feeds = Self.discoverRSSFeeds(
            from: externalLinks,
            authorizedPlatforms: authorizedPlatforms,
            preferredLanguage: preferredLanguage
        )
        guard !feeds.isEmpty else { return nil }

        // Check up to 2 highest-priority feeds (requested language first, else EN)
        for feed in feeds.prefix(2) {
            if let data = try? await httpClient.fetchData(from: feed.rssURL, useCache: !bypassCache),
               !data.isEmpty {
                let chapters = Self.parseRSSData(
                    data,
                    mangaId: mangaId,
                    languageCode: feed.languageCode
                )
                if !chapters.isEmpty {
                    let latestNum = chapters
                        .compactMap { ch -> (Double, String)? in
                            guard let n = ch.number, !ch.numberText.isEmpty else { return nil }
                            return (n, ch.numberText)
                        }
                        .max(by: { $0.0 < $1.0 })?.1
                    return WebtoonRSSFeedResult(
                        languageCode: feed.languageCode,
                        seriesListURL: feed.listURL,
                        chapters: chapters,
                        latestEpisodeNumber: latestNum
                    )
                }
            }
        }
        return nil
    }

    /// Parses standard RSS 2.0 XML returned by WEBTOON into verified `Chapter` domain objects.
    static func parseRSSData(
        _ data: Data,
        mangaId: String,
        languageCode: String
    ) -> [Chapter] {
        let delegate = WebtoonRSSXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        let dateFormatter = Self.makeRFC2822DateFormatter()
        var chapters: [Chapter] = []

        for item in delegate.items {
            let rawTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLink = item.link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawTitle.isEmpty,
                  let linkURL = URL(string: rawLink),
                  let host = linkURL.host?.lowercased(),
                  host.contains("webtoons.com") else {
                continue
            }

            let comps = URLComponents(url: linkURL, resolvingAgainstBaseURL: false)
            let titleNo = comps?.queryItems?.first(where: { $0.name == "title_no" })?.value ?? "series"
            let episodeNo = comps?.queryItems?.first(where: { $0.name == "episode_no" })?.value ?? item.guid

            let parsedMeta = parseEpisodeTitle(rawTitle)
            let pubDate = dateFormatter.date(from: item.pubDate.trimmingCharacters(in: .whitespacesAndNewlines))

            let providerId = "wt-\(titleNo)-\(episodeNo)"
            chapters.append(
                Chapter(
                    id: "webtoon-\(titleNo)-\(episodeNo)",
                    mangaId: mangaId,
                    providerId: providerId,
                    contentSource: .webtoon,
                    number: parsedMeta.number,
                    numberText: parsedMeta.numberText,
                    volumeText: nil,
                    title: parsedMeta.cleanTitle,
                    languageCode: languageCode,
                    translationGroupId: "official-webtoon-\(languageCode)",
                    scanlationGroup: "WEBTOON (Официальный)",
                    publishedAt: pubDate,
                    pageCount: nil,
                    deliveryKind: .externalOfficialURL,
                    externalURL: linkURL
                )
            )
        }

        // Return in ascending reading order
        return chapters.sorted { lhs, rhs in
            switch (lhs.number, rhs.number) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                if let ld = lhs.publishedAt, let rd = rhs.publishedAt, ld != rd {
                    return ld < rd
                }
                return lhs.id < rhs.id
            }
        }
    }

    /// Parses WEBTOON RSS titles such as:
    /// - "(S2) Ep. 312 - Chapter 51, Colossal Story (1) (Season 2 Premiere)" -> number: 312, title: "(S2) Chapter 51, Colossal Story (1) (Season 2 Premiere)"
    /// - "Episode 311 (Season 1 Finale)" -> number: 311, title: "(Season 1 Finale)"
    /// - "Episode 310" -> number: 310, title: nil
    /// - "[Season 3] Ep. 235 (Season 3 Finale)" -> number: 235, title: "[Season 3] (Season 3 Finale)"
    /// - "Season 1 Afterword" -> number: nil, numberText: "", title: "Season 1 Afterword"
    static func parseEpisodeTitle(_ rawTitle: String) -> (number: Double?, numberText: String, cleanTitle: String?) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(
            pattern: "(?:Episode|Ep\\.?|Глава|Гл\\.?)\\s*([0-9]+(?:\\.[0-9]+)?)",
            options: [.caseInsensitive]
        ),
        let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
        let numRange = Range(match.range(at: 1), in: trimmed),
        let fullMatchRange = Range(match.range(at: 0), in: trimmed) else {
            return (nil, "", trimmed)
        }

        let numStr = String(trimmed[numRange])
        let parsed = ChapterDeduplicationEngine.parseChapterNumber(numStr, numericFallback: Double(numStr))
        let canonical = parsed.canonical ?? numStr

        let before = String(trimmed[..<fullMatchRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        var after = String(trimmed[fullMatchRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in ["—", "–", "-", ":", "|"] {
            if after.hasPrefix(sep) {
                after = String(after.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let combinedTitle = [before, after].filter { !$0.isEmpty }.joined(separator: " ")
        return (parsed.sortValue, canonical, combinedTitle.isEmpty ? nil : combinedTitle)
    }

    private static func makeRFC2822DateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return df
    }
}

private final class WebtoonRSSXMLParserDelegate: NSObject, XMLParserDelegate {
    struct RawItem {
        var title: String = ""
        var link: String = ""
        var pubDate: String = ""
        var guid: String = ""
    }

    var items: [RawItem] = []
    private var currentItem: RawItem? = nil
    private var currentElement: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName.lowercased()
        if currentElement == "item" {
            currentItem = RawItem()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentItem != nil else { return }
        switch currentElement {
        case "title": currentItem?.title.append(string)
        case "link": currentItem?.link.append(string)
        case "pubdate": currentItem?.pubDate.append(string)
        case "guid": currentItem?.guid.append(string)
        default: break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "item", let finished = currentItem {
            items.append(finished)
            currentItem = nil
        }
        currentElement = ""
    }
}
