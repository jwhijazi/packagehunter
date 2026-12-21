import AppKit
import Foundation
import SwiftData
import PackageHunterKit

/// Update checks, updates, Used By, and removal — the maintainer
/// operations on `AppModel`, split out of Models.swift at the M5
/// check-in (behavior unchanged; stored state stays in Models.swift).
/// Bridges streamed manager output (background queues) into the
/// model's operation log on the main queue (S-047).
private final class OperationLogSink: @unchecked Sendable {
    nonisolated(unsafe) weak var model: AppModel?
    private let lock = NSLock()
    nonisolated(unsafe) private var active = true
    init(model: AppModel) { self.model = model }
    /// Stop forwarding chunks: the caller is about to set the full
    /// captured output, so late chunks would only duplicate it.
    nonisolated func finish() { lock.withLock { active = false } }
    nonisolated func append(_ text: String) {
        guard lock.withLock({ active }) else { return }
        let model = self.model
        Task { @MainActor in model?.appendOperationOutput(text) }
    }
}

extension AppModel {
    // MARK: - Operation feedback (S-047)

    func beginOperation(uuid: UUID?, title: String, command: String) {
        operationLog = OperationLog(uuid: uuid, title: title, command: command)
        operationToast = nil
        operationToastTask?.cancel()
    }

    func appendOperationOutput(_ text: String) {
        guard !text.isEmpty, var log = operationLog else { return }
        log.output += text
        let lines = log.output.components(separatedBy: "\n")
        if lines.count > 300 {
            log.output = lines.suffix(300).joined(separator: "\n")
        }
        operationLog = log
    }

    func setOperationOutput(_ text: String) {
        guard var log = operationLog else { return }
        log.output = text
        operationLog = log
    }

