import Foundation
import SwiftData
import PackageHunterKit

/// Sample data for snapshots: APP_SEED=1 with APP_STORE in /tmp fills an empty
/// store with apps in the shapes a scan finds on a real Mac (npm links from
/// fnm, Homebrew links, a shell script, a Swift bin entry, a broken npm
/// link), sizes and versions included. Seed only what a scan can produce;
/// snapshots must never show features no one can reach.
@MainActor
enum SeedData {
    static func insertIfRequested(into model: AppModel) {
        guard ProcessInfo.processInfo.environment["APP_SEED"] == "1" else { return }
        guard Store.isOverridden else {
            print("APP_SEED ignored: APP_STORE must be a file in /tmp")
            return
        }
        let context = model.container.mainContext
        guard ((try? context.fetchCount(FetchDescriptor<DiscoveredApp>())) ?? 0) == 0 else { return }

        let fnm = "/Users/jalal/.local/share/fnm/node-versions/v22.22.3/installation"
        let samples: [ScannedApp] = [
            ScannedApp(
                name: "typescript", kind: .npm,
                path: "\(fnm)/bin/tsc", sourceFolder: "\(fnm)/bin",
                entryType: .symlink, symlinkTarget: "\(fnm)/lib/node_modules/typescript/bin/tsc",
                version: "5.9.3", sizeBytes: 39_000_000, runtimeRequirement: "node >=14.17",
                summary: "TypeScript is a language for application scale JavaScript development",
                homepage: "https://www.typescriptlang.org",
                license: "Apache-2.0",
                repositoryURL: "https://github.com/microsoft/TypeScript"),
            ScannedApp(
                name: "eslint", kind: .npm,
                path: "\(fnm)/lib/node_modules/eslint", sourceFolder: "\(fnm)/bin",
                entryType: .packageFolder,
                version: "9.0.0", sizeBytes: 25_000_000,
                dependencies: [
                    DependencyNode(name: "@eslint/eslintrc", version: "3.0.0", installed: true, children: [
                        DependencyNode(name: "ajv", version: "6.12.6", installed: true),
                        DependencyNode(name: "minimatch", version: "—", installed: false),
                    ]),
                    DependencyNode(name: "espree", version: "10.0.0", installed: true),
                ],
                runtimeRequirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0",
                executablePaths: ["\(fnm)/bin/eslint"]),
            ScannedApp(
                name: "node", kind: .shell,
                path: "\(fnm)/bin/node", sourceFolder: "\(fnm)/bin",
                entryType: .binary, sizeBytes: 84_000_000, isCore: true),
            ScannedApp(
                name: "git", kind: .brew,
                path: "/opt/homebrew/Cellar/git/2.48.1", sourceFolder: "/opt/homebrew/bin",
                entryType: .packageFolder,
                version: "2.48.1", sizeBytes: 14_000_000,
                dependencies: [
                    DependencyNode(name: "gettext", version: "0.25.1", installed: true),
                    DependencyNode(name: "pcre2", version: "10.47", installed: true),
                ],
                formula: "git",
                summary: "Distributed revision control system",
                homepage: "https://git-scm.com",
                executablePaths: ["/opt/homebrew/bin/git"], brewDepsFetched: true,
                license: "GPL-2.0-or-later", tap: "homebrew/core",
                caveats: "The Tcl/Tk GUIs (e.g. gitk, git-gui) are now in the git-gui formula.",
                installedAt: Date(timeIntervalSince1970: 1_795_000_000)),
            ScannedApp(
                name: "hello", kind: .brew,
                path: "/opt/homebrew/Cellar/hello/2.12.3", sourceFolder: "/opt/homebrew/bin",
                entryType: .packageFolder,
                version: "2.12.3", sizeBytes: 193_300, formula: "hello",
                executablePaths: ["/opt/homebrew/bin/hello"], brewDepsFetched: true,
                license: "GPL-3.0-or-later", tap: "homebrew/core",
                caveats: "This formula installs the GNU hello example program.",
                installedAt: Date(timeIntervalSince1970: 1_795_100_000)),
            ScannedApp(
                name: "git", kind: .shell,
                path: "/Users/jalal/bin/git", sourceFolder: "/Users/jalal/bin",
                entryType: .script, sizeBytes: 512),
            ScannedApp(
                name: "swift-argument-parser", kind: .swiftPackage,
                path: "/Users/jalal/Developer/swift-argument-parser", sourceFolder: "/Users/jalal/Developer",
                entryType: .packageFolder, version: "1.7.0", sizeBytes: 4_000_000,
                dependencies: [DependencyNode(name: "swift-collections", version: "—", installed: true)],
                isGitRepo: true),
            ScannedApp(
                name: "Safari", kind: .app,
                path: "/Applications/Safari.app", sourceFolder: "/Applications",
                entryType: .appBundle, version: "18.2", sizeBytes: 320_000_000),
            ScannedApp(
                name: "brew", kind: .shell,
                path: "/opt/homebrew/bin/brew", sourceFolder: "/opt/homebrew/bin",
                entryType: .binary, sizeBytes: 9_162, isCore: true),
            ScannedApp(
                name: "backup.py", kind: .shell,
                path: "/Users/jalal/.local/bin/backup.py", sourceFolder: "/Users/jalal/.local/bin",
                entryType: .script, sizeBytes: 4_096, runtimeRequirement: "python3"),
            ScannedApp(
                name: "swiftformat", kind: .swift,
                path: "/Users/jalal/.swiftpm/bin/swiftformat", sourceFolder: "/Users/jalal/.swiftpm/bin",
                entryType: .symlink, symlinkTarget: "/Users/jalal/Developer/swiftformat/.build/release/swiftformat",
                sizeBytes: 8_000_000),
            ScannedApp(
                name: "mycli", kind: .npm,
                path: "\(fnm)/bin/mycli", sourceFolder: "\(fnm)/bin",
                entryType: .symlink, symlinkTarget: "\(fnm)/lib/node_modules/mycli/cli.js",
                version: "1.0.0", sizeBytes: 1_000_000,
                dependencies: [DependencyNode(name: "eslint", version: "9.0.0", installed: true)]),
            ScannedApp(
                name: "cowsay", kind: .bun,
                path: "/Users/jalal/.bun/bin/cowsay", sourceFolder: "/Users/jalal/.bun/bin",
                entryType: .symlink,
                symlinkTarget: "/Users/jalal/.bun/install/global/node_modules/cowsay/bin/cowsay",
                version: "1.6.0", sizeBytes: 900_000,
                summary: "Command-line cowsay, the classic",
                homepage: "https://github.com/eknuth/cowsay-js",
                license: "MIT",
                repositoryURL: "https://github.com/eknuth/cowsay-js"),
            ScannedApp(
                name: "ripgrep", kind: .rust,
                path: "/Users/jalal/.cargo/bin/rg", sourceFolder: "/Users/jalal/.cargo/bin",
                entryType: .binary,
                version: "14.1.1", sizeBytes: 4_100_000,
                formula: "ripgrep",
                summary: "Recursively search directories for a regex pattern",
                homepage: "https://github.com/BurntSushi/ripgrep",
                executablePaths: ["/Users/jalal/.cargo/bin/rg"],
                latestVersion: "15.1.0", license: "Unlicense OR MIT",
                repositoryURL: "https://github.com/BurntSushi/ripgrep"),
            ScannedApp(
                name: "cargo", kind: .rust,
                path: "/Users/jalal/.cargo/bin/cargo", sourceFolder: "/Users/jalal/.cargo/bin",
                entryType: .binary, sizeBytes: 12_000_000, isCore: true),
            ScannedApp(
                name: "ruff", kind: .python,
                path: "/Users/jalal/.local/share/uv/tools/ruff", sourceFolder: "/Users/jalal/.local/bin",
                entryType: .packageFolder,
                version: "0.14.0", sizeBytes: 12_000_000,
                formula: "ruff",
                summary: "An extremely fast Python linter and code formatter, written in Rust",
                homepage: "https://github.com/astral-sh/ruff",
                executablePaths: ["/Users/jalal/.local/bin/ruff"],
                latestVersion: "0.15.0", license: "MIT",
                repositoryURL: "https://github.com/astral-sh/ruff"),
            ScannedApp(
                name: "Python 3.15.0", kind: .python,
                path: "/Users/jalal/.local/share/uv/python/cpython-3.15.0-macos-aarch64-none",
                sourceFolder: "/Users/jalal/.local/share/uv/python",
                entryType: .packageFolder,
                version: "3.15.0", sizeBytes: 84_000_000,
                summary: "",
                homepage: "https://www.python.org",
                executablePaths: [
                    "/Users/jalal/.local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin/python3",
                    "/Users/jalal/.local/share/uv/python/cpython-3.15.0-macos-aarch64-none/bin/python3.15",
                ]),
            ScannedApp(
                name: "gone", kind: .npm,
                path: "\(fnm)/bin/gone", sourceFolder: "\(fnm)/bin",
                entryType: .symlink, symlinkTarget: "\(fnm)/lib/node_modules/gone/bin/gone"),
        ]

        var inserted: [DiscoveredApp] = []
        for (index, sample) in samples.enumerated() {
            let app = DiscoveredApp(scanned: sample)
            app.createdAt = Date.now.addingTimeInterval(Double(-index) * 3_600)
            context.insert(app)
            inserted.append(app)
        }
        try? context.save()
        // One favorite, so the Favorites page snapshots non-empty.
        inserted.first { $0.name == "typescript" }?.isStarred = true
        // One checked app with an update available, as a check leaves it.
        if let eslint = inserted.first(where: { $0.name == "eslint" }) {
            eslint.latestVersion = "9.16.0"
            eslint.lastCheckedAt = .now
            // Long on purpose (S-055): snapshots show the 3-line
            // clamp with its Show more toggle in the detail pane.
            eslint.summary = "The pluggable linting utility for JavaScript and JSX. ESLint analyzes your code to find problems, reports them with locations and suggested fixes, and can automatically fix many of the issues it finds. It is fully configurable through comments, configuration files, and custom rules you write yourself."
            eslint.homepage = "https://github.com/eslint/eslint"
            eslint.repositoryURL = "https://github.com/eslint/eslint"
            eslint.license = "MIT"
        }
        // Every npm/brew row has been checked at some point (S-046):
        // "Not checked" should be rare, so the snapshot samples it once.
        for app in inserted where app.appKind == .brew || app.appKind == .npm || app.appKind == .bun {
            app.lastCheckedAt = .now.addingTimeInterval(-300)
            if (app.appKind == .npm || app.appKind == .bun) && app.latestVersion.isEmpty {
                app.latestVersion = app.version
            }
        }
        if let eslint = inserted.first(where: { $0.name == "eslint" }) {
            eslint.lastCheckedAt = .now.addingTimeInterval(-120)
        }
        // Status badges (S-044): a pinned formula, a dependency-installed
        // one; git is also outdated so Updates Available is non-empty (S-045).
        inserted.first { $0.name == "hello" }?.isPinned = true
        if let git = inserted.first(where: { $0.name == "git" && $0.appKind == .brew }) {
            git.installedOnRequest = false
            git.latestVersion = "2.49.0"
            // Core and outdated (S-054): its snapshot shows the
            // callout above a working Update button.
            git.isCore = true
        }
        try? context.save()
        // Seeded custom folders for the Settings snapshot. The store
        // is overridden here, so this never writes the real list.
        model.customFolders = ["/Users/jalal/Developer/tools", "/opt/my-bins"]
        // Land on the app with a dependency tree, so detail snapshots
        // show the whole inspect story at once.
        model.selection = inserted.first { $0.name == "eslint" }?.uuid
        // Snapshot-only filter/grouping state (S-048).
        if let groupingName = ProcessInfo.processInfo.environment["APP_GROUPING"],
           let grouping = ListGrouping(rawValue: groupingName) {
            model.listGrouping = grouping
        }
        if ProcessInfo.processInfo.environment["APP_FILTER_OUTDATED"] == "1" {
            model.filterOutdatedOnly = true
        }
        // Snapshot-only command palette (S-048).
        if ProcessInfo.processInfo.environment["APP_PALETTE"] == "1" {
            model.commandPalettePresented = true
        }
        // Snapshot-only batch panel (S-047): three packages selected.
        if ProcessInfo.processInfo.environment["APP_BATCH_SELECTION"] == "1" {
            let batchIDs = Set(inserted
                .filter { ["typescript", "eslint"].contains($0.name) || ($0.name == "git" && $0.appKind == .brew) }
                .map(\.uuid))
            model.setSelectedUUIDs(batchIDs, orderedBy: inserted.map(\.uuid))
        }
        // Snapshot-only: present the removal confirmation for
        // typescript, whose seeded target derives the right folder
        // (APP_REMOVE_CONFIRM=1).
        if ProcessInfo.processInfo.environment["APP_REMOVE_CONFIRM"] == "1" {
            model.selection = inserted.first { $0.name == "typescript" }?.uuid
            model.removeConfirmationUUID = model.selection
        } else if ProcessInfo.processInfo.environment["APP_REMOVE_CONFIRM"] == "brew" {
            // Brew twin: hello's dialog, with a fetched-looking
            // dependents warning (wget depends on it in this fixture).
            model.selection = inserted.first { $0.name == "hello" }?.uuid
            model.removeConfirmationUUID = model.selection
            model.removeUsesNames = ["wget"]
        }
        // Snapshot-only twin for the update confirmation (eslint is
        // seeded with a newer latest version available).
        if ProcessInfo.processInfo.environment["APP_UPDATE_CONFIRM"] == "1" {
            model.updateConfirmationUUID = model.selection
        }
        if ProcessInfo.processInfo.environment["APP_UPDATE_ALL_CONFIRM"] == "1" {
            model.updateAllPendingUUIDs = inserted.filter { $0.updateAvailable }.map(\.uuid)
            model.updateAllConfirmation = true
        }
        if ProcessInfo.processInfo.environment["APP_UPDATE_CONFIRM"] == "brew" {
            model.selection = inserted.first { $0.name == "git" }?.uuid
            model.updateConfirmationUUID = model.selection
        }
        // Snapshot-only Core detail (S-054): the outdated Core brew
        // row, callout above its working Update button.
        if ProcessInfo.processInfo.environment["APP_CORE_DETAIL"] == "1" {
            model.selection = inserted.first { $0.name == "git" && $0.appKind == .brew }?.uuid
        }
        // Snapshot-only Settings tab (S-062 manual capture).
        if ProcessInfo.processInfo.environment["APP_SETTINGS_TAB"] == "appearance" {
            model.settingsTab = .appearance
        }
        // Snapshot-only Python detail (S-061): the seeded uv tool.
        if ProcessInfo.processInfo.environment["APP_PYTHON_DETAIL"] == "1" {
            model.selection = inserted.first { $0.name == "ruff" }?.uuid
        }
        // Snapshot-only Rust detail (S-060): the seeded crate row.
        if ProcessInfo.processInfo.environment["APP_RUST_DETAIL"] == "1" {
            model.selection = inserted.first { $0.name == "ripgrep" }?.uuid
        }
        // Snapshot-only Ask AI thread (S-066/S-040): eslint with a
        // clamped update verdict, panel open (APP_ASKAI=1).
        if ProcessInfo.processInfo.environment["APP_ASKAI"] == "1",
           let askApp = inserted.first(where: { $0.name == "eslint" }) {
            model.aiEnabled = true
            model.selection = askApp.uuid
            let key = AskAIController.threadKey(for: askApp)
            model.askAI.append(AskAIController.Entry(isUser: true, text: "Should I update?", questionType: "update"), threadKey: key)
            model.askAI.append(AskAIController.Entry(
                isUser: false,
                text: "Based on what PackageHunter knows, updating is worthwhile.",
                verdict: AIVerdict(
                    verdict: .updateRecommended,
                    whatItDoes: "ESLint lints JavaScript and TypeScript, catching problems before they ship.",
                    usedBy: [],
                    ifRemoved: "",
                    suggestedAction: .update,
                    confidence: 0.92,
                    sources: ["https://github.com/eslint/eslint/releases"],
                    followUps: ["What changed in the latest version?", "Is it safe to remove?"]),
                questionType: "update"), threadKey: key)
            model.aiInspectorPresented = true
        }
        // Snapshot-only no-dependencies detail (S-058): backup.py
        // has neither Depends On nor Used By content.
        if ProcessInfo.processInfo.environment["APP_NO_DEPS_DETAIL"] == "1" {
            model.selection = inserted.first { $0.name == "backup.py" }?.uuid
        }
    }
}
