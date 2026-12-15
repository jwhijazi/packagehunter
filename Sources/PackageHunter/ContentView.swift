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
            AgentRouter.model = model
            AgentSocket.listen { AgentRouter.handle($0) }
            SeedData.insertIfRequested(into: model)
            SelfTest.runIfRequested(model: model)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
            model.refreshCoreMarking()
            model.refreshSummaries()
            model.refreshHomepages()
            model.refreshHealth()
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

    private var pending: [DiscoveredApp] {
        model.pendingUpdates(among: apps)
    }

    private var pendingTitle: String {
        pending.count == 1 ? "Update 1 package?" : "Update \(pending.count) packages?"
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
            if page == .health {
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
        .searchable(text: $searchText, prompt: "Search")
        .onChange(of: page) { _, _ in pruneSelection() }
        .onChange(of: searchText) { _, _ in pruneSelection() }
        .confirmationDialog(pendingTitle, isPresented: $model.updateAllConfirmation, titleVisibility: .visible) {
            Button("Update All") { model.confirmUpdateAll(among: apps) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pending.map { "\($0.name) \($0.version) → \($0.latestVersion)" }.joined(separator: "\n")
                + "\n\nEach update runs npm install -g <package>@latest.")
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
                Button { model.requestUpdateAllConfirmation(among: apps) } label: {
                    Label(pending.isEmpty ? "Update All" : "Update All (\(pending.count))", systemImage: "arrow.down.circle.fill")
                }
                .help(pending.isEmpty ? "No updates available — press Check for Updates first" : "Update \(pending.count) package\(pending.count == 1 ? "" : "s")")
                .disabled(pending.isEmpty || model.updatingUUID != nil || model.isCheckingUpdates)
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

