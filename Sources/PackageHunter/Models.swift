import AppKit
import Foundation
import SwiftData
import PackageHunterKit

extension Notification.Name {
    /// Posted when the menu-bar item visibility setting changes; the
    /// app delegate syncs the status item to it.
    static let packageHunterMenuBarVisibility = Notification.Name("packageHunterMenuBarVisibility")
}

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
    /// Publisher-written one-paragraph summary, when a local source
    /// has one (manifest, README, brew info). Empty = none known.
    var summary: String = ""
    /// True for a Swift package folder that is a git working tree.
    var isGitRepo: Bool = false
    /// Project homepage URL when a local source publishes one.
    var homepage: String = ""
    /// JSON array of the command paths this package provides
    /// (a Homebrew formula's bin links, S-043). Empty otherwise.
    var executablePathsJSON: String = "[]"
    /// True for a Homebrew cask row; `formula` holds the token.
    var isCask: Bool = false
    /// True once brew itself has been asked for this row's
    /// dependencies, so an empty tree means genuinely none (S-043).
    var brewDepsFetched: Bool = false
    /// `brew pin`ned (S-044); false until brew says otherwise.
    var isPinned: Bool = false
    /// Installed on request vs as a dependency (S-044, brew only);
    /// only meaningful once `brewDepsFetched` is true.
    var installedOnRequest: Bool = true
    /// License, tap, caveats, install time, linked service, and
    /// source repository (S-046 detail pane fields).
    var license: String = ""
    var tap: String = ""
    var caveats: String = ""
    var installedAt: Date?
    var service: String = ""
    var repositoryURL: String = ""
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
        summary = scanned.summary
        homepage = scanned.homepage
        isCask = scanned.isCask
        brewDepsFetched = scanned.brewDepsFetched
        latestVersion = scanned.latestVersion
        isPinned = scanned.isPinned
        installedOnRequest = scanned.installedOnRequest
        license = scanned.license
        tap = scanned.tap
        caveats = scanned.caveats
        installedAt = scanned.installedAt
        service = scanned.service
        repositoryURL = scanned.repositoryURL
        if let data = try? JSONEncoder().encode(scanned.executablePaths),
           let text = String(data: data, encoding: .utf8) {
            executablePathsJSON = text
        }
        isGitRepo = scanned.isGitRepo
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

    /// A newer version is known: npm by semver (S-018), Homebrew by
    /// brew's own outdated flag carried in `latestVersion` (S-044) —
    /// brew versions like `4.1.1_1` are not semver.
    var isOutdated: Bool {
        if appKind == .brew {
            return !latestVersion.isEmpty && latestVersion != version && version != "—"
        }
        return updateAvailable
    }

    /// One-line status for the table's Status column (S-044).
    var statusText: String {
        if isOutdated { return "\(version) → \(latestVersion)" }
        if appKind == .brew, isPinned { return "Pinned" }
        if appKind == .brew, brewDepsFetched, !installedOnRequest { return "Dependency" }
        return ""
    }

    /// The command paths this package provides, decoded from
    /// `executablePathsJSON` (S-043).
    var executablePaths: [String] {
        guard let data = executablePathsJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return decoded
    }

    func setExecutablePaths(_ paths: [String]) {
        if let data = try? JSONEncoder().encode(paths),
           let text = String(data: data, encoding: .utf8) {
            executablePathsJSON = text
        }
    }

    /// This row as a scanner value, for the Kit's health findings.
    var scannedView: ScannedApp {
        ScannedApp(name: name, kind: appKind, path: path, sourceFolder: sourceFolder,
                   entryType: entryKind, symlinkTarget: symlinkTarget, version: version,
                   sizeBytes: sizeBytes, runtimeRequirement: runtimeRequirement,
                   isCore: isCore, formula: formula, isGitRepo: isGitRepo, isStarred: isStarred,
                   summary: summary, homepage: homepage, executablePaths: executablePaths,
                   isCask: isCask, brewDepsFetched: brewDepsFetched, latestVersion: latestVersion,
                   isPinned: isPinned, installedOnRequest: installedOnRequest,
                   license: license, tap: tap, caveats: caveats, installedAt: installedAt,
                   service: service, repositoryURL: repositoryURL)
    }

    /// The browsable homepage: the published homepage, else the
    /// source repository (Swift packages, npm fallback) (S-049).
    var homepageURL: URL? {
        let text = homepage.isEmpty ? repositoryURL : homepage
        guard !text.isEmpty else { return nil }
        return URL(string: text)
    }

    var isBrokenSymlink: Bool {
        entryKind == .symlink && !symlinkTarget.isEmpty
            && !FileManager.default.fileExists(atPath: symlinkTarget)
    }

    var symbol: String {
        switch appKind {
        case .npm: "shippingbox"
        case .bun: "hare"
        case .rust: "gearshape.2"
        case .python: "lizard"
        case .shell: entryKind == .appBundle ? "app.badge" : "terminal"
        case .swift: "swift"
        case .brew: "cup.and.saucer"
        case .app: "app.badge"
        case .swiftPackage: "swift"
        }
    }
}

/// The sidebar's three groups (S-045).
enum SidebarSection: String, CaseIterable {
    case library = "Library"
    case sources = "Sources"
    case maintenance = "Maintenance"
}

/// The sidebar pages, grouped by job: everyday views first, then
/// where packages came from, then housekeeping (S-045). Snapshot
/// mode walks through every case, in this order.
enum SidebarItem: String, CaseIterable, Identifiable {
    // Library
    case all, favorites, updates
    // Sources
    case apps, brew, npm, bun, rust, python, swiftpackages, swift, shell
    // Maintenance
    case health, storage

    var id: String { rawValue }

    var section: SidebarSection {
        switch self {
        case .all, .favorites, .updates: .library
        case .apps, .brew, .npm, .bun, .rust, .python, .swiftpackages, .swift, .shell: .sources
        case .health, .storage: .maintenance
        }
    }

    var title: String {
        switch self {
        case .all: "All Apps"
        case .favorites: "Favorites"
        case .updates: "Updates Available"
        case .npm: AppKind.npm.label
        case .bun: AppKind.bun.label
        case .rust: AppKind.rust.label
        case .python: AppKind.python.label
        case .shell: AppKind.shell.label
        // Not "Swift Packages": those are source checkouts. This page
        // is the installed commands (S-045).
        case .swift: "Swift Binaries"
        case .apps: "Apps"
        case .swiftpackages: "Swift Packages"
        case .brew: AppKind.brew.label
        case .health: "Health"
        case .storage: "Storage"
        }
    }

