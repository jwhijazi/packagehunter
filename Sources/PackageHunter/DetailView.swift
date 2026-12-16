import AppKit
import PackageHunterKit
import SwiftData
import SwiftUI

struct AppDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]
    /// The app whose path was just copied, for the button's
    /// "Copied" feedback (reverts after a moment).
    @State private var copiedUUID: UUID?
    /// Which field value was just click-copied, for its checkmark
    /// feedback (S-046).
    @State private var copiedField: String?
    /// "Technical Details" starts collapsed (S-046).
    @State private var technicalExpanded = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private var quickAnimation: Animation? { reduceMotion ? nil : Motion.quick }

    var body: some View {
        if let app = apps.first(where: { $0.uuid == model.selection }) {
            let dependents = model.usedBy(app, among: apps)
            Form {
                // Header: the name big, its summary right under it,
                // and the favorite star where your hand expects it.
                Section {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        HStack(alignment: .top, spacing: Space.sm) {
                            Text(app.name)
                                .font(.title3.weight(.bold))
                                .lineLimit(2)
                            Spacer(minLength: Space.sm)
                            Button { model.toggleFavorite(app) } label: {
                                Image(systemName: app.isStarred ? "star.fill" : "star")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Palette.accentText)
                            .help(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
                            .accessibilityLabel(app.isStarred ? "Remove from Favorites" : "Add to Favorites")
                        }
                        if model.summaryLoadingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Loading summary…")
                                    .foregroundStyle(.secondary)
                            }
                        } else if !app.summary.isEmpty {
                            Text(app.summary)
                                .textSelection(.enabled)
                        }
                    }
                }
                // Useful fields first (S-046): version/checked, links,
                // license, tap, install info, size, badges.
                Section {
                    if app.isCore {
                        Label("Core app — PackageHunter won't remove it. Update it with its own manager.", systemImage: "shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Version") {
                        versionValue(app)
                    }
                    if app.updateAvailable {
                        Label("Update Available", systemImage: "arrow.up.circle")
                            .font(.caption)
                            .foregroundStyle(Palette.accentText)
                    }
                    if !app.homepage.isEmpty, !(app.appKind == .swiftPackage && app.homepage == app.repositoryURL) {
                        LabeledContent("Homepage") {
                            linkValue(app.homepage)
                        }
                    }
                    if app.appKind == .npm {
                        if let releaseURL = FolderScanner.releaseNotesURL(repository: app.repositoryURL) {
                            LabeledContent("Release Notes") {
                                linkValue(releaseURL)
                            }
                        } else if !app.repositoryURL.isEmpty, app.repositoryURL != app.homepage {
                            LabeledContent("Repository") {
                                linkValue(app.repositoryURL)
                            }
                        }
                    } else if app.appKind == .swiftPackage {
                        let repo = app.repositoryURL.isEmpty ? app.homepage : app.repositoryURL
                        if !repo.isEmpty {
                            LabeledContent("Repository") {
                                linkValue(repo)
                            }
                        }
                    }
                    if !app.license.isEmpty {
                        LabeledContent("License") {
                            copyable(app.license, key: fieldKey("license", app))
                        }
                    }
                    if !app.tap.isEmpty {
                        LabeledContent("Tap") {
                            copyable(app.tap, key: fieldKey("tap", app))
                        }
                    }
                    if let installedAt = app.installedAt {
                        LabeledContent("Installed") {
                            copyable(installedAt.formatted(date: .abbreviated, time: .shortened),
                                     display: installedAt.formatted(date: .abbreviated, time: .shortened),
                                     key: fieldKey("installedAt", app))
                        }
                    }
                    if app.appKind == .brew && app.brewDepsFetched {
                        LabeledContent("Installed As") {
                            Text(app.installedOnRequest ? "On request" : "Dependency")
                                .help(app.installedOnRequest
                                      ? "You asked Homebrew to install this package"
                                      : "Installed because another package needs it")
                        }
                    }
                    LabeledContent("Size on Disk") {
                        if app.sizeBytes > 0 {
                            let text = ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file)
                            copyable(text, key: fieldKey("size", app))
                        } else {
                            Text("—").help("Size couldn't be read")
                        }
                    }
                    if !app.runtimeRequirement.isEmpty {
                        LabeledContent("Needs") {
                            copyable(app.runtimeRequirement, key: fieldKey("needs", app))
                        }
                    }
                    if !app.executablePaths.isEmpty {
                        let names = app.executablePaths
                            .map { ($0 as NSString).lastPathComponent }
                            .joined(separator: ", ")
                        LabeledContent("Installed Executables") {
                            copyable(names, key: fieldKey("executables", app), lineLimit: 3)
                        }
                    }
                    if !app.service.isEmpty {
                        LabeledContent("Service") {
                            copyable(app.service, key: fieldKey("service", app))
                        }
                    }
                }
                if !app.caveats.isEmpty {
                    Section("Caveats") {
                        Text(app.caveats)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
                Section("Actions") {
                    FlowLayout(spacing: Space.sm, lineSpacing: Space.sm) {
                        if app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage {
                            if model.updatingUUID == app.uuid {
                                HStack(spacing: Space.sm) {
                                    ProgressView().controlSize(.small)
                                    Text("Updating \(app.name)…")
                                    Button("Cancel") { model.cancelUpdate() }
                                }
                            } else if app.appKind == .brew {
                                Button {
                                    model.requestUpdateConfirmation(app)
                                } label: {
                                    Label("Update", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                                .help("Update \(app.formula) with Homebrew")
                            } else if app.appKind == .swiftPackage {
                                if app.isGitRepo {
                                    Button {
                                        model.requestUpdateConfirmation(app)
                                    } label: {
                                        Label("Update", systemImage: "arrow.clockwise")
                                    }
                                    .buttonStyle(.bordered)
                                    .help("Update \(app.name) with git pull")
                                }
                            } else if app.updateAvailable {
                                Button {
                                    model.requestUpdateConfirmation(app)
                                } label: {
                                    Label("Update to \(app.latestVersion)", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.borderedProminent)
                                .help("Update \(app.name) to the latest version")
                            } else if !app.latestVersion.isEmpty {
                                Button("Up to Date") {}
                                    .buttonStyle(.bordered)
                                    .disabled(true)
                                    .help("This is the latest version")
                            }
                        }
                        Button("Check for Updates") { model.checkForUpdates(only: app) }
                            .buttonStyle(.bordered)
                            .disabled(app.appKind != .npm)
                            .help(app.appKind == .npm ? "Check this app for updates" : "Only npm apps can be checked here")
                        Button { model.revealInFinder(app) } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                        .help("Show the app's file in Finder")
                        Button { copyPathWithFeedback(app) } label: {
                            Label(copiedUUID == app.uuid ? "Copied" : "Copy Path",
                                  systemImage: copiedUUID == app.uuid ? "checkmark" : "doc.on.doc")
                                .contentTransition(.opacity)
                        }
                        .buttonStyle(.bordered)
                        .animation(quickAnimation, value: copiedUUID)
                        .help("Copy the app's path (⌥⌘C)")
                        .keyboardShortcut("c", modifiers: [.option, .command])
                        Button(app.isStarred ? "Remove from Favorites" : "Add to Favorites") {
                            model.toggleFavorite(app)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let failure = model.updateFailure, failure.uuid == app.uuid {
                        Label(failure.message, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                if model.canRemove(app), app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage {
                    Section {
                        if model.preparingRemoveUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Checking dependents…")
                                Spacer(minLength: Space.sm)
                                Button("Cancel") { model.cancelRemovePrep() }
                            }
                        } else if model.removingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Removing \(app.name)…")
                                Spacer(minLength: Space.sm)
                                Button("Cancel") { model.cancelRemove() }
                            }
                        } else {
                            Button(role: .destructive) { model.requestRemoveConfirmation(app) } label: {
                                Label("Remove…", systemImage: "trash")
                            }
                            .help("Remove \(app.name) completely")
                        }
                        if let failure = model.removeFailure, failure.uuid == app.uuid {
                            Label(failure.message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    } header: {
                        Text("Danger Zone")
                            .foregroundStyle(.red)
                    }
                }
                Section("Depends On") {
                    if model.brewDepsLoadingUUID == app.uuid {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Loading dependencies…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        dependencyRows(app.dependencyTree, depth: 0)
                    }
                }
                Section("Used By") {
                    if dependents.isEmpty {
                        Text("Nothing else found depends on this")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(dependents) { dependent in
                            Button {
                                model.sidebar = AppModel.sidebarPage(for: dependent.appKind)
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
                Section {
                    DisclosureGroup(isExpanded: $technicalExpanded) {
                        LabeledContent("Kind") {
                            copyable(app.appKind.label, key: fieldKey("kind", app))
                        }
                        LabeledContent("Path") {
                            copyable(app.path, key: fieldKey("path", app))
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
                        LabeledContent("Entry Type") {
                            copyable(app.entryKind.label, key: fieldKey("entryType", app))
                        }
                        if app.entryKind == .symlink {
                            LabeledContent("Symlink Target") {
                                copyable(app.symlinkTarget, key: fieldKey("symlink", app))
                            }
                        }
                        if app.isBrokenSymlink {
                            Label("Symlink target is missing", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if app.appKind == .brew && !app.formula.isEmpty && app.formula != app.name {
                            LabeledContent(app.isCask ? "Cask" : "Formula") {
                                copyable(app.formula, key: fieldKey("formula", app))
                            }
                        }
                    } label: {
                        Text("Technical Details")
                    }
                }
            }
            .formStyle(.grouped)
            .task(id: app.uuid) {
                technicalExpanded = false
                copiedField = nil
                model.requestBrewSummary(app)
            }
            .confirmationDialog("Remove \(app.name)?", isPresented: Binding(
                get: { model.removeConfirmationUUID == app.uuid },
                set: { if !$0 { model.removeConfirmationUUID = nil } }
            ), titleVisibility: .visible) {
                Button("Remove Package", role: .destructive) { model.removeApp(app) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(removalMessage(for: app, dependents: dependents))
            }
            .confirmationDialog(updateTitle(for: app), isPresented: Binding(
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

    private func fieldKey(_ name: String, _ app: DiscoveredApp) -> String {
        "\(app.uuid.uuidString)-\(name)"
    }

    private func supportsUpdateCheck(_ app: DiscoveredApp) -> Bool {
        app.appKind == .npm || app.appKind == .brew
    }

    /// Version and latest together when outdated, plus a live
    /// "checked … ago" caption (S-046).
    @ViewBuilder
    private func versionValue(_ app: DiscoveredApp) -> some View {
        VStack(alignment: .trailing, spacing: Space.xs) {
            if app.isOutdated {
                Text("\(app.version) → \(app.latestVersion)")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.accentText)
            } else {
                Text(app.version)
            }
            if let checked = app.lastCheckedAt {
                let relative = Self.relativeFormatter.localizedString(for: checked, relativeTo: .now)
                Text((!app.isOutdated && supportsUpdateCheck(app) ? "Up to date · checked " : "checked ") + relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if supportsUpdateCheck(app) {
                Text("Not checked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func linkValue(_ url: String) -> some View {
        if let destination = URL(string: url) {
            Link(destination: destination) {
                Text(url)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(url)
        } else {
            Text(url)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(url)
        }
    }

    /// A field value: click to copy, checkmark confirms for a moment;
    /// also selectable and available from the context menu (S-046).
    @ViewBuilder
    private func copyable(_ text: String, key: String, lineLimit: Int = 1) -> some View {
        copyable(text, display: text, key: key, lineLimit: lineLimit)
    }

    @ViewBuilder
    private func copyable(_ text: String, display: String, key: String, lineLimit: Int = 1) -> some View {
        let copied = copiedField == key
        HStack(spacing: Space.xs) {
            Text(display)
                .lineLimit(lineLimit)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.caption)
                .foregroundStyle(copied ? Palette.accentText : .secondary)
                .opacity(copied ? 1 : 0.45)
        }
        .contentShape(Rectangle())
        .onTapGesture { copyField(text, key: key) }
        .contextMenu {
            Button("Copy") { copyField(text, key: key) }
        }
        .help(copied ? "Copied" : "Click to copy")
        .animation(quickAnimation, value: copiedField)
    }

    private func copyField(_ text: String, key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        withAnimation(quickAnimation) { copiedField = key }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedField == key {
                withAnimation(quickAnimation) { copiedField = nil }
            }
        }
    }

    /// Found packages a dependency name could mean, best kind first:
    /// a brew formula for brew rows, then npm, Swift packages, Swift
    /// binaries, shell commands, apps (S-046 navigation).
    private func dependencyMatches(_ name: String) -> [DiscoveredApp] {
        let order: [AppKind] = [.brew, .npm, .swiftPackage, .swift, .shell, .app]
        return apps
            .filter { $0.formula == name || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
            .sorted { lhs, rhs in
                let l = order.firstIndex(of: lhs.appKind) ?? order.count
                let r = order.firstIndex(of: rhs.appKind) ?? order.count
                return l < r
            }
    }

    private func selectDependency(_ name: String) {
        guard let target = dependencyMatches(name).first else { return }
        model.sidebar = AppModel.sidebarPage(for: target.appKind)
        model.selection = target.uuid
    }

    private func updateTitle(for app: DiscoveredApp) -> String {
        switch app.appKind {
        case .brew: "Update \(app.formula)?"
        case .swiftPackage: "Update \(app.name)?"
        default: "Update \(app.name) to \(app.latestVersion)?"
        }
    }

    /// The exact command an update confirmation will run, named
    /// before anything executes — the update twin of the removal list.
    private func updateMessage(for app: DiscoveredApp) -> String {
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

    /// The confirmation's exact file list, plus any dependents a
    /// removal would orphan — shown before anything runs. For npm
    /// the dependents come from the found trees; for Homebrew from
    /// `brew uses`, fetched when the confirmation was requested.
    private func removalMessage(for app: DiscoveredApp, dependents: [DiscoveredApp]) -> String {
        var text = "This will remove:\n" + model.removalPlan(for: app, among: apps).joined(separator: "\n")
        let blockers = app.appKind == .brew ? model.removeUsesNames : dependents.map(\.name)
        if !blockers.isEmpty {
            text += "\n\nAlso used by: \(blockers.joined(separator: ", ")). They may stop working."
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
                DependencyRow(
                    node: node, depth: depth,
                    isSelectable: { !dependencyMatches($0).isEmpty },
                    onSelect: selectDependency(_:))
            }
        }
    }

    /// Copy the path and show "Copied" on the button for a moment,
    /// then settle back to "Copy Path".
    private func copyPathWithFeedback(_ app: DiscoveredApp) {
        model.copyPath(app)
        withAnimation(quickAnimation) { copiedUUID = app.uuid }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedUUID == app.uuid {
                withAnimation(quickAnimation) { copiedUUID = nil }
            }
        }
    }
}


struct DependencyRow: View {
    let node: DependencyNode
    let depth: Int
    let isSelectable: (String) -> Bool
    let onSelect: (String) -> Void
    // Only the top level starts expanded. Starting every node expanded
    // and collapsing in onAppear made SwiftUI lay out the whole tree
    // (npm: ~20k rows) on the first frame — the click hang.
    @State private var expanded: Bool

    init(node: DependencyNode, depth: Int,
         isSelectable: @escaping (String) -> Bool = { _ in false },
         onSelect: @escaping (String) -> Void = { _ in }) {
        self.node = node
        self.depth = depth
        self.isSelectable = isSelectable
        self.onSelect = onSelect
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
                    DependencyRow(node: child, depth: depth + 1,
                                  isSelectable: isSelectable, onSelect: onSelect)
                }
            }
        }
        .padding(.leading, CGFloat(depth) * Space.lg)
    }

    @ViewBuilder
    private var nameLabel: some View {
        if isSelectable(node.name) {
            Button { onSelect(node.name) } label: {
                Text(node.name)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.accentText)
            .help("Show \(node.name)")
            .accessibilityLabel("Select \(node.name)")
        } else {
            Text(node.name)
        }
    }

    private var label: some View {
        HStack(spacing: Space.sm) {
            nameLabel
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

/// Left-to-right wrapping layout for the detail pane's action
/// buttons: icon+text pills that flow onto a second row instead of
/// squeezing or truncating when the column narrows.
private struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Layout.Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : x,
            height: subviews.isEmpty ? 0 : y + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Layout.Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
