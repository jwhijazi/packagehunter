import AppKit
import Foundation
import SwiftData
import PackageHunterKit

/// Update checks, updates, Used By, and removal — the maintainer
/// operations on `AppModel`, split out of Models.swift at the M5
/// check-in (behavior unchanged; stored state stays in Models.swift).
extension AppModel {
    // MARK: - Update checks (S-018)

    func checkForUpdates(only app: DiscoveredApp? = nil) {
        guard !isCheckingUpdates else { return }
        let checker = VersionChecker(fetcher: URLSessionRegistryFetcher())
        let onlyUUID = app?.uuid
        let force = app != nil
        checkTask = Task { @MainActor in
            await self.performCheck(checker: checker, onlyUUID: onlyUUID, force: force)
        }
    }

    func cancelUpdateCheck() {
        checkTask?.cancel()
    }

    /// Fetch latest versions for stale npm apps (or just `onlyUUID`),
    /// save each answer as it lands, and report one inline line if any
    /// fetch fails. Shell/Swift apps have no registry and are skipped.
    func performCheck(checker: VersionChecker, onlyUUID: UUID? = nil, force: Bool = false) async {
        guard !isCheckingUpdates else { return }
        let context = container.mainContext
        let all = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let targets = Self.updateCheckTargets(all, onlyUUID: onlyUUID, force: force)
        guard !targets.isEmpty else { return }
        isCheckingUpdates = true
        checkDoneCount = 0
        checkTotalCount = targets.count
        var failures = 0
        await withTaskGroup(of: (UUID, String?).self) { group in
            for app in targets {
                let name = app.name
                let uuid = app.uuid
                group.addTask { [checker] in
                    do {
                        return (uuid, try await checker.latestVersion(for: name, force: force))
                    } catch {
                        return (uuid, nil)
                    }
                }
            }
            for await (uuid, latest) in group {
                if Task.isCancelled { break }
                if let latest, let app = targets.first(where: { $0.uuid == uuid }) {
                    app.latestVersion = latest
                    app.lastCheckedAt = .now
                    try? context.save()
                } else if latest == nil {
                    failures += 1
                }
                checkDoneCount += 1
            }
        }
        if failures > 0 && !Task.isCancelled && !scanErrorLines.contains("Couldn't check for updates") {
            scanErrorLines.append("Couldn't check for updates")
        }
        isCheckingUpdates = false
        checkTask = nil
    }

    /// Which npm rows an update check should ask the registry about:
    /// never-checked ones, and ones older than the cache lifetime.
    /// The launch auto-check uses this so cached answers are reused
    /// (S-046). Exposed for the self-test.
    static func updateCheckTargets(_ all: [DiscoveredApp], onlyUUID: UUID? = nil,
                                   force: Bool = false, now: Date = .now) -> [DiscoveredApp] {
        all.filter { app in
            guard app.appKind == .npm else { return false }
            if let onlyUUID { return app.uuid == onlyUUID }
            guard let checked = app.lastCheckedAt else { return true }
            return now.timeIntervalSince(checked) >= VersionChecker.cacheLifetime
        }
    }

    // MARK: - Quick search (S-037)

    func quickSearchResults(query: String, among apps: [DiscoveredApp], limit: Int = 8) -> [DiscoveredApp] {
        let ranked = QuickSearch.ranked(query: query, among: apps.map(\.scannedView), limit: limit)
        let byPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return ranked.compactMap { byPath[$0.path] }
    }

    /// Jump from the quick-search panel into the main window with
    /// this app selected on its Kind page.
    func openQuickSearchResult(_ app: DiscoveredApp) {
        selection = app.uuid
        sidebar = Self.sidebarPage(for: app.appKind)
        onQuickSearchOpenMain?()
    }

    func openMainWindowFromQuickSearch() {
        onQuickSearchOpenMain?()
    }

    func closeQuickSearch() {
        onQuickSearchClose?()
    }

