import AppKit
import SwiftData
import PackageHunterKit

/// Fixture registries for the update-check self-tests: one answers,
/// one is unreachable. No network in self-tests.
private struct LatestFetcher: RegistryFetching {
    func registryData(package: String) async throws -> Data {
        Data(#"{"dist-tags":{"latest":"9.9.9"}}"#.utf8)
    }
}

/// Records every command a fake runner was asked to run.
private final class CommandBox: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var commands: [ManagerCommand] = []

    func record(_ command: ManagerCommand) {
        lock.withLock { commands.append(command) }
    }
}

private struct FakeRunner: CommandRunning {
    var box: CommandBox
    var output: CommandOutput

    func run(_ command: ManagerCommand) async throws -> CommandOutput {
        await MainActor.run { box.record(command) }
        return output
    }
}

private struct RoutingFakeRunner: CommandRunning {
    var box: CommandBox
    var routes: [String: String]

    func run(_ command: ManagerCommand) async throws -> CommandOutput {
        await MainActor.run { box.record(command) }
        if let out = routes[command.arguments.joined(separator: " ")] {
            return CommandOutput(exitCode: 0, stdout: out, stderr: "")
        }
        return CommandOutput(exitCode: 1, stdout: "", stderr: "unexpected command")
    }
}

/// A crates.io-shaped registry answer (S-060).
private struct CratesFixtureFetcher: RegistryFetching {
    func registryData(package: String) async throws -> Data {
        Data(#"{"crate":{"name":"ripgrep","max_stable_version":"15.1.0"}}"#.utf8)
    }
}

/// A PyPI-shaped registry answer (S-061).
private struct PyPIFixtureFetcher: RegistryFetching {
    func registryData(package: String) async throws -> Data {
        Data(#"{"info":{"name":"ruff","version":"0.15.0"}}"#.utf8)
    }
}

private struct FailingFetcher: RegistryFetching {
    func registryData(package: String) async throws -> Data {
        throw VersionCheckError.offline
    }
}

/// Self-test for agents: runs the app's real functions on a test store,
/// prints PASS or FAIL per check, and quits with exit code 0 or 1.
///   APP_STORE=/tmp/PackageHunter-self.store ~/Applications/PackageHunter.app/Contents/MacOS/PackageHunter --selftest
/// (tools/selftest.sh does this.) Add a check for every story with logic.
@MainActor
enum SelfTest {
    static var requested: Bool { CommandLine.arguments.contains("--selftest") }
    /// Read by AppDelegate.applicationWillTerminate.
    static var exitCode: Int32 = 0
    private static var failures = 0
    private static var count = 0

