import Foundation

/// Where a found app came from. Labels are the words the UI shows.
public enum AppKind: String, Codable, Sendable, CaseIterable {
    case npm
    case bun
    case rust
    case python
    case shell
    case swift
    case brew
    case app
    case swiftPackage

    public var label: String {
        switch self {
        case .npm: "npm"
        case .bun: "Bun"
        case .rust: "Rust"
        case .python: "Python"
        case .shell: "Shell"
        case .swift: "Swift"
        case .brew: "Homebrew"
        case .app: "App"
        case .swiftPackage: "Swift Package"
        }
    }
}

/// What the file on disk is. Labels are the words the UI shows.
public enum EntryType: String, Codable, Sendable {
    case appBundle = "App Bundle"
    case binary = "Binary"
    case script = "Script"
    case symlink = "Symlink"
    case packageFolder = "Package Folder"

    public var label: String { rawValue }
}

/// One node of a package's installed dependency tree.
public struct DependencyNode: Codable, Sendable, Equatable {
    public var name: String
    public var version: String
    public var installed: Bool
    public var isCycle: Bool
    public var children: [DependencyNode]

    public init(name: String, version: String, installed: Bool, isCycle: Bool = false, children: [DependencyNode] = []) {
        self.name = name
        self.version = version
        self.installed = installed
        self.isCycle = isCycle
        self.children = children
    }
}

/// One app as found on disk, before it becomes a stored DiscoveredApp.
public struct ScannedApp: Codable, Sendable, Equatable {
    public var name: String
    public var kind: AppKind
    public var path: String
    public var sourceFolder: String
    public var entryType: EntryType
    public var symlinkTarget: String
    public var version: String
    public var sizeBytes: Int64
    public var dependencies: [DependencyNode]
    public var runtimeRequirement: String
    /// True for foundation tools (brew, node, npm, …) that must never
    /// be offered removal. See `CoreClassifier`.
    public var isCore: Bool
    /// The Homebrew formula identifier (`openssl@4`) for brew apps;
    /// empty for other kinds. Bin names differ from formulae here.
    public var formula: String
    /// True when the package folder is a git working tree (S-034
    /// updates run `git pull` there); false for plain folders.
    public var isGitRepo: Bool
    /// Only meaningful on views built from stored apps (quick-search
    /// ranking); the scanner itself never stars anything.
    public var isStarred: Bool
    /// A one-paragraph, publisher-written summary when one can be
    /// found locally (manifest, README, script header). Empty = none.
    public var summary: String
    /// Project homepage URL when a local source publishes one.
    public var homepage: String
    /// Full paths of the commands this package provides: a Homebrew
    /// formula's bin/sbin links (S-043), a cask's binary artifacts.
    /// Empty for other kinds.
    public var executablePaths: [String]
    /// True for a Homebrew cask row (token kept in `formula`).
    public var isCask: Bool
    /// True when dependencies came from brew itself, so an empty tree
    /// means "genuinely none" rather than "never asked" (S-043).
    public var brewDepsFetched: Bool
    /// Newest known version when brew reports this package outdated
    /// (S-044); empty otherwise. npm checks fill the stored copy.
    public var latestVersion: String
    /// `brew pin`ned (S-044).
    public var isPinned: Bool
    /// Installed on request vs as a dependency (S-044, brew only).
    public var installedOnRequest: Bool
    /// Formula/package license (brew, npm manifest, S-046); empty unknown.
    public var license: String
    /// Homebrew tap (`homebrew/core`), S-046.
    public var tap: String
    /// Brew's caveats text, S-046.
    public var caveats: String
    /// Install time from brew's receipt, S-046.
    public var installedAt: Date?
    /// Linked `brew services` status (e.g. "started"), S-046.
    public var service: String
    /// Source repository URL: npm `repository`, Swift package origin
    /// remote (S-046) — the release-notes / repository link target.
    public var repositoryURL: String

    public init(name: String, kind: AppKind, path: String, sourceFolder: String,
                entryType: EntryType, symlinkTarget: String = "", version: String = "—",
                sizeBytes: Int64 = 0, dependencies: [DependencyNode] = [],
                runtimeRequirement: String = "", isCore: Bool = false, formula: String = "",
                isGitRepo: Bool = false, isStarred: Bool = false, summary: String = "", homepage: String = "",
                executablePaths: [String] = [], isCask: Bool = false, brewDepsFetched: Bool = false,
                latestVersion: String = "", isPinned: Bool = false, installedOnRequest: Bool = true,
                license: String = "", tap: String = "", caveats: String = "",
                installedAt: Date? = nil, service: String = "", repositoryURL: String = "") {
        self.name = name
        self.kind = kind
        self.path = path
        self.sourceFolder = sourceFolder
        self.entryType = entryType
        self.symlinkTarget = symlinkTarget
        self.version = version
        self.sizeBytes = sizeBytes
        self.dependencies = dependencies
        self.runtimeRequirement = runtimeRequirement
        self.isCore = isCore
        self.formula = formula
        self.isGitRepo = isGitRepo
        self.isStarred = isStarred
        self.summary = summary
        self.homepage = homepage
        self.executablePaths = executablePaths
        self.isCask = isCask
        self.brewDepsFetched = brewDepsFetched
        self.latestVersion = latestVersion
        self.isPinned = isPinned
        self.installedOnRequest = installedOnRequest
        self.license = license
        self.tap = tap
        self.caveats = caveats
        self.installedAt = installedAt
        self.service = service
        self.repositoryURL = repositoryURL
    }
}

public struct ScanResult: Sendable {
    public var apps: [ScannedApp]
    /// Folders that exist but could not be read, as paths, in scan order.
    public var unreadableFolders: [String]

    public init(apps: [ScannedApp], unreadableFolders: [String]) {
        self.apps = apps
        self.unreadableFolders = unreadableFolders
    }
}

/// Pure launch rule for S-003: an empty store scans once on first launch,
/// a populated one never rescans on launch.
public enum ScanPolicy {
    public static func shouldScanOnLaunch(existingCount: Int, hasScannedThisLaunch: Bool) -> Bool {
        existingCount == 0 && !hasScannedThisLaunch
    }
}

/// One folder the scanner looks in.
public struct ScanFolder: Sendable, Equatable {
    public var url: URL
    /// Entries here are Swift binaries by definition (e.g. ~/.swiftpm/bin).
    public var isSwiftBin: Bool
    /// Entries here are Cargo-installed binaries (e.g. ~/.cargo/bin).
    public var isRustBin: Bool
    /// A root whose subdirectories are Python interpreter installs
    /// (uv/pyenv/mise/asdf version dirs), S-061.
    public var isPythonRoot: Bool
    /// The uv tools root (`~/.local/share/uv/tools`): per-tool
    /// venvs with receipts, S-061.
    public var isUvToolRoot: Bool
    /// Entries here are GUI app bundles (e.g. /Applications).
    public var isApplications: Bool
    /// This folder is a root holding Swift package checkouts at
    /// depth 1–2 (e.g. ~/Developer).
    public var isPackageRoot: Bool
    /// This folder is Xcode's DerivedData: packages live at
    /// <project>/SourcePackages/checkouts/<package>.
    public var isDerivedData: Bool