    /// One-line clarification where a page name alone would mislead
    /// (S-045), shown as the sidebar row's tooltip.
    var helpText: String? {
        switch self {
        case .rust: "Binaries installed with cargo install (~/.cargo/bin)"
        case .python: "Tools installed with uv tool, and Python interpreters (uv/pyenv/mise/asdf)"
        case .swift: "Commands installed with swift package install (~/.swiftpm/bin) — not source packages"
        case .shell: "Scripts and binaries in bin folders that no package manager owns"
        default: nil
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray"
        case .favorites: "star"
        case .updates: "arrow.down.circle.fill"
        case .npm: "shippingbox"
        case .bun: "hare"
        case .rust: "gearshape.2"
        case .python: "lizard"
        case .shell: "terminal"
        case .swift: "swift"
        case .brew: "cup.and.saucer"
        case .health: "exclamationmark.shield"
        case .swiftpackages: "swift"
        case .apps: "app.badge"
        case .storage: "internaldrive"
        }
    }

    /// The Kind this page lists, or nil for pages that span kinds
    /// (All Apps, Favorites, Updates, Storage) or list findings (Health).
    var kind: AppKind? {
        switch self {
        case .all, .favorites, .updates, .health, .storage: nil
        case .npm: .npm
        case .bun: .bun
        case .rust: .rust
        case .python: .python
        case .shell: .shell
        case .swift: .swift
        case .brew: .brew
        case .apps: .app
        case .swiftpackages: .swiftPackage
        }
    }
}

/// List or Table presentation of the same rows (S-044). Stored like
/// the sort order; APP_LIST_TABLE=1 overrides it for snapshots.
enum ListViewMode: String, CaseIterable, Identifiable {
    case list, table

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: "List"
        case .table: "Table"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .table: "tablecells"
        }
    }
}

/// Search-field scopes (S-048), shown when the field is active:
/// All (the page, as-is), Installed (no broken links), Outdated
/// (known newer version), Favorites (starred).
enum SearchScope: String, CaseIterable, Identifiable {
    case all, installed, outdated, favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .installed: "Installed"
        case .outdated: "Outdated"
        case .favorites: "Favorites"
        }
    }
}

/// Optional grouping of the normal list (S-048). None keeps the
/// flat sorted list; Source groups by Kind, Tap by Homebrew tap
/// (other kinds by their Kind).
enum ListGrouping: String, CaseIterable, Identifiable {
    case none, source, tap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .source: "Source"
        case .tap: "Tap"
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

/// One manager operation's live log: the exact command and the
/// output streamed so far (S-047). Shown expandable in the detail
/// pane, keyed to the app it ran on (nil uuid = batch-wide).
struct OperationLog: Identifiable, Equatable {
    let id = UUID()
    var uuid: UUID?
    var title: String
    var command: String
    var output: String = ""
}

/// A transient success/failure notice after an operation (S-047).
struct OperationToast: Identifiable, Equatable {
    let id = UUID()
    var isSuccess: Bool
    var message: String
}

/// App-wide state that menus, toolbars, and views share.
@Observable
final class AppModel {
    let container: ModelContainer
    var sidebar: SidebarItem? = .all
    /// Measured main-window width (S-064), drives toolbar tiers.
    /// Starts at the default window size until first layout.
    var windowWidth: CGFloat = 1100
    /// The primary selected app's stable uuid (not its
    /// PersistentIdentifier, which changes on save and would strand
    /// the selection at rescans). Assigning it selects just that app.
    var selection: UUID? {
        didSet {
            guard !syncingSelection else { return }
            syncingSelection = true
            selectedUUIDs = selection.map { [$0] } ?? []
            syncingSelection = false
        }
    }
    /// Every selected app (⌘/Shift-click multi-select, S-047);
    /// `selection` is the primary one the detail pane leads with.
    var selectedUUIDs: Set<UUID> = [] {
        didSet {
            guard !syncingSelection else { return }
            syncingSelection = true
            if let primary = selection, selectedUUIDs.contains(primary) {
                // keep the primary
            } else {
                selection = selectedUUIDs.first
            }
            syncingSelection = false
        }
    }
    private var syncingSelection = false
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
    var checkTask: Task<Void, Never>?
    var updatingUUID: UUID?
    var updateConfirmationUUID: UUID?
    /// The npm app a one-off update check is asking about, so its
    /// detail pane can show a spinner instead of a dead button (S-047).
    var checkingUpdateUUID: UUID?
    /// Live manager operation state (S-047): expandable log + toast.
    var operationLog: OperationLog?
    var operationToast: OperationToast?
    var operationToastTask: Task<Void, Never>?
    /// Pin/unpin (S-047) progress.
    var pinningUUID: UUID?
    var pinTask: Task<Void, Never>?
    /// Batch update/remove of the multi-selection (S-047).
    var batchUpdateConfirmation = false
    var batchUpdatePendingUUIDs: [UUID] = []
    var batchRemoveConfirmation = false
    var batchRemovePendingUUIDs: [UUID] = []
    var batchRemoveUsesNames: [UUID: [String]] = [:]
    var preparingBatchRemove = false
    var batchRemovePrepTask: Task<Void, Never>?
    var isBatchRemoving = false
    var batchRemoveDoneCount = 0
    var batchRemoveTotalCount = 0
    var batchRemoveTask: Task<Void, Never>?
    /// Update-all (S-033) presentation and progress state.
    var updateAllConfirmation = false
    var updateAllPendingUUIDs: [UUID] = []
    var isUpdatingAll = false
    var updateAllDoneCount = 0
    var updateAllTotalCount = 0
    var updateAllTask: Task<Void, Never>?
    /// User-added scan folders (S-039), persisted as JSON in
    /// defaults. Test/snapshot stores never write the real list.
    var customFolders: [String] = AppModel.loadCustomFolders() {
        didSet {
            if !Store.isOverridden,
               let data = try? JSONEncoder().encode(customFolders) {
                UserDefaults.standard.set(data, forKey: "scan.customFolders")
            }
        }
    }

    private static func loadCustomFolders() -> [String] {
        guard let data = UserDefaults.standard.data(forKey: "scan.customFolders"),
              let folders = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return folders
    }

    func addCustomFolder(_ path: String) {
        let normalized = URL(filePath: path).standardizedFileURL.path
        guard !customFolders.contains(normalized) else { return }
        customFolders.append(normalized)
    }