    static func sidebarPage(for kind: AppKind) -> SidebarItem {
        switch kind {
        case .npm: .npm
        case .shell: .shell
        case .swift: .swift
        case .brew: .brew
        case .app: .apps
        case .swiftPackage: .swiftpackages
        }
    }

    // MARK: - Used By (S-020)

    /// The found apps whose dependency tree contains `app`, sorted by
    /// name. The data behind the detail pane's Used By section and
    /// S-021's before-you-remove warning.
    func usedBy(_ app: DiscoveredApp, among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        let names = Set(dependentNames(of: app.name, among: apps.map { (name: $0.name, dependencyNames: $0.dependencyNames) }))
        return apps.filter { names.contains($0.name) && $0.uuid != app.uuid }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Updating (S-019)


    /// The executable that manages this app (npm or brew), resolved
    /// from the app's own folder first — never the process PATH.
    func managerPath(for app: DiscoveredApp) -> String? {
        let home = URL(filePath: NSHomeDirectory())
        switch app.appKind {
        case .npm: return ManagerCommands.resolveNPM(home: home, sourceFolder: app.sourceFolder)
        case .brew: return ManagerCommands.resolveBrew(home: home, sourceFolder: app.sourceFolder)
        case .swiftPackage: return ManagerCommands.resolveGit()
        case .shell, .swift, .app: return nil
        }
    }

    func updateCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        switch app.appKind {
        case .brew: return ManagerCommands.brewUpdate(brew: managerPath, formula: app.formula, isCask: app.isCask)
        case .swiftPackage: return ManagerCommands.gitPullCommand(git: managerPath, path: app.path)
        case .npm: return ManagerCommands.npmUpdate(npm: managerPath, package: app.name)
        case .shell, .swift, .app: return ManagerCommand(executable: managerPath, arguments: [])
        }
    }

    /// The manager's display name for failure messages.
    func managerName(for app: DiscoveredApp) -> String {
        switch app.appKind {
        case .brew: "brew"
        case .swiftPackage: "git"
        default: "npm"
        }
    }

