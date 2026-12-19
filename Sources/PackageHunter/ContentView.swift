import AppKit
import PackageHunterKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]

    var body: some View {
        @Bindable var model = model
        let confirmUpdateApp = apps.first { $0.uuid == model.updateConfirmationUUID }
        let confirmRemoveApp = apps.first { $0.uuid == model.removeConfirmationUUID }
        return NavigationSplitView {
            sidebar
        } content: {
            AppList(page: model.sidebar ?? .all)
                .navigationSplitViewColumnWidth(min: 260, ideal: 320)
        } detail: {
            AppDetail()
        }
        .sheet(isPresented: Binding(
            get: { model.aiInspectorPresented && model.windowWidth < 1180 },
            set: { presented in
                if presented { model.aiInspectorPresented = true }
                else if model.windowWidth < 1180 { model.aiInspectorPresented = false }
            })) {
            AskAIPane()
                .frame(minWidth: 340, idealWidth: 380, maxWidth: 560, minHeight: 480, idealHeight: 620)
                .noInitialFocus()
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
        .overlay(alignment: .top) {
            if model.commandPalettePresented {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.08)
                        .ignoresSafeArea()
                        .onTapGesture { model.commandPalettePresented = false }
                    CommandPaletteView(isPresented: $model.commandPalettePresented,
                                       openSettings: { openSettings() })
                        .padding(.top, Space.xxl)
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: model.commandPalettePresented)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { model.windowWidth = $0 }
        // Window-level single-package confirmations (S-049), so the
        // header bar, context menus, and Package menu all present
        // them regardless of which package the detail pane shows.
        .confirmationDialog(confirmUpdateApp.map { model.updateConfirmationTitle(for: $0) } ?? "Update?",
                            isPresented: Binding(
                                get: { confirmUpdateApp != nil },
                                set: { if !$0 { model.updateConfirmationUUID = nil } }),
                            titleVisibility: .visible) {
            Button("Update Package") {
                if let confirmUpdateApp { model.confirmUpdate(confirmUpdateApp) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let confirmUpdateApp {
                Text(model.updateConfirmationMessage(for: confirmUpdateApp))
            }
        }
        .confirmationDialog(confirmRemoveApp.map { "Remove \($0.name)?" } ?? "Remove?",
                            isPresented: Binding(
                                get: { confirmRemoveApp != nil },
                                set: { if !$0 { model.removeConfirmationUUID = nil } }),
                            titleVisibility: .visible) {
            Button("Remove Package", role: .destructive) {
                if let confirmRemoveApp { model.removeApp(confirmRemoveApp) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let confirmRemoveApp {
                Text(model.removalConfirmationMessage(for: confirmRemoveApp, among: apps))
            }
        }
    }

    private var sidebar: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            List(selection: $model.sidebar) {
                ForEach(SidebarSection.allCases, id: \.self) { section in
                    Section(section.rawValue) {
                        ForEach(SidebarItem.allCases.filter { $0.section == section }) { page in
                            sidebarRow(page)
                        }
                    }
                }
            }
            Divider()
            settingsFooter
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 212)
    }

    /// The always-visible Settings entry (S-062): pinned under
    /// the sidebar list (below Storage) on every page, so the
    /// way into Settings never depends on finding ⌘,.
    private var settingsFooter: some View {
        Button { openSettings() } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: "gearshape")
                    .foregroundStyle(Palette.accentText)
                    .frame(width: Space.xl, alignment: .center)
                    .accessibilityHidden(true)
                Text("Settings")
                Spacer(minLength: Space.sm)
                Text("⌘,")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Settings (⌘,)")
        .accessibilityLabel("Open Settings")
    }

    @ViewBuilder
    private func sidebarRow(_ page: SidebarItem) -> some View {
        let count = model.pageCount(page, among: apps)
        // The Updates badge draws the eye only when there is work (S-045).
        let badgeAccent = page == .updates && count > 0
        // Sidebar icons explicitly take the chosen accent
        // (S-063): the sidebar's own Label styling forces the
        // Mac's system blue and ignores the app tint. The icon
        // column is fixed-width so titles stay aligned.
        // Selected rows sit on the sidebar's neutral highlight,
        // so their icon takes the label color; unselected rows
        // carry the chosen accent.
        let iconColor = model.sidebar == page ? Color.primary : Palette.accentText
        let row = HStack(spacing: Space.sm) {
            if page == .python {
                // No SF snake exists; the drawn mark is the Python glyph.
                SnakeMark(color: iconColor)
                    .frame(width: Space.xl, height: Space.xl)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: page.symbol)
                    .foregroundStyle(iconColor)
                    .frame(width: Space.xl, alignment: .center)
                    .accessibilityHidden(true)
            }
            Text(page.title)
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
    @State private var searchScope: SearchScope = .all
    @FocusState private var searchFocused: Bool
    /// The Table view's own column sort (S-044), seeded from the
    /// stored sort order on first appearance.
    @State private var tableSortOrder: [KeyPathComparator<DiscoveredApp>] =
        [KeyPathComparator(\.name, order: .forward)]
    @State private var didSyncTableSort = false

    private var visible: [DiscoveredApp] {
        model.visibleApps(from: apps, page: page, searchText: searchText, scope: searchScope)
    }

    /// Whether search/scope/filters narrow what's shown (S-048).
    private var isFiltering: Bool {
        !trimmedSearch.isEmpty || searchScope != .all
            || model.hasActiveFilters || model.sourceFolderFilter != nil
    }

    /// List title with its row count: "Homebrew · 49" (S-044); while
    /// filtering it counts shown rows instead (S-048).
    private var listTitle: String {
        if isFiltering && page != .health {
            return "\(page.title) · \(visible.count) shown"
        }
        return "\(page.title) · \(model.pageCount(page, among: apps))"
    }

    private func matchesScope(_ app: DiscoveredApp) -> Bool {
        switch searchScope {
        case .all: true
        case .installed: !app.isBrokenSymlink
        case .outdated: app.isOutdated
        case .favorites: app.isStarred
        }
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
            (.app, "Apps"), (.brew, "Homebrew"), (.npm, "npm"), (.bun, "Bun"), (.rust, "Rust"), (.python, "Python"),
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

    /// Toolbar label tier by measured window width (S-064):
    /// full labels wide, shortened medium, icons+counts narrow.
    private enum ToolbarTier { case wide, medium, narrow }

    private var toolbarTier: ToolbarTier {
        if model.windowWidth >= 1350 { return .wide }
        if model.windowWidth >= 980 { return .medium }
        return .narrow
    }

    private var pending: [DiscoveredApp] {
        model.pendingUpdates(among: apps)
    }

    /// Multi-selection binding for the List (S-047), converting
    /// through the model's uuid set in visible order.
    private var listSelectionBinding: Binding<Set<UUID>> {
        Binding(
            get: { model.selectedUUIDs },
            set: { model.setSelectedUUIDs($0, orderedBy: visible.map(\.uuid)) })
    }

    /// Visible rows under the current grouping (S-048), nil when off.
    private var visibleGroups: [(title: String, apps: [DiscoveredApp])]? {
        model.groupedApps(visible)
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
            matchesScope($0)
                && (trimmedSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmedSearch)
                    || $0.path.localizedCaseInsensitiveContains(trimmedSearch))
        }
    }

    private var healthShadowed: [(name: String, apps: [DiscoveredApp])] {
        model.shadowedCommands(among: apps)
            .map { group in (name: group.name, apps: group.apps.filter { matchesScope($0) }) }
            .filter { !$0.apps.isEmpty }
            .filter {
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

    /// One first-scan placeholder row (S-050).
    @ViewBuilder
    private var skeletonRow: some View {
        HStack(spacing: Space.sm) {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: Space.xs) {
                Capsule()
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 120, height: Space.sm)
                Capsule()
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 80, height: Space.xs)
            }
            Spacer(minLength: Space.sm)
        }
        .padding(.vertical, Space.xs)
        .accessibilityHidden(true)
    }

    /// Grouped sections for the normal list (S-048).
    @ViewBuilder
    private func groupedSections(_ groups: [(title: String, apps: [DiscoveredApp])]) -> some View {
        ForEach(groups, id: \.title) { group in
            Section("\(group.title) (\(group.apps.count))") {
                ForEach(group.apps) { app in
                    appRow(app)
                }
            }
        }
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
        PackageAction.contextItems(for: app, model: model)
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


    /// Empty states for the list (extracted so `body` type-checks).
    @ViewBuilder
    private var emptyState: some View {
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

    /// The list's own controls (S-059): they act on the list, so
    /// they live at the top of the list pane with full labels —
    /// keeping the window toolbar to maintenance actions only.
    @ViewBuilder
    private var listControls: some View {
        if page != .health {
            HStack(spacing: Space.sm) {
                viewModeButton
                filterMenu
                sortMenu
                Spacer(minLength: Space.xs)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    @ViewBuilder
    private var viewModeButton: some View {
        Button { model.toggleListViewMode() } label: {
            Image(systemName: model.listViewMode == .list ? "tablecells" : "list.bullet")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(page == .health || page == .storage)
        .help(page == .health || page == .storage ? "This page always shows as a list"
              : (model.listViewMode == .list ? "Show as Table" : "Show as List"))
        .accessibilityLabel(model.listViewMode == .list ? "Show as Table" : "Show as List")
    }

    @ViewBuilder
    private var filterMenu: some View {
        Menu {
            Toggle("Outdated Only", isOn: Binding(get: { model.filterOutdatedOnly }, set: { model.filterOutdatedOnly = $0 }))
            Toggle("Hide Dependencies", isOn: Binding(get: { model.filterHideDependencies }, set: { model.filterHideDependencies = $0 }))
            Divider()
            ForEach(ListGrouping.allCases) { grouping in
                Button { model.listGrouping = grouping } label: {
                    HStack {
                        Text("Group by \(grouping.title)")
                        if model.listGrouping == grouping {
                            Spacer()
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            if model.hasActiveFilters {
                Divider()
                Button("Clear Filters") { model.clearFilters() }
            }
        } label: {
            Label(model.hasActiveFilters ? "Filter · \(model.activeFilterCount)" : "Filter",
                  systemImage: model.hasActiveFilters
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("Filter and group apps")
        .accessibilityLabel("Filter and group apps\(model.hasActiveFilters ? ", \(model.activeFilterCount) active" : "")")
        .disabled(page == .health)
    }

    @ViewBuilder
    private var sortMenu: some View {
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
            Label("Sort: \(model.sortOrder.label)", systemImage: "arrow.up.arrow.down")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("Sort apps (currently by \(model.sortOrder.label.lowercased()))")
        .accessibilityLabel("Sort apps")
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
            // One grouped glass cluster (S-065): Refresh, Check,
            // and Update together, compact at medium/narrow and
            // fully labeled only when wide. Update carries the
            // accent as tinted text, not a filled pill.
            ToolbarItemGroup(placement: .automatic) {
                Button { model.scanNow() } label: {
                    Label("Refresh List", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .help("Rescan the known folders and rebuild the list (⌘R)")
                .accessibilityLabel("Refresh List")
                .disabled(model.isScanning)
                Button { model.checkForUpdates() } label: {
                    switch toolbarTier {
                    case .wide:
                        Label("Check for Updates", systemImage: "arrow.down.circle")
                            .labelStyle(.titleAndIcon)
                    case .medium, .narrow:
                        Image(systemName: "arrow.down.circle")
                    }
                }
                .help("Ask the package registries for the latest version of each managed package")
                .accessibilityLabel("Check for Updates")
                .disabled(model.isCheckingUpdates || model.isScanning)
                Button { model.requestUpdateAllConfirmation(among: apps) } label: {
                    switch toolbarTier {
                    case .wide:
                        Label(pending.isEmpty ? "Update All" : "Update All (\(pending.count))",
                              systemImage: "arrow.down.circle.fill")
                            .labelStyle(.titleAndIcon)
                    case .medium:
                        Label(pending.isEmpty ? "Update" : "Update (\(pending.count))",
                              systemImage: "arrow.down.circle.fill")
                            .labelStyle(.titleAndIcon)
                    case .narrow:
                        if pending.isEmpty {
                            Image(systemName: "arrow.down.circle.fill")
                        } else {
                            Label("\(pending.count)", systemImage: "arrow.down.circle.fill")
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
                .foregroundStyle(Palette.accentText)
                .help(pending.isEmpty ? "No updates available — press Check for Updates first" : "Update \(pending.count) package\(pending.count == 1 ? "" : "s")")
                .accessibilityLabel(pending.isEmpty ? "Update All" : "Update All, \(pending.count) pending")
                .disabled(pending.isEmpty || model.updatingUUID != nil || model.isCheckingUpdates || model.isBatchRemoving)
            }
            ToolbarItem {
                Button { model.toggleAskAI() } label: {
                    Image(systemName: "sparkles")
                }
                .foregroundStyle(model.aiInspectorPresented ? Palette.accentText : Color.primary)
                .help("Ask AI (⌥⌘I)")
                .accessibilityLabel("Ask AI")
                .disabled(model.selection == nil)
            }
    }


    /// The list/table surface (extracted so `body` type-checks).
    @ViewBuilder
    private var listContent: some View {
Group {
            if page != .health && page != .storage && model.listViewMode == .table {
                tableView
            } else {
            List(selection: listSelectionBinding) {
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
            if model.isScanning && visible.isEmpty {
                // First-scan skeletons (S-050): placeholder rows while
                // the empty store fills; replaced by real rows at the
                // end of the scan. Hidden from VoiceOver.
                ForEach(0..<8, id: \.self) { _ in skeletonRow }
            }
            if let groups = visibleGroups {
                groupedSections(groups)
            } else {
                ForEach(visible) { appRow($0) }
            }
            }
            }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            listControls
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
        // Split into named steps so the compiler type-checks the
        // long modifier chain in pieces.
        let searchableList = listContent
            .searchable(text: $searchText, prompt: "Search")
            .searchScopes($searchScope) {
                Text("All").tag(SearchScope.all)
                Text("Installed").tag(SearchScope.installed)
                Text("Outdated").tag(SearchScope.outdated)
                Text("Favorites").tag(SearchScope.favorites)
            }
            .searchFocused($searchFocused)
        let observedList = searchableList
            .onChange(of: model.searchFocusRequest) { _, newValue in
                if newValue > 0 { searchFocused = true }
            }
            .onChange(of: searchScope) { _, _ in pruneSelection() }
            .onChange(of: model.activeFilterCount) { _, _ in pruneSelection() }
            .onAppear { syncTableSort() }
            .onChange(of: page) { _, _ in pruneSelection() }
            .onChange(of: searchText) { _, _ in pruneSelection() }
        let dialogList = observedList
            .confirmationDialog(pendingTitle, isPresented: $model.updateAllConfirmation, titleVisibility: .visible) {
                Button("Update All") { model.confirmUpdateAll(among: apps) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(pendingMessage)
            }
        return dialogList
        .overlay { emptyState }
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
        .toolbar { listToolbar }
    }
}

/// The Python mark (S-061 follow-up): SF Symbols has no snake,
/// and the full-color emoji broke the accent system every other
/// source icon follows — so the snake is drawn as a bold
/// pictogram (S-curve body, head, forked tongue) and stroked
/// in the caller's color: accent in tiles, label in the sidebar.
struct SnakeMark: View {
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let point: (CGFloat, CGFloat) -> CGPoint = { x, y in
                CGPoint(x: w * x, y: h * y)
            }
            ZStack {
                // Thick S-curve body: low coil rising to the head.
                Path { path in
                    path.move(to: point(0.10, 0.80))
                    path.addCurve(to: point(0.60, 0.52),
                                  control1: point(0.38, 0.92), control2: point(0.62, 0.78))
                    path.addCurve(to: point(0.80, 0.34),
                                  control1: point(0.58, 0.34), control2: point(0.68, 0.26))
                }
                .stroke(color, style: StrokeStyle(lineWidth: w * 0.21, lineCap: .round, lineJoin: .round))
                // Head: a wider oval at the body's end, tilted up.
                Ellipse()
                    .fill(color)
                    .frame(width: w * 0.26, height: h * 0.19)
                    .rotationEffect(.degrees(-18))
                    .position(point(0.82, 0.32)) // grid: ok
                // Forked tongue.
                Path { path in
                    path.move(to: point(0.92, 0.36))
                    path.addLine(to: point(0.98, 0.32))
                    path.move(to: point(0.98, 0.32))
                    path.addLine(to: point(1.0, 0.26))
                    path.move(to: point(0.98, 0.32))
                    path.addLine(to: point(1.0, 0.39))
                }
                .stroke(color, style: StrokeStyle(lineWidth: w * 0.05, lineCap: .round, lineJoin: .round))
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
        } else if app.appKind == .python {
            SnakeMark(color: Palette.accentText)
                .frame(width: size * 0.82, height: size * 0.82)
                .frame(width: size, height: size)
                .background(Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)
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
                    Text(SummaryExtractor.plainText(app.summary))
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
        if !app.summary.isEmpty { parts.append(SummaryExtractor.plainText(app.summary)) }
        return parts.joined(separator: ", ")
    }
}

