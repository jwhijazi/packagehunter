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

/// One package from `brew info --json=v2 --installed` (S-043): a
/// formula or a cask — the unit Homebrew installs, updates, and
/// removes, unlike the bin links a scan finds per executable.
public struct BrewInstalledPackage: Equatable, Sendable {
    public var name: String
    public var isCask: Bool
    public var version: String
    public var summary: String
    public var homepage: String
    /// Runtime dependencies (flat, transitive), installed flags set
    /// against the formulae in the same document.
    public var dependencies: [DependencyNode]
    /// Formulae: `<prefix>/Cellar/<name>/<version>`. Empty for casks.
    public var cellarPath: String
    /// Casks: artifact target paths (the `.app` bundle when present).
    public var artifactPaths: [String]
    /// Casks: binary artifact paths. Formulae leave this empty here —
    /// the scanner derives their executables from the bin links.
    public var executablePaths: [String]

    public init(name: String, isCask: Bool, version: String, summary: String = "",
                homepage: String = "", dependencies: [DependencyNode] = [],
                cellarPath: String = "", artifactPaths: [String] = [],
                executablePaths: [String] = []) {
        self.name = name
        self.isCask = isCask
        self.version = version
        self.summary = summary
        self.homepage = homepage
        self.dependencies = dependencies
        self.cellarPath = cellarPath
        self.artifactPaths = artifactPaths
        self.executablePaths = executablePaths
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
