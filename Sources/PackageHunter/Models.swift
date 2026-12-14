import AppKit
import Foundation
import SwiftData
import PackageHunterKit

/// One installed thing PackageHunter found on this Mac. The scanner
/// (PackageHunterKit) rebuilds these rows on every scan; PackageHunter
/// itself only adds what the user does here (currently: nothing but the
/// star, kept across rescans by path).
@Model
final class DiscoveredApp {
    var name: String
    var kind: String = AppKind.shell.rawValue
    var path: String = ""
    var sourceFolder: String = ""
    var entryType: String = EntryType.binary.rawValue
    var symlinkTarget: String = ""
    var version: String = "—"
    /// Empty until an update check (S-018) has asked the registry.
    var latestVersion: String = ""
    var lastCheckedAt: Date?
    var sizeBytes: Int64 = 0
    var dependenciesJSON: String = "[]"
    var runtimeRequirement: String = ""
    /// Foundation tools (brew, node, npm…) are Core: updatable through
    /// their manager, never removable from here. See CoreClassifier.
    var isCore: Bool = false
    /// Homebrew formula identifier (`openssl@4`); empty for other kinds.
    var formula: String = ""
    var isStarred: Bool = false
    var createdAt: Date = Date.now
    /// A stable id for links, sync, and the agent CLI.
    var uuid: UUID = UUID()

    init(name: String) {
        self.name = name
    }

    init(scanned: ScannedApp) {
        name = scanned.name
        kind = scanned.kind.rawValue
        path = scanned.path
        sourceFolder = scanned.sourceFolder
        entryType = scanned.entryType.rawValue
        symlinkTarget = scanned.symlinkTarget
        version = scanned.version
        sizeBytes = scanned.sizeBytes
        runtimeRequirement = scanned.runtimeRequirement
        isCore = scanned.isCore
        formula = scanned.formula
        if let data = try? JSONEncoder().encode(scanned.dependencies),
           let text = String(data: data, encoding: .utf8) {
            dependenciesJSON = text
        }
    }

    var appKind: AppKind {
        get { AppKind(rawValue: kind) ?? .shell }
        set { kind = newValue.rawValue }
    }

    var entryKind: EntryType {
        get { EntryType(rawValue: entryType) ?? .binary }
        set { entryType = newValue.rawValue }
    }

    /// Decoded once per instance, then cached: an npm app's tree can be
    /// ~20k nodes / 1.7 MB of JSON, and decoding it on every render is
    /// what made selecting such an app feel stuck.
    @Transient var cachedDependencyTree: [DependencyNode]?

    var dependencyTree: [DependencyNode] {
        if let cachedDependencyTree { return cachedDependencyTree }
        guard let data = dependenciesJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DependencyNode].self, from: data) else { return [] }
        cachedDependencyTree = decoded
        return decoded
    }

    /// Flattened dependency names, cached like the tree itself so
    /// Used By lookups never re-walk a 20k-node tree per render.
    @Transient var cachedDependencyNames: Set<String>?

    var dependencyNames: Set<String> {
        if let cachedDependencyNames { return cachedDependencyNames }
        let names = flattenDependencyNames(dependencyTree)
        cachedDependencyNames = names
        return names
    }

    var updateAvailable: Bool {
        guard !latestVersion.isEmpty, version != "—",
              let latest = Semver(string: latestVersion),
              let installed = Semver(string: version) else { return false }
        return latest > installed
    }

    var isBrokenSymlink: Bool {
        entryKind == .symlink && !symlinkTarget.isEmpty
            && !FileManager.default.fileExists(atPath: symlinkTarget)
    }

    var symbol: String {
        switch appKind {
        case .npm: "shippingbox"
        case .shell: entryKind == .appBundle ? "app.badge" : "terminal"
        case .swift: "swift"
        case .brew: "cup.and.saucer"
        }
    }
}

/// The sidebar pages. Snapshot mode walks through every case.
enum SidebarItem: String, CaseIterable, Identifiable {
    case all, favorites, npm, shell, swift, brew

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All Apps"
        case .favorites: "Favorites"
        case .npm: AppKind.npm.label
        case .shell: AppKind.shell.label
        case .swift: AppKind.swift.label
        case .brew: AppKind.brew.label
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray"
        case .favorites: "star"
        case .npm: "shippingbox"
        case .shell: "terminal"
        case .swift: "swift"
        case .brew: "cup.and.saucer"
        }
    }

    /// The Kind this page lists, or nil for All Apps and Favorites.
    var kind: AppKind? {
        switch self {
        case .all, .favorites: nil
        case .npm: .npm
        case .shell: .shell
        case .swift: .swift
        case .brew: .brew
        }
    }
}

