import Foundation

/// The active Node beside a package, and whether it satisfies
/// the package's engines range (S-057). "Active" means the
/// `node` sitting in the same bin folder as the package's
/// manager (its npm/Bun prefix) — the Node that will actually
/// run it — never whatever a Finder-launched process PATH
/// would say. Versions come from the path itself: fnm
/// (`node-versions/v22.22.3`), nvm (`versions/node/v20.11.1`),
/// and Homebrew's Cellar (`Cellar/node/26.13.1_4`) all embed
/// it, so no process has to run to learn it.
public enum NodeRuntime {

    /// The Node version embedded in a node executable's path,
    /// or nil when no path component is a plain `x.y.z`.
    public static func version(fromNodePath path: String) -> String? {
        for component in path.split(separator: "/") {
            var text = String(component)
            if text.hasPrefix("v") || text.hasPrefix("V") { text = String(text.dropFirst()) }
            // Homebrew kegs carry a revision suffix (`26.13.1_4`).
            let core = String(text.split(separator: "_", omittingEmptySubsequences: false).first ?? "")
            let parts = core.split(separator: ".")
            guard parts.count == 3, parts.allSatisfy({ Int($0) != nil }) else { continue }
            return core
        }
        return nil
    }

    /// The version of the `node` executable in a bin folder,
    /// following its symlink when it has one. Nil when there
    /// is no node there or its version is not in its path.
    public static func activeVersion(commandFolder: String,
                                     fileManager: FileManager = .default) -> String? {
        let sibling = (commandFolder as NSString).appendingPathComponent("node")
        guard fileManager.fileExists(atPath: sibling) else { return nil }
        let resolved = URL(filePath: sibling).resolvingSymlinksInPath().path
        return version(fromNodePath: resolved) ?? version(fromNodePath: sibling)
    }

    /// The `node` clause of a stored runtime requirement
    /// (`"node >=18, npm >=9"` -> `">=18"`), or nil when the
    /// requirement names no Node engine.
    public static func nodeRequirement(in requirement: String) -> String? {
        for clause in requirement.components(separatedBy: ",") {
            let trimmed = clause.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("node ") {
                let value = trimmed.dropFirst("node ".count)
                    .trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// Whether `nodeVersion` satisfies an engines requirement
    /// (with or without the `node` key): `||` alternatives of
    /// space-separated comparators — `>=`, `>`, `<=`, `<`, `=`,
    /// `^`, `~`, bare partials (`18`, `18.2`), and `x` ranges.
    /// Nil when anything needed to decide does not parse.
    public static func satisfies(requirement: String, nodeVersion: String) -> Bool? {
        let range = nodeRequirement(in: requirement)
            ?? requirement.trimmingCharacters(in: .whitespaces)
        guard let version = Semver(string: nodeVersion) else { return nil }
        if range.isEmpty || range == "*" { return true }
        var undecided = false
        for alternative in range.components(separatedBy: "||") {
            switch satisfiesAlternative(alternative, version: version) {
            case true: return true
            case nil: undecided = true
            case false: break
            }
        }
        return undecided ? nil : false
    }

    private static func satisfiesAlternative(_ alternative: String, version: Semver) -> Bool? {
        // Operators may stand alone (`>= 18`); glue them to the
        // version that follows before evaluating comparators.
        let rawTokens = alternative.split(separator: " ").map(String.init)
        var tokens: [String] = []
        var pendingOperator = ""
        for token in rawTokens {
            if ["<", ">", "<=", ">=", "=", "^", "~"].contains(token) {
                pendingOperator = token
            } else {
                tokens.append(pendingOperator + token)
                pendingOperator = ""
            }
        }
        guard pendingOperator.isEmpty, !tokens.isEmpty else { return nil }
        for token in tokens {
            // False short-circuits; nil propagates undecided.
            if satisfiesComparator(token, version: version) != true {
                return satisfiesComparator(token, version: version)
            }
        }
        return true
    }

    private static func satisfiesComparator(_ token: String, version: Semver) -> Bool? {
        var op = "="
        var base = token
        for prefix in [">=", "<=", ">", "<", "=", "^", "~"] where token.hasPrefix(prefix) {
            op = prefix
            base = String(token.dropFirst(prefix.count))
            break
        }
        let core = base.split(separator: "-", maxSplits: 1).first.map(String.init) ?? base
        let parts = core.split(separator: ".").map(String.init)
        // Wildcard ranges: `20.x`, `20.2.*`, bare `*`.
        if parts.contains(where: { $0 == "x" || $0 == "X" || $0 == "*" }) {
            let pinned = parts.prefix { Int($0) != nil }.compactMap { Int($0) }
            let components = [version.major, version.minor, version.patch]
            return zip(pinned, components).allSatisfy { $0 == $1 }
        }
        guard let target = Semver(string: base) else { return nil }
        switch op {
        case ">=": return version >= target
        case ">": return version > target
        case "<=": return version <= target
        case "<": return version < target
        case "^":
            guard version >= target else { return false }
            let upper: Semver
            if target.major > 0 {
                upper = Semver(string: "\(target.major + 1).0.0")!
            } else if target.minor > 0 {
                upper = Semver(string: "0.\(target.minor + 1).0")!
            } else {
                upper = Semver(string: "0.0.\(target.patch + 1)")!
            }
            return version < upper
        case "~":
            guard version >= target else { return false }
            guard parts.count > 1 else { return version.major == target.major }
            return version < Semver(string: "\(target.major).\(target.minor + 1).0")!
        default: // "=" and bare versions: partials pin what they state
            switch parts.count {
            case 1: return version.major == target.major
            case 2: return version.major == target.major && version.minor == target.minor
            default: return version == target
            }
        }
    }
}
