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
        return capped(lines.joined(separator: " "))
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

    private static func clean(_ line: String) -> String {
        var text = line
        // Strip HTML tags, keeping their inner text.
        while let open = text.firstIndex(of: "<"), let close = text[open...].firstIndex(of: ">") {
            text.replaceSubrange(open...close, with: " ")
        }
        // [text](url) -> text
        while let bracket = text.range(of: "]("),
              let textStart = text[..<bracket.lowerBound].lastIndex(of: "[") {
            guard let close = text[bracket.lowerBound...].firstIndex(of: ")") else { break }
            let label = String(text[text.index(after: textStart)..<bracket.lowerBound])
            text.replaceSubrange(textStart...close, with: label)
        }
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        while let first = cleaned.first, "#>*-` ".contains(first) {
            cleaned.removeFirst()
        }
        return cleaned
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func capped(_ text: String) -> String {
        let limit = 280
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        guard let lastSpace = head.lastIndex(of: " ") else { return head + "…" }
        return String(head[..<lastSpace]) + "…"
    }
}