    func removeCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        switch app.appKind {
        case .brew: return ManagerCommands.brewRemove(brew: managerPath, formula: app.formula, isCask: app.isCask)
        case .npm: return ManagerCommands.npmRemove(npm: managerPath, package: app.name)
        case .shell, .swift, .app, .swiftPackage: return ManagerCommand(executable: managerPath, arguments: [])
        }
    }

    /// Update one npm app to its latest version through npm itself,
    /// then rescan so the new version (and cleared update state) show.
    /// Core apps may be updated; only removal is blocked for them.
    func updateApp(_ app: DiscoveredApp) {
        guard app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage, updatingUUID == nil else { return }
        guard let managerPath = managerPath(for: app) else {
            updateFailure = (app.uuid, "Couldn't find \(managerName(for: app)) to update \(app.name).")
            return
        }
        updateTask = Task { @MainActor in
            if await self.performUpdate(app, runner: ProcessCommandRunner(), managerPath: managerPath) {
                self.scanNow()
            }
        }
    }

    func cancelUpdate() {
        updateTask?.cancel()
    }

    // MARK: - Update All (S-033)

    /// Every found app with a checked, newer latest version, by name.
    /// Only npm apps carry checked latests today, so only they pend;
    /// Core npm apps are included (they may update, never remove).
    func pendingUpdates(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        apps.filter(\.updateAvailable)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func requestUpdateAllConfirmation(among apps: [DiscoveredApp]) {
        let pending = pendingUpdates(among: apps)
        guard !pending.isEmpty, updatingUUID == nil, !isUpdatingAll else { return }
        updateAllPendingUUIDs = pending.map(\.uuid)
        updateAllConfirmation = true
    }

    func confirmUpdateAll(among apps: [DiscoveredApp]) {
        updateAllConfirmation = false
        let pending = apps.filter { updateAllPendingUUIDs.contains($0.uuid) }
        guard !pending.isEmpty else { return }
        updateAllTask = Task { @MainActor in
            await self.performUpdateAll(pending: pending, runner: ProcessCommandRunner(),
                                        managerPathFor: { self.managerPath(for: $0) })
            self.scanNow()
        }
    }

    func cancelUpdateAll() {
        updateAllTask?.cancel()
    }

    /// Run each pending update in turn through the one-at-a-time
    /// seam. Sequential on purpose: npm global installs share one
    /// prefix and must not race. A failure is recorded on that app
    /// (S-019) and never stops the rest of the batch.
    func performUpdateAll(pending: [DiscoveredApp], runner: any CommandRunning,
                          managerPathFor: (DiscoveredApp) -> String?) async {
        guard !isUpdatingAll else { return }
        isUpdatingAll = true
        updateAllDoneCount = 0
        updateAllTotalCount = pending.count
        for app in pending {
            if Task.isCancelled { break }
            if let managerPath = managerPathFor(app) {
                _ = await performUpdate(app, runner: runner, managerPath: managerPath)
            } else {
                updateFailure = (app.uuid, "Couldn't find npm to update \(app.name).")
            }
            updateAllDoneCount += 1
        }
        isUpdatingAll = false
        updateAllTask = nil
    }

    /// Updating always asks first (like removal asks): the button
    /// only arms the confirmation; `confirmUpdate` runs it.
    func requestUpdateConfirmation(_ app: DiscoveredApp) {
        guard (app.appKind == .npm && app.updateAvailable) || app.appKind == .brew
            || (app.appKind == .swiftPackage && app.isGitRepo) else { return }
        updateConfirmationUUID = app.uuid
    }

    func confirmUpdate(_ app: DiscoveredApp) {
        updateConfirmationUUID = nil
        updateApp(app)
    }

    /// One update attempt behind the `CommandRunning` seam. Returns
    /// false (and records the failure for the detail pane) when the
    /// manager exits non-zero or cannot be run; the app is unchanged.
    func performUpdate(_ app: DiscoveredApp, runner: any CommandRunning, managerPath: String) async -> Bool {
        guard app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage, updatingUUID == nil else { return false }
        updatingUUID = app.uuid
        if updateFailure?.uuid == app.uuid { updateFailure = nil }
        let command = updateCommand(for: app, managerPath: managerPath)
        do {
            let output = try await runner.run(command)
            updatingUUID = nil
            if output.exitCode == 0 { return true }
            let detail = output.lastLines
            updateFailure = (app.uuid, detail.isEmpty ? "Couldn't update \(app.name)." : "Couldn't update \(app.name).\n\(detail)")
            return false
        } catch {
            updatingUUID = nil
            if !Task.isCancelled {
                updateFailure = (app.uuid, "Couldn't update \(app.name).")
            }
            return false
        }
    }

    // MARK: - Removal (S-021)

    /// The app whose removal confirmation is on screen, if any.

    /// The exact files removing this app deletes — never shared
    /// caches or other packages. Empty for Core and unmanaged apps,
    /// which can never be removed here. For Homebrew the plan is the
    /// formula's Cellar directory plus every bin link for it.
    func removalPlan(for app: DiscoveredApp, among apps: [DiscoveredApp] = []) -> [String] {
        guard canRemove(app) else { return [] }
        var files: [String] = []
        switch app.appKind {
        case .npm:
            let probePath = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
            if let folder = ManagerCommands.packageFolder(forPath: probePath) {
                files.append(folder)
            }
            if app.entryKind == .symlink {
                files.append(app.path)
            }
        case .brew:
            if app.isCask {
                // The bundle (or Caskroom dir) plus every binary
                // artifact link the scan found for the cask.
                files.append(app.path)
                files.append(contentsOf: app.executablePaths)
            } else {
                // The formula's Cellar directory plus every bin link
                // it provides — gathered from this row's executables
                // and, for legacy per-binary rows, sibling rows.
                files.append(app.path)
                let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                if let info = BrewClassifier.classify(resolvedPath: target) {
                    files.append(info.cellarPath)
                }
                files.append(contentsOf: app.executablePaths)
                files.append(contentsOf: apps.filter { $0.formula == app.formula }.map(\.path))
            }
        case .swiftPackage:
            files.append(app.path)
        case .shell, .swift, .app:
            return []
        }
        return Array(Set(files)).sorted()
    }

    /// Names of installed formulae that depend on this brew formula
    /// (`brew uses --installed`), fetched when the removal
    /// confirmation is requested so its warning is current.
    func fetchBrewUses(_ app: DiscoveredApp, runner: any CommandRunning) async -> [String] {
        guard app.appKind == .brew, !app.isCask, let brewPath = managerPath(for: app) else { return [] }
        let command = ManagerCommands.brewUses(brew: brewPath, formula: app.formula)
        guard let output = try? await runner.run(command), output.exitCode == 0 else { return [] }
        return ManagerCommands.parseBrewUses(output.stdout)
    }


    /// Arm the removal confirmation. For Homebrew, `brew uses` runs
    /// first (behind the button's spinner) so the dialog can warn
    /// about dependents with current data.
    func requestRemoveConfirmation(_ app: DiscoveredApp) {
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage else { return }
        if app.appKind == .brew && !app.isCask {
            preparingRemoveUUID = app.uuid
            removePrepTask = Task { @MainActor in
                let names = await self.fetchBrewUses(app, runner: ProcessCommandRunner())
                self.preparingRemoveUUID = nil
                guard !Task.isCancelled else { return }
                self.removeUsesNames = names
                self.removeConfirmationUUID = app.uuid
            }
        } else {
            removeUsesNames = []
            removeConfirmationUUID = app.uuid
        }
    }

    func cancelRemovePrep() {
        removePrepTask?.cancel()
        preparingRemoveUUID = nil
    }

    func removeApp(_ app: DiscoveredApp) {
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage else { return }
        removeConfirmationUUID = nil
        let resolvedManagerPath = managerPath(for: app)
        guard app.appKind == .swiftPackage || resolvedManagerPath != nil else {
            removeFailure = (app.uuid, "Couldn't find \(managerName(for: app)) to remove \(app.name).")
            return
        }
        removeTask = Task { @MainActor in
            if await self.performRemove(app, runner: ProcessCommandRunner(), managerPath: resolvedManagerPath ?? "git", onSuccess: { self.scanNow() }) {
                // performRemove already handed off to the rescan.
            }
        }
    }

    func cancelRemove() {
        removeTask?.cancel()
    }

    /// One removal attempt behind the `CommandRunning` seam. On
    /// success the injected `onSuccess` runs (the UI rescans, which
    /// drops the row; tests delete the fixture row instead).
    func performRemove(_ app: DiscoveredApp, runner: any CommandRunning, managerPath: String,
                       onSuccess: () async -> Void = {}) async -> Bool {
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage, removingUUID == nil else { return false }
        removingUUID = app.uuid
        if removeFailure?.uuid == app.uuid { removeFailure = nil }
        // Swift packages have no manager to uninstall through: the
        // folder itself is the package, so removal deletes it (the
        // confirmation already named exactly this path).
        if app.appKind == .swiftPackage {
            do {
                try FileManager.default.removeItem(atPath: app.path)
                removingUUID = nil
                await onSuccess()
                return true
            } catch {
                removingUUID = nil
                removeFailure = (app.uuid, "Couldn't remove \(app.name).")
                return false
            }
        }
        let command = removeCommand(for: app, managerPath: managerPath)
        do {
            let output = try await runner.run(command)
            removingUUID = nil
            if output.exitCode == 0 {
                await onSuccess()
                return true
            }
            let detail = output.lastLines
            removeFailure = (app.uuid, detail.isEmpty ? "Couldn't remove \(app.name)." : "Couldn't remove \(app.name).\n\(detail)")
            return false
        } catch {
            removingUUID = nil
            if !Task.isCancelled {
                removeFailure = (app.uuid, "Couldn't remove \(app.name).")
            }
            return false
        }
    }
}
