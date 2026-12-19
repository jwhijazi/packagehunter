import Foundation

/// One manager invocation: an executable and its arguments, nothing
/// more. Built by `ManagerCommands`, run by a `CommandRunning`.
public struct ManagerCommand: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    /// The command as a shell would run it, for messages and failures.
    public var displayString: String {
        ([executable] + arguments).map { argument in
            argument.contains(" ") ? "'\(argument)'" : argument
        }.joined(separator: " ")
    }
}

public enum ManagerCommands {
    /// Bring one npm package to the registry's latest version.
    /// `install -g <pkg>@latest`, not `update -g`: update respects the
    /// installed semver range and would not cross uuid 8.x → 14.x,
    /// while `@latest` always lands on dist-tags.latest (checked by
    /// S-018). Globals have no dependencies of their own to disturb.
    public static func npmUpdate(npm: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: npm, arguments: ["install", "-g", "\(package)@latest"])
    }

    /// Remove one npm package and its bin links through npm itself, so
    /// npm owns the cleanup (the app never deletes files by hand).
    public static func npmRemove(npm: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: npm, arguments: ["uninstall", "-g", package])
    }

    /// Find the `npm` executable for a package found in `sourceFolder`.
    /// A Finder-launched app inherits no shell PATH, so resolution is
    /// by known locations: the sibling `npm` in the same bin folder
    /// first (fnm/Homebrew installs carry their own), then other
    /// version-manager installs under `home`, then fixed prefixes.
    public static func resolveNPM(home: URL, sourceFolder: String) -> String? {
        let fm = FileManager.default
        func executable(_ path: String) -> String? {
            fm.isExecutableFile(atPath: path) ? path : nil
        }
        if let sibling = executable("\(sourceFolder)/npm") { return sibling }
        for versionsRoot in [".local/share/fnm/node-versions", ".nvm/versions/node"] {
            let root = home.appending(path: versionsRoot, directoryHint: .isDirectory)
            guard let versions = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for version in versions.sorted(by: { $0.path > $1.path }) {
                for tail in ["installation/bin/npm", "bin/npm"] {
                    if let found = executable(version.appending(path: tail).path) { return found }
                }
            }
        }
        for candidate in ["/opt/homebrew/bin/npm", "/usr/local/bin/npm",
                          home.appending(path: ".npm-global/bin/npm").path,
                          home.appending(path: ".volta/bin/npm").path] {
            if let found = executable(candidate) { return found }
        }
        return nil
    }

    /// Bring one Homebrew formula to its latest version. No
    /// `@latest` dance exists or is needed: `brew upgrade` decides.
    /// Casks take `--cask` (S-043).
    public static func brewUpdate(brew: String, formula: String, isCask: Bool = false) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["upgrade"] + (isCask ? ["--cask"] : []) + [formula])
    }

    /// Remove one Homebrew formula through brew itself.
    public static func brewRemove(brew: String, formula: String, isCask: Bool = false) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["uninstall"] + (isCask ? ["--cask"] : []) + [formula])
    }

    /// Ask brew for every installed formula and cask in one call
    /// (S-043): the package-shaped source the Homebrew page is built
    /// from, instead of one row per bin link.
    public static func brewInstalledCommand(brew: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["info", "--json=v2", "--installed"])
    }

    /// Ask brew for one formula's metadata as JSON (its `desc` is the
    /// summary a Homebrew app shows; fetched lazily on selection for
    /// rows a scan sorted out without brew's help).
    public static func brewInfoCommand(brew: String, formula: String, isCask: Bool = false) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["info", "--json=v2"] + (isCask ? ["--cask"] : []) + [formula])
    }

    /// Ask brew which services are linked (`brew services list --json`),
    /// for the detail pane's Service row (S-046).
    public static func brewServicesCommand(brew: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["services", "list", "--json"])
    }

    /// Parse `brew services list --json` to a formula -> status map
    /// (e.g. ["redis": "started"]). Empty/malformed output = no services.
    public static func parseBrewServices(_ data: Data) -> [String: String] {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let entries = object as? [[String: Any]] else { return [:] }
        var result: [String: String] = [:]
        for entry in entries {
            guard let name = entry["name"] as? String, !name.isEmpty else { continue }
            let status = (entry["status"] as? String) ?? ""
            if !status.isEmpty { result[name] = status }
        }
        return result
    }

    private static func trimmedString(_ value: Any?) -> String {
        guard let string = value as? String else { return "" }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parse a `brew info --json=v2 --installed` document into one
    /// package per formula and cask (S-043). Formulae carry their
    /// linked version, desc, homepage, runtime dependencies, license,
    /// tap, caveats, install time, and Cellar path (from the install
    /// receipt's sbom path); casks carry their token, artifact
    /// targets (`.app` bundles), binary artifacts, caveats, tap, and
    /// install time. `services` (from `parseBrewServices`) fills the
    /// linked-service status per name (S-046).
    public static func parseBrewInstalled(_ data: Data, services: [String: String] = [:]) -> [BrewInstalledPackage] {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let document = object as? [String: Any] else { return [] }
        let formulae = document["formulae"] as? [[String: Any]] ?? []
        let casks = document["casks"] as? [[String: Any]] ?? []
        let installedNames = Set(formulae.compactMap { $0["name"] as? String })

        func runtimeDependencies(of entry: [String: Any]) -> [DependencyNode] {
            ((entry["runtime_dependencies"] as? [[String: Any]]) ?? []).map { dep in
                let raw = (dep["full_name"] as? String) ?? ""
                let name = raw.split(separator: "/").last.map(String.init) ?? raw
                return DependencyNode(name: name, version: (dep["version"] as? String) ?? "—",
                                      installed: installedNames.contains(name))
            }
        }

        var packages: [BrewInstalledPackage] = []
        for formula in formulae {
            guard let name = formula["name"] as? String, !name.isEmpty else { continue }
            let installed = formula["installed"] as? [[String: Any]] ?? []
            let linked = formula["linked_keg"] as? String
            let chosen = installed.first { ($0["version"] as? String) == linked } ?? installed.first
            let stable = (formula["versions"] as? [String: Any])?["stable"] as? String
            let cellarPath = (chosen?["sbom"] as? String).map {
                URL(filePath: $0).deletingLastPathComponent().path
            } ?? ""
            let outdated = formula["outdated"] as? Bool ?? false
            let installedAt = (chosen?["time"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue)
            }
            packages.append(BrewInstalledPackage(
                name: name, isCask: false,
                version: (chosen?["version"] as? String) ?? linked ?? stable ?? "—",
                summary: SummaryExtractor.plainText((formula["desc"] as? String) ?? ""),
                homepage: (formula["homepage"] as? String) ?? "",
                dependencies: chosen.map(runtimeDependencies(of:)) ?? [],
                cellarPath: cellarPath,
                outdated: outdated,
                latestVersion: outdated ? (stable ?? "") : "",
                pinned: formula["pinned"] as? Bool ?? false,
                installedOnRequest: chosen?["installed_on_request"] as? Bool ?? true,
                license: trimmedString(formula["license"]),
                tap: (formula["tap"] as? String) ?? "",
                caveats: trimmedString(formula["caveats"]),
                installedAt: installedAt,
                service: services[name] ?? ""))
        }
        for cask in casks {
            guard let token = cask["token"] as? String, !token.isEmpty else { continue }
            var artifactPaths: [String] = []
            var executablePaths: [String] = []
            for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
                func paths(_ key: String) -> [String] {
                    // {"app": ["AltTab.app"], "target": "/Applications/AltTab.app"}:
                    // the target is the installed path, the value is the source name.
                    if artifact[key] != nil, let target = artifact["target"] as? String {
                        return [target]
                    }
                    return (artifact[key] as? [Any] ?? []).compactMap { value in
                        if let text = value as? String { return text }
                        if let dict = value as? [String: Any] {
                            return (dict["target"] as? String)
                                ?? dict.values.compactMap { $0 as? String }.first
                        }
                        return nil
                    }
                }
                artifactPaths += paths("app")
                executablePaths += paths("binary")
            }
            let outdated = cask["outdated"] as? Bool ?? false
            let installedAt = (cask["installed_time"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue)
            }
            packages.append(BrewInstalledPackage(
                name: token, isCask: true,
                version: (cask["installed"] as? String) ?? (cask["version"] as? String) ?? "—",
                summary: SummaryExtractor.plainText((cask["desc"] as? String) ?? ""),
                homepage: (cask["homepage"] as? String) ?? "",
                artifactPaths: artifactPaths, executablePaths: executablePaths,
                outdated: outdated,
                latestVersion: outdated ? (cask["version"] as? String ?? "") : "",
                pinned: cask["pinned"] as? Bool ?? false,
                installedOnRequest: true,
                tap: (cask["tap"] as? String) ?? "",
                caveats: trimmedString(cask["caveats"]),
                installedAt: installedAt,
                service: services[token] ?? ""))
        }
        return packages
    }

    /// The first package's `desc`, `homepage`, runtime
    /// dependencies, and status (outdated/pinned/on-request, S-044)
    /// from a `brew info --json=v2` document (S-041 summary, S-042
    /// link, S-043 dependencies). Cask documents (from `--cask`)
    /// are read from `casks` instead of `formulae`.
    public static func parseBrewInfo(_ data: Data) -> BrewInfoParsed {
        struct Document: Decodable {
            struct Entry: Decodable {
                var desc: String?
                var homepage: String?
                var outdated: Bool?
                var pinned: Bool?
                var version: String?
                var license: String?
                var tap: String?
                var caveats: String?
                var installedTime: Int?
                var installedAt: Date? { installedTime.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
                var versions: Versions?
                var installed: [Installed]?
                enum CodingKeys: String, CodingKey {
                    case desc, homepage, outdated, pinned, version, license, tap, caveats, versions, installed
                    case installedTime = "installed_time"
                }
                struct Versions: Decodable { var stable: String? }
                struct Installed: Decodable {
                    var runtimeDependencies: [Dep]?
                    var installedOnRequest: Bool?
                    var time: Int?
                    enum CodingKeys: String, CodingKey {
                        case runtimeDependencies = "runtime_dependencies"
                        case installedOnRequest = "installed_on_request"
                        case time
                    }
                    struct Dep: Decodable { var full_name: String?; var version: String? }
                }
            }
            var formulae: [Entry] = []
            var casks: [Entry] = []

            enum CodingKeys: String, CodingKey { case formulae, casks }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                formulae = try container.decodeIfPresent([Entry].self, forKey: .formulae) ?? []
                casks = try container.decodeIfPresent([Entry].self, forKey: .casks) ?? []
            }
        }
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
              let first = (document.formulae.first ?? document.casks.first) else { return BrewInfoParsed() }
        let trimmedDesc = first.desc.map(SummaryExtractor.plainText)
        let deps = (first.installed?.first?.runtimeDependencies ?? []).map { dep in
            let raw = dep.full_name ?? ""
            let name = raw.split(separator: "/").last.map(String.init) ?? raw
            return DependencyNode(name: name, version: dep.version ?? "—", installed: true)
        }
        let outdated = first.outdated ?? false
        let latest = outdated ? (first.versions?.stable ?? first.version ?? "") : ""
        let caveats = (first.caveats ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let installedAt = first.installed?.first?.time.map {
            Date(timeIntervalSince1970: TimeInterval($0))
        } ?? first.installedAt
        return BrewInfoParsed(
            desc: trimmedDesc?.isEmpty == false ? trimmedDesc : nil,
            homepage: first.homepage, dependencies: deps,
            outdated: outdated, latestVersion: latest,
            pinned: first.pinned ?? false,
            installedOnRequest: first.installed?.first?.installedOnRequest,
            license: (first.license ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            tap: first.tap ?? "", caveats: caveats, installedAt: installedAt)
    }

    public static func parseBrewInfoDescription(_ data: Data) -> String? {
        parseBrewInfo(data).desc
    }

    /// Hold one Homebrew package at its installed version: upgrades
    /// skip it until unpinned (`brew pin`, S-047).
    public static func brewPin(brew: String, formula: String, isCask: Bool = false) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["pin"] + (isCask ? ["--cask"] : []) + [formula])
    }

    /// Release a pinned Homebrew package back to upgrades (S-047).
    public static func brewUnpin(brew: String, formula: String, isCask: Bool = false) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["unpin"] + (isCask ? ["--cask"] : []) + [formula])
    }

    /// Which installed formulae depend on this one — the Used By
    /// warning shown before a brew removal is confirmed.
    public static func brewUses(brew: String, formula: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["uses", "--installed", formula])
    }

    /// Parse `brew uses --installed` output: one formula name per
    /// line (whitespace-separated either way), sorted, de-duplicated.
    public static func parseBrewUses(_ output: String) -> [String] {
        Array(Set(output.split(whereSeparator: { $0.isWhitespace }).map(String.init)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Find the `brew` executable the same way as npm: the sibling in
    /// the app's own bin folder first, then the fixed prefixes.
    public static func resolveBrew(home: URL, sourceFolder: String) -> String? {
        let fm = FileManager.default
        let sibling = "\(sourceFolder)/brew"
        if fm.isExecutableFile(atPath: sibling) { return sibling }
        for candidate in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew",
                          home.appending(path: ".linuxbrew/bin/brew").path] {
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Bring one Bun global package to the registry's latest version
    /// (S-052): `add -g <pkg>@latest`, the reliable route across
    /// majors (like npm's install -g above).
    public static func bunUpdate(bun: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: bun, arguments: ["add", "-g", "\(package)@latest"])
    }

    /// Remove one Bun global package through Bun itself (S-052).
    public static func bunRemove(bun: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: bun, arguments: ["remove", "-g", package])
    }

    /// Find the `bun` executable the same way as npm: the sibling in
    /// the app's own bin folder first, then the default install bin,
    /// then the fixed Homebrew prefixes. Never PATH.
    public static func resolveBun(home: URL, sourceFolder: String) -> String? {
        let fm = FileManager.default
        func executable(_ path: String) -> String? {
            fm.isExecutableFile(atPath: path) ? path : nil
        }
        if let sibling = executable("\(sourceFolder)/bun") { return sibling }
        if let installed = executable(home.appending(path: ".bun/bin/bun").path) { return installed }
        for candidate in ["/opt/homebrew/bin/bun", "/usr/local/bin/bun"] {
            if let found = executable(candidate) { return found }
        }
        return nil
    }

    /// Update one Cargo-installed crate to the latest crates.io
    /// version (S-060): a force reinstall of the newest release.
    /// Verified against cargo 1.100 (reinstall replaces bins).
    public static func cargoUpdate(cargo: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: cargo, arguments: ["install", "--force", package])
    }

    /// Remove one Cargo-installed crate through Cargo itself.
    /// Removes every bin that crate installed.
    public static func cargoRemove(cargo: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: cargo, arguments: ["uninstall", package])
    }

    /// Find the `cargo` executable the same way as npm: the
    /// sibling in the app's own bin folder first, then the
    /// default `~/.cargo/bin`, then the fixed Homebrew
    /// prefixes. Never PATH. (In `~/.cargo/bin`, cargo is the
    /// rustup proxy and forwards to the active toolchain.)
    public static func resolveCargo(home: URL, sourceFolder: String) -> String? {
        let fm = FileManager.default
        func executable(_ path: String) -> String? {
            fm.isExecutableFile(atPath: path) ? path : nil
        }
        if let sibling = executable("\(sourceFolder)/cargo") { return sibling }
        if let installed = executable(home.appending(path: ".cargo/bin/cargo").path) { return installed }
        for candidate in ["/opt/homebrew/bin/cargo", "/usr/local/bin/cargo"] {
            if let found = executable(candidate) { return found }
        }
        return nil
    }

    /// Upgrade one uv tool to its latest version (S-061): uv
    /// re-resolves from the recorded source (registry or path).
    public static func uvToolUpgrade(uv: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: uv, arguments: ["tool", "upgrade", package])
    }

    /// Remove one uv tool through uv itself: its venv and
    /// every bin it installed.
    public static func uvToolRemove(uv: String, package: String) -> ManagerCommand {
        ManagerCommand(executable: uv, arguments: ["tool", "uninstall", package])
    }

    /// Find the `uv` executable the same way as npm: the sibling
    /// in the app's own bin folder first (~/.local/bin is where
    /// uv's own installer puts it), then the default install
    /// bin, then the fixed Homebrew prefixes. Never PATH.
    public static func resolveUv(home: URL, sourceFolder: String) -> String? {
        let fm = FileManager.default
        func executable(_ path: String) -> String? {
            fm.isExecutableFile(atPath: path) ? path : nil
        }
        if let sibling = executable("\(sourceFolder)/uv") { return sibling }
        if let installed = executable(home.appending(path: ".local/bin/uv").path) { return installed }
        for candidate in ["/opt/homebrew/bin/uv", "/usr/local/bin/uv"] {
            if let found = executable(candidate) { return found }
        }
        return nil
    }

    /// Pull one Swift package checkout fast-forward to its remote.
    public static func gitPullCommand(git: String, path: String) -> ManagerCommand {
        ManagerCommand(executable: git, arguments: ["-C", path, "pull", "--ff-only"])
    }

    /// Find `git` itself: the Xcode command line tools copy first,
    /// then the Homebrew prefixes. Never PATH.
    public static func resolveGit() -> String? {
        for candidate in ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"] {
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// The package folder an npm entry belongs to, derived from any
    /// path inside it (a bin symlink's target, say). Used to list the
    /// exact files a removal will delete, before anything runs.
    public static func packageFolder(forPath path: String) -> String? {
        FolderScanner.npmPackage(in: path)?.folder.path
    }
}