    public init(url: URL, isSwiftBin: Bool = false, isRustBin: Bool = false,
                isPythonRoot: Bool = false, isUvToolRoot: Bool = false, isApplications: Bool = false,
                isPackageRoot: Bool = false, isDerivedData: Bool = false) {
        self.url = url
        self.isSwiftBin = isSwiftBin
        self.isRustBin = isRustBin
        self.isPythonRoot = isPythonRoot
        self.isUvToolRoot = isUvToolRoot
        self.isApplications = isApplications
        self.isPackageRoot = isPackageRoot
        self.isDerivedData = isDerivedData
    }

    /// The fixed known locations, relative to the home folder. Deliberately
    /// never the process PATH: a Finder-launched app inherits no shell PATH
    /// (no fnm entries), so it must find these folders itself. Apple system
    /// folders (/usr/bin, /bin, /usr/sbin, /sbin, /System) are not scanned.
    public static func knownFolders(home: URL, customFolders: [String] = []) -> [ScanFolder] {
        func homeURL(_ path: String) -> URL { home.appending(path: path, directoryHint: .isDirectory) }
        var folders: [ScanFolder] = [
            ScanFolder(url: URL(filePath: "/opt/homebrew/bin", directoryHint: .isDirectory)),
            ScanFolder(url: URL(filePath: "/opt/homebrew/sbin", directoryHint: .isDirectory)),
            ScanFolder(url: URL(filePath: "/usr/local/bin", directoryHint: .isDirectory)),
            ScanFolder(url: homeURL(".local/bin")),
            ScanFolder(url: homeURL(".npm-global/bin")),
            ScanFolder(url: homeURL(".volta/bin")),
            ScanFolder(url: homeURL(".bun/bin")),
            ScanFolder(url: homeURL(".swiftpm/bin"), isSwiftBin: true),
            ScanFolder(url: homeURL(".cargo/bin"), isRustBin: true),
            ScanFolder(url: homeURL(".local/share/uv/tools"), isUvToolRoot: true),
            ScanFolder(url: homeURL(".local/share/uv/python"), isPythonRoot: true),
            ScanFolder(url: homeURL(".pyenv/versions"), isPythonRoot: true),
            ScanFolder(url: homeURL(".local/share/mise/installs/python"), isPythonRoot: true),
            ScanFolder(url: homeURL(".asdf/installs/python"), isPythonRoot: true),
            // GUI bundles live on their own page (S-036); Apple system
            // locations (/System/Applications, CoreServices) are not
            // scanned, mirroring the system-bin exclusion.
            ScanFolder(url: URL(filePath: "/Applications", directoryHint: .isDirectory), isApplications: true),
            ScanFolder(url: homeURL("Applications"), isApplications: true),
        ]
        folders += ["Developer", "development", "Projects", "projects"].map {
            ScanFolder(url: homeURL($0), isPackageRoot: true)
        }
        folders.append(ScanFolder(
            url: homeURL("Library/Developer/Xcode/DerivedData"), isDerivedData: true))
        // Version-manager installs: fnm and nvm keep one prefix per Node
        // version, each with its own bin folder holding node/npm links.
        for pattern in [".local/share/fnm/node-versions", ".nvm/versions/node"] {
            let versions = homeURL(pattern)
            if let entries = try? FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil) {
                for version in entries.sorted(by: { $0.path < $1.path }) {
                    for tail in ["installation/bin", "bin"] {
                        let candidate = version.appending(path: tail, directoryHint: .isDirectory)
                        if FileManager.default.fileExists(atPath: candidate.path) {
                            folders.append(ScanFolder(url: candidate))
                        }
                    }
                }
            }
        }
        // User-added folders (S-039) count both ways: commands in
        // them, and Swift packages under them. Duplicates of built-in
        // paths are harmless — the scanner dedupes by path.
        for path in customFolders {
            let url = URL(filePath: path, directoryHint: .isDirectory)
            folders.append(ScanFolder(url: url))
            folders.append(ScanFolder(url: url, isPackageRoot: true))
        }
        return folders
    }

    /// The folders a targeted rescan should read to refresh the stored
    /// rows `apps` came from. Bin entries map to the known folder that
    /// produced them. Swift packages use their own parent folder
    /// (depth 1–2 still covers the same siblings) so removing one
    /// package never walks every project root. Unknown sources keep
    /// their folder with the flags their kind needs to classify its
    /// entries again.
    public static func rescanFolders(for apps: [ScannedApp], among known: [ScanFolder]) -> [ScanFolder] {
        var result: [ScanFolder] = []
        for app in apps {
            let source = app.sourceFolder
            guard !source.isEmpty else { continue }
            let sourcePath = URL(filePath: source, directoryHint: .isDirectory).standardizedFileURL.path
            let candidates: [ScanFolder]
            if app.kind == .swiftPackage {
                let exact = known.filter {
                    ($0.isPackageRoot || $0.isDerivedData)
                        && $0.url.standardizedFileURL.path == sourcePath
                }
                if let folder = exact.min(by: { $0.url.path.count < $1.url.path.count }) {
                    candidates = [folder]
                } else {
                    candidates = [ScanFolder(url: URL(filePath: sourcePath, directoryHint: .isDirectory),
                                             isPackageRoot: true)]
                }
            } else {
                let matches = known.filter {
                    $0.url.standardizedFileURL.path == sourcePath
                }
                // A custom folder appears as both a plain folder and a
                // package root; bin entries come from the plain one.
                let plain = matches.filter { !$0.isPackageRoot && !$0.isDerivedData }
                if let folder = plain.first {
                    candidates = [folder]
                } else if let folder = matches.first {
                    candidates = [folder]
                } else {
                    let isPythonRoot = app.kind == .python && app.formula.isEmpty
                        && app.entryType == .packageFolder
                        && app.path.hasPrefix(sourcePath + "/")
                    candidates = [ScanFolder(
                        url: URL(filePath: sourcePath, directoryHint: .isDirectory),
                        isSwiftBin: app.kind == .swift,
                        isRustBin: app.kind == .rust,
                        isPythonRoot: isPythonRoot,
                        isApplications: app.kind == .app)]
                }
            }
            for folder in candidates where !result.contains(folder) {
                result.append(folder)
            }
        }
        return result
    }

    /// Whether a stored row was produced by this folder, so a targeted
    /// rescan of the folder owns (replaces or drops) it.
    public func owns(_ app: ScannedApp) -> Bool {
        if isPackageRoot || isDerivedData {
            guard app.kind == .swiftPackage else { return false }
            let root = url.standardizedFileURL.path
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return app.path.hasPrefix(prefix)
        }
        if app.sourceFolder == url.path { return true }
        guard !app.sourceFolder.isEmpty else { return false }
        return URL(filePath: app.sourceFolder).standardizedFileURL.path == url.standardizedFileURL.path
    }
}

