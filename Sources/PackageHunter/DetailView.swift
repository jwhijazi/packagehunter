import PackageHunterKit
import SwiftData
import SwiftUI

struct AppDetail: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \DiscoveredApp.name) private var apps: [DiscoveredApp]

    var body: some View {
        if let app = apps.first(where: { $0.uuid == model.selection }) {
            let dependents = model.usedBy(app, among: apps)
            Form {
                if model.summaryLoadingUUID == app.uuid {
                    Section {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Loading summary…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if !app.summary.isEmpty {
                    Section {
                        Text(app.summary)
                    }
                }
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
                    if !app.homepage.isEmpty {
                        LabeledContent("Homepage") {
                            if let url = URL(string: app.homepage) {
                                Link(destination: url) {
                                    Text(app.homepage)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .help(app.homepage)
                            } else {
                                Text(app.homepage)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(app.homepage)
                            }
                        }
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
                    if app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage {
                        if model.updatingUUID == app.uuid {
                            HStack(spacing: Space.sm) {
                                ProgressView().controlSize(.small)
                                Text("Updating \(app.name)…")
                                Spacer(minLength: Space.sm)
                                Button("Cancel") { model.cancelUpdate() }
                            }
                        } else if app.appKind == .brew {
                            Button("Update") {
                                model.requestUpdateConfirmation(app)
                            }
                            .help("Update \(app.formula) with Homebrew")
                        } else if app.appKind == .swiftPackage {
                            if app.isGitRepo {
                                Button("Update") {
                                    model.requestUpdateConfirmation(app)
                                }
                                .help("Update \(app.name) with git pull")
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
                    if model.canRemove(app), app.appKind == .npm || app.appKind == .brew || app.appKind == .swiftPackage {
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
                            Button("Remove…", role: .destructive) { model.requestRemoveConfirmation(app) }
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
            .task(id: app.uuid) { model.requestBrewSummary(app) }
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
                return "This will run:\n\(ManagerCommands.brewUpdate(brew: brew, formula: app.formula).displayString)"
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