/// Every dependency name in a tree, at every depth — the set `Used By`
/// (S-020) matches a package name against.
public func flattenDependencyNames(_ nodes: [DependencyNode]) -> Set<String> {
    var names = Set<String>()
    for node in nodes {
        names.insert(node.name)
        names.formUnion(flattenDependencyNames(node.children))
    }
    return names
}

/// Which found apps depend on a package, by name — the reverse of a
/// dependency tree. Entries carry pre-flattened name sets so callers
/// never re-walk a 20k-node tree per render.
public func dependentNames(of package: String, among entries: [(name: String, dependencyNames: Set<String>)]) -> [String] {
    entries
        .filter { $0.name != package && $0.dependencyNames.contains(package) }
        .map(\.name)
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

public struct CommandOutput: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    /// The last few non-empty lines of combined output, for inline
    /// failure messages that stay readable.
    public var lastLines: String {
        let lines = (stdout + "\n" + stderr)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        return lines.suffix(5).joined(separator: "\n")
    }
}

/// The seam between the app and manager processes. Production runs a
/// real `Process`; tests inject a fake that records commands.
public protocol CommandRunning: Sendable {
    func run(_ command: ManagerCommand) async throws -> CommandOutput
    /// Run while streaming stdout/stderr chunks as they arrive
    /// (S-047 live operation logs). Default ignores the chunks.
    func run(_ command: ManagerCommand, onOutput: @escaping @Sendable (String) -> Void) async throws -> CommandOutput
}