/// How the list is ordered. The choice is stored and survives a restart.
enum SortOrder: String, CaseIterable, Identifiable {
    case name, kind, size

    var id: String { rawValue }

    var label: String {
        switch self {
        case .name: "Name"
        case .kind: "Kind"
        case .size: "Size"
        }
    }
}

/// App-wide state that menus, toolbars, and views share.
@Observable
final class AppModel {
    let container: ModelContainer
    var sidebar: SidebarItem? = .all
    /// The selected app's stable uuid (not its PersistentIdentifier,
    /// which changes on save and would strand the selection at rescans).
    var selection: UUID?
    /// True while a scan runs off the main thread. The list shows
    /// "Scanning… <count> found" from this and `scannedCount`.
    var isScanning = false
    var scannedCount = 0
    /// One line per folder that exists but could not be read (S-002).
    var scanErrorLines: [String] = []
    /// When set (from a detail pane's Source Folder), the list shows
    /// only that folder's apps until cleared.
    var sourceFolderFilter: String?
    /// Update-check progress for the list header (S-018).
    var isCheckingUpdates = false
    var checkDoneCount = 0
    var checkTotalCount = 0
    private var checkTask: Task<Void, Never>?
    /// The stored sort choice. APP_SORT overrides it for snapshots.
    var sortOrder: SortOrder = SortOrder(rawValue: ProcessInfo.processInfo.environment["APP_SORT"] ?? "") ?? SortOrder(rawValue: UserDefaults.standard.string(forKey: "sort.order") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(sortOrder.rawValue, forKey: "sort.order") }
    }
    private var hasScannedThisLaunch = false
    /// Settings reopens on the last tab. Test and snapshot runs leave it alone.
    var settingsTab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? "") ?? .general {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab") } }
    }

    init(container: ModelContainer) {
        self.container = container
        // Snapshot-only state: lets a snapshot run capture the scanning
        // face of the list deterministically (APP_FORCE_SCANNING=1).
        if ProcessInfo.processInfo.environment["APP_FORCE_SCANNING"] == "1" {
            isScanning = true
            hasScannedThisLaunch = true
        }
    }

    // MARK: - Scanning

    /// First launch on an empty store scans once by itself (S-003);
    /// a populated store, a self-test run, never rescans on launch.
    func scanOnLaunchIfNeeded() {
        guard !SelfTest.requested else { return }
        // Snapshot/test runs can freeze the store as seeded (empty-state captures).
        guard ProcessInfo.processInfo.environment["APP_DISABLE_SCAN"] != "1" else { return }
        let context = container.mainContext
        let existing = (try? context.fetchCount(FetchDescriptor<DiscoveredApp>())) ?? 0
        guard ScanPolicy.shouldScanOnLaunch(existingCount: existing, hasScannedThisLaunch: hasScannedThisLaunch) else { return }
        scanNow()
    }

    func scanNow() {
        guard !isScanning else { return }
        isScanning = true
        hasScannedThisLaunch = true
        scannedCount = 0
        scanErrorLines = []
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let folders = ScanFolder.knownFolders(home: home)
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { [folders] in
                FolderScanner(folders: folders).scan { count in
                    Task { @MainActor in self.scannedCount = count }
                }
            }.value
            finishScan(result)
        }
    }

    private func finishScan(_ result: ScanResult) {
        replaceAll(with: result.apps)
        scanErrorLines = result.unreadableFolders.map { "Couldn't read \($0)" }
        scannedCount = result.apps.count
        isScanning = false
    }

    /// Replace every stored app with a fresh scan. Stars and uuids
    /// survive by path, so the selection (a uuid) keeps pointing at the
    /// same app; if that app vanished, selection falls to the first row
    /// (S-004).
    func replaceAll(with scanned: [ScannedApp]) {
        let context = container.mainContext
        let existing = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let starredByPath = Dictionary(existing.map { ($0.path, $0.isStarred) }, uniquingKeysWith: { first, _ in first })
        let uuidByPath = Dictionary(existing.map { ($0.path, $0.uuid) }, uniquingKeysWith: { first, _ in first })
        // A checked latest version survives rescans (including the
        // rescan right after an update, where it now equals the
        // installed version and correctly reads Up to Date).
        let latestByPath = Dictionary(existing.map { ($0.path, $0.latestVersion) }, uniquingKeysWith: { first, _ in first })
        let checkedByPath = Dictionary(existing.map { ($0.path, $0.lastCheckedAt) }, uniquingKeysWith: { first, _ in first })
        let selectedUUID = selection

        for app in existing { context.delete(app) }
        var inserted: [DiscoveredApp] = []
        for item in scanned {
            let app = DiscoveredApp(scanned: item)
            if let starred = starredByPath[item.path] { app.isStarred = starred }
            if let uuid = uuidByPath[item.path] { app.uuid = uuid }
            if let latest = latestByPath[item.path], !latest.isEmpty { app.latestVersion = latest }
            if let checked = checkedByPath[item.path] { app.lastCheckedAt = checked }
            context.insert(app)
            inserted.append(app)
        }
        try? context.save()

        if let selectedUUID, inserted.contains(where: { $0.uuid == selectedUUID }) {
            selection = selectedUUID
        } else {
            selection = inserted.first?.uuid
        }
    }

    /// The apps a page shows: the page's own filtering, then the search
    /// text (substring, case-insensitive). One funnel for the list, so
    /// pages, search, and (later) sorting and favorites agree.
    func visibleApps(from apps: [DiscoveredApp], page: SidebarItem, searchText: String) -> [DiscoveredApp] {
        var result = apps
        if page == .favorites {
            result = result.filter(\.isStarred)
        } else if let kind = page.kind {
            result = result.filter { $0.appKind == kind }
        }
        if let folder = sourceFolderFilter {
            result = result.filter { $0.sourceFolder == folder }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return sorted(result)
    }

    /// Stable ordering. Size is largest-first so the disk hogs lead;
    /// every order breaks ties by name.
    func sorted(_ apps: [DiscoveredApp]) -> [DiscoveredApp] {
        switch sortOrder {
        case .name:
            return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .kind:
            return apps.sorted {
                let byKind = $0.appKind.label.localizedCaseInsensitiveCompare($1.appKind.label)
                return byKind != .orderedSame
                    ? byKind == .orderedAscending
                    : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        case .size:
            return apps.sorted {
                $0.sizeBytes != $1.sizeBytes
                    ? $0.sizeBytes > $1.sizeBytes
                    : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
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
    func performCheck(checker: VersionChecker, onlyUUID: UUID? = nil, force: Bool = false) async {
        guard !isCheckingUpdates else { return }
        let context = container.mainContext
        let all = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let targets = all.filter { app in
            guard app.appKind == .npm else { return false }
            if let onlyUUID { return app.uuid == onlyUUID }
            guard let checked = app.lastCheckedAt else { return true }
            return Date.now.timeIntervalSince(checked) >= VersionChecker.cacheLifetime
        }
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

    var updatingUUID: UUID?
    var updateConfirmationUUID: UUID?
    var updateFailure: (uuid: UUID, message: String)?
    private var updateTask: Task<Void, Never>?

    /// The executable that manages this app (npm or brew), resolved
    /// from the app's own folder first — never the process PATH.
    func managerPath(for app: DiscoveredApp) -> String? {
        let home = URL(filePath: NSHomeDirectory())
        switch app.appKind {
        case .npm: return ManagerCommands.resolveNPM(home: home, sourceFolder: app.sourceFolder)
        case .brew: return ManagerCommands.resolveBrew(home: home, sourceFolder: app.sourceFolder)
        case .shell, .swift: return nil
        }
    }

    func updateCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        app.appKind == .brew
            ? ManagerCommands.brewUpdate(brew: managerPath, formula: app.formula)
            : ManagerCommands.npmUpdate(npm: managerPath, package: app.name)
    }

    func removeCommand(for app: DiscoveredApp, managerPath: String) -> ManagerCommand {
        app.appKind == .brew
            ? ManagerCommands.brewRemove(brew: managerPath, formula: app.formula)
            : ManagerCommands.npmRemove(npm: managerPath, package: app.name)
    }

    /// Update one npm app to its latest version through npm itself,
    /// then rescan so the new version (and cleared update state) show.
    /// Core apps may be updated; only removal is blocked for them.
    func updateApp(_ app: DiscoveredApp) {
        guard app.appKind == .npm || app.appKind == .brew, updatingUUID == nil else { return }
        guard let managerPath = managerPath(for: app) else {
            updateFailure = (app.uuid, "Couldn't find \(app.appKind == .brew ? "brew" : "npm") to update \(app.name).")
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

    /// Updating always asks first (like removal asks): the button
    /// only arms the confirmation; `confirmUpdate` runs it.
    func requestUpdateConfirmation(_ app: DiscoveredApp) {
        guard (app.appKind == .npm && app.updateAvailable) || app.appKind == .brew else { return }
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
        guard app.appKind == .npm || app.appKind == .brew, updatingUUID == nil else { return false }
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
    var removeConfirmationUUID: UUID?
    var removingUUID: UUID?
    var removeFailure: (uuid: UUID, message: String)?
    private var removeTask: Task<Void, Never>?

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
            let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
            if let info = BrewClassifier.classify(resolvedPath: target) {
                files.append(info.cellarPath)
            }
            files.append(contentsOf: apps.filter { $0.formula == app.formula }.map(\.path))
            if !apps.contains(where: { $0.uuid == app.uuid }) {
                files.append(app.path)
            }
        case .shell, .swift:
            return []
        }
        return Array(Set(files)).sorted()
    }

    /// Names of installed formulae that depend on this brew formula
    /// (`brew uses --installed`), fetched when the removal
    /// confirmation is requested so its warning is current.
    func fetchBrewUses(_ app: DiscoveredApp, runner: any CommandRunning) async -> [String] {
        guard app.appKind == .brew, let brewPath = managerPath(for: app) else { return [] }
        let command = ManagerCommands.brewUses(brew: brewPath, formula: app.formula)
        guard let output = try? await runner.run(command), output.exitCode == 0 else { return [] }
        return ManagerCommands.parseBrewUses(output.stdout)
    }

    var preparingRemoveUUID: UUID?
    var removeUsesNames: [String] = []
    private var removePrepTask: Task<Void, Never>?

    /// Arm the removal confirmation. For Homebrew, `brew uses` runs
    /// first (behind the button's spinner) so the dialog can warn
    /// about dependents with current data.
    func requestRemoveConfirmation(_ app: DiscoveredApp) {
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew else { return }
        if app.appKind == .brew {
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
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew else { return }
        removeConfirmationUUID = nil
        guard let managerPath = managerPath(for: app) else {
            removeFailure = (app.uuid, "Couldn't find \(app.appKind == .brew ? "brew" : "npm") to remove \(app.name).")
            return
        }
        removeTask = Task { @MainActor in
            if await self.performRemove(app, runner: ProcessCommandRunner(), managerPath: managerPath, onSuccess: { self.scanNow() }) {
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
        guard canRemove(app), app.appKind == .npm || app.appKind == .brew, removingUUID == nil else { return false }
        removingUUID = app.uuid
        if removeFailure?.uuid == app.uuid { removeFailure = nil }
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

    /// Actions that need a selection stay unavailable without one
    /// (the detail pane itself only exists for a selected app).
    var hasSelection: Bool { selection != nil }

    /// Open Finder with the app's own file selected: the bin link for a
    /// symlink entry, the bundle or file itself otherwise. A broken
    /// symlink still reveals its folder, where the dead link sits.
    /// The exact Path field text, ready to paste into a terminal.
    func copyPath(_ app: DiscoveredApp) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(app.path, forType: .string)
    }

    func revealInFinder(_ app: DiscoveredApp) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
    }

    func toggleFavorite(_ app: DiscoveredApp) {
        app.isStarred.toggle()
        try? container.mainContext.save()
    }

    /// Only non-Core apps may ever be removed (M4 gates on this).
    func canRemove(_ app: DiscoveredApp) -> Bool {
        !app.isCore
    }

    /// Recompute Core marking and Homebrew classification from stored
    /// fields, so installs from before either classifier existed get
    /// marked without a rescan.
    func refreshCoreMarking() {
        let context = container.mainContext
        let all = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        var changed = false
        for app in all {
            if app.appKind == .shell {
                let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                if let brew = BrewClassifier.classify(resolvedPath: target) {
                    app.appKind = .brew
                    app.formula = brew.formula
                    if app.version == "—" { app.version = brew.version }
                    changed = true
                }
            }
            let core = CoreClassifier.isCore(name: app.name, kind: app.appKind,
                                             sourceFolder: app.sourceFolder, symlinkTarget: app.symlinkTarget)
            if core != app.isCore {
                app.isCore = core
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    func insertScanned(_ scanned: ScannedApp) {
        container.mainContext.insert(DiscoveredApp(scanned: scanned))
        try? container.mainContext.save()
    }
}