    func removeCustomFolder(_ path: String) {
        customFolders.removeAll { $0 == path }
    }

    /// Whether the menu-bar item shows (S-037). The delegate owns the
    /// actual status item and panel; these callbacks are its bridge.
    var showMenuBarItem: Bool = UserDefaults.standard.object(forKey: "menubar.show") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showMenuBarItem, forKey: "menubar.show")
            NotificationCenter.default.post(name: .packageHunterMenuBarVisibility, object: self)
        }
    }
    var onQuickSearchOpenMain: (() -> Void)?
    var onQuickSearchClose: (() -> Void)?
    var quickSearchToggle: (() -> Void)?

    /// Installed package dirs with no discovered command (S-035),
    /// recomputed on launch and after every scan.
    var unlinkedPackagePaths: [String] = []
    var updateFailure: (uuid: UUID, message: String)?
    var updateTask: Task<Void, Never>?
    var removeConfirmationUUID: UUID?
    var removingUUID: UUID?
    var removeFailure: (uuid: UUID, message: String)?
    var removeTask: Task<Void, Never>?
    var preparingRemoveUUID: UUID?
    var removeUsesNames: [String] = []
    var removePrepTask: Task<Void, Never>?
    /// The stored sort choice. APP_SORT overrides it for snapshots.
    var sortOrder: SortOrder = SortOrder(rawValue: ProcessInfo.processInfo.environment["APP_SORT"] ?? "") ?? SortOrder(rawValue: UserDefaults.standard.string(forKey: "sort.order") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(sortOrder.rawValue, forKey: "sort.order") }
    }
    /// List vs Table (S-044), stored like the sort order.
    var listViewMode: ListViewMode = ProcessInfo.processInfo.environment["APP_LIST_TABLE"] == "1"
        ? .table
        : (ListViewMode(rawValue: UserDefaults.standard.string(forKey: "list.viewMode") ?? "") ?? .list) {
        didSet { UserDefaults.standard.set(listViewMode.rawValue, forKey: "list.viewMode") }
    }

    func toggleListViewMode() {
        listViewMode = listViewMode == .list ? .table : .list
    }

    // MARK: - Search scope, filters, grouping, palette (S-048)

    /// Set by the ⌘F menu item; the list focuses its search field.
    var searchFocusRequest = 0
    /// The ⌘K command palette overlay (S-048).
    var commandPalettePresented = false

    // MARK: - Ask AI (S-066)

    /// The trailing-inspector Ask AI pane (or its narrow-window
    /// sheet); toggled by ⌥⌘I, the toolbar sparkles, and menus.
    var aiInspectorPresented = false
    /// Ask AI is off until the user enables it in Settings › AI.
    var aiEnabled: Bool = UserDefaults.standard.object(forKey: "ai.enabled") as? Bool ?? false {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(aiEnabled, forKey: "ai.enabled") } }
    }
    var aiProviderKind: AIProviderKind = AIProviderKind(rawValue: UserDefaults.standard.string(forKey: "ai.provider") ?? "") ?? .apple {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(aiProviderKind.rawValue, forKey: "ai.provider") } }
    }
    /// Per-provider model overrides; empty means the kind's default.
    var aiModels: [String: String] = (UserDefaults.standard.data(forKey: "ai.models")
        .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }) ?? [:] {
        didSet {
            if let data = try? JSONEncoder().encode(aiModels) {
                UserDefaults.standard.set(data, forKey: "ai.models")
            }
        }
    }
    /// Base URL for a custom OpenAI-compatible provider.
    var aiCustomBaseURL: String = UserDefaults.standard.string(forKey: "ai.customBaseURL") ?? "" {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(aiCustomBaseURL, forKey: "ai.customBaseURL") } }
    }
    /// The Ask AI inspector's width (S-067): the system divider
    /// drags it between 300 and 720pt, and the choice is
    /// remembered across launches via this stored ideal width.
    var aiPanelWidth: Double = clampedAIPanelWidth(UserDefaults.standard.double(forKey: "ai.panelWidth")) {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(aiPanelWidth, forKey: "ai.panelWidth") } }
    }

    static func clampedAIPanelWidth(_ width: Double) -> Double {
        let stored = width > 0 ? width : 340
        return min(max(stored, 300), 720)
    }
    /// Threads, streaming state, and the typed-answer cache.
    var askAI = AskAIController()

    func requestSearchFocus() {
        searchFocusRequest += 1
    }

    var filterOutdatedOnly: Bool = UserDefaults.standard.object(forKey: "filter.outdatedOnly") as? Bool ?? false {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(filterOutdatedOnly, forKey: "filter.outdatedOnly")
            }
        }
    }
    var filterHideDependencies: Bool = UserDefaults.standard.object(forKey: "filter.hideDependencies") as? Bool ?? false {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(filterHideDependencies, forKey: "filter.hideDependencies")
            }
        }
    }
    var listGrouping: ListGrouping = ListGrouping(rawValue: UserDefaults.standard.string(forKey: "list.grouping") ?? "") ?? .none {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(listGrouping.rawValue, forKey: "list.grouping")
            }
        }
    }

    /// How many filters are on — the Filter button's visible count.
    var activeFilterCount: Int {
        (filterOutdatedOnly ? 1 : 0) + (filterHideDependencies ? 1 : 0)
            + (listGrouping != .none ? 1 : 0)
    }

    var hasActiveFilters: Bool { activeFilterCount > 0 }

    func clearFilters() {
        filterOutdatedOnly = false
        filterHideDependencies = false
        listGrouping = .none
    }

    /// A row's group title under the current grouping (S-048).
    func groupTitle(for app: DiscoveredApp) -> String {
        switch listGrouping {
        case .none:
            return ""
        case .source:
            return app.appKind.label
        case .tap:
            if app.appKind == .brew {
                return app.tap.isEmpty ? "Homebrew" : app.tap
            }
            return app.appKind.label
        }
    }

    /// Visible rows grouped for sectioned display, preserving the
    /// incoming order inside each group; nil when grouping is off.
    func groupedApps(_ apps: [DiscoveredApp]) -> [(title: String, apps: [DiscoveredApp])]? {
        guard listGrouping != .none else { return nil }
        let grouped = Dictionary(grouping: apps, by: { groupTitle(for: $0) })
        return grouped.keys
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { (title: $0, apps: grouped[$0] ?? []) }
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
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let folders = ScanFolder.knownFolders(home: home, customFolders: customFolders)
        startScan(scanFolders: folders, contextFolders: folders, includesBrew: true,
                  home: home, update: .all)
    }

    /// Re-scan only the folders the given apps came from, then replace
    /// just the rows those folders own. Removing an npm package no
    /// longer walks every Applications bundle and project checkout.
    func rescanSources(of apps: [DiscoveredApp], home: URL? = nil,
                       folders providedFolders: [ScanFolder]? = nil) {
        guard !isScanning else { return }
        let home = home ?? URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let allFolders = providedFolders
            ?? ScanFolder.knownFolders(home: home, customFolders: customFolders)
        var targets = ScanFolder.rescanFolders(for: apps.map(\.scannedView), among: allFolders)
        guard !targets.isEmpty else {
            scanNow()
            return
        }
        let existing = (try? container.mainContext.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let owned = existing.filter { row in
            targets.contains { $0.owns(row.scannedView) }
        }
        let needsBrew = apps.contains { $0.appKind == .brew }
            || owned.contains { $0.appKind == .brew }
        if needsBrew {
            // Cask bundles live in /Applications, but brew owns them.
            // Rebuild brew rows from brew's package list and its bin/
            // sbin link folders instead of walking every app bundle.
            targets.removeAll { $0.isApplications }
            let brewSources = Set(existing.filter { $0.appKind == .brew }.map(\.sourceFolder))
                .union(apps.filter { $0.appKind == .brew }.map(\.sourceFolder))
            var addedBrewFolder = false
            for path in brewSources where Self.isBinOrSbinFolder(path) {
                let url = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
                let matches = allFolders.filter {
                    $0.url.standardizedFileURL.path == url.path && !$0.isPackageRoot && !$0.isDerivedData
                }
                for folder in matches {
                    if !targets.contains(folder) { targets.append(folder) }
                    addedBrewFolder = true
                }
                let sibling = url.deletingLastPathComponent()
                    .appending(path: "sbin", directoryHint: .isDirectory)
                for folder in allFolders
                where folder.url.standardizedFileURL.path == sibling.path && !folder.isPackageRoot {
                    if !targets.contains(folder) { targets.append(folder) }
                }
            }
            if !addedBrewFolder {
                for folder in allFolders
                where Self.isBrewPrefixBinOrSbin(folder.url.path) && !folder.isPackageRoot {
                    if !targets.contains(folder) { targets.append(folder) }
                }
            }
        }
        guard !targets.isEmpty else {
            scanNow()
            return
        }
        startScan(scanFolders: targets, contextFolders: allFolders, includesBrew: needsBrew,
                  home: home, update: .targeted(targets: targets, includesBrew: needsBrew))
    }

    private static func isBinOrSbinFolder(_ path: String) -> Bool {
        let name = URL(filePath: path).lastPathComponent
        return name == "bin" || name == "sbin"
    }

    private static func isBrewPrefixBinOrSbin(_ path: String) -> Bool {
        ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin"].contains(path)
    }

    private enum ScanUpdate {
        case all
        case targeted(targets: [ScanFolder], includesBrew: Bool)
    }

    private func startScan(scanFolders: [ScanFolder], contextFolders: [ScanFolder],
                           includesBrew: Bool, home: URL, update: ScanUpdate) {
        isScanning = true
        hasScannedThisLaunch = true
        scannedCount = 0
        scanErrorLines = []
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                [scanFolders, contextFolders, includesBrew, home] in
                // One `brew info --installed` call makes the scan
                // package-shaped (S-043); without a reachable brew
                // the scanner still groups formulae by Cellar target.
                var brewPackages: [BrewInstalledPackage] = []
                if includesBrew,
                   let brew = ManagerCommands.resolveBrew(home: home, sourceFolder: "/opt/homebrew/bin") {
                    let runner = ProcessCommandRunner()
                    var services: [String: String] = [:]
                    if let serviceOutput = try? await runner.run(ManagerCommands.brewServicesCommand(brew: brew)),
                       serviceOutput.exitCode == 0 {
                        services = ManagerCommands.parseBrewServices(Data(serviceOutput.stdout.utf8))
                    }
                    if let output = try? await runner.run(ManagerCommands.brewInstalledCommand(brew: brew)),
                       output.exitCode == 0 {
                        brewPackages = ManagerCommands.parseBrewInstalled(Data(output.stdout.utf8), services: services)
                    }
                }
                return FolderScanner(folders: contextFolders, brewPackages: brewPackages,
                                     enumeratedFolders: scanFolders).scan { count in
                    Task { @MainActor in self.scannedCount = count }
                }
            }.value
            self.finishScan(result, update: update)
        }
    }

    private func finishScan(_ result: ScanResult, update: ScanUpdate) {
        switch update {
        case .all:
            replaceAll(with: result.apps)
        case .targeted(let targets, let includesBrew):
            replaceTargeted(targets: targets, includesBrew: includesBrew, with: result.apps)
        }
        refreshHealth()
        scanErrorLines = result.unreadableFolders.map { "Couldn't read \($0)" }
        scannedCount = result.apps.count
        isScanning = false
        autoCheckUpdatesIfNeeded()
    }

    private func replaceTargeted(targets: [ScanFolder], includesBrew: Bool,
                                 with scanned: [ScannedApp]) {
        let context = container.mainContext
        let existing = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let scannedPaths = Set(scanned.map(\.path))
        var scopedIDs = Set<UUID>()
        for row in existing {
            if (includesBrew && row.appKind == .brew)
                || targets.contains(where: { $0.owns(row.scannedView) })
                || scannedPaths.contains(row.path) {
                scopedIDs.insert(row.uuid)
            }
        }
        replace(existing: existing, scopedIDs: scopedIDs, with: scanned, context: context)
    }

    /// Replace every stored app with a fresh scan. Stars and uuids
    /// survive by path, so the selection (a uuid) keeps pointing at the
    /// same app; if that app vanished, selection falls to the first row
    /// (S-004).
    func replaceAll(with scanned: [ScannedApp]) {
        let context = container.mainContext
        let existing = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        replace(existing: existing, scopedIDs: Set(existing.map(\.uuid)),
                with: scanned, context: context)
    }

    /// Replace only the scoped rows with `scanned`, keeping every other
    /// stored app untouched. Stars, uuids, and user-checked facts
    /// survive by path just as in a full replace.
    private func replace(existing: [DiscoveredApp], scopedIDs: Set<UUID>,
                         with scanned: [ScannedApp], context: ModelContext) {
        let starredByPath = Dictionary(existing.map { ($0.path, $0.isStarred) }, uniquingKeysWith: { first, _ in first })
        let uuidByPath = Dictionary(existing.map { ($0.path, $0.uuid) }, uniquingKeysWith: { first, _ in first })
        // A checked latest version survives rescans (including the
        // rescan right after an update, where it now equals the
        // installed version and correctly reads Up to Date).
        let latestByPath = Dictionary(existing.map { ($0.path, $0.latestVersion) }, uniquingKeysWith: { first, _ in first })
        let summaryByPath = Dictionary(existing.map { ($0.path, $0.summary) }, uniquingKeysWith: { first, _ in first })
        let homepageByPath = Dictionary(existing.map { ($0.path, $0.homepage) }, uniquingKeysWith: { first, _ in first })
        let executablesByPath = Dictionary(existing.map { ($0.path, $0.executablePaths) }, uniquingKeysWith: { first, _ in first })
        let detailsByPath = Dictionary(existing.map { row in
            (row.path, (license: row.license, tap: row.tap, caveats: row.caveats,
                        installedAt: row.installedAt, service: row.service,
                        repositoryURL: row.repositoryURL))
        }, uniquingKeysWith: { first, _ in first })
        let checkedByPath = Dictionary(existing.map { ($0.path, $0.lastCheckedAt) }, uniquingKeysWith: { first, _ in first })
        let selectedUUID = selection
        let unaffected = existing.filter { !scopedIDs.contains($0.uuid) }

        for app in existing where scopedIDs.contains(app.uuid) { context.delete(app) }
        var inserted: [DiscoveredApp] = []
        for item in scanned {
            let app = DiscoveredApp(scanned: item)
            if let starred = starredByPath[item.path] { app.isStarred = starred }
            if let uuid = uuidByPath[item.path] { app.uuid = uuid }
            // npm latests are user-checked facts to carry over; a
            // brew latest is brew's word at scan time (S-044), so a
            // rescan that no longer finds it outdated must clear it.
            if (item.kind == .npm || item.kind == .bun), let latest = latestByPath[item.path], !latest.isEmpty {
                app.latestVersion = latest
            }
            if app.summary.isEmpty, let keptSummary = summaryByPath[item.path], !keptSummary.isEmpty {
                app.summary = keptSummary
            }
            if app.homepage.isEmpty, let keptHomepage = homepageByPath[item.path], !keptHomepage.isEmpty {
                app.homepage = keptHomepage
            }
            if app.executablePaths.isEmpty, let keptExecutables = executablesByPath[item.path], !keptExecutables.isEmpty {
                app.setExecutablePaths(keptExecutables)
            }
            if let kept = detailsByPath[item.path] {
                if app.license.isEmpty { app.license = kept.license }
                if app.tap.isEmpty { app.tap = kept.tap }
                if app.caveats.isEmpty { app.caveats = kept.caveats }
                if app.installedAt == nil { app.installedAt = kept.installedAt }
                if app.service.isEmpty { app.service = kept.service }
                if app.repositoryURL.isEmpty { app.repositoryURL = kept.repositoryURL }
            }
            if let checked = checkedByPath[item.path] { app.lastCheckedAt = checked }
            // A brew-backed scan just asked brew: its row is checked now.
            if item.kind == .brew && item.brewDepsFetched { app.lastCheckedAt = .now }
            context.insert(app)
            inserted.append(app)
        }
        try? context.save()

        let allUUIDs = unaffected.map(\.uuid) + inserted.map(\.uuid)
        let surviving = selectedUUIDs.intersection(Set(allUUIDs))
        if !surviving.isEmpty {
            setSelectedUUIDs(surviving, orderedBy: allUUIDs)
        } else if let selectedUUID, allUUIDs.contains(selectedUUID) {
            selection = selectedUUID
        } else {
            selection = unaffected.first?.uuid ?? inserted.first?.uuid
        }
    }

    /// The apps a page shows: the page's own filtering, then the search
    /// text (substring, case-insensitive). One funnel for the list, so
    /// pages, search, and (later) sorting and favorites agree.
    /// Whether an app belongs on a page — the one definition the
    /// list, the sidebar counts, and the list title all share (S-044).
    /// GUI bundles live on their own Apps page, kept apart from the
    /// found commands (S-036) — including cask bundles, merged into
    /// one row, listed on both pages (S-043).
    func isOnPage(_ app: DiscoveredApp, page: SidebarItem) -> Bool {
        switch page {
        case .all:
            return app.appKind != .app && app.appKind != .swiftPackage
                && !(app.isCask && app.entryKind == .appBundle)
        case .apps:
            return app.appKind == .app || (app.isCask && app.entryKind == .appBundle)
        case .favorites:
            return app.isStarred
        case .updates:
            // The smart page (S-045): checked npm updates plus
            // brew-reported outdated, in one place.
            return app.isOutdated
        case .health, .storage:
            return false
        default:
            return page.kind.map { app.appKind == $0 } ?? false
        }
    }

    /// The count a sidebar row and the list title show (S-044).
    /// Health counts findings, not apps; Storage counts everything.
    func pageCount(_ page: SidebarItem, among apps: [DiscoveredApp]) -> Int {
        switch page {
        case .health:
            return brokenLinks(among: apps).count
                + shadowedCommands(among: apps).count
                + unlinkedPackagePaths.count
        case .storage:
            return apps.count
        default:
            return apps.filter { isOnPage($0, page: page) }.count
        }
    }

    /// Apps with a newer version known, by name — Updates page order.
    func outdatedApps(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        apps.filter(\.isOutdated)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func visibleApps(from apps: [DiscoveredApp], page: SidebarItem, searchText: String,
                     scope: SearchScope = .all) -> [DiscoveredApp] {
        var result = (page == .health || page == .storage) ? apps : apps.filter { isOnPage($0, page: page) }
        switch scope {
        case .all:
            break
        case .installed:
            // Found means present at scan time; a broken symlink
            // target is the one "not actually installed" signal.
            result = result.filter { !$0.isBrokenSymlink }
        case .outdated:
            result = result.filter(\.isOutdated)
        case .favorites:
            result = result.filter(\.isStarred)
        }
        if filterOutdatedOnly {
            result = result.filter(\.isOutdated)
        }
        if filterHideDependencies {
            // Brew rows brew reported as installed-as-dependency (S-044).
            result = result.filter {
                !($0.appKind == .brew && $0.brewDepsFetched && !$0.installedOnRequest)
            }
        }
        if let folder = sourceFolderFilter {
            result = result.filter { $0.sourceFolder == folder }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        if page == .storage {
            // Storage is always largest-first (S-045); the groups in
            // the list render from this same order.
            return result.sorted {
                $0.sizeBytes != $1.sizeBytes
                    ? $0.sizeBytes > $1.sizeBytes
                    : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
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

    /// Actions that need a selection stay unavailable without one
    /// (the detail pane itself only exists for a selected app).
    var hasSelection: Bool { selection != nil }

    /// Set the whole multi-selection at once, choosing the primary
    /// by the visible order (the row the user clicked/shift-clicked
    /// to), never by Set iteration order (S-047).
    func setSelectedUUIDs(_ uuids: Set<UUID>, orderedBy visibleOrder: [UUID]) {
        syncingSelection = true
        selectedUUIDs = uuids
        selection = visibleOrder.first { uuids.contains($0) } ?? uuids.first
        syncingSelection = false
    }

    func clearSelection() {
        setSelectedUUIDs([], orderedBy: [])
    }

    /// Prune the selection to what a page/search still shows,
    /// falling back to the first visible row (S-047).
    func pruneSelection(visibleUUIDs: [UUID]) {
        let visible = Set(visibleUUIDs)
        var kept = selectedUUIDs.intersection(visible)
        if kept.isEmpty, let first = visibleUUIDs.first { kept = [first] }
        setSelectedUUIDs(kept, orderedBy: visibleUUIDs)
    }

    /// The selected apps, by name — the batch operations' input.
    func selectedApps(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        apps.filter { selectedUUIDs.contains($0.uuid) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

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
        reveal(path: app.path)
    }

    /// The primary selected app, for menu-bar commands (S-049).
    func selectedApp() -> DiscoveredApp? {
        guard let selection else { return nil }
        let context = container.mainContext
        return ((try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? [])
            .first { $0.uuid == selection }
    }

    func openHomepage(_ app: DiscoveredApp) {
        if let url = app.homepageURL {
            NSWorkspace.shared.open(url)
        }
    }

    func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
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
    /// marked without a rescan. Also collapses pre-S-043 per-binary
    /// brew rows into one row per formula at its Cellar path.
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
            // Stored summaries from before plain-text cleaning
            // (S-055) lose any raw Markdown markers on launch, so
            // every surface shows plain text without a rescan.
            if !app.summary.isEmpty {
                let cleaned = SummaryExtractor.plainText(app.summary)
                if cleaned != app.summary {
                    app.summary = cleaned
                    changed = true
                }
            }
        }
        // Collapse legacy one-row-per-binary brew rows (S-043): the
        // keeper takes the formula's name and Cellar path, every old
        // row's path becomes an executable it provides, and stars,
        // summaries, and the selection survive on the keeper.
        let brewRows = all.filter { $0.appKind == .brew && !$0.formula.isEmpty && !$0.isCask }
        for (formula, rows) in Dictionary(grouping: brewRows, by: \.formula) {
            guard let info = rows.compactMap({ BrewClassifier.classify(
                resolvedPath: $0.symlinkTarget.isEmpty ? $0.path : $0.symlinkTarget) }).first else { continue }
            if rows.count == 1, rows[0].path == info.cellarPath, rows[0].entryKind == .packageFolder { continue }
            let keeper = rows.first { $0.path == info.cellarPath } ?? rows[0]
            var executables: [String] = []
            for row in rows {
                for path in (row.executablePaths.isEmpty ? [row.path] : row.executablePaths)
                where path != info.cellarPath && !executables.contains(path) {
                    executables.append(path)
                }
            }
            if let kept = rows.first(where: { !$0.summary.isEmpty })?.summary { keeper.summary = kept }
            if let kept = rows.first(where: { !$0.homepage.isEmpty })?.homepage { keeper.homepage = kept }
            keeper.isStarred = rows.contains { $0.isStarred }
            keeper.name = formula
            keeper.path = info.cellarPath
            keeper.entryType = EntryType.packageFolder.rawValue
            keeper.symlinkTarget = ""
            if keeper.version == "—" { keeper.version = info.version }
            keeper.setExecutablePaths(executables.sorted())
            keeper.isCore = CoreClassifier.isCore(name: formula, kind: .brew,
                                                  sourceFolder: keeper.sourceFolder, symlinkTarget: "")
            syncingSelection = true
            for row in rows where row !== keeper {
                if selectedUUIDs.contains(row.uuid) {
                    selectedUUIDs.remove(row.uuid)
                    selectedUUIDs.insert(keeper.uuid)
                }
                if selection == row.uuid { selection = keeper.uuid }
                context.delete(row)
            }
            syncingSelection = false
            changed = true
        }
        // Collapse legacy per-bin npm/Bun rows into one grouped row
        // per package folder (S-053), mirroring the brew collapse
        // above. Links whose folder is gone stay individual rows so
        // broken-link health findings keep working.
        let npmRows = all.filter { $0.appKind == .npm || $0.appKind == .bun }
        let npmGrouped = Dictionary(grouping: npmRows) { row -> String? in
            let probe = row.symlinkTarget.isEmpty ? row.path : row.symlinkTarget
            guard let folder = ManagerCommands.packageFolder(forPath: probe),
                  FileManager.default.fileExists(atPath: folder) else { return nil }
            return folder
        }
        for (folderOpt, rows) in npmGrouped {
            guard let folder = folderOpt else { continue }
            if rows.count == 1, rows[0].path == folder, rows[0].entryKind == .packageFolder { continue }
            let keeper = rows.first { $0.path == folder } ?? rows[0]
            let anyTarget = rows.compactMap { $0.symlinkTarget.isEmpty ? nil : $0.symlinkTarget }.first ?? ""
            var executables: [String] = []
            for row in rows {
                for path in (row.executablePaths.isEmpty ? [row.path] : row.executablePaths)
                where path != folder && !executables.contains(path) {
                    executables.append(path)
                }
            }
            if keeper.summary.isEmpty, let kept = rows.first(where: { !$0.summary.isEmpty })?.summary { keeper.summary = kept }
            if keeper.homepage.isEmpty, let kept = rows.first(where: { !$0.homepage.isEmpty })?.homepage { keeper.homepage = kept }
            if keeper.license.isEmpty, let kept = rows.first(where: { !$0.license.isEmpty })?.license { keeper.license = kept }
            if keeper.repositoryURL.isEmpty, let kept = rows.first(where: { !$0.repositoryURL.isEmpty })?.repositoryURL { keeper.repositoryURL = kept }
            if keeper.latestVersion.isEmpty, let kept = rows.first(where: { !$0.latestVersion.isEmpty })?.latestVersion { keeper.latestVersion = kept }
            if keeper.lastCheckedAt == nil, let kept = rows.first(where: { $0.lastCheckedAt != nil })?.lastCheckedAt { keeper.lastCheckedAt = kept }
            keeper.isStarred = rows.contains { $0.isStarred }
            keeper.path = folder
            keeper.entryType = EntryType.packageFolder.rawValue
            keeper.symlinkTarget = ""
            keeper.setExecutablePaths(executables.sorted())
            keeper.isCore = CoreClassifier.isCore(name: keeper.name, kind: keeper.appKind,
                                                  sourceFolder: keeper.sourceFolder, symlinkTarget: anyTarget)
            syncingSelection = true
            for row in rows where row !== keeper {
                if selectedUUIDs.contains(row.uuid) {
                    selectedUUIDs.remove(row.uuid)
                    selectedUUIDs.insert(keeper.uuid)
                }
                if selection == row.uuid { selection = keeper.uuid }
                context.delete(row)
            }
            syncingSelection = false
            changed = true
        }
        if changed { try? context.save() }
    }

    // MARK: - Health (S-035)

    func brokenLinks(among apps: [DiscoveredApp]) -> [DiscoveredApp] {
        let brokenPaths = Set(HealthFindings.brokenLinks(among: apps.map(\.scannedView)).map(\.path))
        return apps.filter { brokenPaths.contains($0.path) }
    }

    func shadowedCommands(among apps: [DiscoveredApp]) -> [(name: String, apps: [DiscoveredApp])] {
        HealthFindings.shadowedCommands(among: apps.map(\.scannedView)).map { group in
            (name: group.name, apps: apps.filter { group.apps.map(\.path).contains($0.path) }
                .sorted { $0.path < $1.path })
        }
    }

    /// Recompute installed-but-unlinked package dirs from the current
    /// rows and the real Cellar/node_modules folders beside the known
    /// bin folders.
    func refreshHealth() {
        let context = container.mainContext
        let apps = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        var discovered: Set<String> = []
        for app in apps {
            let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
            switch app.appKind {
            case .brew:
                if let info = BrewClassifier.classify(resolvedPath: target) {
                    discovered.insert(info.cellarPath)
                }
            case .npm, .bun:
                if let folder = ManagerCommands.packageFolder(forPath: target) {
                    discovered.insert(folder)
                }
            case .shell, .swift, .app, .swiftPackage, .rust, .python:
                break
            }
        }
        unlinkedPackagePaths = HealthFindings.unlinkedPackagePaths(
            knownFolders: ScanFolder.knownFolders(home: URL(filePath: NSHomeDirectory()), customFolders: customFolders),
            discoveredPackageFolders: discovered
        )
    }

    // MARK: - Summary (S-041)

    var summaryLoadingUUID: UUID?
    /// Set while a dependencies-only brew fetch runs, so the pane
    /// can say so without hiding a summary it already has (S-043).
    var brewDepsLoadingUUID: UUID?

    /// Homebrew descriptions, homepages, and dependencies come from
    /// `brew info`, fetched lazily when a brew app is selected (rows
    /// a scan built from brew's installed list already have all
    /// three) and stored on the row thereafter.
    func fetchBrewSummary(_ app: DiscoveredApp, runner: any CommandRunning = ProcessCommandRunner()) async {
        guard app.appKind == .brew, summaryLoadingUUID == nil, brewDepsLoadingUUID == nil,
              app.summary.isEmpty || app.homepage.isEmpty || !app.brewDepsFetched
                || app.license.isEmpty || app.tap.isEmpty,
              let brewPath = managerPath(for: app) else { return }
        if app.summary.isEmpty { summaryLoadingUUID = app.uuid }
        if !app.brewDepsFetched { brewDepsLoadingUUID = app.uuid }
        let command = ManagerCommands.brewInfoCommand(brew: brewPath, formula: app.formula, isCask: app.isCask)
        if let output = try? await runner.run(command), output.exitCode == 0 {
            let parsed = ManagerCommands.parseBrewInfo(Data(output.stdout.utf8))
            if let desc = parsed.desc, app.summary.isEmpty { app.summary = desc }
            if let homepage = parsed.homepage, app.homepage.isEmpty { app.homepage = homepage }
            if parsed.outdated, !parsed.latestVersion.isEmpty { app.latestVersion = parsed.latestVersion }
            app.isPinned = parsed.pinned
            if let onRequest = parsed.installedOnRequest { app.installedOnRequest = onRequest }
            if app.license.isEmpty { app.license = parsed.license }
            if app.tap.isEmpty { app.tap = parsed.tap }
            if app.caveats.isEmpty { app.caveats = parsed.caveats }
            if let installedAt = parsed.installedAt, app.installedAt == nil { app.installedAt = installedAt }
            app.lastCheckedAt = .now
            if !parsed.dependencies.isEmpty, app.dependencyTree.isEmpty {
                if let data = try? JSONEncoder().encode(parsed.dependencies),
                   let text = String(data: data, encoding: .utf8) {
                    app.dependenciesJSON = text
                    app.cachedDependencyTree = nil
                    app.cachedDependencyNames = nil
                }
            }
            app.brewDepsFetched = true
            try? container.mainContext.save()
        }
        summaryLoadingUUID = nil
        brewDepsLoadingUUID = nil
    }

    func requestBrewSummary(_ app: DiscoveredApp) {
        guard app.appKind == .brew,
              app.summary.isEmpty || app.homepage.isEmpty || !app.brewDepsFetched
                || app.license.isEmpty || app.tap.isEmpty else { return }
        Task { @MainActor in await self.fetchBrewSummary(app) }
    }

    // MARK: - Detail fields backfill (S-046)

    /// True in self-test or snapshot runs: no automatic network or
    /// brew calls, so captures stay deterministic.
    static var isAutomatedRun: Bool {
        SelfTest.requested || ProcessInfo.processInfo.environment["APP_SNAPSHOT"] != nil
    }

    /// Auto-check stale npm apps on launch and after scans (S-046).
    /// `performCheck` respects the hour cache, so this never hammers
    /// the registry.
    func autoCheckUpdatesIfNeeded() {
        guard !Self.isAutomatedRun, !isCheckingUpdates else { return }
        checkForUpdates()
    }

    /// Fill S-046 fields (license, tap, caveats, install date, service,
    /// license etc.) on brew rows stored before those existed — one
    /// `brew info --installed` + `brew services list` call, no rescan.
    func backfillBrewDetailsIfNeeded() {
        guard !Self.isAutomatedRun else { return }
        let context = container.mainContext
        let rows = ((try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? [])
            .filter { $0.appKind == .brew }
        guard rows.contains(where: { $0.tap.isEmpty || $0.installedAt == nil || !$0.brewDepsFetched }),
              let brewPath = ManagerCommands.resolveBrew(
                home: URL(filePath: NSHomeDirectory()), sourceFolder: "/opt/homebrew/bin") else { return }
        Task { @MainActor in
            _ = await self.performBrewBackfill(runner: ProcessCommandRunner(), brewPath: brewPath)
        }
    }

    /// Merge one brew installed/services answer into stored brew rows.
    /// Returns how many rows were updated (S-046).
    @discardableResult
    func performBrewBackfill(runner: any CommandRunning, brewPath: String) async -> Int {
        var services: [String: String] = [:]
        if let serviceOutput = try? await runner.run(ManagerCommands.brewServicesCommand(brew: brewPath)),
           serviceOutput.exitCode == 0 {
            services = ManagerCommands.parseBrewServices(Data(serviceOutput.stdout.utf8))
        }
        guard let output = try? await runner.run(ManagerCommands.brewInstalledCommand(brew: brewPath)),
              output.exitCode == 0 else { return 0 }
        let packages = ManagerCommands.parseBrewInstalled(Data(output.stdout.utf8), services: services)
        guard !packages.isEmpty else { return 0 }
        let context = container.mainContext
        let rows = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        let brewRows = rows.filter { $0.appKind == .brew }
        var updated = 0
        for package in packages {
            for row in brewRows where row.formula == package.name && row.isCask == package.isCask {
                if row.summary.isEmpty { row.summary = package.summary }
                if row.homepage.isEmpty { row.homepage = package.homepage }
                row.license = package.license
                row.tap = package.tap
                row.caveats = package.caveats
                row.installedAt = package.installedAt
                row.service = package.service
                row.latestVersion = package.latestVersion
                row.isPinned = package.pinned
                row.installedOnRequest = package.installedOnRequest
                if !package.dependencies.isEmpty || !row.brewDepsFetched {
                    if let data = try? JSONEncoder().encode(package.dependencies),
                       let text = String(data: data, encoding: .utf8) {
                        row.dependenciesJSON = text
                        row.cachedDependencyTree = nil
                        row.cachedDependencyNames = nil
                    }
                }
                row.brewDepsFetched = true
                row.lastCheckedAt = .now
                updated += 1
            }
        }
        if updated > 0 { try? context.save() }
        return updated
    }

    /// Backfill repository URLs (npm `repository`, Swift package
    /// origin remote) and npm licenses for rows stored before S-046.
    func refreshRepositories() {
        let context = container.mainContext
        let apps = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        var changed = false
        for app in apps where app.repositoryURL.isEmpty || ((app.appKind == .npm || app.appKind == .bun) && app.license.isEmpty) {
            let computedRepository: String
            let computedLicense: String
            switch app.appKind {
            case .npm, .bun:
                let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                if let folder = ManagerCommands.packageFolder(forPath: target) {
                    let folderURL = URL(filePath: folder)
                    computedRepository = FolderScanner.npmRepository(packageFolder: folderURL)
                    computedLicense = FolderScanner.npmLicense(packageFolder: folderURL)
                } else {
                    computedRepository = ""
                    computedLicense = ""
                }
            case .swiftPackage:
                computedRepository = FolderScanner.gitRemoteHomepage(at: URL(filePath: app.path)) ?? ""
                computedLicense = ""
            default:
                computedRepository = ""
                computedLicense = ""
            }
            if app.repositoryURL.isEmpty, !computedRepository.isEmpty {
                app.repositoryURL = computedRepository
                changed = true
            }
            if app.license.isEmpty, !computedLicense.isEmpty {
                app.license = computedLicense
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    /// Fill in summaries for rows stored before summaries existed
    /// (or refreshed from disk), recomputed from stored fields the
    /// same way the scanner computes them — no rescan needed.
    func refreshSummaries() {
        let context = container.mainContext
        let apps = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        var changed = false
        for app in apps where app.summary.isEmpty {
            let computed: String
            switch app.appKind {
            case .npm, .bun:
                let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                if let folder = ManagerCommands.packageFolder(forPath: target) {
                    let folderURL = URL(filePath: folder)
                    let description = FolderScanner.npmDescription(packageFolder: folderURL)
                    computed = description.isEmpty ? FolderScanner.readmeSummary(in: folderURL) : description
                } else {
                    computed = ""
                }
            case .swiftPackage:
                computed = FolderScanner.readmeSummary(in: URL(filePath: app.path))
            case .shell where app.entryKind == .script:
                computed = FolderScanner.scriptSummary(at: URL(filePath: app.path))
            default:
                computed = ""
            }
            if !computed.isEmpty {
                app.summary = computed
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    /// Backfill homepages for rows stored before they were computed,
    /// from the same local sources the scanner uses (S-042).
    /// Homebrew homepages arrive with the lazy desc fetch instead.
    func refreshHomepages() {
        let context = container.mainContext
        let apps = (try? context.fetch(FetchDescriptor<DiscoveredApp>())) ?? []
        var changed = false
        for app in apps where app.homepage.isEmpty {
            let computed: String
            switch app.appKind {
            case .npm, .bun:
                let target = app.symlinkTarget.isEmpty ? app.path : app.symlinkTarget
                if let folder = ManagerCommands.packageFolder(forPath: target) {
                    computed = FolderScanner.npmHomepage(packageFolder: URL(filePath: folder))
                } else {
                    computed = ""
                }
            case .swiftPackage:
                let dir = URL(filePath: app.path)
                computed = FolderScanner.gitRemoteHomepage(at: dir) ?? FolderScanner.readmeHomepage(in: dir) ?? ""
            case .shell where app.entryKind == .script:
                computed = FolderScanner.scriptHomepage(at: URL(filePath: app.path))
            default:
                computed = ""
            }
            if !computed.isEmpty {
                app.homepage = computed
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
