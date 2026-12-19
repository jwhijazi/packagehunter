import Foundation

/// Everything uv recorded about one `uv tool install` (S-061):
/// the tool's requirement name, its venv directory, the bin
/// paths its receipt installed, and identity fields parsed
/// from the tool's own dist-info METADATA (the receipt itself
/// carries no version).
public struct UvToolInfo: Sendable, Equatable {
    public var toolName: String
    public var toolDir: URL
    public var version: String
    public var summary: String
    public var homepage: String
    public var license: String
    public var repository: String
    public var binPaths: [String]

    public init(toolName: String, toolDir: URL, version: String = "", summary: String = "",
                homepage: String = "", license: String = "", repository: String = "",
                binPaths: [String] = []) {
        self.toolName = toolName
        self.toolDir = toolDir
        self.version = version
        self.summary = summary
        self.homepage = homepage
        self.license = license
        self.repository = repository
        self.binPaths = binPaths
    }
}

/// uv's per-tool records (S-061): `<uv-home>/tools/<tool>/uv-receipt.toml`
/// plus the venv's dist-info METADATA. Receipt shapes verified
/// against uv 0.13.1 for both registry (`{ name = "ruff" }`) and
/// path (`{ name = "ph-tool", directory = "/tmp/…" }`) installs.
public enum UvTools {

    /// Install-path (the bin in the user's bin folder) -> tool.
    public static func load(toolRoot: URL, fileManager: FileManager = .default) -> [String: UvToolInfo] {
        guard let toolDirs = try? fileManager.contentsOfDirectory(
            at: toolRoot, includingPropertiesForKeys: [.isDirectoryKey]) else { return [:] }
        var result: [String: UvToolInfo] = [:]
        for toolDir in toolDirs {
            guard let receipt = parseReceipt(at: toolDir, fileManager: fileManager),
                  !receipt.entrypoints.isEmpty else { continue }
            let metadata = toolMetadata(toolDir: toolDir, toolName: receipt.name, fileManager: fileManager)
            var info = UvToolInfo(toolName: receipt.name, toolDir: toolDir)
            info.version = metadata.version
            info.summary = metadata.summary
            info.homepage = metadata.homepage
            info.license = metadata.license
            info.repository = metadata.repository
            info.binPaths = receipt.entrypoints.map(\.installPath)
            for path in info.binPaths { result[canonicalBinPath(path)] = info }
        }
        return result
    }

    public struct Receipt {
        public var name: String
        public var entrypoints: [(name: String, installPath: String)]

        public init(name: String, entrypoints: [(name: String, installPath: String)]) {
            self.name = name
            self.entrypoints = entrypoints
        }
    }

    /// The receipt's requirement name and entrypoints. Entrypoint
    /// tables are machine-generated one per line; the requirement
    /// name is the first `name = "…"` inside `requirements = […]`.
    public static func parseReceipt(text: String) -> Receipt? {
        guard let requirementsRange = text.range(of: "requirements"),
              let name = firstQuotedValue(after: "name", in: String(text[requirementsRange.lowerBound...])) else {
            return nil
        }
        guard let entryRegex = try? NSRegularExpression(
            pattern: #"install-path\s*=\s*"([^"]+)""#),
            let nameRegex = try? NSRegularExpression(
                pattern: #"name\s*=\s*"([^"]+)""#) else { return nil }
        var entrypoints: [(name: String, installPath: String)] = []
        let fullRange = NSRange(text.startIndex..., in: text)
        for match in entryRegex.matches(in: text, range: fullRange) {
            guard let pathRange = Range(match.range(at: 1), in: text) else { continue }
            // The entrypoint's name is the last `name =` before its path.
            let before = text[..<text.index(text.startIndex, offsetBy: match.range.location)]
            let names = nameRegex.matches(in: String(before), range: NSRange(before.startIndex..., in: before))
            let entryName = names.last.flatMap { Range($0.range(at: 1), in: before).map { String(before[$0]) } } ?? ""
            entrypoints.append((name: entryName, installPath: String(text[pathRange])))
        }
        guard !entrypoints.isEmpty else { return nil }
        return Receipt(name: name, entrypoints: entrypoints)
    }

    private static func parseReceipt(at toolDir: URL, fileManager: FileManager) -> Receipt? {
        let url = toolDir.appending(path: "uv-receipt.toml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parseReceipt(text: text)
    }

    private static func firstQuotedValue(after key: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\b" + key + "\\s*=\\s*\"([^\"]*)\"") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[valueRange])
    }

    /// METADATA fields of the dist-info whose Name matches the
    /// tool (a venv also carries its dependencies' dist-infos).
    /// Headers are `Key: value` lines; first occurrence wins.
    /// Canonicalize a bin path for dictionary lookup: resolve
    /// the parent directory (entry paths from directory listings
    /// may pass through /private/var where receipts say /var),
    /// but never the final component — the bin is itself a link.
    public static func canonicalBinPath(_ path: String) -> String {
        let url = URL(filePath: path)
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        return parent.appendingPathComponent(url.lastPathComponent).path
    }

    public static func parseMetadata(text: String, matching toolName: String)
        -> (version: String, summary: String, homepage: String, license: String, repository: String) {
        func normalize(_ name: String) -> String {
            name.lowercased().replacingOccurrences(of: "[-_.]+", with: "-", options: .regularExpression)
        }
        var fields: [String: String] = [:]
        var currentKey: String?
        for rawLine in text.components(separatedBy: "\n") {
            if rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") {
                // Folded continuation of the previous header.
                if let currentKey, var value = fields[currentKey] {
                    value += " " + rawLine.trimmingCharacters(in: .whitespaces)
                    fields[currentKey] = value
                }
                continue
            }
            guard let colon = rawLine.firstIndex(of: ":") else { currentKey = nil; continue }
            let key = String(rawLine[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(rawLine[rawLine.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            currentKey = key
            if fields[key] == nil { fields[key] = value }
        }
        guard normalize(fields["Name"] ?? "") == normalize(toolName) else {
            return ("", "", "", "", "")
        }
        var repository = ""
        // Project-URL headers look like: Project-URL: Repository, https://…
        for (key, value) in fields where key == "Project-URL" {
            let parts = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "repository" {
                repository = parts[1]
                break
            }
        }
        return (version: fields["Version"] ?? "",
                summary: SummaryExtractor.plainText(fields["Summary"] ?? ""),
                homepage: fields["Home-page"] ?? "",
                license: fields["License"] ?? "",
                repository: repository)
    }

    private static func toolMetadata(toolDir: URL, toolName: String, fileManager: FileManager)
        -> (version: String, summary: String, homepage: String, license: String, repository: String) {
        let empty = (version: "", summary: "", homepage: "", license: "", repository: "")
        let libDir = toolDir.appending(path: "lib", directoryHint: .isDirectory)
        guard let siteDirs = try? fileManager.contentsOfDirectory(at: libDir, includingPropertiesForKeys: nil) else { return empty }
        for siteDir in siteDirs {
            let packagesDir = siteDir.appending(path: "site-packages", directoryHint: .isDirectory)
            guard let entries = try? fileManager.contentsOfDirectory(at: packagesDir, includingPropertiesForKeys: nil) else { continue }
            for entry in entries where entry.lastPathComponent.hasSuffix(".dist-info") {
                let metadataURL = entry.appending(path: "METADATA")
                guard let text = try? String(contentsOf: metadataURL, encoding: .utf8) else { continue }
                let parsed = parseMetadata(text: text, matching: toolName)
                if !parsed.version.isEmpty { return parsed }
            }
        }
        return empty
    }
}
