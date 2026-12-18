import Foundation

/// Pulls a short, human summary out of the text files packages ship:
/// the first meaningful README paragraph and leading script header
/// comments. Everything is local — no network, no registry calls.
public enum SummaryExtractor {
    /// The first paragraph of README-ish text that says something:
    /// image/badge/HTML-only lines and headings are skipped, inline
    /// HTML and Markdown links are stripped to their text, and the
    /// result is capped at about 280 characters on a word boundary.
    public static func firstMeaningfulParagraph(in text: String) -> String {
        var paragraph: [String] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !paragraph.isEmpty { break }
                continue
            }
            if isSkippable(line) { continue }
            let cleaned = clean(line)
            if cleaned.isEmpty { continue }
            paragraph.append(cleaned)
        }
        return capped(paragraph.joined(separator: " "))
    }

    /// Leading `#` comment lines of a script (after the shebang),
    /// joined until the first real code line.
    public static func scriptHeaderSummary(in text: String) -> String {
        var lines: [String] = []
        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if index == 0 && line.hasPrefix("#!") { continue }
            if line.isEmpty {
                if !lines.isEmpty { break }
                continue
            }
            guard line.hasPrefix("#") else { break }
            let comment = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if !comment.isEmpty { lines.append(comment) }
        }
        return capped(plainText(lines.joined(separator: " ")))
    }

    /// The first http(s) URL in a text, trailing prose punctuation
    /// trimmed — for script header comments (S-042).
    public static func firstURL(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s"'<>]+"#) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let found = Range(match.range, in: text) else { return nil }
        var url = String(text[found])
        while let last = url.last, ".,;:)]".contains(last) { url.removeLast() }
        return url.isEmpty ? nil : url
    }

    /// The first URL in a script's leading header comments, if any.
    public static func homepageInScriptHeader(in text: String) -> String? {
        firstURL(in: scriptHeaderSummary(in: text))
    }

    private static func isSkippable(_ line: String) -> Bool {
        if line.hasPrefix("#") { return true }                      // Markdown headings
        if line.range(of: "<h[1-6][ >]", options: .regularExpression) != nil { return true }
        if line.hasPrefix("<") && !line.contains(">A ") && !line.contains(">The ") { return true }
        if line.hasPrefix("!") { return true }                       // Markdown images
        if line.contains("shields.io") { return true }               // Badges
        if line.hasPrefix("http://") || line.hasPrefix("https://") { return true }
        return false
    }

    /// A summary reduced to plain text (S-055): HTML tags and
    /// Markdown links keep their text, paired inline markers
    /// (`**…**`, `*…*`, `` `…` ``, …) lose their markers, and
    /// whitespace collapses to single spaces. Unpaired markers
    /// and underscores inside words (`snake_case`) survive, so
    /// literal text is never mangled. Applied at every ingestion
    /// point (README, npm manifest, brew desc) and to stored
    /// rows on launch, so no surface — detail, list, VoiceOver,
    /// CLI — ever shows raw Markdown.
    public static func plainText(_ text: String) -> String {
        collapseWhitespace(strippingInlineMarkdown(strippingMarkdownLinks(strippingHTMLTags(text))))
    }

    private static func strippingHTMLTags(_ text: String) -> String {
        var result = text
        while let open = result.firstIndex(of: "<"), let close = result[open...].firstIndex(of: ">") {
            result.replaceSubrange(open...close, with: " ")
        }
        return result
    }

    private static func strippingMarkdownLinks(_ text: String) -> String {
        var result = text
        while let bracket = result.range(of: "]("),
              let textStart = result[..<bracket.lowerBound].lastIndex(of: "[") {
            guard let close = result[bracket.lowerBound...].firstIndex(of: ")") else { break }
            let label = String(result[result.index(after: textStart)..<bracket.lowerBound])
            result.replaceSubrange(textStart...close, with: label)
        }
        return result
    }

    private static func strippingInlineMarkdown(_ text: String) -> String {
        // Paired markers only, longest first, repeated so nested
        // markers (`***both***`) unwrap fully. Single `_` requires
        // non-word boundaries so `snake_case_name` keeps its
        // underscores.
        let patterns = [
            "\\*\\*\\s*([^*]+?)\\s*\\*\\*",
            "__([^_]+?)__",
            "~~([^~]+?)~~",
            "`([^`]+?)`",
            "\\*\\s*([^*]+?)\\s*\\*",
            "(?<![A-Za-z0-9])_([^_\\s][^_]*?)_(?![A-Za-z0-9])",
        ]
        var result = text
        for pattern in patterns {
            var previous: String
            repeat {
                previous = result
                result = result.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
            } while result != previous
        }
        return result
    }

    private static func collapseWhitespace(_ text: String) -> String {
        // Tags became spaces above; pull punctuation back to the
        // word it belongs to (`details </strong>.` -> `details.`).
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ([.,;:!?])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func clean(_ line: String) -> String {
        var cleaned = plainText(line)
        while let first = cleaned.first, "#>*-` ".contains(first) {
            cleaned.removeFirst()
        }
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    private static func capped(_ text: String) -> String {
        let limit = 280
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        guard let lastSpace = head.lastIndex(of: " ") else { return head + "…" }
        return String(head[..<lastSpace]) + "…"
    }
}
