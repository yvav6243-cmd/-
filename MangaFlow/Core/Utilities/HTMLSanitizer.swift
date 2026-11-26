import Foundation

enum HTMLSanitizer {
    static func clean(_ raw: String?) -> String {
        guard var text = raw, !text.isEmpty else { return "" }

        // Convert line break and paragraph tags before stripping HTML
        let lineBreakPatterns = ["<br\\s*/?>", "</p>", "<p>"]
        for pattern in lineBreakPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(text.startIndex..., in: text),
                    withTemplate: "\n"
                )
            }
        }

        // Remove AniList inline spoiler blocks (~!spoiler!~) and Shikimori BBCode spoilers ([spoiler]...[/spoiler])
        let spoilerPatterns = [
            "~![\\s\\S]*?!~",
            "\\[spoiler[^\\]]*\\][\\s\\S]*?\\[/spoiler\\]"
        ]
        for pattern in spoilerPatterns {
            if let spoilerRegex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = spoilerRegex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(text.startIndex..., in: text),
                    withTemplate: ""
                )
            }
        }

        // Convert Shikimori BBCode tags like [character=123]Имя[/character], [manga=1]Название[/manga], [url=...]Текст[/url], [b]...[/b]
        if let bbTagRegex = try? NSRegularExpression(pattern: "\\[/?[a-zA-Z0-9_]+(?:=[^\\]]*)?\\]", options: []) {
            text = bbTagRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: ""
            )
        }

        // Convert Markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^\\)]+\\)", options: []) {
            text = linkRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "$1"
            )
        }

        // Strip remaining HTML tags
        if let htmlRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            text = htmlRegex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: ""
            )
        }

        // Decode common HTML entities
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#039;", "'"),
            ("&apos;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&nbsp;", " "),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&laquo;", "«"),
            ("&raquo;", "»"),
            ("&hellip;", "…")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }

        // Collapse excessive blank lines
        if let multiNewline = try? NSRegularExpression(pattern: "\\n{3,}", options: []) {
            text = multiNewline.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "\n\n"
            )
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