/// Scans bin folders for the apps Finder never shows. Pure Foundation
/// logic: no SwiftUI, no SwiftData, so unit tests drive it with fixtures.
public struct FolderScanner: Sendable {
    public var folders: [ScanFolder]
    /// Folders whose entries are actually enumerated. Defaults to all
    /// of `folders`; a targeted rescan passes every known folder for
    /// classification context but reads only the source folders here.
    public var enumeratedFolders: [ScanFolder]
    /// Packages from `brew info --json=v2 --installed` (S-043), when
    /// the caller could run brew; empty means filesystem-only, and
    /// Homebrew formulae are still grouped locally by Cellar target.
    public var brewPackages: [BrewInstalledPackage]
    // Computed, not stored: FileManager is not Sendable, and the shared
    // instance is itself documented thread-safe for these calls.
    private var fileManager: FileManager { .default }

    public init(folders: [ScanFolder], brewPackages: [BrewInstalledPackage] = [],
                enumeratedFolders: [ScanFolder]? = nil) {
        self.folders = folders
        self.enumeratedFolders = enumeratedFolders ?? folders
        self.brewPackages = brewPackages
    }

    public func scan(onProgress: (@Sendable (Int) -> Void)? = nil) -> ScanResult {
        var apps: [ScannedApp] = []
        var unreadable: [String] = []
        var seenPaths = Set<String>()
        // Homebrew bin links group into one row per formula (S-043):
        // every link into one Cellar version is an executable that
        // formula provides, not a package of its own.
        var brewGroups: [String: ScannedApp] = [:]
        // npm/Bun bin links group the same way, keyed by package
        // folder — never by name, so two installs of one package in
        // different prefixes stay two rows (S-053). A link whose
        // folder is gone stays an individual (broken) row.
        var npmGroups: [String: ScannedApp] = [:]
        // Cargo bins group by crate + version (S-060): one crate
        // may ship several bins, recorded in ~/.cargo/.crates2.json.
        var rustGroups: [String: ScannedApp] = [:]
        // uv tool bins group by tool venv (S-061), recorded in
        // ~/.local/share/uv/tools/*/uv-receipt.toml.
        var pythonGroups: [String: ScannedApp] = [:]
        let uvToolsByBin: [String: UvToolInfo] = folders.first(where: { $0.isUvToolRoot })
            .map { UvTools.load(toolRoot: $0.url) } ?? [:]
        // Python interpreter installs (S-061), canonicalized so
        // uv's alias symlinks dedupe onto the real install.
        let interpreterCanonical = Set(Self.pythonInterpreterDirs(folders: folders, fileManager: fileManager).map(\.path))
        let rustInstallsByBin: [String: CargoInstall] = folders.first(where: { $0.isRustBin })
            .map { CargoInstalls.load(cargoHome: $0.url.deletingLastPathComponent()) } ?? [:]
        // Python roots are enumeration sources, not bin folders:
        // their subdirectories are installs/venvs, never entries.
        for folder in enumeratedFolders where !folder.isPythonRoot && !folder.isUvToolRoot {
            guard fileManager.fileExists(atPath: folder.url.path) else { continue }
            let entries: [URL]
            do {
                entries = try fileManager.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])
            } catch {
                unreadable.append(folder.url.path)
                continue
            }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let app = scanEntry(entry, in: folder, rustInstallsByBin: rustInstallsByBin, uvToolsByBin: uvToolsByBin) else { continue }
                // Bin links into a known Python install fold into
                // that install's row (S-061, like brew bin links):
                // never a duplicate Shell/Python row.
                let probePath = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                let canonicalProbe = URL(filePath: probePath).resolvingSymlinksInPath().path
                if interpreterCanonical.contains(where: { canonicalProbe.hasPrefix($0 + "/") }) { continue }
                if app.kind == .brew,
                   let info = BrewClassifier.classify(resolvedPath: app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget) {
                    if var group = brewGroups[info.cellarPath] {
                        if !group.executablePaths.contains(app.path) {
                            group.executablePaths.append(app.path)
                            brewGroups[info.cellarPath] = group
                        }
                    } else {
                        var group = app
                        group.name = ItemTitle.clean(info.formula)
                        group.path = info.cellarPath
                        group.entryType = .packageFolder
                        group.symlinkTarget = ""
                        group.formula = info.formula
                        group.executablePaths = [app.path]
                        group.isCore = CoreClassifier.isCore(
                            name: info.formula, kind: .brew,
                            sourceFolder: app.sourceFolder, symlinkTarget: app.symlinkTarget)
                        brewGroups[info.cellarPath] = group
                    }
                    onProgress?(apps.count + brewGroups.count + npmGroups.count + rustGroups.count + pythonGroups.count)
                    continue
                }
                if app.kind == .npm || app.kind == .bun,
                   let pkg = Self.npmPackage(in: app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget),
                   fileManager.fileExists(atPath: pkg.folder.path) {
                    let key = pkg.folder.path
                    if var group = npmGroups[key] {
                        if !group.executablePaths.contains(app.path) {
                            group.executablePaths.append(app.path)
                            npmGroups[key] = group
                        }
                    } else {
                        var group = app
                        group.path = key
                        group.entryType = .packageFolder
                        group.symlinkTarget = ""
                        group.executablePaths = [app.path]
                        group.isCore = CoreClassifier.isCore(
                            name: app.name, kind: app.kind,
                            sourceFolder: app.sourceFolder, symlinkTarget: app.symlinkTarget)
                        npmGroups[key] = group
                    }
                    onProgress?(apps.count + brewGroups.count + npmGroups.count + rustGroups.count + pythonGroups.count)
                    continue
                }
                if app.kind == .rust, !app.formula.isEmpty {
                    let key = "\(app.formula)@\(app.version)"
                    if var group = rustGroups[key] {
                        if !group.executablePaths.contains(app.path) {
                            group.executablePaths.append(app.path)
                            rustGroups[key] = group
                        }
                    } else {
                        var group = app
                        group.executablePaths = [app.path]
                        rustGroups[key] = group
                    }
                    onProgress?(apps.count + brewGroups.count + npmGroups.count + rustGroups.count + pythonGroups.count)
                    continue
                }
                if app.kind == .python, !app.formula.isEmpty {
                    let key = Self.uvToolDir(forTarget: app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget)
                        ?? app.formula
                    if var group = pythonGroups[key] {
                        if !group.executablePaths.contains(app.path) {
                            group.executablePaths.append(app.path)
                            pythonGroups[key] = group
                        }
                    } else {
                        var group = app
                        group.path = key
                        group.entryType = .packageFolder
                        group.symlinkTarget = ""
                        group.executablePaths = [app.path]
                        pythonGroups[key] = group
                    }
                    onProgress?(apps.count + brewGroups.count + npmGroups.count + rustGroups.count + pythonGroups.count)
                    continue
                }
                guard seenPaths.insert(app.path).inserted else { continue }
                apps.append(app)
                onProgress?(apps.count + brewGroups.count + npmGroups.count + rustGroups.count + pythonGroups.count)
            }
        }
        for group in brewGroups.values.sorted(by: { $0.name < $1.name })
        where seenPaths.insert(group.path).inserted {
            apps.append(group)
        }
        for group in npmGroups.values.sorted(by: { $0.name < $1.name })
        where seenPaths.insert(group.path).inserted {
            apps.append(group)
        }
        for group in rustGroups.values.sorted(by: { $0.name < $1.name })
        where seenPaths.insert(group.path).inserted {
            apps.append(group)
        }
        for group in pythonGroups.values.sorted(by: { $0.name < $1.name })
        where seenPaths.insert(group.path).inserted {
            apps.append(group)
        }
        // Python interpreter installs (S-061): one row per real
        // install under the uv/pyenv/mise/asdf roots.
        for folder in enumeratedFolders where folder.isPythonRoot {
            guard fileManager.fileExists(atPath: folder.url.path) else { continue }
            let entries = ((try? fileManager.contentsOfDirectory(
                at: folder.url, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for entry in entries {
                let canonical = entry.resolvingSymlinksInPath().standardizedFileURL
                guard seenPaths.insert(canonical.path).inserted else { continue }
                if let app = scanInterpreter(at: canonical, root: folder) {
                    apps.append(app)
                }
            }
        }
        // brew's own package list (when reachable) completes the
        // picture: library formulae with no bin link, parsed
        // dependencies/summaries, and casks (S-043).
        if !brewPackages.isEmpty {
            applyBrewPackages(&apps, seenPaths: &seenPaths)
        }
        // Swift package checkouts (S-034): folders holding a
        // Package.swift under the known roots / DerivedData.
        for folder in enumeratedFolders where folder.isPackageRoot || folder.isDerivedData {
            guard fileManager.fileExists(atPath: folder.url.path) else { continue }
            for dir in packageDirectories(in: folder) {
                let app = scanPackage(at: dir)
                guard seenPaths.insert(app.path).inserted else { continue }
                apps.append(app)
                onProgress?(apps.count)
            }
        }
        apps.sort {
            ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path)
        }
        return ScanResult(apps: apps, unreadableFolders: unreadable)
    }

    /// Fold `brew info --installed` packages into the scan (S-043).
    /// Formulae enrich their grouped row (or appear fresh when they
    /// install no bin link); casks merge into a scanned `.app` row
    /// for the same bundle when there is one, and their binary links
    /// in the prefix bin fold into the cask's executables.
    private func applyBrewPackages(_ apps: inout [ScannedApp], seenPaths: inout Set<String>) {
        func prefixPath() -> String {
            for package in brewPackages where !package.cellarPath.isEmpty {
                let parts = package.cellarPath.split(separator: "/").map(String.init)
                if let index = parts.firstIndex(of: "Cellar") {
                    return "/" + parts[..<index].joined(separator: "/")
                }
            }
            for folder in folders where folder.url.lastPathComponent == "bin" || folder.url.lastPathComponent == "sbin" {
                let path = folder.url.deletingLastPathComponent().path
                if path.hasSuffix("homebrew") || path == "/opt/homebrew" || path == "/usr/local" { return path }
            }
            return "/opt/homebrew"
        }
        let prefix = prefixPath()

        for package in brewPackages where !package.isCask {
            if let index = apps.firstIndex(where: {
                $0.kind == .brew && !$0.isCask && $0.formula == package.name
                    && (package.cellarPath.isEmpty || $0.path == package.cellarPath)
            }) {
                if apps[index].summary.isEmpty { apps[index].summary = package.summary }
                if apps[index].homepage.isEmpty { apps[index].homepage = package.homepage }
                if package.version != "—" { apps[index].version = package.version }
                apps[index].dependencies = package.dependencies
                apps[index].brewDepsFetched = true
                apps[index].latestVersion = package.latestVersion
                apps[index].isPinned = package.pinned
                apps[index].installedOnRequest = package.installedOnRequest
                apps[index].license = package.license
                apps[index].tap = package.tap
                apps[index].caveats = package.caveats
                apps[index].installedAt = package.installedAt
                apps[index].service = package.service
                continue
            }
            let path = package.cellarPath.isEmpty ? "\(prefix)/Cellar/\(package.name)" : package.cellarPath
            guard seenPaths.insert(path).inserted else { continue }
            let sourceFolder = "\(prefix)/bin"
            apps.append(ScannedApp(
                name: ItemTitle.clean(package.name), kind: .brew, path: path,
                sourceFolder: sourceFolder, entryType: .packageFolder,
                version: package.version,
                sizeBytes: package.cellarPath.isEmpty ? 0 : folderSize(URL(filePath: path, directoryHint: .isDirectory)),
                dependencies: package.dependencies,
                isCore: CoreClassifier.isCore(name: package.name, kind: .brew,
                                              sourceFolder: sourceFolder, symlinkTarget: ""),
                formula: package.name, summary: package.summary, homepage: package.homepage,
                brewDepsFetched: true, latestVersion: package.latestVersion,
                isPinned: package.pinned, installedOnRequest: package.installedOnRequest,
                license: package.license, tap: package.tap, caveats: package.caveats,
                installedAt: package.installedAt, service: package.service))
        }

        for package in brewPackages where package.isCask {
            var executables = package.executablePaths
            // Bin links into this cask's Caskroom folder are the
            // cask's commands, not Shell packages of their own.
            apps.removeAll { row in
                guard row.kind == .shell,
                      row.symlinkTarget.contains("/Caskroom/\(package.name)/") else { return false }
                if !executables.contains(row.path) { executables.append(row.path) }
                return true
            }
            executables = Array(Set(executables)).sorted()
            let artifact = package.artifactPaths.first
            let path = artifact ?? "\(prefix)/Caskroom/\(package.name)"
            let sourceFolder = "\(prefix)/bin"
            if let index = apps.firstIndex(where: { $0.path == path }) {
                // The bundle the Apps page already lists: one row,
                // manageable as a cask, listed on both pages.
                apps[index].kind = .brew
                apps[index].formula = package.name
                apps[index].isCask = true
                if apps[index].summary.isEmpty { apps[index].summary = package.summary }
                if apps[index].homepage.isEmpty { apps[index].homepage = package.homepage }
                if package.version != "—" { apps[index].version = package.version }
                apps[index].executablePaths = Array(Set(apps[index].executablePaths + executables)).sorted()
                apps[index].brewDepsFetched = true
                apps[index].latestVersion = package.latestVersion
                apps[index].isPinned = package.pinned
                apps[index].installedOnRequest = package.installedOnRequest
                apps[index].license = package.license
                apps[index].tap = package.tap
                apps[index].caveats = package.caveats
                apps[index].installedAt = package.installedAt
                apps[index].service = package.service
                continue
            }
            guard seenPaths.insert(path).inserted else { continue }
            apps.append(ScannedApp(
                name: ItemTitle.clean(package.name), kind: .brew, path: path,
                sourceFolder: sourceFolder,
                entryType: path.hasSuffix(".app") ? .appBundle : .packageFolder,
                version: package.version,
                sizeBytes: folderSize(URL(filePath: path, directoryHint: .isDirectory)),
                isCore: CoreClassifier.isCore(name: package.name, kind: .brew,
                                              sourceFolder: sourceFolder, symlinkTarget: ""),
                formula: package.name, summary: package.summary, homepage: package.homepage,
                executablePaths: executables, isCask: true, brewDepsFetched: true,
                latestVersion: package.latestVersion, isPinned: package.pinned,
                installedOnRequest: package.installedOnRequest,
                license: package.license, tap: package.tap, caveats: package.caveats,
                installedAt: package.installedAt, service: package.service))
        }
    }

    // MARK: - Swift packages (S-034)

    private func hasManifest(_ dir: URL) -> Bool {
        fileManager.fileExists(atPath: dir.appending(path: "Package.swift").path)
    }

    private func subdirectories(of dir: URL) -> [URL] {
        guard let entries = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { return [] }
        return entries.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Package dirs under a root: depth 1–2 for plain roots (stopping
    /// at a package so nested samples stay hidden), direct checkouts
    /// for DerivedData.
    func packageDirectories(in folder: ScanFolder) -> [URL] {
        var found: [URL] = []
        if folder.isDerivedData {
            for project in subdirectories(of: folder.url) {
                let checkouts = project.appending(path: "SourcePackages/checkouts", directoryHint: .isDirectory)
                for dir in subdirectories(of: checkouts) where hasManifest(dir) {
                    found.append(dir)
                }
            }
            return found
        }
        func walk(_ dir: URL, depth: Int) {
            for entry in subdirectories(of: dir) {
                if hasManifest(entry) {
                    found.append(entry)
                } else if depth < 2 {
                    walk(entry, depth: depth + 1)
                }
            }
        }
        walk(folder.url, depth: 1)
        return found
    }

    private func scanPackage(at dir: URL) -> ScannedApp {
        let manifestText = (try? String(contentsOf: dir.appending(path: "Package.swift"), encoding: .utf8)) ?? ""
        let dependencies = SwiftPackageManifest.dependencies(in: manifestText)
            .map { DependencyNode(name: $0, version: "—", installed: true) }
        let (version, isGit) = gitVersion(at: dir)
        let name = ItemTitle.clean(dir.lastPathComponent)
        return ScannedApp(
            name: name,
            kind: .swiftPackage,
            path: dir.path,
            sourceFolder: dir.deletingLastPathComponent().path,
            entryType: .packageFolder,
            version: version,
            sizeBytes: folderSize(dir),
            dependencies: dependencies,
            isCore: CoreClassifier.isCore(name: name, kind: .swiftPackage,
                                          sourceFolder: dir.deletingLastPathComponent().path, symlinkTarget: ""),
            isGitRepo: isGit,
            summary: Self.readmeSummary(in: dir),
            homepage: Self.gitRemoteHomepage(at: dir) ?? Self.readmeHomepage(in: dir) ?? "",
            repositoryURL: Self.gitRemoteHomepage(at: dir) ?? ""
        )
    }

    /// Exact tag at HEAD when present, else the short commit hash.
    /// ("—", false) outside a git working tree.
    /// Run git in a directory, returning trimmed stdout on success.
    static func runGitCommand(_ args: [String], cwd dir: URL) -> String? {
        guard let git = ManagerCommands.resolveGit() else { return nil }
        let process = Process()
        process.executableURL = URL(filePath: git)
        process.arguments = ["-C", dir.path] + args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func gitVersion(at dir: URL) -> (version: String, isGit: Bool) {
        guard Self.runGitCommand(["rev-parse", "--is-inside-work-tree"], cwd: dir) == "true" else { return ("—", false) }
        if let tag = Self.runGitCommand(["describe", "--tags", "--exact-match", "HEAD"], cwd: dir), !tag.isEmpty {
            return (tag, true)
        }
        if let hash = Self.runGitCommand(["rev-parse", "--short", "HEAD"], cwd: dir), !hash.isEmpty {
            return (hash, true)
        }
        return ("—", true)
    }

    /// A checkout's origin remote, normalized to a browsable URL.
    public static func gitRemoteHomepage(at dir: URL) -> String? {
        guard let remote = runGitCommand(["remote", "get-url", "origin"], cwd: dir) else { return nil }
        return normalizedHomepage(remote)
    }

    /// The first github.com URL in a README, normalized.
    public static func readmeHomepage(in dir: URL) -> String? {
        for name in ["README.md", "readme.md", "README.markdown", "README"] {
            guard let text = try? String(contentsOf: dir.appending(path: name), encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\n") {
                if let url = SummaryExtractor.firstURL(in: line), url.contains("github.com"),
                   let normalized = normalizedHomepage(url) {
                    return normalized
                }
            }
        }
        return nil
    }

    public static func scriptHomepage(at url: URL) -> String {
        SummaryExtractor.homepageInScriptHeader(in: scriptHeaderText(at: url)) ?? ""
    }

    private static func scriptHeaderText(at url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), !data.isEmpty else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - One entry

    private func scanEntry(_ entry: URL, in folder: ScanFolder,
                           rustInstallsByBin: [String: CargoInstall] = [:],
                           uvToolsByBin: [String: UvToolInfo] = [:]) -> ScannedApp? {
        let values = try? entry.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        let isSymlink = values?.isSymbolicLink ?? false
        let isDirectory = values?.isDirectory ?? false
        let resolved = symlinkDestination(of: entry, isSymlink: isSymlink)
        let resolvedIsDirectory = (try? resolved.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let isAppBundle = entry.pathExtension == "app" && (isDirectory || resolvedIsDirectory)

        if !isAppBundle {
            if isDirectory { return nil }
            let executable = fileManager.isExecutableFile(atPath: entry.path)
            // A broken symlink is still a find: it is why S-005's detail
            // pane can say "Symlink (broken)" instead of hiding the app.
            if !executable && !isSymlink { return nil }
        }

        let npmPackage = Self.npmPackage(in: resolved.path)
        let brewInfo = BrewClassifier.classify(resolvedPath: resolved.path)
        let kind: AppKind
        if folder.isRustBin {
            kind = .rust
        } else if uvToolsByBin[UvTools.canonicalBinPath(entry.path)] != nil {
            kind = .python
        } else if folder.isSwiftBin {
            kind = .swift
        } else if folder.isApplications && isAppBundle {
            kind = .app
        } else if brewInfo != nil {
            kind = .brew
        } else if npmPackage != nil {
            // Bun globals live in `<bun>/install/global/node_modules`
            // and link from `~/.bun/bin` (S-052): same manifests as
            // npm, but managed by Bun, not npm.
            let isBunGlobal = resolved.path.contains("/install/global/node_modules/")
                || folder.url.path.hasSuffix("/.bun/bin")
            kind = isBunGlobal ? .bun : .npm
        } else {
            kind = .shell
        }

        let entryType: EntryType
        if isAppBundle {
            entryType = .appBundle
        } else if isSymlink {
            entryType = .symlink
        } else if isScript(at: entry) {
            entryType = .script
        } else {
            entryType = .binary
        }

        var name = ItemTitle.clean(entry.lastPathComponent)
        var version = "—"
        var summary = ""
        var homepage = ""
        var sizeBytes: Int64 = 0
        var dependencies: [DependencyNode] = []
        var runtimeRequirement = ""
        var formula = ""
        var license = ""
        var repositoryURL = ""

        switch kind {
        case .swiftPackage:
            break //Packages are found by enumeration (scanPackage), never in a bin folder.
        case .app:
            version = bundleVersion(at: resolved)
            sizeBytes = folderSize(resolved)
        case .brew:
            if let brewInfo {
                formula = brewInfo.formula
                version = brewInfo.version
                sizeBytes = folderSize(URL(filePath: brewInfo.cellarPath, directoryHint: .isDirectory))
            }
        case .npm, .bun:
            if let npmPackage {
                homepage = Self.npmHomepage(packageFolder: npmPackage.folder)
                license = Self.npmLicense(packageFolder: npmPackage.folder)
                repositoryURL = Self.npmRepository(packageFolder: npmPackage.folder)
                name = ItemTitle.clean(npmPackage.name)
                if fileManager.fileExists(atPath: npmPackage.folder.path) {
                    sizeBytes = folderSize(npmPackage.folder)
                    if let manifest = readManifest(npmPackage.folder) {
                        if let v = manifest.version, !v.isEmpty { version = v }
                        if let d = manifest.description, !d.isEmpty { summary = SummaryExtractor.plainText(d) }
                        dependencies = dependencyTree(of: npmPackage.folder, manifest: manifest,
                                                      ancestors: [npmPackage.folder.standardizedFileURL], depth: 0)
                        runtimeRequirement = enginesRequirement(manifest)
                    }
                }
            }
        case .shell, .swift, .rust, .python:
            if isAppBundle {
                sizeBytes = folderSize(entry)
            } else if isSymlink {
                sizeBytes = resolvedSize(resolved)
                if kind == .shell {
                    runtimeRequirement = runtimeFromShebang(at: resolved)
                }
            } else {
                sizeBytes = fileSize(entry)
                if entryType == .script {
                    runtimeRequirement = runtimeFromShebang(at: entry)
                }
            }
            if kind == .python, let tool = uvToolsByBin[UvTools.canonicalBinPath(entry.path)] {
                name = ItemTitle.clean(tool.toolName)
                version = tool.version.isEmpty ? "—" : tool.version
                formula = tool.toolName
                summary = tool.summary
                homepage = Self.normalizedHomepage(tool.homepage) ?? ""
                license = tool.license
                repositoryURL = Self.normalizedHomepage(tool.repository) ?? ""
                sizeBytes = folderSize(tool.toolDir)
            }
            if kind == .rust, let install = rustInstallsByBin[entry.lastPathComponent] {
                name = ItemTitle.clean(install.name)
                version = install.version
                formula = install.name
                let metadata = Self.cargoPackageMetadata(
                    crate: install.name, version: install.version,
                    cargoHome: folder.url.deletingLastPathComponent(), fileManager: fileManager)
                summary = metadata.summary
                homepage = metadata.homepage
                license = metadata.license
                repositoryURL = metadata.repository
            }
        }

        let symlinkTarget = isSymlink ? resolved.path : ""
        return ScannedApp(
            name: name,
            kind: kind,
            path: entry.path,
            sourceFolder: folder.url.path,
            entryType: entryType,
            symlinkTarget: symlinkTarget,
            version: version,
            sizeBytes: sizeBytes,
            dependencies: dependencies,
            runtimeRequirement: runtimeRequirement,
            isCore: CoreClassifier.isCore(name: name, kind: kind, sourceFolder: folder.url.path, symlinkTarget: symlinkTarget),
            formula: formula,
            isStarred: false,
            summary: summaryAfterScan(kind: kind, entryType: entryType, entry: entry,
                                      packageFolder: npmPackage?.folder, summary: summary),
            homepage: homepage.isEmpty && entryType == .script ? Self.scriptHomepage(at: entry) : homepage,
            license: license, repositoryURL: repositoryURL
        )
    }

    /// The canonical install directories under the Python roots
    /// (S-061), deduped: uv keeps alias symlink dirs (e.g.
    /// `cpython-3.15-…` -> `cpython-3.15.0-…`) that must not
    /// become second rows. Only dirs holding a `bin/python*`
    /// executable count as installs.
    static func pythonInterpreterDirs(folders: [ScanFolder], fileManager: FileManager) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        for folder in folders where folder.isPythonRoot {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: folder.url, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for entry in entries {
                let canonical = entry.resolvingSymlinksInPath().standardizedFileURL
                guard seen.insert(canonical.path).inserted else { continue }
                let binDir = canonical.appending(path: "bin", directoryHint: .isDirectory)
                let hasPython = ((try? fileManager.contentsOfDirectory(at: binDir, includingPropertiesForKeys: nil)) ?? [])
                    .contains { $0.lastPathComponent.hasPrefix("python")
                        && fileManager.isExecutableFile(atPath: $0.path) }
                if hasPython { result.append(canonical) }
            }
        }
        return result
    }

    /// The uv tool venv dir a bin target lives in
    /// (`…/uv/tools/<tool>/bin/<bin>` -> `…/uv/tools/<tool>`),
    /// or nil when the target is not a uv tool path (S-061).
    static func uvToolDir(forTarget target: String) -> String? {
        let components = target.split(separator: "/").map(String.init)
        guard let uvIndex = components.firstIndex(of: "uv"),
              uvIndex + 2 < components.count,
              components[uvIndex + 1] == "tools" else { return nil }
        let toolDir = components[..<(uvIndex + 3)].joined(separator: "/")
        return toolDir.hasPrefix("/") ? toolDir : "/" + toolDir
    }

    /// One Python interpreter install as a discover-only row
    /// (S-061): name/version from its directory, size from the
    /// whole install tree, executables from its `bin/python*`.
    func scanInterpreter(at canonical: URL, root: ScanFolder) -> ScannedApp? {
        let binDir = canonical.appending(path: "bin", directoryHint: .isDirectory)
        let binEntries = ((try? fileManager.contentsOfDirectory(at: binDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("python") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !binEntries.isEmpty else { return nil }
        func versionIn(_ text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "(\\d+\\.\\d+(?:\\.\\d+)?)") else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  let valueRange = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[valueRange])
        }
        let version = versionIn(canonical.lastPathComponent)
            ?? binEntries.compactMap { versionIn($0.lastPathComponent) }.first
            ?? "—"
        return ScannedApp(
            name: ItemTitle.clean("Python \(version)"),
            kind: .python,
            path: canonical.path,
            sourceFolder: root.url.path,
            entryType: .packageFolder,
            version: version,
            sizeBytes: folderSize(canonical),
            isCore: CoreClassifier.isCore(name: "Python \(version)", kind: .python,
                                          sourceFolder: root.url.path, symlinkTarget: ""),
            summary: "",
            homepage: "https://www.python.org",
            executablePaths: binEntries.map(\.path))
    }

    /// CFBundleShortVersionString (else CFBundleVersion) from a
    /// bundle's Info.plist; "—" when unreadable.
    func bundleVersion(at bundle: URL) -> String {
        let plist = bundle.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = object as? [String: Any] else { return "—" }
        if let version = dictionary["CFBundleShortVersionString"] as? String, !version.isEmpty { return version }
        if let version = dictionary["CFBundleVersion"] as? String, !version.isEmpty { return version }
        return "—"
    }

    /// The final path a symlink entry points at, following chains
    /// (`docker → xbin/docker → docker-tools`). `resolvingSymlinksInPath()`
    /// leaves a broken symlink unresolved, so read destinations directly;
    /// a relative destination resolves against the folder holding the
    /// link. The loop ends at a non-link or at a missing target (its
    /// lexical path), which is what broken-link classification needs.
    private func symlinkDestination(of entry: URL, isSymlink: Bool) -> URL {
        guard isSymlink else { return entry.resolvingSymlinksInPath().standardizedFileURL }
        var current = entry
        for _ in 0..<10 {
            guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: current.path) else { break }
            current = destination.hasPrefix("/")
                ? URL(filePath: destination).standardizedFileURL
                : current.deletingLastPathComponent().appending(path: destination).standardizedFileURL
        }
        return current
    }

    /// If `path` passes through a `node_modules` folder, the package it
    /// belongs to: `.../node_modules/<name>` or `.../node_modules/@scope/<name>`.
    static func npmPackage(in path: String) -> (name: String, folder: URL)? {
        let components = path.split(separator: "/").map(String.init)
        guard let index = components.lastIndex(of: "node_modules"),
              index + 1 < components.count else { return nil }
        var name = components[index + 1]
        var count = index + 2
        if name.hasPrefix("@"), index + 2 < components.count {
            name += "/" + components[index + 2]
            count = index + 3
        }
        let folderPath = "/" + components[..<count].joined(separator: "/")
        return (name, URL(filePath: folderPath, directoryHint: .isDirectory))
    }

    // MARK: - Sizes (S-015)

    /// Sum of regular-file sizes under a folder. Symlinks are never
    /// followed and never counted: their target belongs to another app
    /// (or to none), and not following them makes symlink loops harmless.
    public func folderSize(_ folder: URL) -> Int64 {
        var total: Int64 = 0
        var visited = Set<String>()
        func walk(_ dir: URL) {
            let key = dir.standardizedFileURL.path
            guard visited.insert(key).inserted else { return }
            guard let entries = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]) else { return }
            for entry in entries {
                guard let values = try? entry.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]) else { continue }
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true {
                    walk(entry)
                } else if values.isRegularFile == true {
                    total += Int64(values.fileSize ?? 0)
                }
            }
        }
        walk(folder)
        return total
    }

    private func fileSize(_ url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else { return 0 }
        return Int64(values.fileSize ?? 0)
    }

    private func resolvedSize(_ resolved: URL) -> Int64 {
        guard let values = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) else { return 0 }
        if values.isDirectory == true { return folderSize(resolved) }
        if values.isRegularFile == true { return fileSize(resolved) }
        return 0
    }

    // MARK: - Manifests and the dependency tree (S-016, S-017)

    /// Summary not from the manifest: the package README's first
    /// meaningful paragraph (npm fallback and Swift packages), or a
    /// script's leading header comments.
    public static func readmeSummary(in dir: URL) -> String {
        for name in ["README.md", "readme.md", "README.markdown", "README"] {
            let url = dir.appending(path: name)
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let summary = SummaryExtractor.firstMeaningfulParagraph(in: text)
                if !summary.isEmpty { return summary }
            }
        }
        return ""
    }

    public static func scriptSummary(at url: URL) -> String {
        SummaryExtractor.scriptHeaderSummary(in: scriptHeaderText(at: url))
    }

    private func summaryAfterScan(kind: AppKind, entryType: EntryType, entry: URL,
                                  packageFolder: URL?, summary: String) -> String {
        if !summary.isEmpty { return summary }
        switch kind {
        case .npm, .bun:
            if let packageFolder { return Self.readmeSummary(in: packageFolder) }
        case .shell where entryType == .script:
            return Self.scriptSummary(at: entry)
        default:
            break
        }
        return ""
    }

    /// Normalize a repository/homepage string to a browsable URL:
    /// strip `git+` and a `.git` suffix, turn SSH
    /// `git@github.com:user/repo` into https, require http(s).
    public static func normalizedHomepage(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("git+") { text.removeFirst(4) }
        if text.hasPrefix("git@") {
            let rest = String(text.dropFirst(4)) // github.com:user/repo(.git)
            guard let colon = rest.firstIndex(of: ":") else { return nil }
            text = "https://" + rest[..<colon] + "/" + rest[rest.index(after: colon)...]
        }
        if text.hasSuffix(".git") { text.removeLast(4) }
        guard text.hasPrefix("https://") || text.hasPrefix("http://") else { return nil }
        return text
    }

    /// A package's homepage: manifest `homepage`, else its
    /// `repository` URL, normalized. Empty when neither exists.
    public static func npmHomepage(packageFolder: URL) -> String {
        let url = packageFolder.appending(path: "package.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return "" }
        if let homepage = dictionary["homepage"] as? String,
           let normalized = normalizedHomepage(homepage) {
            return normalized
        }
        if let repository = dictionary["repository"] as? [String: Any],
           let urlString = repository["url"] as? String,
           let normalized = normalizedHomepage(urlString) {
            return normalized
        }
        if let repository = dictionary["repository"] as? String,
           let normalized = normalizedHomepage(repository) {
            return normalized
        }
        return ""
    }

    /// A package's source repository URL from its manifest
    /// `repository` field (normalized), empty when absent (S-046).
    public static func npmRepository(packageFolder: URL) -> String {
        let url = packageFolder.appending(path: "package.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return "" }
        if let repository = dictionary["repository"] as? [String: Any],
           let urlString = repository["url"] as? String,
           let normalized = normalizedHomepage(urlString) {
            return normalized
        }
        if let repository = dictionary["repository"] as? String,
           let normalized = normalizedHomepage(repository) {
            return normalized
        }
        return ""
    }

    /// A package's license from its manifest `license` field: a bare
    /// string ("MIT") or an object with `type` (S-046).
    public static func npmLicense(packageFolder: URL) -> String {
        let url = packageFolder.appending(path: "package.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return "" }
        if let license = dictionary["license"] as? String {
            return license.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let license = dictionary["license"] as? [String: Any],
           let type = license["type"] as? String {
            return type.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    /// Where release notes live for a repository URL: GitHub's
    /// `/releases` page, or nil when no known host matches (S-046).
    public static func releaseNotesURL(repository: String) -> String? {
        let trimmed = repository.hasSuffix("/") ? String(repository.dropLast()) : repository
        guard let host = URL(string: trimmed)?.host?.lowercased() else { return nil }
        if host == "github.com" || host == "www.github.com" {
            return trimmed + "/releases"
        }
        return nil
    }

    /// Description/homepage/license/repository from a crate's
    /// registry-source Cargo.toml (S-060), best-effort: the
    /// extracted source may have been cleaned, and values may be
    /// workspace-inherited (then they simply do not match).
    static func cargoPackageMetadata(crate name: String, version: String, cargoHome: URL,
                                     fileManager: FileManager) -> (summary: String, homepage: String,
                                                                   license: String, repository: String) {
        let empty = (summary: "", homepage: "", license: "", repository: "")
        let srcRoot = cargoHome.appending(path: "registry/src", directoryHint: .isDirectory)
        guard let indexes = try? fileManager.contentsOfDirectory(at: srcRoot, includingPropertiesForKeys: nil) else { return empty }
        for index in indexes {
            let manifest = index.appending(path: "\(name)-\(version)/Cargo.toml")
            guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { continue }
            return (summary: SummaryExtractor.plainText(tomlStringValue("description", in: text)),
                    homepage: normalizedHomepage(tomlStringValue("homepage", in: text)) ?? "",
                    license: tomlStringValue("license", in: text),
                    repository: normalizedHomepage(tomlStringValue("repository", in: text)) ?? "")
        }
        return empty
    }

    private static func tomlStringValue(_ key: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\b" + key + "\\s*=\\s*\"([^\"]*)\"") else { return "" }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else { return "" }
        return String(text[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The `description` field of a package's manifest, if any.
    public static func npmDescription(packageFolder: URL) -> String {
        let url = packageFolder.appending(path: "package.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let description = dictionary["description"] as? String else { return "" }
        return SummaryExtractor.plainText(description)
    }

    struct Manifest: Decodable {
        var name: String?
        var version: String?
        var description: String?
        var dependencies: [String: String]?
        var engines: [String: String]?
    }

    func readManifest(_ packageFolder: URL) -> Manifest? {
        let url = packageFolder.appending(path: "package.json")
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        return manifest
    }

    private func enginesRequirement(_ manifest: Manifest) -> String {
        guard let engines = manifest.engines, !engines.isEmpty else { return "" }
        return engines.sorted(by: { $0.key < $1.key }).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    /// The full installed tree: a package's declared dependencies, each
    /// resolved against nested `node_modules` first, then hoisted ones in
    /// ancestor `node_modules` folders (how npm installs globals).
    func dependencyTree(of packageFolder: URL, manifest: Manifest, ancestors: [URL], depth: Int) -> [DependencyNode] {
        guard depth < 12 else { return [] }
        let declared = (manifest.dependencies ?? [:]).keys.sorted()
        return declared.map { dependencyName in
            guard let resolved = resolveDependency(dependencyName, from: packageFolder) else {
                return DependencyNode(name: dependencyName, version: "—", installed: false)
            }
            let childManifest = readManifest(resolved)
            let version = childManifest?.version ?? "—"
            let key = resolved.standardizedFileURL
            if ancestors.contains(key) {
                return DependencyNode(name: dependencyName, version: version, installed: true, isCycle: true)
            }
            var children: [DependencyNode] = []
            if let childManifest {
                children = dependencyTree(of: resolved, manifest: childManifest,
                                          ancestors: ancestors + [key], depth: depth + 1)
            }
            return DependencyNode(name: dependencyName, version: version, installed: true, children: children)
        }
    }

    private func resolveDependency(_ name: String, from packageFolder: URL) -> URL? {
        let parts = name.split(separator: "/").map(String.init)
        var dir = packageFolder.standardizedFileURL
        for _ in 0..<8 {
            var candidate = dir.appending(path: "node_modules", directoryHint: .isDirectory)
            for part in parts { candidate.appendPathComponent(part) }
            if fileManager.fileExists(atPath: candidate.path) { return candidate }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return nil
    }

    // MARK: - Scripts and runtimes (S-002 entry types, S-017 runtime line)

    private func shebangLine(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512), !data.isEmpty else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let firstLine = text.split(separator: "\n", omittingEmptySubsequences: false).first,
              firstLine.hasPrefix("#!") else { return nil }
        return String(firstLine)
    }

    func isScript(at url: URL) -> Bool {
        shebangLine(at: url) != nil
    }

    /// "python3" from `#!/usr/bin/env python3`, "bash" from `#!/bin/bash`.
    func runtimeFromShebang(at url: URL) -> String {
        guard let line = shebangLine(at: url) else { return "" }
        let tokens = line.dropFirst(2).split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = tokens.first else { return "" }
        let base = (first as NSString).lastPathComponent
        if base == "env" {
            guard tokens.count > 1 else { return "" }
            return (tokens[1] as NSString).lastPathComponent
        }
        return base
    }
}