    func combinedOutput(_ output: CommandOutput) -> String {
        (output.stdout + "\n" + output.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func showOperationToast(success: Bool, message: String) {
        let toast = OperationToast(isSuccess: success, message: message)
        operationToast = toast
        operationToastTask?.cancel()
        operationToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if operationToast?.id == toast.id { operationToast = nil }
        }
    }

    func dismissOperationToast() {
        operationToast = nil
        operationToastTask?.cancel()
    }

    /// Whether this app can be updated right now: managed kind with
    /// somewhere to go (npm checked newer, any unpinned brew package,
    /// git checkout), never a pinned brew row.
    func canUpdate(_ app: DiscoveredApp) -> Bool {
        if app.appKind == .brew && app.isPinned { return false }
        switch app.appKind {
        case .npm, .bun: return app.updateAvailable
        case .rust: return !app.formula.isEmpty && app.updateAvailable
        case .python: return !app.formula.isEmpty && app.updateAvailable
        case .brew: return true
        case .swiftPackage: return app.isGitRepo
        case .shell, .swift, .app: return false
        }
    }

    /// The Core callout text (S-054): removal is always disabled;
    /// managed kinds name the manager their Update button runs
    /// through, unmanaged kinds point at their own installer.
    /// Nil for non-Core rows.
    func coreMessage(for app: DiscoveredApp) -> String? {
        guard app.isCore else { return nil }
        switch app.appKind {
        case .npm:
            return "Core app — removal is disabled. Updates run through npm."
        case .bun:
            return "Core app — removal is disabled. Updates run through Bun."
        case .brew:
            return "Core app — removal is disabled. Updates run through Homebrew."
        case .swiftPackage:
            return "Core app — removal is disabled. Updates run through git."
        case .rust:
            return "Core app — removal is disabled. Updates run through rustup."
        case .python:
            return "Core app — removal is disabled. Updates run through uv."
        case .shell, .swift, .app:
            return "Core app — PackageHunter won't remove or update it. Update it with its own installer."
        }
    }

    /// The exact update command string for a row, for confirmations
    /// and logs, or nil when its manager cannot be found (S-047).
    func updateCommandDisplay(for app: DiscoveredApp, managerPath: String? = nil) -> String? {
        guard let resolved = managerPath ?? self.managerPath(for: app) else { return nil }
        return updateCommand(for: app, managerPath: resolved).displayString
    }

    /// The exact removal command string for a row (S-047): the
    /// manager's uninstall, or the folder deletion for Swift packages.
    func removalCommandText(for app: DiscoveredApp, managerPath: String? = nil) -> String {
        if app.appKind == .swiftPackage {
            return "Delete folder \(app.path)"
        }
        guard let resolved = managerPath ?? self.managerPath(for: app) else {
            return "Couldn't find \(managerName(for: app)) to remove \(app.name)."
        }
        return removeCommand(for: app, managerPath: resolved).displayString
    }

    // MARK: - Confirmation text (S-049, shared detail/window level)

    func updateConfirmationTitle(for app: DiscoveredApp) -> String {
        switch app.appKind {
        case .brew: "Update \(app.formula)?"
        case .swiftPackage: "Update \(app.name)?"
        default: "Update \(app.name) to \(app.latestVersion)?"
        }
    }

    /// The exact command an update confirmation will run, named
    /// before anything executes.
    func updateConfirmationMessage(for app: DiscoveredApp) -> String {
        if app.appKind == .brew {
            if let brew = ManagerCommands.resolveBrew(home: URL(filePath: NSHomeDirectory()), sourceFolder: app.sourceFolder) {
                return "This will run:\n\(ManagerCommands.brewUpdate(brew: brew, formula: app.formula, isCask: app.isCask).displayString)"
            }
            return "brew couldn't be found on this Mac, so \(app.name) can't be updated from here."
        }
        if app.appKind == .swiftPackage {
            if let git = ManagerCommands.resolveGit() {
                return "This will run:\n\(ManagerCommands.gitPullCommand(git: git, path: app.path).displayString)"
            }
            return "git couldn't be found on this Mac, so \(app.name) can't be updated from here."
        }
        let home = URL(filePath: NSHomeDirectory())
        if let npm = ManagerCommands.resolveNPM(home: home, sourceFolder: app.sourceFolder) {
            return "This will run:\n\(ManagerCommands.npmUpdate(npm: npm, package: app.name).displayString)"
        }
        return "npm couldn't be found on this Mac, so \(app.name) can't be updated from here."
    }

    /// Removal confirmation text (S-049): the package, the exact
    /// files, dependents that would break, and the exact command.
    func removalConfirmationMessage(for app: DiscoveredApp, among apps: [DiscoveredApp]) -> String {
        var text = "\(app.name) will be removed."
        let files = removalPlan(for: app, among: apps)
        if !files.isEmpty {
            text += "\n\nThis will remove:\n" + files.joined(separator: "\n")
        }
        text += "\n\nThis will run:\n" + removalCommandText(for: app)
        let blockers = app.appKind == .brew && !app.isCask
            ? removeUsesNames
            : usedBy(app, among: apps).map(\.name)
        if !blockers.isEmpty {
            text += "\n\nAlso used by: \(blockers.joined(separator: ", ")). They may stop working."
        }
        return text
    }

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
    func performCheck(checker: VersionChecker, cratesChecker: VersionChecker? = nil,
                      pypiChecker: VersionChecker? = nil,
                      onlyUUID: UUID? = nil, force: Bool = false) async {
        let cratesChecker = cratesChecker ?? VersionChecker(fetcher: CratesIoRegistryFetcher())
        let pypiChecker = pypiChecker ?? VersionChecker(fetcher: PyPIRegistryFetcher())
        guard !isCheckingUpdates else { return }
        let context = container.mainContext
        let all = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let targets = Self.updateCheckTargets(all, onlyUUID: onlyUUID, force: force)
        guard !targets.isEmpty else { return }
        isCheckingUpdates = true
        checkingUpdateUUID = onlyUUID
        checkDoneCount = 0
        checkTotalCount = targets.count
        var failures = 0
        await withTaskGroup(of: (UUID, String?).self) { group in
            for app in targets {
                // Rust rows ask crates.io about their crate; the
                // rest ask the npm registry about their package (S-060).
                let named = (app.appKind == .rust || app.appKind == .python) && !app.formula.isEmpty
                let name = named ? app.formula : app.name
                let uuid = app.uuid
                let activeChecker = app.appKind == .rust ? cratesChecker
                    : (app.appKind == .python ? pypiChecker : checker)
                group.addTask { [activeChecker] in
                    do {
                        return (uuid, try await activeChecker.latestVersion(for: name, force: force))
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
        checkingUpdateUUID = nil
        checkTask = nil
    }

    /// Which npm rows an update check should ask the registry about:
    /// never-checked ones, and ones older than the cache lifetime.
    /// The launch auto-check uses this so cached answers are reused
    /// (S-046). Exposed for the self-test.
    static func updateCheckTargets(_ all: [DiscoveredApp], onlyUUID: UUID? = nil,
                                   force: Bool = false, now: Date = .now) -> [DiscoveredApp] {
        all.filter { app in
            let isNpmLike = app.appKind == .npm || app.appKind == .bun
            let isRustCrate = app.appKind == .rust && !app.formula.isEmpty
            let isUvTool = app.appKind == .python && !app.formula.isEmpty
            guard isNpmLike || isRustCrate || isUvTool else { return false }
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
        case .bun: .bun
        case .rust: .rust
        case .python: .python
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
        case .bun: return ManagerCommands.resolveBun(home: home, sourceFolder: app.sourceFolder)
        case .rust: return ManagerCommands.resolveCargo(home: home, sourceFolder: app.sourceFolder)
        case .python: return ManagerCommands.resolveUv(home: home, sourceFolder: app.sourceFolder)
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
        case .bun: return ManagerCommands.bunUpdate(bun: managerPath, package: app.name)
        case .rust: return ManagerCommands.cargoUpdate(cargo: managerPath, package: app.formula.isEmpty ? app.name : app.formula)
        case .python: return ManagerCommands.uvToolUpgrade(uv: managerPath, package: app.formula.isEmpty ? app.name : app.formula)
        case .shell, .swift, .app: return ManagerCommand(executable: managerPath, arguments: [])
        }
    }

    /// The manager's display name for failure messages.
    func managerName(for app: DiscoveredApp) -> String {
        switch app.appKind {
        case .brew: "brew"
        case .bun: "bun"
        case .rust: "cargo"
        case .python: "uv"
        case .swiftPackage: "git"
        default: "npm"
        }
    }

    func removeCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        switch app.appKind {
        case .brew: return ManagerCommands.brewRemove(brew: managerPath, formula: app.formula, isCask: app.isCask)
        case .npm: return ManagerCommands.npmRemove(npm: managerPath, package: app.name)
        case .bun: return ManagerCommands.bunRemove(bun: managerPath, package: app.name)
        case .rust: return ManagerCommands.cargoRemove(cargo: managerPath, package: app.formula.isEmpty ? app.name : app.formula)
        case .python: return ManagerCommands.uvToolRemove(uv: managerPath, package: app.formula.isEmpty ? app.name : app.formula)
        case .shell, .swift, .app, .swiftPackage: return ManagerCommand(executable: managerPath, arguments: [])
        }
    }

    /// Update one npm app to its latest version through npm itself,
    /// then rescan so the new version (and cleared update state) show.
    /// Core apps may be updated; only removal is blocked for them.
    func updateApp(_ app: DiscoveredApp) {
        guard app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage || (app.appKind == .rust && !app.formula.isEmpty) || (app.appKind == .python && !app.formula.isEmpty), updatingUUID == nil else { return }
        guard let managerPath = managerPath(for: app) else {
            let message = "Couldn't find \(managerName(for: app)) to update \(app.name)."
            beginOperation(uuid: app.uuid, title: "Updating \(app.name)", command: "")
            setOperationOutput(message)
            updateFailure = (app.uuid, message)
            showOperationToast(success: false, message: message)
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

    /// Every found app with a known newer version, by name (S-047):
    /// checked npm updates plus brew-reported outdated formulae and
    /// casks. Core apps are included (they may update, never remove);
    /// pinned brew rows are excluded (updates would skip them).
    func pendingUpdates(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        apps.filter { $0.isOutdated && !($0.appKind == .brew && $0.isPinned) }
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
                          managerPathFor: (DiscoveredApp) -> String?,
                          announceResult: Bool = true) async {
        guard !isUpdatingAll else { return }
        isUpdatingAll = true
        updateAllDoneCount = 0
        updateAllTotalCount = pending.count
        var successes = 0
        var failures = 0
        for app in pending {
            if Task.isCancelled { break }
            if let managerPath = managerPathFor(app) {
                if await performUpdate(app, runner: runner, managerPath: managerPath, showsToast: false) {
                    successes += 1
                } else {
                    failures += 1
                }
            } else {
                let message = "Couldn't find \(managerName(for: app)) to update \(app.name)."
                beginOperation(uuid: app.uuid, title: "Updating \(app.name)", command: "")
                setOperationOutput(message)
                updateFailure = (app.uuid, message)
                failures += 1
            }
            updateAllDoneCount += 1
        }
        isUpdatingAll = false
        updateAllTask = nil
        if announceResult {
            if Task.isCancelled {
                showOperationToast(success: false,
                                   message: "Update cancelled after \(updateAllDoneCount) of \(updateAllTotalCount) packages")
            } else if failures == 0 {
                showOperationToast(success: true,
                                   message: successes == 1 ? "Updated 1 package" : "Updated \(successes) packages")
            } else {
                showOperationToast(success: false,
                                   message: "Updated \(successes) of \(updateAllTotalCount) packages")
            }
        }
    }

    /// Updating always asks first (like removal asks): the button
    /// only arms the confirmation; `confirmUpdate` runs it.
    func requestUpdateConfirmation(_ app: DiscoveredApp) {
        guard canUpdate(app) else { return }
        updateConfirmationUUID = app.uuid
    }

    func confirmUpdate(_ app: DiscoveredApp) {
        updateConfirmationUUID = nil
        updateApp(app)
    }

    // MARK: - Batch update (S-047)

    /// The selected apps that can actually be updated right now.
    func updatableSelectedApps(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        selectedApps(among: apps).filter(canUpdate)
    }

    func requestBatchUpdateConfirmation(among apps: [DiscoveredApp]) {
        let pending = updatableSelectedApps(among: apps)
        guard !pending.isEmpty, updatingUUID == nil, !isUpdatingAll, !isBatchRemoving else { return }
        batchUpdatePendingUUIDs = pending.map(\.uuid)
        batchUpdateConfirmation = true
    }

    func confirmBatchUpdate(among apps: [DiscoveredApp]) {
        batchUpdateConfirmation = false
        let pending = apps.filter { batchUpdatePendingUUIDs.contains($0.uuid) }
        guard !pending.isEmpty else { return }
        updateAllTask = Task { @MainActor in
            await self.performUpdateAll(pending: pending, runner: ProcessCommandRunner(),
                                        managerPathFor: { self.managerPath(for: $0) })
            self.scanNow()
        }
    }

    // MARK: - Pin / Unpin (S-047)

    func pinCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        app.isPinned
            ? ManagerCommands.brewUnpin(brew: managerPath, formula: app.formula, isCask: app.isCask)
            : ManagerCommands.brewPin(brew: managerPath, formula: app.formula, isCask: app.isCask)
    }

    func togglePin(_ app: DiscoveredApp) {
        guard app.appKind == .brew, pinningUUID == nil, updatingUUID == nil, removingUUID == nil else { return }
        guard let brewPath = managerPath(for: app) else {
            let message = "Couldn't find brew to \(app.isPinned ? "unpin" : "pin") \(app.name)."
            beginOperation(uuid: app.uuid, title: "\(app.isPinned ? "Unpinning" : "Pinning") \(app.name)", command: "")
            setOperationOutput(message)
            showOperationToast(success: false, message: message)
            return
        }
        pinTask = Task { @MainActor in
            _ = await self.performPin(app, runner: ProcessCommandRunner(), managerPath: brewPath)
        }
    }

    func cancelPin() {
        pinTask?.cancel()
    }

    /// One pin/unpin attempt behind the `CommandRunning` seam. On
    /// success the row's pinned flag flips and persists; the log and
    /// toast say what happened either way.
    func performPin(_ app: DiscoveredApp, runner: any CommandRunning, managerPath: String,
                    showsToast: Bool = true) async -> Bool {
        guard app.appKind == .brew, pinningUUID == nil else { return false }
        let pinning = !app.isPinned
        let command = pinCommand(for: app, managerPath: managerPath)
        let verb = pinning ? "Pinning" : "Unpinning"
        beginOperation(uuid: app.uuid, title: "\(verb) \(app.name)", command: command.displayString)
        pinningUUID = app.uuid
        let sink = OperationLogSink(model: self)
        do {
            let output = try await runner.run(command) { text in sink.append(text) }
            sink.finish()
            pinningUUID = nil
            setOperationOutput(combinedOutput(output))
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "\(pinning ? "Pin" : "Unpin") cancelled") }
                return false
            }
            if output.exitCode == 0 {
                app.isPinned = pinning
                try? container.mainContext.save()
                if showsToast {
                    showOperationToast(success: true,
                                       message: pinning ? "Pinned \(app.formula)" : "Unpinned \(app.formula)")
                }
                return true
            }
            let detail = output.lastLines
            let message = detail.isEmpty ? "Couldn't \(pinning ? "pin" : "unpin") \(app.name)."
                : "Couldn't \(pinning ? "pin" : "unpin") \(app.name).\n\(detail)"
            if showsToast { showOperationToast(success: false, message: message) }
            return false
        } catch {
            pinningUUID = nil
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "\(pinning ? "Pin" : "Unpin") cancelled") }
            } else {
                let message = "Couldn't \(pinning ? "pin" : "unpin") \(app.name)."
                setOperationOutput(message)
                if showsToast { showOperationToast(success: false, message: message) }
            }
            return false
        }
    }

    /// One update attempt behind the `CommandRunning` seam. Returns
    /// false (and records the failure, log, and toast for the detail
    /// pane) when the manager exits non-zero or cannot be run; the
    /// app is unchanged. Output streams into the operation log live.
    func performUpdate(_ app: DiscoveredApp, runner: any CommandRunning, managerPath: String,
                       showsToast: Bool = true) async -> Bool {
        guard app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage || (app.appKind == .rust && !app.formula.isEmpty) || (app.appKind == .python && !app.formula.isEmpty), updatingUUID == nil else { return false }
        let command = updateCommand(for: app, managerPath: managerPath)
        beginOperation(uuid: app.uuid, title: "Updating \(app.name)", command: command.displayString)
        updatingUUID = app.uuid
        if updateFailure?.uuid == app.uuid { updateFailure = nil }
        let sink = OperationLogSink(model: self)
        do {
            let output = try await runner.run(command) { text in sink.append(text) }
            sink.finish()
            updatingUUID = nil
            setOperationOutput(combinedOutput(output))
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "Update cancelled") }
                return false
            }
            if output.exitCode == 0 {
                if showsToast { showOperationToast(success: true, message: "Updated \(app.name)") }
                return true
            }
            let detail = output.lastLines
            let message = detail.isEmpty ? "Couldn't update \(app.name)." : "Couldn't update \(app.name).\n\(detail)"
            updateFailure = (app.uuid, message)
            if showsToast { showOperationToast(success: false, message: message) }
            return false
        } catch {
            updatingUUID = nil
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "Update cancelled") }
            } else {
                let message = "Couldn't update \(app.name)."
                setOperationOutput(message)
                updateFailure = (app.uuid, message)
                if showsToast { showOperationToast(success: false, message: message) }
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
        case .npm, .bun:
            let probePath = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
            if let folder = ManagerCommands.packageFolder(forPath: probePath) {
                files.append(folder)
            }
            // Grouped rows list every bin link the uninstall removes
            // (S-053); legacy single-link rows add their own path.
            files.append(contentsOf: app.executablePaths)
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
        case .rust:
            // Cargo bins are plain files: the plan is every bin
            // the uninstall removes (grouped rows list them all).
            files.append(contentsOf: app.executablePaths.isEmpty ? [app.path] : app.executablePaths)
        case .python:
            // uv tools only (S-061): the uninstall deletes the
            // tool venv dir and every bin it installed.
            // Interpreter rows are discover-only and plan nothing.
            guard !app.formula.isEmpty else { return [] }
            files.append(app.path)
            files.append(contentsOf: app.executablePaths)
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
        guard canRemove(app), app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage || (app.appKind == .rust && !app.formula.isEmpty) || (app.appKind == .python && !app.formula.isEmpty) else { return }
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
        guard canRemove(app), app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage || (app.appKind == .rust && !app.formula.isEmpty) || (app.appKind == .python && !app.formula.isEmpty) else { return }
        removeConfirmationUUID = nil
        let resolvedManagerPath = managerPath(for: app)
        guard app.appKind == .swiftPackage || resolvedManagerPath != nil else {
            removeFailure = (app.uuid, "Couldn't find \(managerName(for: app)) to remove \(app.name).")
            return
        }
        removeTask = Task { @MainActor in
            if await self.performRemove(app, runner: ProcessCommandRunner(), managerPath: resolvedManagerPath ?? "git", onSuccess: { self.rescanSources(of: [app]) }) {
                // performRemove already handed off to the rescan.
            }
        }
    }

    func cancelRemove() {
        removeTask?.cancel()
    }

    /// One removal attempt behind the `CommandRunning` seam. On
    /// success the injected `onSuccess` runs (the UI rescans the app's
    /// source folder, which drops the row; tests delete the fixture
    /// row instead). The
    /// exact command and its streamed output land in the operation
    /// log; a toast reports the outcome (S-047).
    func performRemove(_ app: DiscoveredApp, runner: any CommandRunning, managerPath: String,
                       showsToast: Bool = true,
                       onSuccess: () async -> Void = {}) async -> Bool {
        guard canRemove(app), app.appKind == .npm || app.appKind == .bun || app.appKind == .brew || app.appKind == .swiftPackage || (app.appKind == .rust && !app.formula.isEmpty) || (app.appKind == .python && !app.formula.isEmpty), removingUUID == nil else { return false }
        let commandText = removalCommandText(for: app, managerPath: managerPath)
        beginOperation(uuid: app.uuid, title: "Removing \(app.name)", command: commandText)
        removingUUID = app.uuid
        if removeFailure?.uuid == app.uuid { removeFailure = nil }
        // Swift packages have no manager to uninstall through: the
        // folder itself is the package, so removal deletes it (the
        // confirmation already named exactly this path).
        if app.appKind == .swiftPackage {
            do {
                try FileManager.default.removeItem(atPath: app.path)
                removingUUID = nil
                setOperationOutput("Removed folder \(app.path)")
                if showsToast { showOperationToast(success: true, message: "Removed \(app.name)") }
                await onSuccess()
                return true
            } catch {
                removingUUID = nil
                let message = "Couldn't remove \(app.name)."
                var detail = error.localizedDescription
                if detail.isEmpty { detail = message }
                setOperationOutput(detail)
                removeFailure = (app.uuid, message)
                if showsToast { showOperationToast(success: false, message: message) }
                return false
            }
        }
        let command = removeCommand(for: app, managerPath: managerPath)
        let sink = OperationLogSink(model: self)
        do {
            let output = try await runner.run(command) { text in sink.append(text) }
            sink.finish()
            removingUUID = nil
            setOperationOutput(combinedOutput(output))
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "Removal cancelled") }
                return false
            }
            if output.exitCode == 0 {
                if showsToast { showOperationToast(success: true, message: "Removed \(app.name)") }
                await onSuccess()
                return true
            }
            let detail = output.lastLines
            let message = detail.isEmpty ? "Couldn't remove \(app.name)." : "Couldn't remove \(app.name).\n\(detail)"
            removeFailure = (app.uuid, message)
            if showsToast { showOperationToast(success: false, message: message) }
            return false
        } catch {
            removingUUID = nil
            if Task.isCancelled {
                appendOperationOutput("\nCancelled.")
                if showsToast { showOperationToast(success: false, message: "Removal cancelled") }
            } else {
                let message = "Couldn't remove \(app.name)."
                setOperationOutput(message)
                removeFailure = (app.uuid, message)
                if showsToast { showOperationToast(success: false, message: message) }
            }
            return false
        }
    }

    // MARK: - Batch removal (S-047)

    /// The selected apps that may be removed here (managed kinds,
    /// never Core), by name.
    func removableSelectedApps(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        selectedApps(among: apps).filter {
            canRemove($0) && ($0.appKind == .npm || $0.appKind == .bun || $0.appKind == .brew
                || $0.appKind == .swiftPackage || ($0.appKind == .rust && !$0.formula.isEmpty)
                || ($0.appKind == .python && !$0.formula.isEmpty))
        }
    }

    /// Arm the batch removal confirmation. Brew dependents are
    /// fetched first (one `brew uses` per formula) so the dialog can
    /// warn with current data, like the single-row flow.
    func requestBatchRemoveConfirmation(among apps: [DiscoveredApp]) {
        let pending = removableSelectedApps(among: apps)
        guard !pending.isEmpty, removingUUID == nil, !isBatchRemoving, !isUpdatingAll else { return }
        let brewPending = pending.filter { $0.appKind == .brew && !$0.isCask }
        guard !brewPending.isEmpty else {
            batchRemoveUsesNames = [:]
            batchRemovePendingUUIDs = pending.map(\.uuid)
            batchRemoveConfirmation = true
            return
        }
        preparingBatchRemove = true
        batchRemovePrepTask = Task { @MainActor in
            var uses: [UUID: [String]] = [:]
            for app in brewPending {
                if Task.isCancelled { break }
                uses[app.uuid] = await self.fetchBrewUses(app, runner: ProcessCommandRunner())
            }
            self.preparingBatchRemove = false
            guard !Task.isCancelled else { return }
            self.batchRemoveUsesNames = uses
            self.batchRemovePendingUUIDs = pending.map(\.uuid)
            self.batchRemoveConfirmation = true
        }
    }

    func cancelBatchRemovePrep() {
        batchRemovePrepTask?.cancel()
        preparingBatchRemove = false
    }

    func confirmBatchRemove(among apps: [DiscoveredApp]) {
        batchRemoveConfirmation = false
        let pending = apps.filter { batchRemovePendingUUIDs.contains($0.uuid) }
        guard !pending.isEmpty else { return }
        batchRemoveTask = Task { @MainActor in
            var removedApps: [DiscoveredApp] = []
            let removed = await self.performRemoveBatch(
                pending: pending, runner: ProcessCommandRunner(),
                managerPathFor: { self.managerPath(for: $0) },
                onRemoved: { removedApps.append($0) })
            if !removedApps.isEmpty {
                self.rescanSources(of: removedApps)
            } else if removed > 0 {
                self.scanNow()
            }
        }
    }

    func cancelBatchRemove() {
        batchRemoveTask?.cancel()
    }

    func cancelBatchUpdate() {
        updateAllTask?.cancel()
    }

    /// Remove a batch sequentially through the one-at-a-time seam,
    /// clearing each success from the multi-selection. Returns how
    /// many were removed; a failure never stops the rest.
    @discardableResult
    func performRemoveBatch(pending: [DiscoveredApp], runner: any CommandRunning,
                            managerPathFor: (DiscoveredApp) -> String?,
                            onRemoved: ((DiscoveredApp) -> Void)? = nil) async -> Int {
        guard !isBatchRemoving else { return 0 }
        isBatchRemoving = true
        batchRemoveDoneCount = 0
        batchRemoveTotalCount = pending.count
        var successes = 0
        var failures = 0
        for app in pending {
            if Task.isCancelled { break }
            let resolved = managerPathFor(app)
            if app.appKind != .swiftPackage, resolved == nil {
                let message = "Couldn't find \(managerName(for: app)) to remove \(app.name)."
                beginOperation(uuid: app.uuid, title: "Removing \(app.name)", command: "")
                setOperationOutput(message)
                removeFailure = (app.uuid, message)
                failures += 1
            } else if await performRemove(app, runner: runner, managerPath: resolved ?? "git",
                                           showsToast: false) {
                successes += 1
                onRemoved?(app)
                var remaining = selectedUUIDs
                remaining.remove(app.uuid)
                setSelectedUUIDs(remaining, orderedBy: pending.map(\.uuid))
            } else {
                failures += 1
            }
            batchRemoveDoneCount += 1
        }
        isBatchRemoving = false
        batchRemoveTask = nil
        if Task.isCancelled {
            showOperationToast(success: false,
                               message: "Removal cancelled after \(batchRemoveDoneCount) of \(batchRemoveTotalCount) packages")
        } else if failures == 0 {
            showOperationToast(success: true,
                               message: successes == 1 ? "Removed 1 package" : "Removed \(successes) packages")
        } else {
            showOperationToast(success: false,
                               message: "Removed \(successes) of \(batchRemoveTotalCount) packages")
        }
        return successes
    }
}
