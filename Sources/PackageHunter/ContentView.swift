import AppKit
import PackageHunterKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]

    var body: some View {
        NavigationSplitView {
            sidebar
        } content: {
            AppList(page: model.sidebar ?? .all)
                .navigationSplitViewColumnWidth(min: 260, ideal: 320)
        } detail: {
            AppDetail()
        }
        .task {
            AgentRouter.model = model
            AgentSocket.listen { AgentRouter.handle($0) }
            SeedData.insertIfRequested(into: model)
            SelfTest.runIfRequested(model: model)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
            model.refreshCoreMarking()
            model.refreshSummaries()
            model.refreshHomepages()
            model.refreshRepositories()
            model.refreshHealth()
            model.scanOnLaunchIfNeeded()
            model.backfillBrewDetailsIfNeeded()
            model.autoCheckUpdatesIfNeeded()
        }
    }

    private var sidebar: some View {
        @Bindable var model = model
        return List(selection: $model.sidebar) {
            ForEach(SidebarSection.allCases, id: \.self) { section in
                Section(section.rawValue) {
                    ForEach(SidebarItem.allCases.filter { $0.section == section }) { page in
                        sidebarRow(page)
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 212)
    }

    @ViewBuilder
    private func sidebarRow(_ page: SidebarItem) -> some View {
        let count = model.pageCount(page, among: apps)
        // The Updates badge draws the eye only when there is work (S-045).
        let badgeAccent = page == .updates && count > 0
        let row = HStack(spacing: Space.sm) {
            Label(page.title, systemImage: page.symbol)
            Spacer(minLength: Space.sm)
            Text("\(count)")
                .font(.caption)
                .fontWeight(badgeAccent ? .semibold : .regular)
                .foregroundStyle(badgeAccent ? Palette.accentText : .secondary)
                .monospacedDigit()
        }
        .tag(page)
        .accessibilityLabel("\(page.title), \(count) apps")
        if let helpText = page.helpText {
            row.help(helpText)
        } else {
            row
        }
    }
}

struct AppList: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    let page: SidebarItem
    // APP_SEARCH pre-fills the field so snapshots can show a search
    // in flight (tools/snap.sh never types).
    @State private var searchText = ProcessInfo.processInfo.environment["APP_SEARCH"] ?? ""
    /// The Table view's own column sort (S-044), seeded from the
    /// stored sort order on first appearance.
    @State private var tableSortOrder: [KeyPathComparator<DiscoveredApp>] =
        [KeyPathComparator(\.name, order: .forward)]
    @State private var didSyncTableSort = false

    private var visible: [DiscoveredApp] {
        model.visibleApps(from: apps, page: page, searchText: searchText)
    }

    /// List title with its row count: "Homebrew · 49" (S-044).
    private var listTitle: String {
        "\(page.title) · \(model.pageCount(page, among: apps))"
    }

    /// The Kind label/column shows only where rows of mixed kinds
    /// appear side by side (S-044); Kind pages already say it.
    private var showsKind: Bool { page == .all || page == .favorites || page == .updates }

    private var tableApps: [DiscoveredApp] {
        visible.sorted(using: tableSortOrder)
    }

    /// Storage page groups (S-045): every found app by Kind,
    /// largest first, with each group's total for its header.
    private var storageGroups: [(kind: AppKind, title: String, total: Int64, apps: [DiscoveredApp])] {
        let order: [(AppKind, String)] = [
            (.app, "Apps"), (.brew, "Homebrew"), (.npm, "npm"),
            (.swiftPackage, "Swift Packages"), (.swift, "Swift Binaries"), (.shell, "Shell"),
        ]
        return order.compactMap { kind, title in
            let group = visible.filter { $0.appKind == kind }
            guard !group.isEmpty else { return nil }
            return (kind, title, group.reduce(Int64(0)) { $0 + $1.sizeBytes }, group)
        }
    }

    @ViewBuilder
    private var storageSections: some View {
        ForEach(storageGroups, id: \.kind) { group in
            Section {
                ForEach(group.apps) { appRow($0) }
            } header: {
                HStack(spacing: Space.sm) {
                    Text(group.title)
                    Spacer(minLength: Space.sm)
                    Text(ByteCountFormatter.string(fromByteCount: group.total, countStyle: .file))
                        .monospacedDigit()
                }
            }
        }
    }

    private var pending: [DiscoveredApp] {
        model.pendingUpdates(among: apps)
    }

    private var pendingTitle: String {
        pending.count == 1 ? "Update 1 package?" : "Update \(pending.count) packages?"
    }

    /// Every pending update with the exact command that will run
    /// for it (S-047), for the Update All confirmation.
    private var pendingMessage: String {
        pending.map { app in
            let command = model.updateCommandDisplay(for: app)
                ?? "Couldn't find \(model.managerName(for: app))"
            return "\(app.name) \(app.version) → \(app.latestVersion)\n\(command)"
        }.joined(separator: "\n\n")
            + "\n\nEach update runs its manager sequentially."
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "No Apps Found" on All Apps, "No npm Apps Found" on a Kind page.
    private var emptyTitle: String {
        page == .all || page == .apps ? "No Apps Found" : "No \(page.title) Apps Found"
    }

    /// Health findings (S-035), search-filtered like the normal list.
    private var healthBroken: [DiscoveredApp] {
        model.brokenLinks(among: apps).filter {
            trimmedSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmedSearch)
                || $0.path.localizedCaseInsensitiveContains(trimmedSearch)
        }
    }

    private var healthShadowed: [(name: String, apps: [DiscoveredApp])] {
        model.shadowedCommands(among: apps).filter {
            trimmedSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmedSearch)
        }
    }

    private var healthUnlinked: [String] {
        model.unlinkedPackagePaths.filter {
            trimmedSearch.isEmpty || $0.localizedCaseInsensitiveContains(trimmedSearch)
        }
    }

    private var healthEmpty: Bool {
        healthBroken.isEmpty && healthShadowed.isEmpty && healthUnlinked.isEmpty
    }

    /// One selectable app row with its context menu — shared by the
    /// normal list and the health findings.
    @ViewBuilder
    private func appRow(_ app: DiscoveredApp) -> some View {
        AppRow(app: app, page: page)
            .tag(app.uuid)
            .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.sm, bottom: Space.xs, trailing: Space.sm))
            .contextMenu { rowContextMenu(app) }
    }

    @ViewBuilder
    private func rowContextMenu(_ app: DiscoveredApp) -> some View {
        if model.selectedUUIDs.count > 1, model.selectedUUIDs.contains(app.uuid) {
            let updatable = model.updatableSelectedApps(among: apps)
            let removable = model.removableSelectedApps(among: apps)
            if !updatable.isEmpty {
                Button("Update \(updatable.count) Selected") {
                    model.requestBatchUpdateConfirmation(among: apps)
                }
            }
            if !removable.isEmpty {
                Button("Remove \(removable.count) Selected…", role: .destructive) {
                    model.requestBatchRemoveConfirmation(among: apps)
                }
            }
            Divider()
        }
        Button("Reveal in Finder") { model.revealInFinder(app) }
        Button("Copy Path") { model.copyPath(app) }
        Button(app.isStarred ? "Remove from Favorites" : "Add to Favorites") {
            model.toggleFavorite(app)
        }
    }

    /// A selection pruned by a page switch or a search falls back to
    /// the first visible row, so the detail pane never shows an app
    /// that is not in the current list.
    private func pruneSelection() {
        model.pruneSelection(visibleUUIDs: visible.map(\.uuid))
    }

    /// The Table alternative (S-044): same rows, sortable columns.
    /// No Installed-date column — no source gives a trustworthy
    /// cross-kind install date (row timestamps are scan-insert times).
    private var tableView: some View {
        // Table selection binds by row ID and supports multiple
        // selection (S-047); convert both ways through the uuids.
        let tableSelection = Binding<Set<DiscoveredApp.ID>>(
            get: { Set(tableApps.filter { model.selectedUUIDs.contains($0.uuid) }.map(\.id)) },
            set: { ids in
                let uuids = Set(tableApps.filter { ids.contains($0.id) }.map(\.uuid))
                model.setSelectedUUIDs(uuids, orderedBy: tableApps.map(\.uuid))
            })
        return Table(tableApps, selection: tableSelection, sortOrder: $tableSortOrder) {
            TableColumn("Name", value: \.name) { app in
                HStack(spacing: Space.sm) {
                    AppIcon(app: app, size: 20)
                    Text(app.name).lineLimit(1)
                    if app.isStarred {
                        Image(systemName: "star.fill")
                            .foregroundStyle(Palette.accentText)
                            .accessibilityLabel("Favorite")
                    }
                }
                .contextMenu { rowContextMenu(app) }
            }
            .width(min: 120, ideal: 200)
            if showsKind {
                TableColumn("Kind", value: \.kind) { app in
                    Text(app.appKind.label)
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 110)
            }
            TableColumn("Version", value: \.version) { app in
                if app.isOutdated {
                    Text("\(app.version) → \(app.latestVersion)")
                        .foregroundStyle(Palette.accentText)
                } else {
                    Text(app.version)
                }
            }
            .width(min: 80, ideal: 120)
            TableColumn("Size", value: \.sizeBytes) { app in
                Text(app.sizeBytes > 0
                    ? ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file)
                    : "—")
                .monospacedDigit()
            }
            .width(min: 60, ideal: 90)
            TableColumn("Status", value: \.statusText) { app in
                Text(app.statusText)
                    .foregroundStyle(app.isOutdated ? Palette.accentText : .secondary)
            }
            .width(min: 80, ideal: 120)
        }
    }

    private func syncTableSort() {
        guard !didSyncTableSort else { return }
        didSyncTableSort = true
        switch model.sortOrder {
        case .size:
            tableSortOrder = [KeyPathComparator(\.sizeBytes, order: .reverse)]
        case .name, .kind:
            tableSortOrder = [KeyPathComparator(\.name, order: .forward)]
        }
    }

    var body: some View {
        @Bindable var model = model
        let listSelection = Binding<Set<UUID>>(
            get: { model.selectedUUIDs },
            set: { model.setSelectedUUIDs($0, orderedBy: visible.map(\.uuid)) })
        return Group {
            if page != .health && page != .storage && model.listViewMode == .table {
                tableView
            } else {
            List(selection: listSelection) {
            if page != .health, let folder = model.sourceFolderFilter {
                HStack(spacing: Space.sm) {
                    Image(systemName: "folder")
                    Text(folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder)
                    Spacer(minLength: Space.sm)
                    Button("Clear") { model.sourceFolderFilter = nil }
                }
                .accessibilityLabel("Showing only apps from \(folder)")
            }
            if page == .storage {
                storageSections
            } else if page == .health {
                if !healthBroken.isEmpty {
                    Section("Broken Links (\(healthBroken.count))") {
                        ForEach(healthBroken) { appRow($0) }
                    }
                }
                if !healthShadowed.isEmpty {
                    Section("Shadowed Commands (\(healthShadowed.count))") {
                        ForEach(healthShadowed.flatMap(\.apps)) { appRow($0) }
                    }
                }
                if !healthUnlinked.isEmpty {
                    Section("Installed, No Command (\(healthUnlinked.count))") {
                        ForEach(healthUnlinked, id: \.self) { path in
                            HStack(spacing: Space.sm) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                Text(path)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(path)
                                Spacer(minLength: Space.sm)
                                Button { model.reveal(path: path) } label: {
                                    Image(systemName: "arrow.up.forward.square")
                                }
                                .buttonStyle(.borderless)
                                .help("Reveal in Finder")
                                .accessibilityLabel("Reveal \(path) in Finder")
                            }
                        }
                    }
                }
            } else {
            if model.isBatchRemoving {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Removing selected… \(model.batchRemoveDoneCount) of \(model.batchRemoveTotalCount)")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    Button("Cancel") { model.cancelBatchRemove() }
                }
                .padding(.vertical, Space.xs)
            }
            if model.isUpdatingAll {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Updating… \(model.updateAllDoneCount) of \(model.updateAllTotalCount)")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    Button("Cancel") { model.cancelUpdateAll() }
                }
                .padding(.vertical, Space.xs)
            }
            if model.isCheckingUpdates {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Checking… \(model.checkDoneCount) of \(model.checkTotalCount)")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    Button("Cancel") { model.cancelUpdateCheck() }
                }
                .padding(.vertical, Space.xs)
            }
            if model.isScanning {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Scanning… \(model.scannedCount) found")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.xs)
            }
            ForEach(visible) { appRow($0) }
            }
            }
            }
        }
        .searchable(text: $searchText, prompt: "Search")
        .onAppear { syncTableSort() }
        .onChange(of: page) { _, _ in pruneSelection() }
        .onChange(of: searchText) { _, _ in pruneSelection() }
        .confirmationDialog(pendingTitle, isPresented: $model.updateAllConfirmation, titleVisibility: .visible) {
            Button("Update All") { model.confirmUpdateAll(among: apps) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingMessage)
        }
        .overlay {
            if !model.isScanning && (visible.isEmpty || (page == .health && healthEmpty)) {
                if !trimmedSearch.isEmpty {
                    ContentUnavailableView {
                        Label("No Apps Match “\(trimmedSearch)”", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Clear Search") { searchText = "" }
                            .buttonStyle(.borderedProminent)
                    }
                } else if page == .health {
                    ContentUnavailableView {
                        Label("No Health Findings", systemImage: page.symbol)
                    } description: {
                        Text("Your links are healthy.")
                    } actions: {
                        Button("Scan Now") { model.scanNow() }
                            .buttonStyle(.borderedProminent)
                    }
                } else if page == .favorites {
                    ContentUnavailableView {
                        Label("No Favorites", systemImage: page.symbol)
                    } description: {
                        Text("Star an app to pin it here.")
                    }
                } else if model.sourceFolderFilter != nil {
                    ContentUnavailableView {
                        Label("No Apps in This Folder", systemImage: "folder")
                    } actions: {
                        Button("Clear") { model.sourceFolderFilter = nil }
                            .buttonStyle(.borderedProminent)
                    }
                } else if page == .updates {
                    ContentUnavailableView {
                        Label("No Updates Available", systemImage: page.symbol)
                    } description: {
                        Text("Everything found is up to date.")
                    } actions: {
                        Button("Check for Updates") { model.checkForUpdates() }
                            .buttonStyle(.borderedProminent)
                        Button("Scan Now") { model.scanNow() }
                    }
                } else {
                    ContentUnavailableView {
                        Label(emptyTitle, systemImage: page.symbol)
                    } description: {
                        Text("PackageHunter scans the folders where npm, shell, and Swift tools install.")
                    } actions: {
                        Button("Scan Now") { model.scanNow() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !model.scanErrorLines.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(model.scanErrorLines, id: \.self) { line in
                        Label(line, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
            }
        }
        .gridArea("apps")
        .navigationTitle(listTitle)
        .toolbar {
            ToolbarItem {
                Button { model.toggleListViewMode() } label: {
                    Image(systemName: model.listViewMode == .list ? "tablecells" : "list.bullet")
                }
                .disabled(page == .health || page == .storage)
                .help(page == .health || page == .storage ? "This page always shows as a list"
                      : (model.listViewMode == .list ? "Show as Table" : "Show as List"))
                .accessibilityLabel(model.listViewMode == .list ? "Show as Table" : "Show as List")
            }
            ToolbarItem {
                Menu {
                    ForEach(SortOrder.allCases) { order in
                        Button { model.sortOrder = order } label: {
                            HStack {
                                Text(order.label)
                                if model.sortOrder == order {
                                    Spacer()
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .help("Sort apps")
                .accessibilityLabel("Sort apps")
            }
            ToolbarItem {
                Button("Check for Updates", systemImage: "arrow.down.circle") { model.checkForUpdates() }
                    .help("Check for updates for npm apps")
                    .disabled(model.isCheckingUpdates || model.isScanning)
            }
            ToolbarItem {
                Button { model.requestUpdateAllConfirmation(among: apps) } label: {
                    Label(pending.isEmpty ? "Update All" : "Update All (\(pending.count))", systemImage: "arrow.down.circle.fill")
                }
                .help(pending.isEmpty ? "No updates available — press Check for Updates first" : "Update \(pending.count) package\(pending.count == 1 ? "" : "s")")
                .disabled(pending.isEmpty || model.updatingUUID != nil || model.isCheckingUpdates || model.isBatchRemoving)
            }
            ToolbarItem {
                Button("Scan Now", systemImage: "arrow.clockwise") { model.scanNow() }
                    .help("Scan the known folders for apps (⌘R)")
                    .disabled(model.isScanning)
            }
        }
    }
}

/// The row's leading icon (S-044): a bundle's real icon, else the
/// Kind's symbol in a fixed tile so rows scan by shape and color.
struct AppIcon: View {
    let app: DiscoveredApp
    var size: CGFloat = 28

    var body: some View {
        if app.entryKind == .appBundle {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: app.symbol)
                .font(.system(size: size * 0.55))
                .foregroundStyle(Palette.accentText)
                .frame(width: size, height: size)
                .background(Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
    }
}

/// The favorite star, visible only while its row is hovered or
/// when favorited (S-044) — the detail pane and context menu always
/// offer it. Hover is tracked by the row, not here: a button cannot
/// be hovered into visibility by aiming at its invisible frame.
struct FavoriteStarButton: View {
    @Environment(AppModel.self) private var model
    let app: DiscoveredApp
    var isVisible: Bool

    private var showsStar: Bool { app.isStarred || isVisible }

    var body: some View {
        Button { model.toggleFavorite(app) } label: {
            Image(systemName: app.isStarred ? "star.fill" : "star")
                .frame(width: Space.xl, height: Space.xl)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Palette.accentText)
        .opacity(showsStar ? 1 : 0)
        .disabled(!showsStar)
        .help(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityLabel(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityHidden(!showsStar)
    }
}

struct AppRow: View {
    let app: DiscoveredApp
    let page: SidebarItem
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The Kind word appears only on mixed pages (S-044) — on a Kind
    /// page it would repeat the page title on every row.
    private var showsKind: Bool { page == .all || page == .favorites || page == .updates }

    var body: some View {
        HStack(spacing: Space.sm) {
            AppIcon(app: app)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(app.name)
                    .lineLimit(1)
                caption
            }
            .accessibilityLabel(accessibilityText)
            Spacer(minLength: Space.sm)
            FavoriteStarButton(app: app, isVisible: hovering)
        }
        .contentShape(Rectangle())
        // onContinuousHover, not onHover: inside a macOS List the
        // table view swallows plain hover tracking, so the star
        // never appeared (the continuous variant is built for
        // scroll/list contexts and recomputes while scrolling).
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active: hovering = true
            case .ended: hovering = false
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: hovering)
    }

    /// Version (or "installed → latest" when outdated), the one-line
    /// summary, then status badges — pinned, dependency-installed,
    /// Core — each as text, never color alone (S-044).
    @ViewBuilder
    private var caption: some View {
        let showPinned = app.appKind == .brew && app.isPinned
        let showDependency = app.appKind == .brew && app.brewDepsFetched && !app.installedOnRequest
        if showsKind || app.version != "—" || !app.summary.isEmpty || showPinned || showDependency || app.isCore
            || (page == .storage && app.sizeBytes > 0) {
            HStack(spacing: Space.xs) {
                if showsKind {
                    Text(app.appKind.label)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if app.isOutdated {
                    Text("\(app.version) → \(app.latestVersion)")
                        .lineLimit(1)
                        .foregroundStyle(Palette.accentText)
                        .fontWeight(.semibold)
                        .layoutPriority(1)
                } else if app.version != "—" {
                    Text(app.version)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if !app.summary.isEmpty {
                    Text(app.summary)
                        .lineLimit(1)
                }
                if showPinned {
                    Label("Pinned", systemImage: "pin.fill")
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if showDependency {
                    Text("Dependency")
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if app.isCore {
                    // Icon only in rows — the detail pane carries the
                    // Core explanation; the word would crowd out the
                    // summary on badge-heavy rows (S-044).
                    Image(systemName: "shield.fill")
                        .foregroundStyle(Palette.accentText)
                        .help("Core app")
                }
                if page == .storage, app.sizeBytes > 0 {
                    // On Storage the size is the point of the row (S-045).
                    Text(ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file))
                        .monospacedDigit()
                        .layoutPriority(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var accessibilityText: String {
        var parts = [app.name, app.appKind.label]
        if app.isOutdated {
            parts.append("update available, \(app.version) to \(app.latestVersion)")
        } else if app.version != "—" {
            parts.append("version \(app.version)")
        }
        if app.isCore { parts.append("Core app") }
        if app.isPinned { parts.append("pinned") }
        if !app.summary.isEmpty { parts.append(app.summary) }
        return parts.joined(separator: ", ")
    }
}

