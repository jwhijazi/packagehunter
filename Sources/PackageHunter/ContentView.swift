import PackageHunterKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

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
            SeedData.insertIfRequested(into: model)
            SelfTest.runIfRequested(model: model)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
            model.refreshCoreMarking()
            model.scanOnLaunchIfNeeded()
        }
    }

    private var sidebar: some View {
        @Bindable var model = model
        return List(SidebarItem.allCases, selection: $model.sidebar) { page in
            Label(page.title, systemImage: page.symbol)
                .tag(page)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 212)
    }
}

struct AppList: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    let page: SidebarItem
    // APP_SEARCH pre-fills the field so snapshots can show a search
    // in flight (tools/snap.sh never types).
    @State private var searchText = ProcessInfo.processInfo.environment["APP_SEARCH"] ?? ""

    private var visible: [DiscoveredApp] {
        model.visibleApps(from: apps, page: page, searchText: searchText)
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "No Apps Found" on All Apps, "No npm Apps Found" on a Kind page.
    private var emptyTitle: String {
        page == .all ? "No Apps Found" : "No \(page.title) Apps Found"
    }

    /// A selection pruned by a page switch or a search falls back to
    /// the first visible row, so the detail pane never shows an app
    /// that is not in the current list.
    private func pruneSelection() {
        guard !visible.contains(where: { $0.uuid == model.selection }) else { return }
        model.selection = visible.first?.uuid
    }

    var body: some View {
        @Bindable var model = model
        return List(selection: $model.selection) {
            if let folder = model.sourceFolderFilter {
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
            ForEach(visible) { app in
                AppRow(app: app)
                    .tag(app.uuid)
                    .contextMenu {
                        Button("Reveal in Finder") { model.revealInFinder(app) }
                        Button("Copy Path") { model.copyPath(app) }
                        Button(app.isStarred ? "Remove from Favorites" : "Add to Favorites") {
                            model.toggleFavorite(app)
                        }
                    }
            }
        }
        .searchable(text: $searchText, prompt: "Search")
        .onChange(of: page) { _, _ in pruneSelection() }
        .onChange(of: searchText) { _, _ in pruneSelection() }
        .overlay {
            if !model.isScanning && visible.isEmpty {
                if !trimmedSearch.isEmpty {
                    ContentUnavailableView {
                        Label("No Apps Match “\(trimmedSearch)”", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Clear Search") { searchText = "" }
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
        .navigationTitle(page.title)
        .toolbar {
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
                Button("Scan Now", systemImage: "arrow.clockwise") { model.scanNow() }
                    .help("Scan the known folders for apps (⌘R)")
                    .disabled(model.isScanning)
            }
        }
    }
}

struct AppRow: View {
    @Environment(AppModel.self) private var model
    let app: DiscoveredApp

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: app.symbol)
                .foregroundStyle(Palette.accentText)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(app.name)
                HStack(spacing: Space.xs) {
                    Text(app.appKind.label)
                    if app.isCore {
                        Text("·")
                        Label("Core", systemImage: "shield.fill")
                            .foregroundStyle(Palette.accentText)
                            .fontWeight(.semibold)
                    }
                    if app.updateAvailable {
                        Text("·")
                        Text("Update Available")
                            .foregroundStyle(Palette.accentText)
                            .fontWeight(.semibold)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityLabel("\(app.name), \(app.appKind.label)\(app.isCore ? ", Core app" : "")\(app.updateAvailable ? ", Update Available" : "")")
            Spacer(minLength: Space.sm)
            Button { model.toggleFavorite(app) } label: {
                Image(systemName: app.isStarred ? "star.fill" : "star")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Palette.accentText)
            .help(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
        }
    }
}

struct AppDetail: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]

    var body: some View {
        if let app = apps.first(where: { $0.uuid == model.selection }) {
            let dependents = model.usedBy(app, among: apps)
            Form {
                Section {
                    LabeledContent("Kind") { Text(app.appKind.label) }
                    if app.isCore {
                        Label("Core app — PackageHunter won't remove it. Update it with its own manager.", systemImage: "shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Path") {
                        Text(app.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(app.path)
                    }
                    LabeledContent("Source Folder") {
                        Button { model.sourceFolderFilter = app.sourceFolder } label: {
                            Text(app.sourceFolder)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .buttonStyle(.plain)
                        .help("Show only apps from this folder")
                        .accessibilityLabel("Show only apps from this folder")
                    }
                    LabeledContent("Entry Type") { Text(app.entryKind.label) }
                    if app.entryKind == .symlink {
                        LabeledContent("Symlink Target") {
                            Text(app.symlinkTarget)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(app.symlinkTarget)
                        }
                    }
                    if app.isBrokenSymlink {
                        Label("Symlink target is missing", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Version") { Text(app.version) }
                    LabeledContent("Latest Version") {
                        Text(app.latestVersion.isEmpty ? "Not checked" : app.latestVersion)
                    }
                    if app.updateAvailable {
                        Label("Update Available", systemImage: "arrow.up.circle")
                            .font(.caption)
                            .foregroundStyle(Palette.accentText)
                    }
                    LabeledContent("Size on Disk") {
                        if app.sizeBytes > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file))
                        } else {
                            Text("—").help("Size couldn't be read")
                        }
                    }
                    if !app.runtimeRequirement.isEmpty {
                        LabeledContent("Needs") { Text(app.runtimeRequirement) }
                    }
                }
                Section("Actions") {
                    if app.appKind == .npm {
                        if model.updatingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Updating \(app.name)…")
                                Spacer(minLength: Space.sm)
                                Button("Cancel") { model.cancelUpdate() }
                            }
                        } else if app.updateAvailable {
                            Button("Update to \(app.latestVersion)") {
                                model.requestUpdateConfirmation(app)
                            }
                            .help("Update \(app.name) to the latest version")
                        } else if !app.latestVersion.isEmpty {
                            Button("Up to Date") {}
                                .disabled(true)
                                .help("This is the latest version")
                        }
                    }
                    if let failure = model.updateFailure, failure.uuid == app.uuid {
                        Label(failure.message, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Button(app.isStarred ? "Remove from Favorites" : "Add to Favorites") {
                        model.toggleFavorite(app)
                    }
                    Button("Reveal in Finder") { model.revealInFinder(app) }
                        .help("Show the app's file in Finder")
                    Button("Copy Path") { model.copyPath(app) }
                        .help("Copy the app's path (⌥⌘C)")
                        .keyboardShortcut("c", modifiers: [.option, .command])
                    Button("Check for Updates") { model.checkForUpdates(only: app) }
                        .disabled(app.appKind != .npm)
                        .help(app.appKind == .npm ? "Check this app for updates" : "Only npm apps can be checked here")
                    if model.canRemove(app), app.appKind == .npm {
                        if model.removingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Removing \(app.name)…")
                                Spacer(minLength: Space.sm)
                                Button("Cancel") { model.cancelRemove() }
                            }
                        } else {
                            Button("Remove…", role: .destructive) { model.removeConfirmationUUID = app.uuid }
                                .help("Remove \(app.name) completely")
                        }
                    }
                    if let failure = model.removeFailure, failure.uuid == app.uuid {
                        Label(failure.message, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Section("Dependencies") {
                    dependencyRows(app.dependencyTree, depth: 0)
                    if dependents.isEmpty {
                        Text("Nothing else found depends on this")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Used By")
                            .font(.subheadline.weight(.semibold))
                        ForEach(dependents) { dependent in
                            Button {
                                model.sidebar = .all
                                model.selection = dependent.uuid
                            } label: {
                                HStack {
                                    Text(dependent.name)
                                    Spacer(minLength: Space.sm)
                                    Text(dependent.appKind.label)
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Select \(dependent.name)")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog("Remove \(app.name)?", isPresented: Binding(
                get: { model.removeConfirmationUUID == app.uuid },
                set: { if !$0 { model.removeConfirmationUUID = nil } }
            ), titleVisibility: .visible) {
                Button("Remove Package", role: .destructive) { model.removeApp(app) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(removalMessage(for: app, dependents: dependents))
            }
            .confirmationDialog("Update \(app.name) to \(app.latestVersion)?", isPresented: Binding(
                get: { model.updateConfirmationUUID == app.uuid },
                set: { if !$0 { model.updateConfirmationUUID = nil } }
            ), titleVisibility: .visible) {
                Button("Update Package") { model.confirmUpdate(app) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(updateMessage(for: app))
            }
            .gridArea("detail")
        } else {
            ContentUnavailableView("No Selection", systemImage: "sidebar.right")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The exact command an update confirmation will run, named
    /// before anything executes — the update twin of the removal list.
    private func updateMessage(for app: DiscoveredApp) -> String {
        let home = URL(filePath: NSHomeDirectory())
        if let npm = ManagerCommands.resolveNPM(home: home, sourceFolder: app.sourceFolder) {
            return "This will run:\n\(ManagerCommands.npmUpdate(npm: npm, package: app.name).displayString)"
        }
        return "npm couldn't be found on this Mac, so \(app.name) can't be updated from here."
    }

    /// The confirmation's exact file list, plus any dependents a
    /// removal would orphan — shown before anything runs.
    private func removalMessage(for app: DiscoveredApp, dependents: [DiscoveredApp]) -> String {
        var text = "This will remove:\n" + model.removalPlan(for: app).joined(separator: "\n")
        if !dependents.isEmpty {
            text += "\n\nAlso used by: \(dependents.map(\.name).joined(separator: ", ")). They may stop working."
        }
        return text
    }

    @ViewBuilder
    private func dependencyRows(_ nodes: [DependencyNode], depth: Int) -> some View {
        if nodes.isEmpty {
            Text("No dependencies")
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                DependencyRow(node: node, depth: depth)
            }
        }
    }
}

struct DependencyRow: View {
    let node: DependencyNode
    let depth: Int
    // Only the top level starts expanded. Starting every node expanded
    // and collapsing in onAppear made SwiftUI lay out the whole tree
    // (npm: ~20k rows) on the first frame — the click hang.
    @State private var expanded: Bool

    init(node: DependencyNode, depth: Int) {
        self.node = node
        self.depth = depth
        _expanded = State(initialValue: depth == 0)
    }

    // A hand-rolled disclosure: DisclosureGroup inside a grouped Form
    // right-aligns its children. Indent by depth on the 4 pt grid, with
    // a chevron button only where a branch can fold.
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                if node.children.isEmpty {
                    Spacer().frame(width: Space.lg)
                } else {
                    Button { expanded.toggle() } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(expanded ? .degrees(90) : .zero)
                    }
                    .buttonStyle(.plain)
                    .frame(width: Space.lg)
                    .help(expanded ? "Collapse" : "Expand")
                    .accessibilityLabel(expanded ? "Collapse \(node.name)" : "Expand \(node.name)")
                }
                label
            }
            if expanded {
                ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                    DependencyRow(node: child, depth: depth + 1)
                }
            }
        }
        .padding(.leading, CGFloat(depth) * Space.lg)
    }

    private var label: some View {
        HStack(spacing: Space.sm) {
            Text(node.name)
            if !node.installed {
                Text("Not installed")
                    .foregroundStyle(.secondary)
            } else if node.version != "—" {
                Text(node.version)
                    .foregroundStyle(.secondary)
            }
            if node.isCycle {
                Text("(cycle)")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("level \(depth + 1), \(node.name), version \(node.version)")
    }
}
