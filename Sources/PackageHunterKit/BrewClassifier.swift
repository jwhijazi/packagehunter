import Foundation

/// What a Homebrew bin link points at: the formula that owns it, the
/// installed version, and the formula's Cellar directory.
public struct BrewInfo: Equatable, Sendable {
    public var formula: String
    public var version: String
    public var cellarPath: String

    public init(formula: String, version: String, cellarPath: String) {
        self.formula = formula
        self.version = version
        self.cellarPath = cellarPath
    }
}

/// Recognizes Homebrew-managed entries by their Cellar target:
/// `<prefix>/Cellar/<formula>/<version>/…`. The `brew` binary itself
/// targets `<prefix>/Homebrew/bin/brew`, outside the Cellar, so it
/// stays a Shell app (and Core, by name).
public enum BrewClassifier {
    public static func classify(resolvedPath: String) -> BrewInfo? {
        let components = resolvedPath.split(separator: "/").map(String.init)
        guard let cellarIndex = components.lastIndex(of: "Cellar"),
              cellarIndex + 2 < components.count else { return nil }
        let formula = components[cellarIndex + 1]
        let version = components[cellarIndex + 2]
        guard !formula.isEmpty, !version.isEmpty else { return nil }
        let cellarPath = "/" + components[...(cellarIndex + 2)].joined(separator: "/")
        return BrewInfo(formula: formula, version: version, cellarPath: cellarPath)
    }
}
