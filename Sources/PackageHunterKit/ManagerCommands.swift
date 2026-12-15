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
    public static func brewUpdate(brew: String, formula: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["upgrade", formula])
    }

    /// Remove one Homebrew formula through brew itself.
    public static func brewRemove(brew: String, formula: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["uninstall", formula])
    }

    /// Ask brew for one formula's metadata as JSON (its `desc` is the
    /// summary a Homebrew app shows; fetched lazily on selection,
    /// since the scan itself never shells out per formula).
    public static func brewInfoCommand(brew: String, formula: String) -> ManagerCommand {
        ManagerCommand(executable: brew, arguments: ["info", "--json=v2", formula])
    }

    /// The `desc` of the first formula in a `brew info --json=v2`
    /// document, or nil when absent/empty.
    /// The first formula's `desc` and `homepage` from a
    /// `brew info --json=v2` document (S-041 summary, S-042 link).
    public static func parseBrewInfo(_ data: Data) -> (desc: String?, homepage: String?) {
        struct Document: Decodable {
            struct Formula: Decodable { var desc: String?; var homepage: String? }
            var formulae: [Formula]
        }
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
              let first = document.formulae.first else { return (nil, nil) }
        let desc = first.desc?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (desc?.isEmpty == false ? desc : nil, first.homepage)
    }

    public static func parseBrewInfoDescription(_ data: Data) -> String? {
        parseBrewInfo(data).desc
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
}

public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ command: ManagerCommand) async throws -> CommandOutput {
        let process = Process()
        process.executableURL = URL(filePath: command.executable)
        process.arguments = command.arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandOutput, Error>) in
                process.terminationHandler = { finished in
                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(returning: CommandOutput(
                        exitCode: finished.terminationStatus,
                        stdout: String(decoding: stdoutData, as: UTF8.self),
                        stderr: String(decoding: stderrData, as: UTF8.self)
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
