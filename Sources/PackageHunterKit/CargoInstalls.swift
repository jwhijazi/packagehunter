import Foundation

/// One crate Cargo installed with `cargo install` (S-060):
/// its name, installed version, and the bin names it provides
/// (a crate may ship several, e.g. `ripgrep` provides `rg`).
public struct CargoInstall: Sendable, Equatable {
    public var name: String
    public var version: String
    public var bins: [String]
    /// Where it came from, from the install key: a registry URL,
    /// a git URL, or a `path+file://` local path.
    public var source: String

    public init(name: String, version: String, bins: [String], source: String = "") {
        self.name = name
        self.version = version
        self.bins = bins
        self.source = source
    }
}

/// Cargo's own install records (S-060): `<cargo-home>/.crates2.json`
/// (current format, verified against cargo 1.100) with the legacy
/// `<cargo-home>/.crates.toml` as fallback. Keys look like
/// `"ripgrep 14.1.1 (registry+https://github.com/rust-lang/crates.io-index)"`;
/// each value lists the bins that install placed in `<cargo-home>/bin`.
public enum CargoInstalls {

    /// Bin name -> the install that provides it, from whichever
    /// record file parses. Empty when cargo has installed nothing.
    public static func load(cargoHome: URL, fileManager: FileManager = .default) -> [String: CargoInstall] {
        let jsonURL = cargoHome.appending(path: ".crates2.json")
        if let data = try? Data(contentsOf: jsonURL),
           let installs = parseCrates2(data) {
            return byBin(installs)
        }
        let tomlURL = cargoHome.appending(path: ".crates.toml")
        if let text = try? String(contentsOf: tomlURL, encoding: .utf8) {
            return byBin(parseCratesToml(text))
        }
        return [:]
    }

    public static func parseCrates2(_ data: Data) -> [CargoInstall]? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let document = object as? [String: Any],
              let installs = document["installs"] as? [String: Any] else { return nil }
        return installs.compactMap { key, value in
            guard let entry = value as? [String: Any],
                  let bins = entry["bins"] as? [String],
                  let parsed = parseInstallKey(key) else { return nil }
            return CargoInstall(name: parsed.name, version: parsed.version,
                                bins: bins, source: parsed.source)
        }
    }

    public static func parseCratesToml(_ text: String) -> [CargoInstall] {
        // `"name version (source)" = [\n  "bin1",\n  "bin2",\n]`
        guard let entryRegex = try? NSRegularExpression(
            pattern: "\"([^\"]+)\"\\s*=\\s*\\[([^\\]]*)\\]",
            options: [.dotMatchesLineSeparators]),
            let binRegex = try? NSRegularExpression(pattern: "\"([^\"]*)\"") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return entryRegex.matches(in: text, range: range).compactMap { match in
            guard let keyRange = Range(match.range(at: 1), in: text),
                  let binsRange = Range(match.range(at: 2), in: text),
                  let parsed = parseInstallKey(String(text[keyRange])) else { return nil }
            let binsText = String(text[binsRange])
            let bins = binRegex.matches(in: binsText, range: NSRange(binsText.startIndex..., in: binsText))
                .compactMap { Range($0.range(at: 1), in: binsText).map { String(binsText[$0]) } }
            return CargoInstall(name: parsed.name, version: parsed.version,
                                bins: bins, source: parsed.source)
        }
    }

    /// `"ripgrep 14.1.1 (registry+…)"` -> name, version, source.
    static func parseInstallKey(_ key: String) -> (name: String, version: String, source: String)? {
        let trimmed = key.trimmingCharacters(in: .whitespaces)
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        let name = String(trimmed[..<space])
        var rest = trimmed[trimmed.index(after: space)...]
        var source = ""
        if let paren = rest.firstIndex(of: "(") {
            source = String(rest[rest.index(after: paren)..<rest.index(before: rest.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            rest = rest[..<paren]
        }
        let version = rest.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !version.isEmpty else { return nil }
        return (name, version, source)
    }

    private static func byBin(_ installs: [CargoInstall]) -> [String: CargoInstall] {
        var result: [String: CargoInstall] = [:]
        for install in installs {
            for bin in install.bins { result[bin] = install }
        }
        return result
    }
}
