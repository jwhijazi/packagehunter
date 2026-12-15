import Foundation

/// Reads a `Package.swift` manifest as text. Manifests are Swift code,
/// so this extracts only the declared `.package(...)` dependencies —
/// by `name:` when present, else from the `url:` last component. It
/// never evaluates the manifest (that would mean running a build
/// per checkout); names here are the declared, direct dependencies.
public enum SwiftPackageManifest {
    public static func dependencies(in text: String) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        var cursor = text.startIndex
        while let callStart = text.range(of: ".package(", range: cursor..<text.endIndex) {
            // Args may nest parens (version ranges like
            // .upToNextMajor(from: "1.0")), so scan to the match.
            var depth = 0
            var end = callStart.upperBound
            var index = text.index(callStart.lowerBound, offsetBy: 8) // at "("
            while index < text.endIndex {
                switch text[index] {
                case "(": depth += 1
                case ")":
                    depth -= 1
                    if depth == 0 { end = text.index(after: index) }
                default: break
                }
                if depth == 0 { break }
                index = text.index(after: index)
            }
            let segment = String(text[callStart.lowerBound..<end])
            cursor = end
            guard let name = dependencyName(in: segment), seen.insert(name).inserted else { continue }
            names.append(name)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func dependencyName(in segment: String) -> String? {
        if let name = quotedValue(after: "name:", in: segment), !name.isEmpty {
            return name
        }
        guard let url = quotedValue(after: "url:", in: segment), !url.isEmpty else { return nil }
        var last = url.split(separator: "/").last.map(String.init) ?? url
        if last.hasSuffix(".git") { last.removeLast(4) }
        return last.isEmpty ? nil : last
    }

    private static func quotedValue(after key: String, in segment: String) -> String? {
        guard let keyRange = segment.range(of: key) else { return nil }
        let rest = segment[keyRange.upperBound...]
        guard let quoteStart = rest.firstIndex(of: "\"") else { return nil }
        let afterQuote = rest.index(after: quoteStart)
        guard let quoteEnd = rest[afterQuote...].firstIndex(of: "\"") else { return nil }
        return String(rest[afterQuote..<quoteEnd])
    }
}