extension CommandRunning {
    public func run(_ command: ManagerCommand, onOutput: @escaping @Sendable (String) -> Void) async throws -> CommandOutput {
        try await run(command)
    }
}

/// Thread-safe cell for bytes drained off a pipe (S-043 runner fix).
private final class PipeDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var value: Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ command: ManagerCommand) async throws -> CommandOutput {
        try await run(command) { _ in }
    }

    public func run(_ command: ManagerCommand, onOutput: @escaping @Sendable (String) -> Void) async throws -> CommandOutput {
        let process = Process()
        process.executableURL = URL(filePath: command.executable)
        process.arguments = command.arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandOutput, Error>) in
                // Drain both pipes concurrently: reading only after
                // exit deadlocks once output passes the pipe buffer
                // (`brew info --installed` emits ~200 KB, S-043).
                let drained = DispatchGroup()
                let stdoutBox = PipeDataBox()
                let stderrBox = PipeDataBox()
                func drain(_ handle: FileHandle, into box: PipeDataBox) {
                    drained.enter()
                    DispatchQueue.global().async {
                        // Read incrementally so the caller sees output
                        // while the command runs (S-047), not just at
                        // exit; availableData blocks until data or EOF.
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            box.append(chunk)
                            onOutput(String(decoding: chunk, as: UTF8.self))
                        }
                        drained.leave()
                    }
                }
                drain(stdoutPipe.fileHandleForReading, into: stdoutBox)
                drain(stderrPipe.fileHandleForReading, into: stderrBox)
                process.terminationHandler = { finished in
                    _ = drained.wait(timeout: .now() + 5)
                    continuation.resume(returning: CommandOutput(
                        exitCode: finished.terminationStatus,
                        stdout: String(decoding: stdoutBox.value, as: UTF8.self),
                        stderr: String(decoding: stderrBox.value, as: UTF8.self)
                    ))
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