    static func runIfRequested(model: AppModel) {
        guard requested else { return }
        // Print each line at once, so a crash keeps the lines before it.
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            let context = model.container.mainContext
            func apps() -> [DiscoveredApp] { (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? [] }

            let alpha = ScannedApp(name: "alpha", kind: .shell, path: "/tmp/ph-self/alpha",
                                   sourceFolder: "/tmp/ph-self", entryType: .binary, sizeBytes: 10)
            let beta = ScannedApp(name: "beta", kind: .npm, path: "/tmp/ph-self/bin/beta",
                                  sourceFolder: "/tmp/ph-self/bin", entryType: .symlink,
                                  symlinkTarget: "/tmp/ph-self/lib/node_modules/beta/bin/beta",
                                  version: "1.0.0", sizeBytes: 20,
                                  dependencies: [DependencyNode(name: "dep", version: "2.0.0", installed: true)])

            check("with no selection, selection actions stay off", model.hasSelection == false)
            model.replaceAll(with: [alpha, beta])
            check("with a selection, selection actions turn on", model.hasSelection)
            check("scan results are stored", apps().count == 2)
            check("a row is selected after a scan", model.selection != nil)
            check("search matches substrings case-insensitively",
                  model.visibleApps(from: apps(), page: .all, searchText: "ALPH").map(\.name) == ["alpha"]
                    && model.visibleApps(from: apps(), page: .all, searchText: "  ").count == 2)
            check("kind pages list only their kind",
                  model.visibleApps(from: apps(), page: .npm, searchText: "").map(\.name) == ["beta"]
                    && model.visibleApps(from: apps(), page: .shell, searchText: "").map(\.name) == ["alpha"]
                    && model.visibleApps(from: apps(), page: .swift, searchText: "").isEmpty)
            model.sourceFolderFilter = "/tmp/ph-self/bin"
            check("source folder filter lists exactly that folder",
                  model.visibleApps(from: apps(), page: .all, searchText: "").map(\.name) == ["beta"])
            model.sourceFolderFilter = nil
            model.insertScanned(ScannedApp(name: "Safari", kind: .app, path: "/Applications/Safari.app",
                                            sourceFolder: "/Applications", entryType: .appBundle,
                                            version: "18.2", sizeBytes: 320_000_000))
            check("the Apps page lists only bundles and All Apps excludes them",
                  model.visibleApps(from: apps(), page: .apps, searchText: "").map(\.name) == ["Safari"]
                    && !model.visibleApps(from: apps(), page: .all, searchText: "").contains { $0.name == "Safari" })
            if let safari = apps().first(where: { $0.name == "Safari" }) {
                context.delete(safari)
                try? context.save()
            }
            let previousSort = model.sortOrder
            model.sortOrder = .size
            check("sort by size lists the biggest first",
                  model.visibleApps(from: apps(), page: .all, searchText: "").map(\.name) == ["beta", "alpha"])
            model.sortOrder = .kind
            check("sort by kind groups npm before Shell",
                  model.visibleApps(from: apps(), page: .all, searchText: "").map(\.name) == ["beta", "alpha"])
            let restored = AppModel(container: model.container)
            check("the sort choice survives a relaunch", restored.sortOrder == .kind)
            model.sortOrder = previousSort
            model.addCustomFolder("/tmp/ph-custom/")
            model.addCustomFolder("/tmp/ph-custom")
            check("adding a custom folder twice keeps one entry",
                  model.customFolders.filter { $0 == "/tmp/ph-custom" }.count == 1)
            UserDefaults.standard.set(try! JSONEncoder().encode(["/tmp/ph-custom"]), forKey: "scan.customFolders")
            let restoredFolders = AppModel(container: model.container)
            check("custom folders survive a relaunch", restoredFolders.customFolders == ["/tmp/ph-custom"])
            UserDefaults.standard.removeObject(forKey: "scan.customFolders")
            model.removeCustomFolder("/tmp/ph-custom")
            check("removing a custom folder stops it lingering", !model.customFolders.contains("/tmp/ph-custom"))
            check("versions and sizes survive the store",
                  apps().first { $0.name == "beta" }?.version == "1.0.0"
                    && apps().first { $0.name == "beta" }?.sizeBytes == 20
                    && apps().first { $0.name == "beta" }?.dependencyTree.first?.name == "dep")
            let betaInstance = apps().first { $0.name == "beta" }
            _ = betaInstance?.dependencyTree
            check("the dependency tree decodes once and is cached",
                  betaInstance?.cachedDependencyTree?.first?.name == "dep")

            if let app = apps().first(where: { $0.name == "alpha" }) {
                app.isStarred = true
                try? context.save()
            }
            model.replaceAll(with: [alpha, beta])
            check("a rescan keeps the star on apps that remain",
                  apps().first { $0.name == "alpha" }?.isStarred == true)
            check("the Favorites page lists exactly the starred apps",
                  model.visibleApps(from: apps(), page: .favorites, searchText: "").map(\.name) == ["alpha"])
            if let betaApp = apps().first(where: { $0.name == "beta" }) {
                model.toggleFavorite(betaApp)
            }
            check("starring from the model lands on the Favorites page",
                  model.visibleApps(from: apps(), page: .favorites, searchText: "").map(\.name).sorted() == ["alpha", "beta"])

            await model.performCheck(checker: VersionChecker(fetcher: LatestFetcher()))
            let checkedBeta = apps().first { $0.name == "beta" }
            check("a check fills the latest version for npm apps only",
                  checkedBeta?.latestVersion == "9.9.9"
                    && (apps().first { $0.name == "alpha" }?.latestVersion ?? "x").isEmpty)
            check("a newer latest marks the app update-available", checkedBeta?.updateAvailable == true)
            if let betaUUID = checkedBeta?.uuid {
                await model.performCheck(checker: VersionChecker(fetcher: FailingFetcher()), onlyUUID: betaUUID, force: true)
            }
            check("a failed check keeps the old latest and reports inline",
                  apps().first { $0.name == "beta" }?.latestVersion == "9.9.9"
                    && model.scanErrorLines.contains("Couldn't check for updates"))

            let commandBox = CommandBox()
            if let betaApp = apps().first(where: { $0.name == "beta" }) {
                let okRunner = FakeRunner(box: commandBox, output: CommandOutput(exitCode: 0, stdout: "added 1 package", stderr: ""))
                let updated = await model.performUpdate(betaApp, runner: okRunner, managerPath: "/fixture/bin/npm")
                check("update runs the manager update for exactly that package",
                      updated && commandBox.commands.first?.executable == "/fixture/bin/npm"
                        && commandBox.commands.first?.arguments == ["install", "-g", "beta@latest"])
                check("a successful update records its log and a success toast",
                      model.operationLog?.output.contains("added 1 package") == true
                        && model.operationToast?.isSuccess == true
                        && model.operationLog?.command.contains("beta@latest") == true)
                let failRunner = FakeRunner(box: commandBox, output: CommandOutput(exitCode: 1, stdout: "", stderr: "npm error code EACCES\npermission denied"))
                let failedUpdate = await model.performUpdate(betaApp, runner: failRunner, managerPath: "/fixture/bin/npm")
                check("a failing update keeps the old version and shows the output",
                      !failedUpdate && betaApp.version == "1.0.0"
                        && (model.updateFailure?.message.contains("EACCES") ?? false)
                        && (model.operationLog?.output.contains("npm error") ?? false)
                        && model.operationToast?.isSuccess == false)
                model.requestUpdateConfirmation(betaApp)
                check("update asks for confirmation first", model.updateConfirmationUUID == betaApp.uuid)
                model.updateConfirmationUUID = nil
                if let alphaApp = apps().first(where: { $0.name == "alpha" }) {
                    model.requestUpdateConfirmation(alphaApp)
                }
                check("non-npm apps get no update confirmation", model.updateConfirmationUUID == nil)

                let pendingBefore = model.pendingUpdates(among: apps())
                check("pending updates are the checked-and-newer npm apps",
                      pendingBefore.map(\.name) == ["beta"])
                model.insertScanned(ScannedApp(name: "npm", kind: .npm, path: "/fixture/bin/npm",
                                                sourceFolder: "/fixture/bin", entryType: .symlink,
                                                symlinkTarget: "/fixture/lib/node_modules/npm/bin/npm-cli.js",
                                                version: "10.0.0", isCore: true))
                let coreNpm = apps().first { $0.name == "npm" }
                coreNpm?.latestVersion = "11.0.0"
                try? context.save()
                check("a core npm app with a newer version is pending too",
                      model.pendingUpdates(among: apps()).map(\.name) == ["beta", "npm"])
                if let coreNpm { context.delete(coreNpm); try? context.save() }
                model.insertScanned(ScannedApp(name: "pincheck", kind: .brew, path: "/opt/homebrew/Cellar/pincheck/2.0",
                                                sourceFolder: "/opt/homebrew/bin", entryType: .packageFolder,
                                                version: "2.0", formula: "pincheck", latestVersion: "2.1",
                                                isPinned: true))
                check("pending updates exclude pinned brew packages",
                      model.pendingUpdates(among: apps()).map(\.name).contains("pincheck") == false)
                if let pincheck = apps().first(where: { $0.formula == "pincheck" }) {
                    context.delete(pincheck)
                    try? context.save()
                }

                let allBox = CommandBox()
                await model.performUpdateAll(pending: pendingBefore,
                                             runner: FakeRunner(box: allBox, output: CommandOutput(exitCode: 0, stdout: "added 1 package", stderr: "")),
                                             managerPathFor: { _ in "/fixture/bin/npm" })
                check("update all runs one manager update per pending package",
                      allBox.commands.map(\.arguments) == [["install", "-g", "beta@latest"]])
                model.openQuickSearchResult(betaApp)
                check("opening a result selects it on its Kind page",
                      model.selection == betaApp.uuid && model.sidebar == .npm)
                if let alphaApp = apps().first(where: { $0.name == "alpha" }) {
                    model.openQuickSearchResult(alphaApp)
                    check("opening a shell result lands on the Shell page",
                          model.selection == alphaApp.uuid && model.sidebar == .shell)
                }
            }

            model.replaceAll(with: [alpha, beta])
            check("a checked latest version survives a rescan",
                  apps().first { $0.name == "beta" }?.latestVersion == "9.9.9")

            model.insertScanned(ScannedApp(name: "gamma", kind: .npm, path: "/tmp/ph-self/bin/gamma",
                                            sourceFolder: "/tmp/ph-self/bin", entryType: .symlink,
                                            symlinkTarget: "/tmp/ph-self/lib/node_modules/gamma/cli.js",
                                            dependencies: [DependencyNode(name: "beta", version: "1.0.0", installed: true)]))
            if let betaNow = apps().first(where: { $0.name == "beta" }) {
                check("used by lists the apps that depend on a package",
                      model.usedBy(betaNow, among: apps()).map(\.name) == ["gamma"])
            }
            if let gamma = apps().first(where: { $0.name == "gamma" }) {
                check("nothing depends on a package nobody needs",
                      model.usedBy(gamma, among: apps()).isEmpty)
                context.delete(gamma)
                try? context.save()
            }

            if let betaNow = apps().first(where: { $0.name == "beta" }) {
                check("the removal plan lists exactly its folder and bin link",
                      model.removalPlan(for: betaNow) == ["/tmp/ph-self/bin/beta", "/tmp/ph-self/lib/node_modules/beta"])
                let removeBox = CommandBox()
                let removeRunner = FakeRunner(box: removeBox, output: CommandOutput(exitCode: 0, stdout: "removed 1 package", stderr: ""))
                let removed = await model.performRemove(betaNow, runner: removeRunner, managerPath: "/fixture/bin/npm",
                                                        onSuccess: { context.delete(betaNow); try? context.save() })
                check("removal runs the manager uninstall for exactly that package",
                      removed && removeBox.commands.first?.arguments == ["uninstall", "-g", "beta"])
                check("a confirmed removal drops the row after rescan",
                      apps().first { $0.name == "beta" } == nil)
            }

            model.replaceAll(with: [beta])
            check("a rescan drops apps that are gone", apps().map(\.name) == ["beta"])

            // Removing one package rescan only the source folder it
            // came from: the removed row drops, its sibling survives
            // with its star, and rows/files in other sources stay as is.
            let rawTemp = FileManager.default.temporaryDirectory.path
            let canonicalTemp = rawTemp.hasPrefix("/var/") ? "/private" + rawTemp : rawTemp
            let rescanRoot = URL(filePath: canonicalTemp, directoryHint: .isDirectory)
                .appending(path: "ph-rescan-\(UUID().uuidString)", directoryHint: .isDirectory)
            let rescanBin = rescanRoot.appending(path: "bin", directoryHint: .isDirectory)
            let rescanOther = rescanRoot.appending(path: "other", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: rescanBin, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: rescanOther, withIntermediateDirectories: true)
            func writeExecutable(_ url: URL) {
                try? Data("#!/bin/sh\n".utf8).write(to: url)
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            let keepBin = rescanBin.appending(path: "keep")
            let goneBin = rescanBin.appending(path: "gone")
            writeExecutable(keepBin)
            writeExecutable(goneBin)
            writeExecutable(rescanOther.appending(path: "newcomer"))
            for (name, url) in [("keep", keepBin), ("gone", goneBin)] {
                model.insertScanned(ScannedApp(
                    name: name, kind: .shell, path: url.path,
                    sourceFolder: rescanBin.path, entryType: .binary))
            }
            model.insertScanned(ScannedApp(
                name: "unrelated", kind: .shell,
                path: rescanOther.appending(path: "unrelated").path,
                sourceFolder: rescanOther.path, entryType: .binary))
            let keepRow = apps().first { $0.name == "keep" }
            keepRow?.isStarred = true
            try? context.save()
            if let goneRow = apps().first(where: { $0.name == "gone" }) {
                try? FileManager.default.removeItem(at: goneBin)
                model.rescanSources(of: [goneRow], home: rescanRoot,
                                    folders: [ScanFolder(url: rescanBin)])
                var waited = 0
                while model.isScanning && waited < 200 {
                    try? await Task.sleep(for: .milliseconds(10))
                    waited += 1
                }
                let names = Set(apps().map(\.name))
                let keepStarred = apps().first { $0.name == "keep" }?.isStarred == true
                check("removing a package rescans only its source folder",
                      !names.contains("gone") && names.contains("keep")
                        && keepStarred
                        && names.contains("unrelated") && !names.contains("newcomer"),
                      "names=\(names.sorted()) keepStarred=\(keepStarred) keepPath=\(apps().first { $0.name == "keep" }?.path ?? "nil") bin=\(rescanBin.path)")
            } else {
                check("targeted rescan fixture row inserted", false)
            }
            for name in ["keep", "unrelated"] {
                if let row = apps().first(where: { $0.name == name }) {
                    context.delete(row)
                }
            }
            try? context.save()
            try? FileManager.default.removeItem(at: rescanRoot)

            // A pre-classifier row (isCore false) for a foundation tool:
            // refresh must mark it Core and block removal, while a
            // regular app stays removable.
            model.insertScanned(ScannedApp(name: "brew", kind: .shell, path: "/opt/homebrew/bin/brew",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .symlink,
                                            symlinkTarget: "/opt/homebrew/Homebrew/bin/brew"))
            model.refreshCoreMarking()
            let markedBrew = apps().first { $0.name == "brew" }
            check("refresh marks foundation tools Core",
                  markedBrew?.isCore == true && !(markedBrew.map { model.canRemove($0) } ?? true))
            check("regular apps stay removable",
                  apps().first { $0.name == "beta" }.map { model.canRemove($0) } == true)
            check("core apps have no removal plan",
                  markedBrew.map { model.removalPlan(for: $0).isEmpty } == true)
            check("unmanaged core callout blocks remove and update (S-054)",
                  markedBrew.flatMap { model.coreMessage(for: $0) }
                    == "Core app — PackageHunter won't remove or update it. Update it with its own installer.")
            if let markedBrew { context.delete(markedBrew); try? context.save() }

            // A summary stored before plain-text cleaning loses its
            // Markdown markers on launch (S-055).
            model.insertScanned(ScannedApp(name: "mdpkg", kind: .npm, path: "/tmp/ph-self/bin/mdpkg",
                                            sourceFolder: "/tmp/ph-self/bin", entryType: .symlink,
                                            symlinkTarget: "/tmp/ph-self/lib/node_modules/mdpkg/bin/mdpkg",
                                            version: "1.0.0",
                                            summary: "**Shiny** plain `summary` here."))
            model.refreshCoreMarking()
            check("stored summaries are stripped of Markdown on launch",
                  apps().first { $0.name == "mdpkg" }?.summary == "Shiny plain summary here.")
            if let mdRow = apps().first(where: { $0.name == "mdpkg" }) {
                context.delete(mdRow); try? context.save()
            }

            // Pre-S-043 rows: one per binary, same formula. Refresh
            // collapses them into one formula row (S-043).
            for tool in ["adaparse", "adig"] {
                model.insertScanned(ScannedApp(name: tool, kind: .shell, path: "/opt/homebrew/bin/\(tool)",
                                                sourceFolder: "/opt/homebrew/bin", entryType: .symlink,
                                                symlinkTarget: "/opt/homebrew/Cellar/ada-url/4.1.1_1/bin/\(tool)"))
            }
            model.refreshCoreMarking()
            let collapsedAda = apps().filter { $0.formula == "ada-url" }
            check("stored per-binary brew rows collapse into one formula row",
                  collapsedAda.count == 1 && collapsedAda.first?.name == "ada-url"
                    && collapsedAda.first?.path == "/opt/homebrew/Cellar/ada-url/4.1.1_1"
                    && collapsedAda.first?.executablePaths == ["/opt/homebrew/bin/adaparse", "/opt/homebrew/bin/adig"])
            if let adaApp = collapsedAda.first {
                check("collapsed formula removal plan lists Cellar dir and every bin link",
                      model.removalPlan(for: adaApp, among: apps())
                        == ["/opt/homebrew/Cellar/ada-url/4.1.1_1", "/opt/homebrew/bin/adaparse", "/opt/homebrew/bin/adig"])
                context.delete(adaApp)
                try? context.save()
            }

            // A pre-S-030 stored row: Shell kind, Cellar target, no
            // version. Refresh must reclassify it Homebrew in place.
            model.insertScanned(ScannedApp(name: "hello", kind: .shell, path: "/opt/homebrew/bin/hello",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .symlink,
                                            symlinkTarget: "/opt/homebrew/Cellar/hello/2.12.3/bin/hello"))
            model.refreshCoreMarking()
            let reclassified = apps().first { $0.name == "hello" }
            check("stored shell rows reclassify as Homebrew on launch",
                  reclassified?.appKind == .brew && reclassified?.formula == "hello"
                    && reclassified?.version == "2.12.3" && reclassified?.isCore == false
                    && reclassified?.path == "/opt/homebrew/Cellar/hello/2.12.3"
                    && reclassified?.executablePaths == ["/opt/homebrew/bin/hello"])
            if let helloApp = reclassified {
                check("brew removal plan lists the Cellar dir and bin link",
                      model.removalPlan(for: helloApp, among: apps())
                        == ["/opt/homebrew/Cellar/hello/2.12.3", "/opt/homebrew/bin/hello"])
                let brewBox = CommandBox()
                let okBrew = FakeRunner(box: brewBox, output: CommandOutput(exitCode: 0, stdout: "ok", stderr: ""))
                let updatedBrew = await model.performUpdate(helloApp, runner: okBrew, managerPath: "/fixture/bin/brew")
                check("brew update runs brew upgrade for the formula",
                      updatedBrew && brewBox.commands.first?.arguments == ["upgrade", "hello"]
                        && brewBox.commands.first?.executable == "/fixture/bin/brew")
                let uses = await model.fetchBrewUses(helloApp, runner: FakeRunner(
                    box: brewBox, output: CommandOutput(exitCode: 0, stdout: "wget\ngit\n", stderr: "")))
                check("brew uses names the dependents",
                      uses == ["git", "wget"] && brewBox.commands.last?.arguments == ["uses", "--installed", "hello"])
                await model.fetchBrewSummary(helloApp, runner: FakeRunner(
                    box: brewBox, output: CommandOutput(exitCode: 0, stdout: #"{"formulae":[{"desc":"GNU hello binary","homepage":"https://www.gnu.org/software/hello/","installed":[{"runtime_dependencies":[{"full_name":"pkg-config","version":"0.29.2"}]}]}]}"#, stderr: "")))
                check("selecting a brew app fetches and stores its summary",
                      helloApp.summary == "GNU hello binary" && helloApp.homepage == "https://www.gnu.org/software/hello/"
                        && helloApp.dependencyTree.map(\.name) == ["pkg-config"] && helloApp.brewDepsFetched
                        && brewBox.commands.last?.arguments == ["info", "--json=v2", "hello"])
                let pinOK = await model.performPin(helloApp, runner: okBrew, managerPath: "/fixture/bin/brew")
                check("pinning runs brew pin and flips the pinned flag",
                      pinOK && helloApp.isPinned && brewBox.commands.last?.arguments == ["pin", "hello"])
                model.requestUpdateConfirmation(helloApp)
                check("a pinned package cannot arm an update", model.updateConfirmationUUID == nil)
                let unpinOK = await model.performPin(helloApp, runner: okBrew, managerPath: "/fixture/bin/brew")
                check("unpinning runs brew unpin and clears the flag",
                      unpinOK && !helloApp.isPinned && brewBox.commands.last?.arguments == ["unpin", "hello"])
                let removedBrew = await model.performRemove(helloApp, runner: okBrew, managerPath: "/fixture/bin/brew",
                                                             onSuccess: { context.delete(helloApp); try? context.save() })
                check("brew removal runs brew uninstall and drops the row",
                      removedBrew && brewBox.commands.last?.arguments == ["uninstall", "hello"]
                        && apps().first { $0.name == "hello" } == nil)
            }

            // A cask row merged onto its bundle (S-043): removal plans
            // the bundle plus its binary links, command takes --cask.
            model.insertScanned(ScannedApp(name: "alt-tab", kind: .brew, path: "/Applications/AltTab.app",
                                            sourceFolder: "/Applications", entryType: .appBundle,
                                            version: "11.11.0", formula: "alt-tab",
                                            executablePaths: ["/opt/homebrew/bin/alttab"],
                                            isCask: true, brewDepsFetched: true))
            if let caskApp = apps().first(where: { $0.formula == "alt-tab" }) {
                check("cask removal plan lists the bundle and its binary links",
                      model.removalPlan(for: caskApp, among: apps())
                        == ["/Applications/AltTab.app", "/opt/homebrew/bin/alttab"])
                check("cask removal runs brew uninstall --cask",
                      model.removeCommand(for: caskApp, managerPath: "/fixture/bin/brew").arguments
                        == ["uninstall", "--cask", "alt-tab"])
                context.delete(caskApp)
                try? context.save()
            }

            // Multi-selection and batch operations (S-047).
            for (name, kind, formula, pinned, core) in [
                ("batch-a", AppKind.npm, "", false, false),
                ("batch-b", AppKind.npm, "", false, false),
                ("batchpin", AppKind.brew, "batchpin", true, false),
                ("batchcore", AppKind.npm, "", false, true),
            ] {
                model.insertScanned(ScannedApp(
                    name: name, kind: kind,
                    path: kind == .brew ? "/opt/homebrew/Cellar/batchpin/1.0" : "/tmp/ph-self/\(name)",
                    sourceFolder: kind == .brew ? "/opt/homebrew/bin" : "/tmp/ph-self",
                    entryType: kind == .brew ? .packageFolder : .binary,
                    version: "1.0.0", isCore: core, formula: formula,
                    latestVersion: "2.0.0", isPinned: pinned))
            }
            let batchApps = ["batch-a", "batch-b", "batchpin", "batchcore"]
                .compactMap { batchName in apps().first { $0.name == batchName } }
            model.setSelectedUUIDs(Set(batchApps.map(\.uuid)), orderedBy: batchApps.map(\.uuid))
            check("multi-selection keeps a primary and the whole set",
                  model.selection == batchApps.first?.uuid && model.selectedUUIDs.count == 4)
            model.pruneSelection(visibleUUIDs: [batchApps[1].uuid])
            check("pruning a page keeps only visible selections",
                  model.selectedUUIDs == [batchApps[1].uuid] && model.selection == batchApps[1].uuid)
            model.setSelectedUUIDs(Set(batchApps.map(\.uuid)), orderedBy: batchApps.map(\.uuid))
            check("batch eligibility excludes pinned updates and core removals",
                  model.updatableSelectedApps(among: apps()).map(\.name) == ["batch-a", "batch-b", "batchcore"]
                    && model.removableSelectedApps(among: apps()).map(\.name)
                        == ["batch-a", "batch-b", "batchpin"])
            check("managed core callout names its manager (S-054)",
                  batchApps.first { $0.name == "batchcore" }.flatMap { model.coreMessage(for: $0) }
                    == "Core app — removal is disabled. Updates run through npm.")
            if let pinnedRow = batchApps.first(where: { $0.name == "batchpin" }) {
                check("a pinned outdated brew row shows no dead header update (S-054)",
                      UpdateState.resolve(app: pinnedRow, model: model) == .unknown
                        && !PackageAction.update.isAvailable(for: pinnedRow, model: model))
            }
            let batchRemoveBox = CommandBox()
            let batchPending = ["batch-a", "batch-b"].compactMap { batchName in
                apps().first { $0.name == batchName }
            }
            let removedCount = await model.performRemoveBatch(
                pending: batchPending,
                runner: FakeRunner(box: batchRemoveBox,
                                   output: CommandOutput(exitCode: 0, stdout: "removed", stderr: "")),
                managerPathFor: { _ in "/fixture/bin/npm" })
            check("batch removal runs one uninstall per package and clears them from the selection",
                  removedCount == 2
                    && batchRemoveBox.commands.map(\.arguments)
                        == [["uninstall", "-g", "batch-a"], ["uninstall", "-g", "batch-b"]]
                    && !model.selectedUUIDs.contains(batchApps[0].uuid)
                    && !model.selectedUUIDs.contains(batchApps[1].uuid)
                    && model.operationToast?.isSuccess == true)
            for batchApp in batchApps {
                context.delete(batchApp)
            }
            try? context.save()
            model.clearSelection()

            // Bun globals route update/remove through bun (S-052).
            model.insertScanned(ScannedApp(name: "bunpkg", kind: .bun, path: "/Users/test/.bun/bin/bunpkg",
                                            sourceFolder: "/Users/test/.bun/bin", entryType: .symlink,
                                            symlinkTarget: "/Users/test/.bun/install/global/node_modules/bunpkg/bin/bunpkg",
                                            version: "1.0.0"))
            if let bunApp = apps().first(where: { $0.name == "bunpkg" }) {
                bunApp.latestVersion = "2.0.0"
                try? context.save()
                let bunBox = CommandBox()
                let bunRunner = FakeRunner(box: bunBox, output: CommandOutput(exitCode: 0, stdout: "installed", stderr: ""))
                let bunUpdated = await model.performUpdate(bunApp, runner: bunRunner, managerPath: "/fixture/bin/bun")
                check("bun update runs bun add -g pkg@latest",
                      bunUpdated && bunBox.commands.first?.arguments == ["add", "-g", "bunpkg@latest"])
                let bunRemoved = await model.performRemove(bunApp, runner: bunRunner, managerPath: "/fixture/bin/bun",
                                                           onSuccess: { context.delete(bunApp); try? context.save() })
                check("bun removal runs bun remove -g and drops the row",
                      bunRemoved && bunBox.commands.last?.arguments == ["remove", "-g", "bunpkg"]
                        && apps().first { $0.name == "bunpkg" } == nil)
            }

            // Rust crates route check/update/remove through Cargo (S-060).
            model.insertScanned(ScannedApp(
                name: "ripgrep", kind: .rust, path: "/Users/test/.cargo/bin/rg",
                sourceFolder: "/Users/test/.cargo/bin", entryType: .binary,
                version: "14.1.1", formula: "ripgrep",
                executablePaths: ["/Users/test/.cargo/bin/rg", "/Users/test/.cargo/bin/rg2"]))
            model.insertScanned(ScannedApp(
                name: "cargo", kind: .rust, path: "/Users/test/.cargo/bin/cargo",
                sourceFolder: "/Users/test/.cargo/bin", entryType: .binary, isCore: true))
            if let rustApp = apps().first(where: { $0.name == "ripgrep" }) {
                await model.performCheck(
                    checker: VersionChecker(fetcher: LatestFetcher()),
                    cratesChecker: VersionChecker(fetcher: CratesFixtureFetcher()),
                    onlyUUID: rustApp.uuid, force: true)
                check("rust update checks route to crates.io",
                      rustApp.latestVersion == "15.1.0" && rustApp.lastCheckedAt != nil)
                let rustBox = CommandBox()
                let rustRunner = FakeRunner(box: rustBox, output: CommandOutput(exitCode: 0, stdout: "installed", stderr: ""))
                let rustUpdated = await model.performUpdate(rustApp, runner: rustRunner, managerPath: "/fixture/bin/cargo")
                check("rust update runs cargo install --force <crate>",
                      rustUpdated && rustBox.commands.first?.arguments == ["install", "--force", "ripgrep"])
                check("rust removal plan lists every bin file",
                      model.removalPlan(for: rustApp, among: apps())
                        == ["/Users/test/.cargo/bin/rg", "/Users/test/.cargo/bin/rg2"])
                let rustRemoved = await model.performRemove(rustApp, runner: rustRunner, managerPath: "/fixture/bin/cargo",
                                                            onSuccess: { context.delete(rustApp); try? context.save() })
                check("rust removal runs cargo uninstall and drops the row",
                      rustRemoved && rustBox.commands.last?.arguments == ["uninstall", "ripgrep"]
                        && apps().first { $0.name == "ripgrep" } == nil)
            }
            if let cargoProxy = apps().first(where: { $0.name == "cargo" && $0.appKind == .rust }) {
                check("rustup proxies are Core and never removable (S-060)",
                      cargoProxy.isCore && !model.canRemove(cargoProxy)
                        && model.coreMessage(for: cargoProxy)
                            == "Core app — removal is disabled. Updates run through rustup.")
                context.delete(cargoProxy)
                try? context.save()
            }

            // uv tools route check/update/remove through uv (S-061);
            // interpreters are discover-only.
            model.insertScanned(ScannedApp(
                name: "ruff", kind: .python,
                path: "/Users/test/.local/share/uv/tools/ruff",
                sourceFolder: "/Users/test/.local/bin", entryType: .packageFolder,
                version: "0.14.0", formula: "ruff",
                executablePaths: ["/Users/test/.local/bin/ruff"]))
            model.insertScanned(ScannedApp(
                name: "Python 3.15.0", kind: .python,
                path: "/Users/test/.local/share/uv/python/cpython-3.15.0-macos-aarch64-none",
                sourceFolder: "/Users/test/.local/share/uv/python", entryType: .packageFolder,
                version: "3.15.0"))
            if let toolApp = apps().first(where: { $0.name == "ruff" }) {
                await model.performCheck(
                    checker: VersionChecker(fetcher: LatestFetcher()),
                    cratesChecker: VersionChecker(fetcher: CratesFixtureFetcher()),
                    pypiChecker: VersionChecker(fetcher: PyPIFixtureFetcher()),
                    onlyUUID: toolApp.uuid, force: true)
                check("uv tool checks route to PyPI",
                      toolApp.latestVersion == "0.15.0" && toolApp.lastCheckedAt != nil)
                let uvBox = CommandBox()
                let uvRunner = FakeRunner(box: uvBox, output: CommandOutput(exitCode: 0, stdout: "upgraded", stderr: ""))
                let uvUpdated = await model.performUpdate(toolApp, runner: uvRunner, managerPath: "/fixture/bin/uv")
                check("uv tool update runs uv tool upgrade",
                      uvUpdated && uvBox.commands.first?.arguments == ["tool", "upgrade", "ruff"])
                check("uv tool removal plan lists venv dir and bin",
                      model.removalPlan(for: toolApp, among: apps())
                        == ["/Users/test/.local/bin/ruff", "/Users/test/.local/share/uv/tools/ruff"])
                let uvRemoved = await model.performRemove(toolApp, runner: uvRunner, managerPath: "/fixture/bin/uv",
                                                          onSuccess: { context.delete(toolApp); try? context.save() })
                check("uv tool removal runs uv tool uninstall and drops the row",
                      uvRemoved && uvBox.commands.last?.arguments == ["tool", "uninstall", "ruff"]
                        && apps().first { $0.name == "ruff" } == nil)
            }
            if let interpreter = apps().first(where: { $0.name == "Python 3.15.0" }) {
                check("interpreter rows offer no update, check, or remove (S-061)",
                      !model.canUpdate(interpreter)
                        && !PackageAction.check.isAvailable(for: interpreter, model: model)
                        && !PackageAction.remove.isAvailable(for: interpreter, model: model)
                        && model.removalPlan(for: interpreter, among: apps()).isEmpty)
                context.delete(interpreter)
                try? context.save()
            }

            // Grouped npm rows: launch collapse + removal plan (S-053).
            let multiDir = FileManager.default.temporaryDirectory
                .appending(path: "ph-self/lib/node_modules/multiapp", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: multiDir, withIntermediateDirectories: true)
            for binName in ["ma", "mb"] {
                model.insertScanned(ScannedApp(name: "multiapp", kind: .npm, path: "/tmp/ph-self/bin/\(binName)",
                                                sourceFolder: "/tmp/ph-self/bin", entryType: .symlink,
                                                symlinkTarget: multiDir.appending(path: "bin/\(binName)").path,
                                                version: "1.0.0"))
            }
            if let maRow = apps().first(where: { $0.path == "/tmp/ph-self/bin/ma" }) {
                maRow.latestVersion = "2.0.0"
                try? context.save()
            }
            model.refreshCoreMarking()
            let groupedMulti = apps().filter { $0.name == "multiapp" }
            check("stored per-bin npm rows collapse into one grouped row on launch",
                  groupedMulti.count == 1
                    && groupedMulti.first?.path == multiDir.path
                    && groupedMulti.first?.executablePaths == ["/tmp/ph-self/bin/ma", "/tmp/ph-self/bin/mb"]
                    && groupedMulti.first?.latestVersion == "2.0.0")
            if let groupedRow = groupedMulti.first {
                check("grouped removal plan lists the folder and every bin link",
                      model.removalPlan(for: groupedRow, among: apps())
                        == ["/tmp/ph-self/bin/ma", "/tmp/ph-self/bin/mb", multiDir.path])
                context.delete(groupedRow)
                try? context.save()
            }
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "ph-self/lib/node_modules/multiapp"))

            // Page counts and brew status (S-044).
            model.insertScanned(ScannedApp(name: "gh", kind: .brew, path: "/opt/homebrew/Cellar/gh/2.0",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .packageFolder,
                                            version: "2.0", formula: "gh",
                                            brewDepsFetched: true, latestVersion: "2.1",
                                            installedOnRequest: false))
            if let ghApp = apps().first(where: { $0.formula == "gh" }) {
                check("brew outdated reads installed to latest without semver",
                      ghApp.isOutdated && ghApp.statusText == "2.0 → 2.1")
                check("page counts equal the rows each page shows",
                      model.pageCount(.brew, among: apps()) == 1
                        && model.pageCount(.all, among: apps()) == apps().filter { model.isOnPage($0, page: .all) }.count
                        && model.pageCount(.apps, among: apps()) == 0
                        && model.pageCount(.favorites, among: apps()) == apps().filter(\.isStarred).count)
                check("updates page counts and lists outdated apps; storage counts all",
                      model.pageCount(.updates, among: apps()) == apps().filter(\.isOutdated).count
                        && model.visibleApps(from: apps(), page: .updates, searchText: "")
                            .contains { $0.formula == "gh" }
                        && model.pageCount(.storage, among: apps()) == apps().count
                        && model.visibleApps(from: apps(), page: .storage, searchText: "").first?.sizeBytes
                            == apps().map(\.sizeBytes).max())
                context.delete(ghApp)
                try? context.save()
            }

            // UpdateState and PackageAction definitions (S-049).
            model.insertScanned(ScannedApp(name: "state-a", kind: .npm, path: "/tmp/ph-self/state-a",
                                            sourceFolder: "/tmp/ph-self", entryType: .binary, version: "1.0.0"))
            if let stateApp = apps().first(where: { $0.name == "state-a" }) {
                stateApp.latestVersion = "2.0.0"
                try? context.save()
                check("update state resolves outdated, updating, failed, checking, up to date",
                      UpdateState.resolve(app: stateApp, model: model) == .updateAvailable(latest: "2.0.0"))
                model.updatingUUID = stateApp.uuid
                let updatingState = UpdateState.resolve(app: stateApp, model: model)
                model.updatingUUID = nil
                model.updateFailure = (stateApp.uuid, "Couldn't update state-a.\nnpm error detail")
                let failedState = UpdateState.resolve(app: stateApp, model: model)
                model.updateFailure = nil
                model.isCheckingUpdates = true
                model.checkingUpdateUUID = stateApp.uuid
                let checkingState = UpdateState.resolve(app: stateApp, model: model)
                model.isCheckingUpdates = false
                model.checkingUpdateUUID = nil
                check("update state priority: updating, then failed short message, then checking",
                      updatingState == .updating(progress: nil)
                        && failedState == .failed(message: "Couldn't update state-a.")
                        && checkingState == .checking)
                stateApp.latestVersion = ""
                stateApp.lastCheckedAt = .now
                check("update state resolves checked-current to up to date",
                      UpdateState.resolve(app: stateApp, model: model)
                        == .upToDate(checkedAt: stateApp.lastCheckedAt!))
                stateApp.latestVersion = "2.0.0"
                try? context.save()
                check("package action availability follows canUpdate, core, pin kind, homepage",
                      PackageAction.update.isAvailable(for: stateApp, model: model)
                        && PackageAction.remove.isAvailable(for: stateApp, model: model)
                        && !PackageAction.pin.isAvailable(for: stateApp, model: model)
                        && !PackageAction.openHomepage.isAvailable(for: stateApp, model: model))
                check("row context menu offers exactly the applicable actions",
                      PackageAction.contextActions(for: stateApp, model: model)
                        == [.update, .askAI, .favorite, .reveal, .copyPath, .remove])
                stateApp.isCore = true
                stateApp.homepage = "https://example.com/state-a"
                try? context.save()
                check("core apps lose remove; a homepage enables Open Homepage",
                      !PackageAction.remove.isAvailable(for: stateApp, model: model)
                        && PackageAction.openHomepage.isAvailable(for: stateApp, model: model)
                        && PackageAction.contextActions(for: stateApp, model: model)
                            == [.update, .askAI, .favorite, .reveal, .copyPath, .openHomepage])
                // Ask AI grounding (S-066): context built from app data,
                // home redacted, Core clamped, tools read-only.
                let aiContext = model.packageContext(for: stateApp, among: apps())
                let aiClamped = AIVerdictClamp.apply(
                    AIVerdict(verdict: .safeToRemove, suggestedAction: .remove), context: aiContext)
                let toolReply = AppModel.executeAITool(
                    AIToolCall(id: "t1", name: "get_dependents", arguments: "{}"),
                    context: aiContext, releaseNotes: nil)
                check("ask ai context is grounded, home-redacted, and core-clamped",
                      aiContext.name == "state-a" && aiContext.isCore
                        && !aiContext.jsonText.contains("/Users/")
                        && aiClamped.verdict == .keep && aiClamped.suggestedAction == .none
                        && toolReply.hasPrefix("["))
                check("ask ai panel width persists clamped to 300...720 (S-067)",
                      AppModel.clampedAIPanelWidth(100) == 300
                        && AppModel.clampedAIPanelWidth(900) == 720
                        && AppModel.clampedAIPanelWidth(0) == 340
                        && AppModel.clampedAIPanelWidth(500) == 500)
                check("ask ai action is available and offers only the five read-only tools",
                      PackageAction.askAI.isAvailable(for: stateApp, model: model)
                        && Set(AIToolDefinition.readOnlyTools.map(\.name))
                            == ["get_package_info", "get_dependents", "get_dependencies",
                                "get_release_notes", "list_duplicates"])
                check("an outdated row's bump is classified for its badge (S-056)",
                      VersionBump.between(installed: "1.0.0", latest: "2.0.0") == .major)
                check("engines ranges evaluate against a node version (S-057)",
                      NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0",
                                              nodeVersion: "22.22.3") == true
                        && NodeRuntime.satisfies(requirement: "node ^18.18.0 || ^20.9.0 || >=21.1.0",
                                                   nodeVersion: "19.0.0") == false)
                // Appearance mode persists and maps schemes (S-062);
                // restore the person's own choice afterward.
                let priorMode = ThemeStore.shared.appearanceMode
                ThemeStore.shared.appearanceMode = .dark
                check("appearance mode persists and maps color schemes",
                      UserDefaults.standard.string(forKey: "appearance.mode") == "dark"
                        && ThemeStore.shared.appearanceMode.colorScheme == .dark
                        && AppAppearanceMode.light.colorScheme == .light
                        && AppAppearanceMode.system.colorScheme == nil)
                ThemeStore.shared.appearanceMode = priorMode
                check("a populated store opens from cache; only an empty store scans on launch",
                      !ScanPolicy.shouldScanOnLaunch(existingCount: 120, hasScannedThisLaunch: false)
                        && ScanPolicy.shouldScanOnLaunch(existingCount: 0, hasScannedThisLaunch: false))
                context.delete(stateApp)
                try? context.save()
            }

            // Search scopes, filters, and grouping (S-048).
            model.filterOutdatedOnly = false
            model.filterHideDependencies = false
            model.listGrouping = .none
            model.insertScanned(ScannedApp(name: "scope-a", kind: .npm, path: "/tmp/ph-self/scope-a",
                                            sourceFolder: "/tmp/ph-self", entryType: .binary, version: "1.0.0"))
            model.insertScanned(ScannedApp(name: "scope-b", kind: .npm, path: "/tmp/ph-self/scope-b",
                                            sourceFolder: "/tmp/ph-self", entryType: .binary, version: "1.0.0"))
            model.insertScanned(ScannedApp(name: "scope-c", kind: .shell, path: "/tmp/ph-self/scope-c",
                                            sourceFolder: "/tmp/ph-self", entryType: .symlink,
                                            symlinkTarget: "/tmp/ph-self/missing-scope-target"))
            model.insertScanned(ScannedApp(name: "depbrew", kind: .brew, path: "/opt/homebrew/Cellar/depbrew/1.0",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .packageFolder,
                                            version: "1.0", formula: "depbrew"))
            model.insertScanned(ScannedApp(name: "mainbrew", kind: .brew, path: "/opt/homebrew/Cellar/mainbrew/1.0",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .packageFolder,
                                            version: "1.0", formula: "mainbrew"))
            for (rowName, latest, starred, tap, depsFetched, onRequest) in [
                ("scope-a", "2.0.0", false, "", false, true),
                ("scope-b", "", true, "", false, true),
                ("scope-c", "", false, "", false, true),
                ("depbrew", "", false, "homebrew/core", true, false),
                ("mainbrew", "", false, "homebrew/core", true, true),
            ] {
                if let row = apps().first(where: { $0.name == rowName }) {
                    row.latestVersion = latest
                    row.isStarred = starred
                    row.tap = tap
                    row.brewDepsFetched = depsFetched
                    row.installedOnRequest = onRequest
                }
            }
            try? context.save()
            let scopeNames: (SearchScope) -> [String] = { scope in
                model.visibleApps(from: apps(), page: .all, searchText: "", scope: scope).map(\.name)
            }
            check("search scopes split installed, outdated, and favorites",
                  scopeNames(.outdated).contains("scope-a")
                    && scopeNames(.favorites).contains("scope-b")
                    && scopeNames(.installed).contains("scope-a")
                    && !scopeNames(.installed).contains("scope-c"))
            model.filterOutdatedOnly = true
            check("outdated-only filter composes with scopes",
                  model.visibleApps(from: apps(), page: .all, searchText: "").map(\.name).contains("scope-a")
                    && !model.visibleApps(from: apps(), page: .all, searchText: "").contains { $0.name == "scope-b" })
            model.filterOutdatedOnly = false
            model.filterHideDependencies = true
            check("hide-dependencies filter drops dependency-installed brew rows",
                  !model.visibleApps(from: apps(), page: .brew, searchText: "").contains { $0.name == "depbrew" }
                    && model.visibleApps(from: apps(), page: .brew, searchText: "").contains { $0.name == "mainbrew" })
            model.filterHideDependencies = false
            model.listGrouping = .tap
            let tapGroups = model.groupedApps(apps().filter { ["depbrew", "mainbrew", "scope-a"].contains($0.name) })
            check("grouping by tap puts brew rows under their tap",
                  tapGroups?.map(\.title) == ["homebrew/core", "npm"]
                    && tapGroups?.first?.apps.count == 2)
            model.listGrouping = .source
            check("grouping by source puts rows under their kind",
                  model.groupedApps(apps().filter { ["depbrew", "scope-a"].contains($0.name) })?.map(\.title)
                    == ["Homebrew", "npm"])
            model.listGrouping = .none
            for rowName in ["scope-a", "scope-b", "scope-c", "depbrew", "mainbrew"] {
                if let row = apps().first(where: { $0.name == rowName }) {
                    context.delete(row)
                }
            }
            try? context.save()

            // S-046: brew detail backfill fills license, tap, caveats,
            // install date, service, origin, and dependencies on a
            // stored row that predates those fields.
            model.insertScanned(ScannedApp(name: "hello", kind: .brew, path: "/opt/homebrew/Cellar/hello/2.12.3",
                                            sourceFolder: "/opt/homebrew/bin", entryType: .packageFolder,
                                            version: "2.12.3", formula: "hello"))
            let infoJSON = #"{"formulae":[{"name":"hello","desc":"GNU hello","homepage":"https://www.gnu.org/software/hello/","license":"GPL-3.0-or-later","tap":"homebrew/core","caveats":"Prints a greeting.","outdated":false,"pinned":false,"linked_keg":"2.12.3","installed":[{"version":"2.12.3","time":1795000000,"installed_on_request":false,"runtime_dependencies":[{"full_name":"pkg-config","version":"0.29.2"}]}]}],"casks":[]}"#
            let routeBox = CommandBox()
            let router = RoutingFakeRunner(box: routeBox, routes: [
                "services list --json": #"[{"name":"hello","status":"started"}]"#,
                "info --json=v2 --installed": infoJSON,
            ])
            let backfilledCount = await model.performBrewBackfill(runner: router, brewPath: "/fixture/bin/brew")
            let backfilled = apps().first { $0.formula == "hello" && $0.path.hasSuffix("hello/2.12.3") }
            check("brew detail backfill fills license, tap, caveats, install time, service, origin",
                  backfilledCount == 1 && backfilled?.license == "GPL-3.0-or-later"
                    && backfilled?.tap == "homebrew/core"
                    && backfilled?.caveats == "Prints a greeting."
                    && backfilled?.installedAt == Date(timeIntervalSince1970: 1_795_000_000)
                    && backfilled?.service == "started" && backfilled?.installedOnRequest == false
                    && backfilled?.dependencyTree.map(\.name) == ["pkg-config"]
                    && backfilled?.lastCheckedAt != nil)
            if let backfilled { context.delete(backfilled); try? context.save() }
            // Update check target selection respects the hour cache (S-046).
            let freshCheck = DiscoveredApp(scanned: ScannedApp(name: "freshcheck", kind: .npm, path: "/tmp/ph-self/fresh", sourceFolder: "/tmp/ph-self", entryType: .binary))
            freshCheck.lastCheckedAt = .now
            let staleCheck = DiscoveredApp(scanned: ScannedApp(name: "stalecheck", kind: .npm, path: "/tmp/ph-self/stale", sourceFolder: "/tmp/ph-self", entryType: .binary))
            staleCheck.lastCheckedAt = .now.addingTimeInterval(-7200)
            let neverCheck = DiscoveredApp(scanned: ScannedApp(name: "nevercheck", kind: .npm, path: "/tmp/ph-self/never", sourceFolder: "/tmp/ph-self", entryType: .binary))
            check("update check targets skip fresh rows and include stale and never-checked",
                  AppModel.updateCheckTargets([freshCheck, staleCheck, neverCheck]).map(\.name)
                    == ["stalecheck", "nevercheck"])

            model.insertScanned(ScannedApp(name: "deadlink", kind: .shell, path: "/tmp/ph-self/bin/deadlink",
                                            sourceFolder: "/tmp/ph-self/bin", entryType: .symlink,
                                            symlinkTarget: "/tmp/ph-self/bin/missing-target"))
            model.insertScanned(ScannedApp(name: "beta", kind: .shell, path: "/tmp/ph-self/other/beta",
                                            sourceFolder: "/tmp/ph-self/other", entryType: .binary))
            // beta's fixture symlink target is a fake path that does
            // not exist either, so it is broken in this store too.
            check("health finds broken links",
                  model.brokenLinks(among: apps()).map(\.name).sorted() == ["beta", "deadlink"])
            check("health finds shadowed commands by name",
                  model.shadowedCommands(among: apps()).first { $0.name == "beta" }?.apps.count == 2)
            model.refreshHealth()
            check("health finds installed packages with no command",
                  model.unlinkedPackagePaths.contains { $0.hasPrefix("/opt/homebrew/Cellar/") })
            for path in ["/tmp/ph-self/bin/deadlink", "/tmp/ph-self/other/beta"] {
                if let temp = apps().first(where: { $0.path == path }) {
                    context.delete(temp)
                }
            }
            try? context.save()

            let swiftPkgDir = FileManager.default.temporaryDirectory
                .appending(path: "ph-swiftpkg-\(UUID().uuidString)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: swiftPkgDir, withIntermediateDirectories: true)
            try? Data("// swift-tools-version: 6.0\n".utf8)
                .write(to: swiftPkgDir.appending(path: "Package.swift"))
            model.insertScanned(ScannedApp(name: "swiftpkg", kind: .swiftPackage, path: swiftPkgDir.path,
                                            sourceFolder: "/tmp", entryType: .packageFolder,
                                            version: "1.0.0", isGitRepo: true))
            if let pkg = apps().first(where: { $0.path == swiftPkgDir.path }) {
                model.requestUpdateConfirmation(pkg)
                check("a git swift package arms an update confirmation",
                      model.updateConfirmationUUID == pkg.uuid)
                model.updateConfirmationUUID = nil
                let pkgBox = CommandBox()
                let pkgRunner = FakeRunner(box: pkgBox, output: CommandOutput(exitCode: 0, stdout: "ok", stderr: ""))
                let updatedPkg = await model.performUpdate(pkg, runner: pkgRunner, managerPath: "/fixture/bin/git")
                check("swift update runs git pull --ff-only in the folder",
                      updatedPkg && pkgBox.commands.first?.arguments == ["-C", swiftPkgDir.path, "pull", "--ff-only"]
                        && pkgBox.commands.first?.executable == "/fixture/bin/git")
                check("swift removal plan is exactly its folder",
                      model.removalPlan(for: pkg, among: apps()) == [swiftPkgDir.path])
                let removedPkg = await model.performRemove(pkg, runner: pkgRunner, managerPath: "/fixture/bin/git",
                                                            onSuccess: { context.delete(pkg); try? context.save() })
                check("swift removal deletes the folder and drops the row",
                      removedPkg && !FileManager.default.fileExists(atPath: swiftPkgDir.path)
                        && apps().first { $0.path == swiftPkgDir.path } == nil)
            } else {
                check("swift package fixture inserted", false)
            }
            try? FileManager.default.removeItem(atPath: swiftPkgDir.path)

            let savedPasteboard = NSPasteboard.general.string(forType: .string)
            if let betaApp = apps().first(where: { $0.name == "beta" }) {
                model.copyPath(betaApp)
                check("copy path puts the exact path on the pasteboard",
                      NSPasteboard.general.string(forType: .string) == "/tmp/ph-self/bin/beta")
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if let savedPasteboard { pasteboard.setString(savedPasteboard, forType: .string) }

            // A stored npm row from before summaries existed: refresh
            // must fill it from the on-disk manifest, no rescan.
            let npmfixRoot = FileManager.default.temporaryDirectory
                .appending(path: "ph-npmfix-\(UUID().uuidString)", directoryHint: .isDirectory)
            let npmfixPkg = npmfixRoot.appending(path: "lib/node_modules/npmfix")
            let npmfixBin = npmfixRoot.appending(path: "bin/npmfix")
            try? FileManager.default.createDirectory(at: npmfixPkg, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: npmfixBin.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(#"{"name":"npmfix","version":"1.0.0","description":"Fixture npm summary.","repository":{"url":"git+https://github.com/x/npmfix.git"}}"#.utf8)
                .write(to: npmfixPkg.appending(path: "package.json"))
            try? Data("x".utf8).write(to: npmfixPkg.appending(path: "cli.js"))
            model.insertScanned(ScannedApp(name: "npmfix", kind: .npm, path: npmfixBin.path,
                                            sourceFolder: npmfixBin.deletingLastPathComponent().path,
                                            entryType: .symlink,
                                            symlinkTarget: npmfixPkg.appending(path: "cli.js").path))
            model.refreshSummaries()
            check("refresh fills summaries on stored npm rows",
                  apps().first { $0.name == "npmfix" }?.summary == "Fixture npm summary.")
            model.refreshHomepages()
            check("refresh fills homepages on stored npm rows",
                  apps().first { $0.name == "npmfix" }?.homepage == "https://github.com/x/npmfix")
            if let npmfix = apps().first(where: { $0.name == "npmfix" }) {
                context.delete(npmfix)
                try? context.save()
            }
            try? FileManager.default.removeItem(at: npmfixRoot)

            let foundByName = try? AgentCommands.findPackage("beta", in: model)
            let foundByID = foundByName.flatMap { try? AgentCommands.findPackage($0.agentID8, in: model) }
            check("the CLI finds a package by name and by id",
                  foundByName?.name == "beta" && foundByID?.uuid == foundByName?.uuid)

            let reopened = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
            check("results survive in the store", reopened.map(\.name) == ["beta"])
            check("names are cleaned", ItemTitle.clean("  Buy   milk ") == "Buy milk")

            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if !ok { failures += 1 }
        print(ok ? "PASS \(name)" : "FAIL \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    /// Quits through NSApp.terminate, never exit(), and closes sheets first:
    /// an open sheet refuses terminate, and the run would wait forever.
    static func finish(code: Int32) {
        exitCode = code
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApp.terminate(nil)
    }
}
